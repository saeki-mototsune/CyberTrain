require "cybertrain/cli/port/source"
require "cybertrain/cli/port/scan/models"
require "cybertrain/cli/port/scan/ruby"
require "cybertrain/cli/port/scan/controllers"
require "cybertrain/cli/port/scan/views"
require "cybertrain/cli/port/scan/services"
require "cybertrain/cli/port/scan/leftovers"
require "cybertrain/cli/port/resources"

module Cybertrain
  module CLI
    module Port
      # Everything the report and the JSON say about one application.
      class Analysis
        SCANS = [ModelScan, RubyScan, ControllerScan, ViewScan, ServiceScan].freeze
        # label => the files counted under it
        AREAS = {
          "Models" => %w[app/models/**/*.rb],
          "Controllers" => %w[app/controllers/**/*.rb],
          "Views" => %w[app/views/**/*],
          "Helpers" => %w[app/helpers/**/*.rb],
          "Components" => %w[app/components/**/*],
          "Jobs" => %w[app/jobs/**/*.rb],
          "Mailers" => %w[app/mailers/**/*.rb],
          "Channels" => %w[app/channels/**/*.rb],
          "Mailboxes" => %w[app/mailboxes/**/*.rb],
          "lib/" => %w[lib/**/*.rb],
          "JavaScript" => %w[app/javascript/**/* app/assets/javascripts/**/*],
          "CSS" => %w[app/assets/**/*.css app/assets/**/*.scss app/assets/**/*.sass]
        }.freeze
        # A file counts under the hardest of its findings.
        CLASSES = %i[as_is rewrite unsupported check].freeze
        HARDEST = { unsupported: 0, rewrite: 1, check: 2 }.freeze
        # Where the scans look; Ruby anywhere else is named as not read.
        READ = %w[app bin config db lib public script spec test vendor].freeze

        Area = Struct.new(:label, :files, :lines, :classes, keyword_init: true)

        attr_reader :source, :findings, :facts

        def initialize(source)
          @source = source
          @facts = {}
          found = SCANS.flat_map { |scan| results(scan) }
          found += LeftoverScan.new(source, found).run
          @findings = found.uniq { |finding| [finding.rule.id, finding.path, finding.line, finding.text] }
                           .sort_by { |finding| [finding.path, finding.line, finding.rule.id, finding.text.to_s] }
          @by_path = @findings.select { |finding| finding.rule.marks? }.group_by(&:path)
        end

        def name = File.basename(@source.root)

        # :as_is, :rewrite, :unsupported or :check, which a file that could
        # not be read is too.
        def class_of(path)
          return :check if @source.unread.key?(path)

          (@by_path[path] || []).map { |finding| finding.rule.kind }.min_by { |kind| HARDEST[kind] } || :as_is
        end

        def tally(paths) = CLASSES.to_h { |kind| [kind, paths.count { |path| class_of(path) == kind }] }

        def areas
          @areas ||= AREAS.filter_map do |label, globs|
            files = @source.files(*globs)
            next if files.empty?

            Area.new(label: label, files: files, lines: files.sum { |path| @source.lines(path) }, classes: tally(files))
          end
        end

        def production_gems = facts[:gems].select { |entry| entry[:group] == "production" }

        def resources
          @resources ||= begin
            app = @source.files(*Resources::GLOBS)
            rest = findings.select { |finding| finding.rule.marks? }.map(&:path).uniq
            Resources.new(app | rest, findings, facts[:models], facts[:routes]).list
          end
        end

        # The rules that need a person's choice, those with one answer
        # together: [[options, findings], ...], the most places first.
        def decisions
          @decisions ||= findings.select { |finding| finding.rule.decide }.group_by { |finding| finding.rule.decide }
                                 .sort_by { |options, found| [-found.map(&:path).uniq.size, options] }
        end

        # The findings of each rule, the most places first.
        def by_rule(among = findings)
          among.group_by(&:rule).sort_by { |rule, found| [-found.size, rule.id] }
        end

        # Ruby outside the directories the scans know.
        def unknown_directories
          @source.files("*/**/*.rb").map { |path| path[0, path.index("/")] }.uniq - READ
        end

        private

        def results(scan)
          run = scan.new(@source)
          found = run.run
          @facts.merge!(run.facts) if run.respond_to?(:facts)
          found
        end
      end
    end
  end
end
