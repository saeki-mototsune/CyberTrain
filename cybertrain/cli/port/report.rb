require "cybertrain/version"
require "cybertrain/cli/port"
require "cybertrain/cli/port/analysis"
require "cybertrain/cli/port/estimate"

module Cybertrain
  module CLI
    module Port
      # The report as Markdown. The same application gives the same bytes: no
      # date, no absolute path.
      class Report
        CLASS_HEADS = ["As is", "Rewrite", "Has unsupported lines", "Check"].freeze
        # An application with up to this many different rows of changes gets
        # every one, with its place; a larger one gets the largest groups.
        SMALL = 60
        LARGEST = 10
        PLACES = 3
        MANY_RESOURCES = 15
        SMALL_RESOURCE = 4
        AREA_HEADS = {
          "Models and database" => %w[models database ruby],
          "Routes and controllers" => %w[routes controllers],
          "Views and assets" => %w[views helpers assets],
          "Jobs, mail, configuration, tests" => %w[jobs mailers channels mailboxes config tests]
        }.freeze

        # +rails+: the application's own figures, { memory:, start:, size: }.
        def initialize(analysis, full: false, rails: {})
          @analysis = analysis
          @facts = analysis.facts
          @full = full
          @rails = rails
          @out = []
        end

        def to_s
          header
          summary
          decide_first
          silent unless detailed?
          changes
          database
          tests
          gems
          work
          estimate
          not_seen
          "#{@out.join("\n").gsub(/\n{3,}/, "\n\n").strip}\n"
        end

        private

        def say(*lines) = @out.concat(lines)

        def section(title) = say("", "## #{title}", "")

        def table(heads, right, rows)
          say("| #{heads.join(" | ")} |")
          say("| #{heads.each_index.map { |i| right.include?(i) ? "--:" : "---" }.join(" | ")} |")
          rows.each { |row| say("| #{row.map { |value| cell(value) }.join(" | ")} |") }
          say("")
        end

        # One line, no control characters, no column of its own.
        def cell(value) = Port.plain(value).gsub(/(\\*)\|/) { Regexp.last_match(1).size.odd? ? $& : "#{$1}\\|" }.strip

        # Text of the application outside code: it is no Markdown or HTML.
        def own(value) = Port.plain(value).gsub(/[\\<>&\[\]`*|]/) { |sign| "\\#{sign}" }.strip

        # Source text as inline code, whatever backticks it holds.
        def code(text)
          fence = "`" * ((text.scan(/`+/).map(&:size).max || 0) + 1)
          pad = text.start_with?("`") || text.end_with?("`") ? " " : ""
          "#{fence}#{pad}#{text}#{pad}#{fence}"
        end

        def count(number, one, many = "#{one}s") = "#{thousands(number)} #{number == 1 ? one : many}"

        def thousands(number) = number.to_s.gsub(/(\d)(?=(\d{3})+\z)/, "\\1,")

        def places(found, limit = PLACES)
          spots = found.group_by(&:path).map { |path, hits| "#{own(path)}:#{hits.map(&:line).uniq.join(", ")}" }
          return spots.join("; ") if @full || spots.size <= limit

          "#{spots.first(limit).join("; ")} and #{count(spots.size - limit, "more file")}"
        end

        def edits = @edits ||= @analysis.findings.select { |finding| finding.rule.kind != :check && marks?(finding) }

        def marks?(finding) = finding.rule.marks?

        def rows = @rows ||= @analysis.by_rule(@analysis.findings.select { |finding| marks?(finding) })

        def detailed? = @full || rows.size <= SMALL

        def header
          name = Port.plain(@analysis.name).strip
          say("# Porting report: #{own(name)}", "",
              "#{code("cybertrain port --report #{name}")} · cybertrain #{Cybertrain::VERSION} · read as text, never booted",
              "", "#{about.join(", ")}.")
        end

        def about
          tests = @facts[:tests]
          rails = @facts[:rails].empty? ? "Rails (no version in Gemfile.lock)" : "Rails #{@facts[:rails]}"
          [own(rails), database_name, no_schema? ? "no schema file" : count(@facts[:tables], "table"), routes,
           count(tests[:count], "test") + (tests[:framework] == "rspec" ? " (RSpec)" : "")]
        end

        # `/up` is built in, so it is not a route to port.
        def routes
          health, own = @facts[:routes].partition { |route| route[:controller] == "rails/health" }
          count(own.size, "route") + (health.empty? ? "" : " and `/up`")
        end

        def database_name
          case @facts[:adapter]
          when "sqlite3" then "SQLite"
          when "mysql2", "trilogy" then "MySQL"
          when "postgresql" then "PostgreSQL"
          when "" then "database not recognised"
          else cell(@facts[:adapter])
          end
        end

        def no_schema? = @facts[:tables_from] == :none
        def structure? = @facts[:tables_from] == :structure

        def known_database? = %w[sqlite3 mysql2 trilogy].include?(@facts[:adapter])

        def summary
          section("Summary")
          say(*advice, "")
          table(["", *CLASS_HEADS], [1, 2, 3, 4], @analysis.areas.map { |area| area_row(area) } + gem_row)
          say("A file is counted under its hardest line, so *has unsupported lines* does not",
              "mean that the whole file is lost. *As is*: it moves unchanged. *Rewrite*: it",
              "works with another spelling, given below. *Unsupported*: CyberTrain has no",
              "counterpart. *Check*: a reader has to decide.")
        end

        # Which of the two paths of docs/guide/migrating-from-rails.md.
        def advice
          return postgresql_advice if @facts[:adapter] == "postgresql"

          choices = @analysis.decisions.size
          return no_schema_advice if no_schema? && choices.zero?

          blocked = edits.count { |finding| finding.rule.kind == :unsupported }
          if choices.zero? && detailed?
            without = "#{count(blocked, "line")} #{blocked == 1 ? "has" : "have"} no counterpart; see what to do about " \
                      "#{blocked == 1 ? "it" : "them"} below."
            ready = "**Ready for a full migration.** #{blocked.zero? ? "Nothing blocks it." : without}"
            ready += " Look at the columns first: db/structure.sql is read for its tables only." if structure?
            known_database? ? [ready] : ["**Check the database first**: CyberTrain runs on SQLite and MySQL 8.0. Nothing else blocks it."]
          elsif choices.zero?
            ["**Nothing needs a decision first.** Migrate at once, or step by step with cybertrain-rails if you want",
             "each step in production before the next."]
          else
            ["**Migrate step by step with cybertrain-rails, and decide #{count(choices, "question")} first.** What has no",
             "counterpart can stay in Rails while the rest moves."]
          end
        end

        def no_schema_advice
          ["**Look at the database first**: there is no db/schema.rb, db/structure.sql or migration, so nothing is",
           "known of its tables. Nothing in the code needs a decision."]
        end

        def postgresql_advice
          ["**The database comes first: it is PostgreSQL**, which this report's CyberTrain can neither share with",
           "Rails nor take over. Move its data to SQLite or MySQL 8.0, or keep what needs it in Rails."]
        end

        def area_row(area)
          size = area.files.size
          note = area == @analysis.areas.first ? "#{count(size, "file")}, #{thousands(area.lines)} lines" : nil
          ["#{area.label} (#{note || "#{thousands(size)}, #{thousands(area.lines)}"})", *area.classes.values]
        end

        def gem_row
          gems = @analysis.production_gems
          return [] if gems.empty?

          counts = Analysis::CLASSES.map { |kind| gems.count { |gem| gem[:kind] == kind } }
          [["Production gems (#{gems.size})", *counts]]
        end

        def decide_first
          return if @analysis.decisions.empty?

          section("Decide first")
          rows = @analysis.decisions.each_with_index.map do |(options, found), i|
            security = found.any? { |finding| finding.rule.id == "channels.access" } ? " (security)" : ""
            [i + 1, found.map { |finding| finding.rule.found }.uniq.join("; ") + security, places(found), options]
          end
          table(["", "Feature", "Where", "Options"], [], rows)
          smaller
        end

        def smaller
          rest = rows.select { |rule, _| rule.kind == :unsupported && !rule.decide && !rule.id.start_with?("tests.") }
          return if rest.empty? || detailed?

          counted = rest.map { |rule, found| "#{rule.found} ×#{found.size}" }
          say("Unsupported, with a way around: #{counted.join("; ")}.")
        end

        def silent
          found = @analysis.by_rule(@analysis.findings.select { |finding| finding.rule.silent? })
          return if found.empty?

          section("Changes that raise no error")
          say("These are accepted and do something else, so a page that renders is no proof.", "")
          table(["Found", "Count", "What happens", "Write instead"], [1], found.map do |rule, hits|
            [rule.found, hits.size, rule.silent, rule.write]
          end)
        end

        def changes
          section("What to change")
          if detailed?
            say("Size: S = one line, M = a local rewrite, L = a decision or new code.",
                "**Silent** = no error if you forget it, but the answer differs.", "")
            AREA_HEADS.each { |title, areas| detail(title, rows.select { |rule, _| areas.include?(rule.area) }) }
          else
            largest
          end
        end

        def largest
          main = rows.select { |rule, _| rule.kind == :rewrite && !rule.silent? && rule.area != "tests" }
          say("The #{[LARGEST, main.size].min} largest groups. `--full` lists every one with file and line.", "")
          table(%w[Found Count Write\ instead Size], [1], main.first(LARGEST).map do |rule, found|
            [rule.found, spread(found), rule.write, rule.size]
          end)
          names = @facts[:names_to_check]
          return unless names[:bare] + names[:readers] > 0

          say("Views also hold #{count(names[:bare], "bare name")} and #{count(names[:readers], "reader")} of an object. A",
              "template calls helpers, and readers of models and Hashes, but no method of a",
              "plain object; a name alone does not show which it is.")
        end

        def spread(found)
          files = found.map(&:path).uniq.size
          files == found.size || files == 1 ? found.size : "#{found.size} in #{files} files"
        end

        def detail(title, list)
          return if list.empty?

          say("### #{title}", "")
          ordered = list.sort_by { |rule, found| [found.first.path, found.first.line, rule.id] }
          table(["Found", "Where", "Write instead", "Size"], [], ordered.map { |rule, found| detail_row(rule, found) })
        end

        def detail_row(rule, found)
          mark = { unsupported: " (unsupported)", check: " (check)" }.fetch(rule.kind, "")
          times = found.size > 1 ? " ×#{found.size}" : ""
          silent = rule.silent? ? ". **Silent**: #{rule.silent}" : ""
          ["#{rule.found}#{mark}#{times}", places(found), rule.write + silent, rule.size]
        end

        def database
          return if detailed? && !@full && @facts[:framework_tables].empty?

          section("Database")
          say(known_database? ? "#{database_name}: `cybertrain db schema` takes it over." : "#{database_name}.")
          framework = @facts[:framework_tables]
          say("#{count(@facts[:tables], "table")} of the application's own; #{framework.size} of Active Storage and " \
              "Action Text, which the framework reads itself.") unless framework.empty?
          found = rows.select { |rule, _| rule.area == "database" && rule.id != "database.migration" }
          say("", *found.map { |rule, hits| "- #{rule.found} (#{hits.size}): #{rule.write}." }) unless found.empty?
          say("", "Passwords keep working. Sessions, signed ids and mailed links do not: everyone",
              "signs in again.")
        end

        def tests
          tests = @facts[:tests]
          return if detailed? && !@full

          section("Tests")
          say("#{count(tests[:count], "test")} in #{count(tests[:files], "file")}. #{thousands(tests[:blocked])} use something with " \
              "no counterpart. The others still change with the", "code they test.")
          found = rows.select { |rule, _| rule.area == "tests" }.first(LARGEST)
          return if found.empty?

          say("")
          rows = found.map { |rule, hits| [rule.found, spread(hits), rule.write] }
          table(["Found", "Count", "Write instead"], [1], rows)
        end

        def gems
          gems = @analysis.production_gems
          return if gems.empty?

          section("Gems")
          asis, rest = gems.partition { |gem| gem[:kind] == :as_is }
          table(["Gem", "After the move"], [], rest.map do |gem|
            mark = { unsupported: " (unsupported)", check: " (check)" }.fetch(gem[:kind], "")
            [code(gem[:name]) + mark, gem[:after]]
          end) unless rest.empty?
          say("No code changes: #{asis.map { |gem| own(gem[:name]) }.join(", ")}.") unless asis.empty?
          local = @facts[:gems].size - gems.size
          say("Development and test gems, not classified: #{local}.") if local.positive?
        end

        def work
          section("Work")
          sizes = edits.map { |finding| finding.rule.size }.tally
          say("#{count(edits.size, "edit")} in #{count(edits.map(&:path).uniq.size, "file")}: " \
              "#{%i[S M L].map { |size| "#{thousands(sizes.fetch(size, 0))} #{size}" }.join(", ")}.", "")
          list = steps
          rows = list.each_with_index.map { |entry, i| work_row(entry, i) }
          table(["Order", "Resource", "Files", "Edits", "As is", "Rewrite", "Unsupported", "Check",
                 "Routes to compare", "Decide first"], (2..8).to_a, rows)
          say("Within a resource: model, routes, controller, views, jobs and mail, tests.")
          say("*At the switch*: moving it ends the sharing of its tables or of the sign-in with", "Rails.") if
            list.any?(&:at_switch)
          say("", "No hours are given: nothing has been measured to base them on.")
        end

        # Many small resources in one row, unless --full.
        def steps
          list = @analysis.resources
          small = list.select do |entry|
            entry.files.size <= SMALL_RESOURCE && !entry.at_switch && entry.name != Resources::SHARED
          end
          return list if @full || list.size <= MANY_RESOURCES || small.size < 2

          one = Resources::Resource.new(
            name: "#{small.size} small ones: #{small.map(&:name).sort.join(", ")}", files: small.flat_map(&:files),
            findings: small.flat_map(&:findings), routes: small.sum(&:routes), at_switch: false
          )
          list.map { |entry| entry == small.first ? one : entry } - small
        end

        def work_row(entry, index)
          decide = @analysis.decisions.each_index.select do |i|
            @analysis.decisions[i].last.any? { |finding| entry.files.include?(finding.path) }
          end
          [entry.at_switch ? "at the switch" : index + 1, own(entry.name), entry.files.size,
           entry.findings.count { |finding| finding.rule.kind != :check && marks?(finding) },
           *@analysis.tally(entry.files).values, entry.routes, decide.map { |i| i + 1 }.join(", ")]
        end

        def estimate
          section("Estimated resources after the move")
          say("**These are estimates, not measurements of this application.**")
          Estimate.small?(@facts[:tables]) && @rails.empty? ? nearest : ratios
          say("- Give this application's own Rails figures and the report applies the ratios to",
              "  them: `--rails-rss MB`, `--rails-boot SECONDS`, `--rails-size MB`.") if @rails.empty?
          unless Estimate.small?(@facts[:tables])
            say("- A nearer size to a large application is examples/chat, measured on 2026-12-25",
                "  without load: 42 MB, 0.03 s, 20 MB. It has no Rails figures beside it.")
          end
          say("- libvips stays needed for image variants.") if variants?
          say("- A release build took 207 s for the scaffold on the machine measured, and takes",
              "  longer for a larger application.")
        end

        def variants? = @facts[:framework_tables].any? { |name| name.start_with?("active_storage") }

        def nearest
          say("The nearest measurement is docs/benchmark.md (#{Estimate::MEASURED_ON}, one CPU core):", "a Rails scaffold " \
              "of one table against CyberTrain's scaffold of the same table.", "")
          rows = Estimate::SCAFFOLD.map do |key, measure|
            [Estimate::LABELS[key], Estimate.figure(key, measure.rails), Estimate.figure(key, measure.cybertrain),
             Estimate.ratio_text(measure.ratio)]
          end
          table(["", "Rails, measured", "CyberTrain, estimated", "Ratio"], [1, 2, 3], rows)
        end

        def ratios
          say("They apply the Rails-to-CyberTrain ratios of the two applications measured on",
              "#{Estimate::MEASURED_ON}, one CPU core: the scaffold of docs/benchmark.md and the blog of", "bench/results.", "")
          given = !@rails.empty?
          heads = ["", "Rails / CyberTrain", "The two measured applications in CyberTrain"]
          heads += ["Rails, as given", "This application, estimated"] if given
          table(heads, (1...heads.size).to_a, Estimate::LABELS.map { |key, label| [label, *ratio_row(key, given)] })
          say("- Both are small applications: expect more than their figures.",
              "- One other run of the blog started only 3.5x faster than Rails (0.68 s).")
        end

        def ratio_row(key, given)
          low, high = Estimate.ratios(key)
          row = ["#{Estimate.ratio_text(low)} to #{Estimate.ratio_text(high)}",
                 between(key, [Estimate::SCAFFOLD[key].cybertrain, Estimate::BLOG[key].cybertrain].sort)]
          return row unless given

          rails = @rails[key]
          row + (rails ? [Estimate.figure(key, rails), between(key, Estimate.apply(key, rails))] : ["", ""])
        end

        def between(key, values)
          low, high = values.map { |value| Estimate.figure(key, value) }
          low == high ? low : "#{low.split.first} to #{high}"
        end

        def unseen_tables
          case @facts[:tables_from]
          when :none
            ["- The database: no db/schema.rb, db/structure.sql or migration says what it holds."]
          when :structure
            ["- The columns and keys of the tables: db/structure.sql is read for their names only.",
             "  An `id` that is not an integer, for one, has no counterpart."]
          else []
          end
        end

        def not_seen
          section("Not seen by this report")
          say("- Code reached by a computed name, by a gem or at run time, and the type of a", "  value: a name is all that is known.",
              "- Whether Spinel compiles a line that is listed as is: only", "  `cybertrain test --compiled` shows that.")
          say(*unseen_tables)
          unread = @facts[:unread_routes]
          say("- #{count(unread, "line")} of the routes (a loop, a condition, an engine).") if unread.positive?
          others = @analysis.unknown_directories
          say("- Ruby in #{others.map { |name| code("#{cell(name)}/") }.join(", ")}.") unless others.empty?
          @analysis.source.unread.sort.each { |path, why| say("- #{code(cell(path))}: not read (#{own(why)}).") }
        end
      end
    end
  end
end
