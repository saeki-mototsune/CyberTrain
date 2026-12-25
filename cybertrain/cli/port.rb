require "cybertrain/cli"

module Cybertrain
  module CLI
    # `cybertrain port --report PATH`: what a Rails application needs to
    # become a CyberTrain one (docs/design.md D239). exe/cybertrain calls it:
    # it reads Ruby with Prism, which the command spin builds does not have.
    module Port
      USAGE = "usage: cybertrain port --report RAILS_APP [--full | --json] " \
              "[--rails-rss MB] [--rails-boot SECONDS] [--rails-size MB]".freeze
      FIGURES = { "--rails-rss" => :memory, "--rails-boot" => :start, "--rails-size" => :size }.freeze

      def self.run(argv)
        options = parse(argv[1..])
        check(options[:path])
        load_prism
        require "cybertrain/cli/port/report"
        require "cybertrain/cli/port/json_report"
        analysis = Analysis.new(Source.new(options[:path]))
        if options[:json]
          print JsonReport.document(analysis, rails: options[:rails])
        else
          print Report.new(analysis, full: options[:full], rails: options[:rails])
        end
        0
      rescue InvalidArgument => e
        warn "error: #{e.message}"
        1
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
        raise InvalidArgument, "#{path} is not a directory" unless File.directory?(path)
        return if File.file?(File.join(path, "config/routes.rb")) && File.directory?(File.join(path, "app"))

        raise InvalidArgument, "#{path} is not a Rails application: it has no app/ or no config/routes.rb"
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
