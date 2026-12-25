require "tmpdir"
require "uri"
require "cybertrain/cli/port"
require "cybertrain/cli/port/compare/accepted"
require "cybertrain/cli/port/compare/differ"
require "cybertrain/cli/port/compare/recording"
require "cybertrain/cli/port/compare/replayer"
require "cybertrain/cli/port/compare/report"
require "cybertrain/cli/port/compare/server"

module Cybertrain
  module CLI
    module Port
      # `cybertrain port --compare RECORDING`, run in the CyberTrain
      # application: sends it the requests recorder.rb wrote down on Rails, in
      # their order and at their time, and reports what is answered
      # differently (docs/design.md D240).
      module Compare
        ACCEPTED = "port/accepted.yml".freeze

        # One request that was sent: the differences nobody accepted, and how
        # many were.
        Result = Struct.new(:exchange, :unexplained, :accepted)

        def self.run(args)
          options = parse(args)
          recording = Recording.load(options[:recording])
          accepted = accepted(options[:accept])
          recording.fill_secrets
          report = with_server(recording, options[:url]) do |url|
            replay(recording, accepted, url, options)
          end
          print report
          report.clean? ? 0 : 1
        end

        def self.parse(args)
          options = { recording: nil, only: nil, accept: nil, url: nil, full: false }
          args = args.dup
          until args.empty?
            case args.shift
            when "--compare" then options[:recording] = args.shift
            when "--only" then options[:only] = args.shift || raise(InvalidArgument, USAGE)
            when "--accept" then options[:accept] = args.shift || raise(InvalidArgument, USAGE)
            when "--url" then options[:url] = url(args.shift)
            when "--full" then options[:full] = true
            else raise InvalidArgument, USAGE
            end
          end
          raise InvalidArgument, USAGE if options[:recording].to_s.empty?

          options
        end

        def self.url(text)
          uri = URI.parse(text.to_s)
          return uri if uri.is_a?(URI::HTTP) && uri.host && ["", "/"].include?(uri.path) && uri.query.nil?

          raise InvalidArgument, "--url takes the address of a server, such as http://127.0.0.1:3000"
        rescue URI::InvalidURIError
          raise InvalidArgument, "--url takes the address of a server, such as http://127.0.0.1:3000"
        end

        def self.accepted(path)
          return Accepted.load(path) if path
          return Accepted.new([]) unless File.exist?(ACCEPTED)

          Accepted.load(ACCEPTED)
        end

        def self.with_server(recording, url, &block)
          return yield(url) if url

          Server.run(recording, &block)
        end

        def self.replay(recording, accepted, url, options)
          differ = Differ.new(asset_prefix: recording.asset_prefix, session_cookie: recording.session_cookie,
                              at: recording.exchanges.first.at)
          replayer = Replayer.new(url, differ.bindings, rails_cookies: recording.cookie_names)
          results = recording.exchanges.reject(&:refused_token?).filter_map do |exchange|
            answer = replayer.send_again(exchange)
            next result(exchange, answer, differ, accepted) if Report.covers?(options[:only] || "*", exchange.path)

            # Later requests carry the signed values of this page.
            applied = differ.applied.dup
            found(exchange, answer, differ)
            differ.applied.replace(applied)
            nil
          end
          Report.new(recording, results, differ.applied, accepted, only: options[:only], full: options[:full],
                                                                        log: options[:url] ? nil : Server::LOG)
        end

        # Every request is sent, whatever --only says: later ones depend on
        # what earlier ones wrote.
        def self.result(exchange, answer, differ, accepted)
          found = found(exchange, answer, differ)
          left = found.reject { |difference| accepted.accept?(exchange.verb, exchange.path, difference) }
          Result.new(exchange, left, found.size - left.size)
        end

        def self.found(exchange, answer, differ)
          return [Difference.new("status", exchange.response.status.to_s, answer)] if answer.is_a?(String)

          differ.differences(exchange.verb, exchange.response, answer, error: exchange.error, at: exchange.at,
                                                                       hosts: [exchange.headers["Host"]] * 2)
        end
        private_class_method :url, :accepted, :with_server, :replay, :result, :found
      end
    end
  end
end
