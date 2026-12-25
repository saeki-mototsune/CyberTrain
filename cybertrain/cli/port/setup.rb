require "fileutils"
require "shellwords"
require "cybertrain/cli/port"
require "cybertrain/cli/port/report"
require "cybertrain/cli/port/worksheets"

module Cybertrain
  module CLI
    module Port
      # `cybertrain port --setup RAILS_APP`, run in the CyberTrain
      # application: writes port/, from which an agent ports the Rails
      # application one resource at a time (docs/design.md D242).
      module Setup
        DIRECTORY = "port".freeze
        RUNBOOK = File.expand_path("runbook.md", __dir__)
        # Whoever ports writes in it.
        KEPT = "progress.md".freeze
        HEADING = "## Porting from Rails".freeze
        SECTION = <<~MARKDOWN.freeze
          #{HEADING}

          This application is being ported from a Rails application. Read
          `port/RUNBOOK.md` before you port or change anything, and
          `port/progress.md` for what is done and what is next. Remove this
          section, and `port/` but for `port/accepted.yml`, when the port is done.
        MARKDOWN

        def self.run(place)
          check(place)
          Port.load_prism
          files = documents(place)
          files.each { |name, text| write(name, text) }
          point_to_runbook
          print next_steps(place)
          0
        rescue SystemCallError => e
          raise InvalidArgument, "the port could not be set up: #{Port.plain(e.message)}"
        end

        def self.check(place)
          Port.check(place)
          unless File.file?("spin.toml") && File.file?("config/routes.rb")
            raise InvalidArgument, "run cybertrain port --setup in the CyberTrain application's directory " \
                                   "(cybertrain new NAME makes one)"
          end
          if File.realpath(place) == File.realpath(".")
            raise InvalidArgument, "#{Port.plain(place)} is this directory: name the Rails application"
          end
          raise InvalidArgument, "port is a link: it has to be a directory of its own" if File.symlink?(DIRECTORY)
        end

        # Everything is made before anything is written.
        def self.documents(place)
          Port.reading do
            analysis = Analysis.new(Source.new(place))
            { "RUNBOOK.md" => File.read(RUNBOOK, encoding: "UTF-8"),
              "report.md" => Report.new(analysis).to_s }.merge(Worksheets.new(analysis, place).documents)
          end
        end

        def self.write(name, text)
          path = File.join(DIRECTORY, name)
          return puts("keep   #{path}") if name == KEPT && (File.exist?(path) || File.symlink?(path))

          FileUtils.mkdir_p(File.dirname(path))
          File.binwrite(path, text)
          puts("write  #{path}")
        end

        # Agents read AGENTS.md; the CLAUDE.md of `cybertrain new` imports it.
        def self.point_to_runbook
          text = File.file?("AGENTS.md") ? File.read("AGENTS.md", encoding: "UTF-8") : ""
          return puts("keep   AGENTS.md") if text.scrub.lines(chomp: true).include?(HEADING)

          gap = text.empty? || text.end_with?("\n\n") ? "" : text.end_with?("\n") ? "\n" : "\n\n"
          File.open("AGENTS.md", "ab") { |file| file.write(gap, SECTION) }
          puts("write  AGENTS.md (#{HEADING.delete_prefix("## ")})")
          return if claude_reads_it?

          puts("CLAUDE.md does not import AGENTS.md: Claude Code reads it after a line `@AGENTS.md` there")
        end

        def self.claude_reads_it?
          return false unless File.file?("CLAUDE.md")

          File.identical?("CLAUDE.md", "AGENTS.md") ||
            File.read("CLAUDE.md", encoding: "UTF-8").scrub.include?("@AGENTS.md")
        end

        def self.next_steps(place)
          <<~TEXT

            Next: record the Rails application (step 1 of port/RUNBOOK.md),

              cybertrain port --record #{Shellwords.escape(Port.plain(place))}

            and give an agent the port: "Port the Rails application, following port/RUNBOOK.md."
          TEXT
        end
        private_class_method :check, :documents, :write, :point_to_runbook, :claude_reads_it?, :next_steps
      end
    end
  end
end
