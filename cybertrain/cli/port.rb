require "cybertrain/cli"

module Cybertrain
  module CLI
    # `cybertrain port`: moving a Rails application to CyberTrain
    # (docs/design.md D239, D240, D242). `--report` says what it needs, `--setup`
    # writes what an agent ports it by, `--record` puts a recorder into it, and
    # `--compare` replays the recording on the CyberTrain application.
    # exe/cybertrain calls it: it uses CRuby's own libraries (Prism,
    # Net::HTTP), which the command spin builds lacks.
    module Port
      USAGE = "usage: cybertrain port --report RAILS_APP [--full | --json] " \
              "[--rails-rss MB] [--rails-boot SECONDS] [--rails-size MB]\n" \
              "       cybertrain port --setup RAILS_APP\n" \
              "       cybertrain port --record RAILS_APP\n" \
              "       cybertrain port --compare RECORDING [--only PATH] [--accept FILE] [--url URL] [--full]".freeze
      FIGURES = { "--rails-rss" => :memory, "--rails-boot" => :start, "--rails-size" => :size }.freeze

      def self.run(argv)
        args = argv[1..]
        return set_up(args) if args.include?("--setup")
        return record(args) if args.include?("--record")
        return compare(args) if args.include?("--compare")

        print_report(args)
      rescue InvalidArgument => e
        warn "error: #{e.message}"
        1
      end

      def self.set_up(args)
        raise InvalidArgument, USAGE unless args.size == 2 && args[0] == "--setup"

        require "cybertrain/cli/port/setup"
        Setup.run(args[1])
      end

      def self.record(args)
        raise InvalidArgument, USAGE unless args.size == 2 && args[0] == "--record"

        require "cybertrain/cli/port/record"
        Record.run(args[1])
      end

      def self.compare(args)
        require "cybertrain/cli/port/compare"
        Compare.run(args)
      end

      def self.print_report(args)
        options = parse(args)
        check(options[:path])
        load_prism
        require "cybertrain/cli/port/report"
        require "cybertrain/cli/port/json_report"
        print document(options)
        0
      end

      def self.document(options)
        reading do
          analysis = Analysis.new(Source.new(options[:path]))
          next JsonReport.document(analysis, rails: options[:rails]) if options[:json]

          Report.new(analysis, full: options[:full], rails: options[:rails]).to_s
        end
      end

      # Whatever an application makes the scans fail with is one sentence.
      def self.reading
        yield
      rescue StandardError, SystemStackError => e
        raise InvalidArgument, "the application could not be read: #{e.class}: #{plain(e.message)}"
      end

      # Text of the application, or its path, on one line: no control
      # character reaches the terminal, and none that reorders the line.
      def self.plain(text)
        text.to_s.dup.force_encoding(Encoding::UTF_8).scrub.gsub(/[[:cntrl:]\p{Cf}]+/, " ")
      end

      def self.parse(args)
        options = { path: nil, full: false, json: false, rails: {} }
        args = args.dup
        until args.empty?
          case (arg = args.shift)
          when "--report" then options[:path] = args.shift
          when "--full" then options[:full] = true
          when "--json" then options[:json] = true
          when *FIGURES.keys then options[:rails][FIGURES[arg]] = figure(arg, args.shift)
          else raise InvalidArgument, USAGE
          end
        end
        raise InvalidArgument, USAGE if options[:path].to_s.empty? || (options[:full] && options[:json])

        options
      end

      def self.figure(name, value)
        number = Float(value.to_s, exception: false)
        raise InvalidArgument, "#{name} takes a number above 0" unless number&.finite? && number.positive?

        number
      end

      def self.check(path)
        raise InvalidArgument, "#{plain(path)} is not a directory" unless File.directory?(path)
        return if File.file?(File.join(path, "config/routes.rb")) && File.directory?(File.join(path, "app"))

        raise InvalidArgument, "#{plain(path)} is not a Rails application: it has no app/ or no config/routes.rb"
      end

      # Prism comes with Ruby from 3.3.
      def self.load_prism
        require "prism"
      rescue LoadError
        raise InvalidArgument, "cybertrain port reads Ruby with prism, which this Ruby #{RUBY_VERSION} does not bring: " \
                               "gem install prism"
      end
    end
  end
end
