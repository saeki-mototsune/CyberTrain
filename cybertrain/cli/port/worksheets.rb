require "cybertrain/cli/port/analysis"
require "cybertrain/cli/port/tables"

module Cybertrain
  module CLI
    module Port
      # What `--setup` writes for the porting itself: progress.md, which the
      # one who ports keeps, and a sheet for each resource. They hold paths and
      # rules, and no line of the application's source.
      class Worksheets
        include Tables

        # A resource's files in the order to port them; the last takes the rest.
        KINDS = {
          "Models" => %r{\Aapp/models/}, "Routes" => %r{\Aconfig/routes}, "Controllers" => %r{\Aapp/controllers/},
          "Views, helpers and components" => %r{\Aapp/(views/(?![^/]+_mailer/)|helpers/|components/)},
          "Jobs, mail and channels" => %r{\Aapp/(jobs|mailers|mailboxes|channels|views)/},
          "Tests" => %r{\A(test|spec)/}, "Other files" => //
        }.freeze

        UNEXAMINED = %w[app/**/* lib/**/* config/**/* db/*.rb db/seeds/**/* script/**/*].freeze
        NAMED = 10

        # +place+: where the Rails application is, as the person gave it.
        def initialize(analysis, place)
          @analysis = analysis
          @place = place
          @full = true
        end

        # { "progress.md" => text, "resources/articles.md" => text, ... }
        def documents
          sheets = names.map { |entry, name| ["resources/#{name}.md", sheet(entry)] }
          { "progress.md" => progress }.merge(sheets.to_h)
        end

        private

        # A resource is named after a directory or a table of the application:
        # its file gets a plain name, and one that no other has.
        def names
          @names ||= begin
            taken = {}
            @analysis.resources.to_h do |entry|
              plain = entry.name.downcase.gsub(/[^a-z0-9_]+/, "-").gsub(/\A-+|-+\z/, "")
              plain = "resource" if plain.empty?
              name = (1..).lazy.map { |i| i == 1 ? plain : "#{plain}-#{i}" }.find { |try| !taken.key?(try) }
              taken[name] = true
              [entry, name]
            end
          end
        end

        def document
          @out = []
          yield
          "#{@out.join("\n").gsub(/\n{3,}/, "\n\n").strip}\n"
        end

        def progress
          document do
            say("# Progress of the port", "",
                "How to work is in [RUNBOOK.md](RUNBOOK.md). Tick what is done, and write down what the",
                "next session needs: `cybertrain port --setup` does not touch this file again.", "",
                "- Rails application: #{code(Port.plain(@place))}", "- Recording: none yet")
            section("Decisions")
            say(*decisions)
            section("Resources")
            say("In this order. *At the switch* is for a port beside a running Rails (cybertrain-rails), where",
                "these move last; in an application of its own, port the sign-in first.", "") if at_switch?
            say(*names.each_with_index.map { |(entry, name), i| step(entry, name, i) })
            section("Left open")
            say("What has no counterpart, was not recorded or was not ported, and why.")
          end
        end

        def at_switch? = names.keys.any?(&:at_switch)

        def decisions
          return ["None: the report found nothing that needs one."] if @analysis.decisions.empty?

          @analysis.decisions.each_with_index.map do |(options, found), i|
            "- [ ] #{i + 1}. #{found_by(found)}. " \
              "Options: #{options.delete_suffix(".")}. Decided:"
          end
        end

        def found_by(findings) = findings.map { |finding| finding.rule.found }.uniq.join("; ")

        def step(entry, name, index)
          facts = [count(entry.files.size, "file"), count(edits(entry), "edit"), count(entry.routes, "route")]
          facts << "at the switch" if entry.at_switch
          open = decided_first(entry)
          facts << "decide #{open.join(", ")} first" unless open.empty?
          "- [ ] #{index + 1}. [#{own(entry.name)}](resources/#{name}.md): #{facts.join(", ")}"
        end

        def edits(entry) = entry.findings.count { |finding| finding.rule.kind != :check && marks?(finding) }

        # The numbers of the decisions that a file of this resource waits for.
        def decided_first(entry)
          @analysis.decisions.each_index.select do |i|
            @analysis.decisions[i].last.any? { |finding| entry.files.include?(finding.path) }
          end.map { |i| i + 1 }
        end

        def sheet(entry)
          document do
            say("# #{own(entry.name)}", "",
                "Paths are the Rails application's; a file keeps its path here. What to do with this",
                "sheet is in [RUNBOOK.md](../RUNBOOK.md), step 5. It is sorted by file name: a model, a",
                "mailer or a concern that these files call can stand in another sheet.")
            open = decided_first(entry)
            unless open.empty?
              say("", "Waits for these decisions of [progress.md](../progress.md): " \
                      "#{open.map { |i| found_by(@analysis.decisions[i - 1].last) }.join("; ")}.")
            end
            files(entry)
            routes(entry)
            changes(entry)
            not_examined if entry.name == Resources::SHARED
          end
        end

        def files(entry)
          section("Files, in the order to port them")
          sorted = entry.files.sort.group_by { |path| KINDS.each_key.find { |kind| path.match?(KINDS[kind]) } }
          KINDS.each_key do |kind|
            next unless sorted.key?(kind)

            say("#{kind}:", "", *sorted[kind].map { |path| "- #{own(path)}#{note(path)}" }, "")
          end
        end

        # `as_is` says only that no rule matched, so the sheet does not promise it.
        def note(path)
          { as_is: " (nothing found to change)", unsupported: " (has unsupported lines)", check: " (check)" }
            .fetch(@analysis.class_of(path), "")
        end

        def routes(entry)
          controllers = entry.files.grep(%r{\Aapp/controllers/}).map do |path|
            path.delete_prefix("app/controllers/").delete_suffix("_controller.rb")
          end
          drawn = @analysis.facts[:routes].select do |route|
            route[:defined] && controllers.include?(route[:controller])
          end
          return if drawn.empty?

          section("Routes to compare")
          table(%w[Verb Path Action], [], drawn.map do |route|
            [route[:verb], code(route[:path].to_s), code("#{route[:controller]}##{route[:action]}")]
          end)
        end

        # What is in no sheet, a few by name and more by their directory.
        def not_examined
          listed = @analysis.resources.flat_map(&:files)
          left = (@analysis.source.files(*UNEXAMINED) - listed).group_by { |path| File.dirname(path) }
          return if left.empty?

          section("In no sheet")
          say("No rule found anything in these: images and stylesheets are copied, the others are read by you.",
              "What they do and this application still needs is ported with the resource that uses it.", "",
              *left.sort.map do |directory, paths|
                names = paths.map { |path| own(File.basename(path)) }.join(", ")
                "- #{own(directory)}/: #{paths.size > NAMED ? count(paths.size, "file") : names}"
              end)
        end

        def changes(entry)
          found = @analysis.by_rule(entry.findings.select { |finding| marks?(finding) })
          return if found.empty?

          section("What to change")
          say("Size: S = one line, M = a local rewrite, L = a decision or new code.",
              "**Silent** = no error if you forget it, but the answer differs.", "")
          detail(nil, found)
        end
      end
    end
  end
end
