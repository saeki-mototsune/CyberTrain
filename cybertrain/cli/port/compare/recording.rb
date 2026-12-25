require "json"
require "cybertrain/cli/port"
require "cybertrain/cli/port/compare/differ"

module Cybertrain
  module CLI
    module Port
      module Compare
        # A directory that recorder.rb wrote.
        class Recording
          VERSION = 1
          MASK = "[FILTERED]".freeze

          # A request that was answered and can be sent again.
          Exchange = Struct.new(:n, :at, :client, :overlapped, :method, :path, :query, :raw_query, :headers, :cookies,
                                :body, :filtered, :route, :error, :response, keyword_init: true) do
            # The method Rails routed by: a form sends PATCH as a POST with a
            # field.
            def verb
              return method unless method == "POST"

              named = (query + fields).find { |name, _| name == "_method" }
              (named ? named[1] : headers["X-Http-Method-Override"] || method).to_s.upcase
            end

            # Refused for its CSRF token, which the test environment does not
            # ask for: sent there, it would write what Rails did not. An
            # application that handles the refusal itself leaves no such error.
            def refused_token? = error.to_s.include?("InvalidAuthenticityToken")

            def fields
              case body && body["kind"]
              when "form" then body["pairs"]
              when "multipart" then body["parts"].map { |part| [part["name"], part["value"]] }
              else []
              end
            end
          end

          # A request the recorder saw but could not record.
          Skipped = Struct.new(:n, :method, :path, :reason)

          attr_reader :directory, :exchanges, :skipped, :routes, :rails

          def self.load(directory)
            raise InvalidArgument, "#{Port.plain(directory)} is not a directory" unless File.directory?(directory)

            new(directory)
          rescue SystemCallError => e
            raise InvalidArgument, "#{Port.plain(directory)} is not a recording: #{Port.plain(e.message)}"
          rescue JSON::ParserError, KeyError, TypeError, NoMethodError => e
            raise InvalidArgument, "#{Port.plain(directory)} is not a recording this command reads: " \
                                   "#{Port.plain(e.message)[0, 200]}"
          end

          def initialize(directory)
            @directory = directory
            @facts = JSON.parse(content_of("recording.json"))
            unless @facts["version"] == VERSION
              raise InvalidArgument, "#{Port.plain(directory)} was recorded by another version of cybertrain: " \
                                     "record it again"
            end

            if File.exist?(File.join(directory, "incomplete"))
              raise InvalidArgument, "#{Port.plain(directory)} has only a part of the requests: the server ran in several " \
                                     "processes. Record again with one: WEB_CONCURRENCY=0"
            end

            @rails = @facts["rails"].to_s
            @routes = @facts.fetch("routes")
            lines = content_of("exchanges.jsonl").lines.map { |line| JSON.parse(line) }
            skipped, recorded = lines.partition { |line| line.key?("skipped") }
            @skipped = skipped.map do |line|
              Skipped.new(line["n"], line["request"]["method"], line["request"]["path"], line["skipped"])
            end
            @exchanges = recorded.map { |line| exchange(line) }
            raise InvalidArgument, "#{Port.plain(directory)} holds no request" if @exchanges.empty?
          end

          def asset_prefix = @facts["asset_prefix"].to_s
          def session_cookie = @facts["session_cookie"].to_s
          def database = @facts["database"] && File.join(@directory, @facts["database"])
          def database_note = @facts["database_note"].to_s

          # Puts the values filter_parameters hid back into the requests. Without
          # them a sign-in would fail, and everything after it differ.
          def fill_secrets
            path = File.join(@directory, "secrets.json")
            secrets = File.exist?(path) ? JSON.parse(File.read(path, encoding: "UTF-8")) : {}
            raise InvalidArgument, "#{Port.plain(path)} is not a JSON object" unless secrets.is_a?(Hash)

            missing = @exchanges.flat_map { |exchange| Secrets.new(exchange, secrets).fill }.uniq
            return if missing.empty?

            raise InvalidArgument, "the recording hides the values of #{Port.plain(missing.join(", "))}. " \
                                   "Write them into #{Port.plain(path)}, such as " \
                                   "#{Port.plain(JSON.generate(missing.first => "..."))}, or record again with " \
                                   "CYBERTRAIN_RECORD_SECRETS=1"
          rescue JSON::ParserError => e
            raise InvalidArgument, "#{Port.plain(path)} is not JSON: #{Port.plain(e.message)[0, 200]}"
          end

          # Cookies a client sent that no answer in the recording gave it: from
          # before the recording, or written by a script. [client, name] pairs.
          def unknown_cookies
            given = Hash.new { |all, client| all[client] = [] }
            @exchanges.flat_map do |exchange|
              found = (exchange.cookies - given[exchange.client]).map { |name| [exchange.client, name] }
              given[exchange.client] |= exchange.response.headers.filter_map do |name, value|
                value[/\A[^=;]*/].strip if name == "set-cookie"
              end
              found
            end.uniq
          end

          # The names of the cookies Rails set or got, but for its session.
          def cookie_names
            set = @exchanges.flat_map { |exchange| exchange.response.headers }
                            .filter_map { |name, value| value[/\A[^=;]*/].strip if name == "set-cookie" }
            (@exchanges.flat_map(&:cookies) + set).uniq - [session_cookie]
          end

          # The routes no recorded request reached.
          def unrecorded_routes = visits.filter_map { |route, exchanges| route if exchanges.empty? }

          # [route, statuses] of those that never did their work: a page that
          # only sent to the sign-in, a form that never validated, a failure.
          def failed_routes
            visits.filter_map do |route, exchanges|
              next if exchanges.empty? || exchanges.any? { |exchange| worked?(exchange, route) }

              [route, exchanges.map { |exchange| exchange.response.status }.uniq.sort]
            end
          end

          private

          def content_of(name) = File.read(File.join(@directory, name), encoding: "UTF-8")

          # `resources` answers PATCH and PUT with the same action.
          def route_key(verb, route) = [verb == "PUT" ? "PATCH" : verb, route["pattern"].to_s, route["action"].to_s]

          # [route, exchanges] for each route.
          def visits
            @visits ||= begin
              reached = @exchanges.select(&:route).group_by do |exchange|
                route_key(exchange.verb == "HEAD" ? "GET" : exchange.verb, exchange.route)
              end
              @routes.uniq { |route| route_key(route["verb"], route) }.map do |route|
                [route, reached.select { |key, _| reached?(route, key) }.values.flatten]
              end
            end
          end

          def worked?(exchange, route)
            status = exchange.response.status
            return false if exchange.error || status >= 400

            status < 300 || status == 304 || !%w[GET HEAD].include?(exchange.verb) || route["action"].to_s.empty?
          end

          # Rails before 7.1 does not tell a request's pattern.
          def reached?(route, key)
            verb, pattern, action = route_key(route["verb"], route)
            (verb.empty? || verb == key[0]) && action == key[2] && (key[1].empty? || pattern == key[1])
          end

          def exchange(line)
            request = line.fetch("request")
            answer = line.fetch("response")
            body = answer["base64"] ? answer["base64"].unpack1("m") : answer["body"]
            Exchange.new(n: line.fetch("n"), at: line.fetch("at"), client: line.fetch("client"),
                         overlapped: line["overlapped"], method: request.fetch("method"), path: request.fetch("path"),
                         query: request.fetch("query"), raw_query: request["raw_query"],
                         headers: request.fetch("headers"),
                         cookies: request.fetch("cookies"), body: request["body"], filtered: line.fetch("filtered"),
                         route: line["route"], error: line["error"],
                         response: Response.new(answer.fetch("status"), answer.fetch("headers"), body,
                                                answer["sha256"]))
          end
        end

        # The hidden values of one request. The name of a value is the
        # parameter's; one after the number of the request ("12 user[password]")
        # is that request's own. A list is the values of a name that was sent
        # several times, in the order query, body, path.
        class Secrets
          MASK = Recording::MASK

          def initialize(exchange, secrets)
            @exchange = exchange
            @names = exchange.filtered
            @secrets = secrets
            @used = Hash.new(0)
            @times = places.tally
          end

          # Returns the names without a value.
          def fill
            missing = @names.reject { |name| known?(name) }
            return missing unless missing.empty?

            @exchange.query.each { |pair| pair[1] = value(pair[0], pair[1]) }
            fill_body(@exchange.body)
            fill_path
            hidden_headers.each { |name| @exchange.headers[name] = value(name, MASK).to_s }
            []
          end

          private

          def known?(name) = @secrets.key?("#{@exchange.n} #{name}") || @secrets.key?(name)

          def hidden_headers
            @exchange.headers.filter_map { |name, sent| name if sent == MASK && @names.include?(name) }
          end

          # A file, or a body that is no text.
          def bytes(name, sent)
            found = value(name, sent)
            return found if found.is_a?(String)

            raise InvalidArgument, "the value of #{Port.plain(name)} in secrets.json has to be the bytes in Base64"
          end

          def value(name, sent)
            return sent unless sent == MASK && @names.include?(name)

            found = @secrets.fetch("#{@exchange.n} #{name}") { @secrets[name] }
            return found unless @times.fetch(name, 0) > 1 && found.is_a?(Array) && found.size == @times[name]

            @used[name] += 1
            found[@used[name] - 1]
          end

          # The names of the hidden values, once for each place that has one.
          def places
            body = @exchange.body || {}
            json = body["kind"] == "json" ? json_names(body["value"], nil) : []
            pairs = @exchange.query + @exchange.fields + Array(body["parts"]).map { |p| [p["name"], p["base64"]] }
            found = pairs.filter_map { |name, sent| name if sent == MASK } + json
            found + path_names(found)
          end

          def json_names(node, name)
            case node
            when Hash then node.flat_map { |key, item| json_names(item, [name, key].compact.join(".")) }
            when Array then node.each_with_index.flat_map { |item, i| json_names(item, [name, i].compact.join(".")) }
            else node == MASK ? [name || "(body)"] : []
            end
          end

          # The path does not say which parameter a hidden part is: the names
          # nothing else in the request has, or else the route's own.
          def path_names(others)
            times = @exchange.path.scan(MASK).size
            return [] if times.zero?

            free = @names - others - hidden_headers - ["(body)"]
            inside = @exchange.route ? @exchange.route["pattern"].to_s.scan(/[:*](\w+)/).flatten & @names : []
            @path_names = (inside.empty? ? free : inside).first(times)
          end

          def fill_path
            names = @path_names.to_a.dup
            @exchange.path = @exchange.path.gsub(MASK) do |mask|
              names.empty? ? mask : escaped(value(names.shift, mask).to_s)
            end
          end

          def escaped(text) = text.b.gsub(%r{[^A-Za-z0-9\-._~!$&'()*+,;=:@/]}n) { |byte| format("%%%02X", byte.ord) }

          def fill_body(body)
            case body && body["kind"]
            when "form" then body["pairs"].each { |pair| pair[1] = value(pair[0], pair[1]) }
            when "multipart"
              body["parts"].each do |part|
                if part.key?("base64") then part["base64"] = bytes(part["name"], part["base64"])
                else part["value"] = value(part["name"], part["value"])
                end
              end
            when "json" then body["value"] = fill_json(body["value"], nil)
            when "raw" then body["base64"] = bytes("(body)", body["base64"])
            end
          end

          def fill_json(node, name)
            case node
            when Hash then node.to_h { |key, item| [key, fill_json(item, [name, key].compact.join("."))] }
            when Array then node.each_with_index.map { |item, i| fill_json(item, [name, i].compact.join(".")) }
            else value(name || "(body)", node)
            end
          end
        end
      end
    end
  end
end
