require "cybertrain/check/finding"
require "cybertrain/check/rules"
require "cybertrain/check/report"

module Cybertrain
  module Check
    # The program (cybertrain/check.rb has its arguments and exit status).
    class Command
      BadArgument = Class.new(StandardError)

      # @param argv [Array<String>]
      # @param out [IO] the report; with --format=json nothing but JSON
      # @param err [IO] what gen printed besides
      # @return [Integer] the exit status
      def self.run(argv, out, err)
        new(argv, out, err).run
      rescue BadArgument => e
        # The format may be what is wrong, so the reason is in words too.
        out.puts Report.new(failure: e.message).to_json if argv.join(" ").match?(/--format[= ]json/)
        err.puts "cannot check: #{e.message}"
        2
      end

      def initialize(argv, out, err)
        @out = out
        @err = err
        @json = false
        @strict = false
        @freshness = false
        @lock = "current"
        @enable = []
        read(argv.dup)
      end

      def run
        problem = missing_library
        report = problem.nil? ? check : Report.new(failure: problem)
        if @json
          @out.puts report.to_json
        elsif problem
          @out.puts "#{@freshness ? "cannot check" : "rules not checked"}: #{problem}"
        else
          @out.write(report.to_text)
          @out.puts clean_line(report) if @freshness && report.findings.empty?
        end
        report.exit_status
      end

      private

      def read(argv)
        until argv.empty?
          word = argv.shift
          case word
          when "--strict" then @strict = true
          when "--freshness" then @freshness = true
          when "--format" then format(argv.shift.to_s)
          when /\A--format=(.*)\z/ then format($1)
          when "--enable" then enable(argv.shift.to_s)
          when /\A--enable=(.*)\z/ then enable($1)
          when "--lock=current", "--lock=stale" then @lock = word.delete_prefix("--lock=")
          else raise BadArgument, "unknown argument #{word}"
          end
        end
      end

      def format(name)
        raise BadArgument, "--format is json or text, not #{name.inspect}" unless %w[json text].include?(name)

        @json = name == "json"
      end

      def enable(names)
        list = names.split(",").map(&:strip)
        raise BadArgument, "--enable needs a rule's name" if list.empty?

        list.each do |name|
          next if Rules.find(name)

          close = Check.similar(name, Rules.all.map(&:id))
          raise BadArgument, "there is no rule #{name}#{" (did you mean #{close.join(", ")}?)" if close.any?}"
        end
        @enable.concat(list)
      end

      # Prism is a default gem since Ruby 3.3.
      def missing_library
        require "prism"
        nil
      rescue LoadError
        "Ruby #{RUBY_VERSION} has no prism (gem install prism)"
      end

      def check
        require "cybertrain/check/app"
        root = File.realpath(Dir.pwd)
        gen_check = nil
        if @freshness
          require "cybertrain/check/gen_check"
          gen_check = GenCheck.new(root)
        end
        app = App.new(root, lock: @freshness ? @lock : nil, gen_check: gen_check)
        report = Session.new(app, enable: @enable, strict: @strict).report
        gen_check&.result&.notes&.each { |line| @err.puts line }
        report
      ensure
        gen_check&.stop
      end

      def clean_line(report)
        all = Rules.all.size
        count = all - report.skipped.size
        line = if report.incomplete? then "nothing found, but only #{count} of #{all} rules checked everything"
               else "no problems: spin.lock and gen/ are current, #{count} rules checked"
               end
        line += " (#{report.disabled} disabled)" if report.disabled.positive?
        line
      end
    end

    # One run of the rules over one application.
    class Session
      def initialize(app, enable: [], strict: false)
        @app = app
        @strict = strict
        @enabled = Rules.all.select { |rule| rule.on || enable.include?(rule.id) }.map(&:id)
        @skipped = (Rules.all.map(&:id) - @enabled).map do |id|
          Report::Skip.new(id, "off unless --enable=#{id}", true)
        end
        return if app.freshness?

        %w[stale-lock stale-gen].each do |id|
          next unless @enabled.delete(id)

          @skipped << Report::Skip.new(id, "only `cybertrain check` looks", true)
        end
      end

      # @return [Report]
      def report
        found = []
        unjudged = 0
        Rules.families.each do |family|
          ids = family::RULES.map(&:id) & @enabled
          next if ids.empty?

          findings = run_family(family, ids)
          next if findings.nil?

          found.concat(findings.list)
          unjudged += findings.unjudged
          findings.gaps.uniq(&:rule).each do |gap|
            @enabled.delete(gap.rule)
            # `build` and `test` do not say each time what is no mistake.
            @skipped << Report::Skip.new(gap.rule, gap.reason, gap.lasting && !@app.freshness?, gap.lasting)
          end
        end
        left, disabled = apply_comments(found)
        Report.new(findings: left, disabled: disabled, unjudged: unjudged, skipped: @skipped, strict: @strict)
      end

      private

      # Its findings, or nil when it could not run: a rule stopped half-way
      # has not judged the application, and a bug in one must not stop a
      # build.
      def run_family(family, ids)
        findings = Findings.new(ids)
        family.run(@app, findings)
        findings
      rescue App::Unavailable => e
        skip(ids, e.message)
      rescue SystemStackError
        skip(ids, "some of the code nests too deeply to be followed")
      rescue StandardError, NotImplementedError => e
        skip(ids, crash(e))
      end

      def apply_comments(found)
        Disables.apply(@app, found, @enabled)
      rescue StandardError => e
        skip(Disables::RULES.map(&:id), crash(e))
        [found, 0]
      end

      def skip(ids, reason)
        @enabled -= ids
        ids.each { |id| @skipped << Report::Skip.new(id, reason, false) }
        nil
      end

      def crash(error)
        place = error.backtrace.to_a.first.to_s[%r{cybertrain/.*?:\d+}]
        "a bug in the check, please report it: #{error.class}: #{error.message.lines.first.to_s.strip}" \
          "#{" (#{place})" if place}"
      end
    end
  end
end
