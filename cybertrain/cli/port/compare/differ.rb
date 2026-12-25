require "cybertrain/cli/port/compare/cookies"
require "cybertrain/cli/port/compare/headers"
require "cybertrain/cli/port/compare/hunks"

module Cybertrain
  module CLI
    module Port
      # `cybertrain port --compare`: what Rails answered against what
      # CyberTrain answers to the same request.
      module Compare
        # +headers+ is a list of [name, value]; +body+ a String, or nil when
        # only its digest is known.
        Response = Struct.new(:status, :headers, :body, :sha256)

        # One difference: kind is "status", "header NAME", "cookie NAME" or
        # "body"; the two others are what each application said, "" for
        # nothing.
        Difference = Struct.new(:kind, :rails, :cybertrain)

        # Finds the differences that are the application's, not the
        # framework's way of writing the same answer. Everything it forgives
        # is counted in #applied, so a report can say how much that was.
        class Differ
          # What Rack::ETag writes when the action says nothing: the first on a
          # 200 with a body, the second on every other answer. CyberTrain says
          # nothing then. Without a header a cache may keep only a GET of
          # one of these statuses, so elsewhere `no-cache` changes nothing.
          CACHE_DEFAULT = "max-age=0, must-revalidate, private".freeze
          NO_CACHE = "no-cache".freeze
          CACHEABLE = [200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 501].freeze

          # rule => how many values it made equal that were not.
          attr_reader :applied
          # Signed values Rails sent => those CyberTrain sent in their place.
          attr_reader :bindings

          def initialize(asset_prefix:, session_cookie:)
            @session_cookie = session_cookie.to_s
            @values = [Values.new(asset_prefix), Values.new(Values::CYBERTRAIN_ASSETS)]
            @applied = Hash.new(0)
            @bindings = {}
          end

          # +error+ is the exception Rails answered with, if any. +hosts+ are
          # the two Host headers ([recorded, replayed]); without them the host
          # in a Location is compared.
          def differences(method, recorded, replayed, error: nil, hosts: nil)
            headers = [recorded, replayed].each_with_index.map { |r, i| Headers.new(r.headers, @values[i]) }
            found = status(method, recorded, replayed)
            if error || error_page?(recorded, headers.first)
              count("error page") unless same_bytes?(recorded, replayed)
              return found
            end

            responses = [recorded, replayed].map { |response| without_redirect_page(response) }
            found + header_differences(method, headers, responses, hosts) + cookie_differences(headers) +
              body_differences(responses, headers)
          end

          private

          def count(rule, times = 1) = @applied[rule] += times

          def status(method, recorded, replayed)
            ours = recorded.status.to_i
            theirs = replayed.status.to_i
            return [] if ours == theirs

            if [ours, theirs].sort == [302, 303] && !%w[GET HEAD].include?(method.to_s.upcase)
              count("302 and 303")
              return []
            end
            [Difference.new("status", ours.to_s, theirs.to_s)]
          end

          # Each framework has error pages of its own. A form that did not
          # validate (422) is the application's.
          def error_page?(recorded, headers)
            recorded.status.to_i >= 400 && recorded.status.to_i != 422 &&
              Body.kind(headers.raw("content-type")) == :html
          end

          def without_redirect_page(response)
            return response unless response.status.to_i.between?(300, 399)
            return response unless response.body&.b&.match?(Body::REDIRECT_PAGE)

            count("redirect page")
            Response.new(response.status, response.headers, "", nil)
          end

          def header_differences(method, headers, responses, hosts)
            names = headers.flat_map(&:names).uniq.sort
            names.delete("content-type") if responses.all? { |r| empty?(r) }
            names.filter_map do |name|
              lines = name == "location" ? locations(headers, hosts) : headers.map { |h| h.line(name) }
              raws = headers.map { |h| h.raw(name) }
              if name == "cache-control" && same_caching?(method, responses, lines.map(&:content))
                count("default Cache-Control")
                next
              end
              difference("header #{name}", lines, raws, "header spelling")
            end
          end

          def same_caching?(method, responses, texts)
            return false unless texts.count("") == 1

            said = texts.find { |text| !text.empty? }
            return true if said == CACHE_DEFAULT

            said == NO_CACHE && !(%w[GET HEAD].include?(method.to_s.upcase) &&
              responses.any? { |r| CACHEABLE.include?(r.status.to_i) })
          end

          # A Location of the application itself is a whole URL in Rails and
          # often a path in CyberTrain. Another scheme is no spelling: a
          # redirect to https is one.
          def locations(headers, hosts)
            raws = headers.map { |h| h.raw("location") }
            parts = raws.map { |raw| raw.match(%r{\A(https?)://([^/?#]*)(.*)\z}mi) }
            schemes = parts.compact.map { |m| m[1].downcase }.uniq
            raws.each_index.map do |i|
              text = raws[i]
              own = parts[i] && hosts && hosts[i].to_s.casecmp?(parts[i][2])
              text = parts[i][3].sub(/\A(?=[?#]|\z)/, "/") if own && schemes.size < 2
              @values[i].line(text)
            end
          end

          def cookie_differences(headers)
            ours = Cookies.new(headers[0].all("set-cookie"), @session_cookie)
            theirs = Cookies.new(headers[1].all("set-cookie"), @session_cookie, encrypted: ours.sealed_names)
            (ours.lines.keys | theirs.lines.keys).sort.filter_map do |name|
              lines = [ours.lines[name], theirs.lines[name]]
              if name == Cookies::SESSION && lines.any?(&:nil?)
                count("session cookie")
                next
              end
              lines = lines.map { |line| line || Line.new("") }
              difference("cookie #{name}", lines, lines.map(&:raw), "cookie spelling")
            end
          end

          def difference(kind, lines, raws, spelling)
            if lines[0] == lines[1]
              count(spelling) if forgive(lines[0], lines[1]).zero? && raws[0] != raws[1]
              return
            end
            Difference.new(kind, lines[0].content, lines[1].content)
          end

          def body_differences(responses, headers)
            return [] if same_bytes?(*responses)

            texts = responses.map { |r| r.body && Body.utf8(r.body) }
            kind = kind_of(responses, headers)
            if kind == :bytes || texts.any?(&:nil?)
              return [Difference.new("body", *responses.map { |r| empty?(r) ? "" : Body.described(r) })]
            end

            ours, theirs = Body.lines(kind, texts, @values, headers.map(&:nonces))
            comments(ours[1], theirs[1])
            compare_lines(ours[0], theirs[0], kind)
          end

          def compare_lines(ours, theirs, kind)
            same, hunks = Hunks.between(ours, theirs)
            forgiven = same.sum do |a, b|
              times = forgive(a, b)
              times += spelling(a, b) if times.zero? && kind == :html
              times
            end
            count("JSON spelling") if kind == :json && hunks.empty? && forgiven.zero?
            hunks.map { |a, b| Difference.new("body", shown(a), shown(b)) }
          end

          def shown(lines) = lines.map(&:shown).join("\n")

          # Two bodies of different types are compared as text.
          def kind_of(responses, headers)
            kinds = responses.each_index.reject { |i| empty?(responses[i]) }
                             .map { |i| Body.kind(headers[i].raw("content-type")) }.uniq
            return kinds.first if kinds.size == 1

            kinds.include?(:bytes) ? :bytes : :text
          end

          # Counts what made two equal lines equal, and binds signed values.
          def forgive(ours, theirs)
            times = 0
            ours.marks.zip(theirs.marks).each do |a, b|
              next if b.nil? || a.raw == b.raw

              count(a.rule)
              times += 1
              @bindings[a.raw] = b.raw if a.rule == "signed value"
            end
            return times if ours.instants == theirs.instants

            count("time")
            times + 1
          end

          def spelling(ours, theirs)
            return 0 if ours.raw == theirs.raw

            rule = if ours.raw.start_with?("<") then "tag spelling"
                   elsif [ours, theirs].map { |line| line.raw.delete(" \t\r\n\f") }.uniq.size == 1 then "white space"
                   else "character reference"
                   end
            count(rule)
            1
          end

          def comments(ours, theirs)
            left = ours.tally
            right = theirs.tally
            extra = (left.keys | right.keys).sum { |text| (left.fetch(text, 0) - right.fetch(text, 0)).abs }
            count("comment", extra) if extra.positive?
          end

          def empty?(response) = response.body ? response.body.empty? : response.sha256.to_s.empty?

          def same_bytes?(ours, theirs)
            return ours.body.b == theirs.body.b if ours.body && theirs.body
            return empty?(ours) && empty?(theirs) if empty?(ours) || empty?(theirs)

            Body.digest(ours) == Body.digest(theirs)
          end
        end
      end
    end
  end
end
