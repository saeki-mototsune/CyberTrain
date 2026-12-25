require "cybertrain/cli/port/compare/body"

module Cybertrain
  module CLI
    module Port
      module Compare
        # The headers of one response, each as a canonical line.
        class Headers
          # They differ with the moment, the server or the bytes of the body;
          # cookies are compared by Cookies.
          IGNORED = %w[date server content-length connection keep-alive transfer-encoding x-request-id x-runtime
                       server-timing etag last-modified set-cookie].freeze
          POLICIES = %w[content-security-policy content-security-policy-report-only].freeze

          def initialize(pairs, values)
            @values = values
            @found = Hash.new { |hash, name| hash[name] = [] }
            pairs.to_a.each { |name, value| @found[name.to_s.downcase] << utf8(value).strip }
          end

          def names = @found.keys - IGNORED

          def raw(name) = @found.fetch(name, []).join(", ")

          def all(name) = @found.fetch(name, [])

          def nonces = POLICIES.flat_map { |name| raw(name).scan(/'nonce-([^']+)'/).flatten }

          def line(name)
            case name
            when "cache-control" then plain(set(name).sort.join(", "))
            when "vary" then plain((set(name) - ["accept-encoding"]).uniq.sort.join(", "))
            when "content-type" then plain(raw(name).downcase.split(/\s*;\s*/).join("; "))
            when *POLICIES then policy(name)
            else @values.line(raw(name))
            end
          end

          private

          def plain(text) = Line.new(text)

          def set(name) = raw(name).downcase.split(",").map(&:strip).reject(&:empty?)

          # A policy restricts what the others allow, so each stays one.
          def policy(name)
            marks = []
            policies = all(name).map do |text|
              text.split(";").map { |directive| directive(directive, marks) }.reject(&:empty?).sort.join("; ")
            end
            Line.new(policies.sort.join(", "), marks: marks, raw: raw(name))
          end

          def directive(text, marks)
            name, *sources = text.split
            sources = sources.map do |source|
              next source unless source.match?(/\A'nonce-[^']+'\z/)

              marks << Mark.new("nonce", source)
              "'nonce-<nonce>'"
            end
            [name.to_s.downcase, *sources.uniq.sort].join(" ").strip
          end

          def utf8(value) = value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
        end
      end
    end
  end
end
