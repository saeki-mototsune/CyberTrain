require "digest"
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

          # A comment is no script, and one with a src has no hash of its own.
          SCRIPT = %r{<!--.*?-->|<script\b([^>]*)>(.*?)</script\s*>}mi
          HASHED = /\A'(sha256|sha384|sha512)-([^']+)'\z/

          def self.inline_scripts(page)
            page.to_s.b.scan(SCRIPT).filter_map { |tag, text| text if tag && !tag.match?(/\ssrc\s*=/i) }.uniq
          end

          # +scripts+ are the page's own; +known+, given in their place, those
          # of all pages so far: a redirect has the policy too, and no script.
          def initialize(pairs, values, scripts = [], known = [])
            @values = values
            @scripts = scripts
            @known = known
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
            sources = sources.uniq.map do |source|
              nonce = source.match?(/\A'nonce-[^']+'\z/)
              script = nonce ? nil : inline_script(source)
              next source unless nonce || script

              marks << Mark.new(nonce ? "nonce" : "inline script hash", source)
              nonce ? "'nonce-<nonce>'" : "'#{source[/\w+/]}-<#{script}>'"
            end
            [name.to_s.downcase, *sources.sort].join(" ").strip
          end

          # The hash of a script that stands in the page, such as the import
          # map: another script makes another hash, and the scripts are
          # compared. It is told by its place among them, so that the hash of
          # one is not that of another; a hash that fits none stays as it is.
          def inline_script(source)
            algorithm, digest = source.match(HASHED)&.captures
            return unless algorithm

            fits = ->(script) { Digest(algorithm.upcase).base64digest(script) == digest }
            place = @scripts.index(&fits)
            return "inline script #{place + 1}" if place

            "inline script" if @known.any?(&fits)
          end

          def utf8(value) = value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
        end
      end
    end
  end
end
