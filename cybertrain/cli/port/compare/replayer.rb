require "json"
require "net/http"
require "openssl"
require "securerandom"
require "uri"
require "cybertrain/cli/port/compare/differ"
require "cybertrain/cli/port/compare/recording"

module Cybertrain
  module CLI
    module Port
      module Compare
        # Sends recorded requests to the CyberTrain application, one after
        # another. A client keeps the cookies this application gives it: those
        # of Rails mean nothing here.
        class Replayer
          CLOCK = "X-Cybertrain-Test-Time".freeze
          TIMEOUT = 60
          # What Net::HTTP would add to a request that did not have them.
          OWN_HEADERS = %w[Accept User-Agent].freeze
          CSRF = [/<meta [^>]*name="csrf-token"[^>]*content="([^"]+)"/,
                  /name="authenticity_token" value="([^"]+)"/].freeze

          # +bindings+ are the signed values Rails sent and what this
          # application sent in their place; it grows while requests are
          # compared.
          # +rails_cookies+ are the names of the cookies Rails had.
          def initialize(url, bindings, rails_cookies: [])
            @url = url
            @bindings = bindings
            @rails_cookies = rails_cookies
            @jars = Hash.new { |jars, client| jars[client] = {} }
            @tokens = {}
          end

          # The Response, or a String that says why there is none.
          def send_again(exchange)
            request = request(exchange)
            answer = connection.request(request)
            keep(exchange.client, answer)
            headers = answer.to_hash.flat_map { |name, values| values.map { |value| [name, value] } }
            Response.new(answer.code.to_i, headers, answer.body.to_s, nil)
          rescue SystemCallError, IOError, Timeout::Error, Net::ProtocolError, Net::HTTPBadResponse, SocketError,
                 OpenSSL::SSL::SSLError => e
            @connection = nil
            "no answer (#{e.class})"
          end

          private

          def connection
            return @connection if @connection&.started?

            http = Net::HTTP.new(@url.host, @url.port, nil)
            http.use_ssl = @url.scheme == "https"
            http.open_timeout = http.read_timeout = http.write_timeout = TIMEOUT
            # A request sent twice writes twice.
            http.max_retries = 0
            http.keep_alive_timeout = 1
            @connection = http.start
          end

          def request(exchange)
            body, type = body(exchange)
            made = Net::HTTPGenericRequest.new(exchange.method, !body.nil?, exchange.method != "HEAD", target(exchange))
            OWN_HEADERS.each { |name| made.delete(name) }
            exchange.headers.each { |name, value| made[name] = header(value) }
            made["Accept-Encoding"] = "identity"
            made["Content-Type"] = type if type
            made[CLOCK] = exchange.at.to_i.to_s
            token = @tokens[exchange.client]
            made["X-CSRF-Token"] = token if token && !%w[GET HEAD].include?(exchange.method)
            cookies = jar_for(exchange)
            made["Cookie"] = cookies.map { |name, value| "#{name}=#{value}" }.join("; ") unless cookies.empty?
            made.body = body if body
            made
          end

          # The browser knew which path and which time a cookie was for, and what
          # a script did with it: one that Rails had too is sent when Rails got
          # it.
          def jar_for(exchange)
            @jars[exchange.client].select do |name, _|
              exchange.cookies.include?(name) || !@rails_cookies.include?(name)
            end
          end

          def header(value) = bound(value).gsub(/[\r\n]+/, " ")

          # Path and query. A byte that may not stand in a request line is
          # escaped, everything else goes as Rails got it.
          def target(exchange)
            path = bound(exchange.path).b.gsub(/[^!-~]|[\[\]"<>\\^`{|}#?]/n) { |byte| format("%%%02X", byte.ord) }
            path = "/#{path}" unless path.start_with?("/")
            return "#{path}?#{escaped(exchange.raw_query)}" if exchange.raw_query
            return path if exchange.query.empty?

            "#{path}?#{encoded(exchange.query, exchange.client)}"
          end

          def escaped(text) = text.b.gsub(/[^!-~]|#/n) { |byte| format("%%%02X", byte.ord) }

          def encoded(pairs, client)
            pairs.map do |name, value|
              name = URI.encode_www_form_component(name)
              value.nil? ? name : "#{name}=#{URI.encode_www_form_component(sent_value(name, value, client))}"
            end.join("&")
          end

          # An authenticity token is recorded hidden, and is this application's
          # own here.
          def sent_value(name, value, client)
            return @tokens[client].to_s if name == "authenticity_token"

            bound(value.to_s)
          end

          def body(exchange)
            body = exchange.body
            case body && body["kind"]
            when "form" then [encoded(body["pairs"], exchange.client), nil]
            when "json" then [JSON.generate(bound_json(body["value"])), nil]
            when "raw" then [body["base64"].unpack1("m"), nil]
            when "multipart" then multipart(body["parts"], exchange.client, exchange.headers["Content-Type"])
            end
          end

          def multipart(parts, client, type)
            boundary = "cybertrain-#{SecureRandom.hex(16)}"
            body = parts.map do |part|
              "--#{boundary}\r\n#{part_head(part)}\r\n\r\n".b << content(part, client) << "\r\n"
            end
            [body.join.b << "--#{boundary}--\r\n", "#{type}; boundary=#{boundary}"]
          end

          def part_head(part)
            head = "Content-Disposition: form-data; name=\"#{part["name"]}\""
            head += "; filename=\"#{part["filename"]}\"" if part.key?("filename")
            head += "; filename*=#{part["filename*"]}" if part.key?("filename*")
            head += "\r\nContent-Type: #{part["type"]}" if part.key?("type")
            head
          end

          def content(part, client)
            part.key?("base64") ? part["base64"].unpack1("m") : sent_value(part["name"], part["value"], client).b
          end

          # The value Rails signed, as this application signed it.
          def bound(text)
            return text if @bindings.empty?

            text.gsub(rails_values) { |found| @bindings[found] }
          end

          def rails_values
            return @rails_values if @bound == @bindings.size

            @bound = @bindings.size
            @rails_values = Regexp.union(@bindings.keys.sort_by { |key| -key.size })
          end

          def bound_json(node)
            case node
            when Hash then node.transform_values { |item| bound_json(item) }
            when Array then node.map { |item| bound_json(item) }
            when String then bound(node)
            else node
            end
          end

          def keep(client, answer)
            jar = @jars[client]
            answer.get_fields("set-cookie").to_a.each do |line|
              name, value = line[/\A[^;]*/].split("=", 2).map(&:strip)
              expired?(line, value) ? jar.delete(name) : jar[name] = value
            end
            return unless answer["content-type"].to_s.start_with?("text/html")

            token = CSRF.filter_map { |pattern| answer.body.to_s.b[pattern, 1] }.first
            @tokens[client] = token if token
          end

          def expired?(line, value) = value.to_s.empty? || line.match?(/;\s*max-age=(?:0|-\d+)\s*(?:;|\z)/i)
        end
      end
    end
  end
end
