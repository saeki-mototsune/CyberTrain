require "time"
require "uri"
require "cybertrain/cli/port/compare/values"

module Cybertrain
  module CLI
    module Port
      module Compare
        # The Set-Cookie headers of one response: name => canonical line. A
        # signed or encrypted value has another spelling in each application;
        # that it is signed, and that it is encrypted, has to be the same.
        class Cookies
          SESSION = "<session>".freeze
          CYBERTRAIN_SESSION = "_cybertrain_session".freeze
          BASE64 = %r{[A-Za-z0-9+/_-]+={0,2}}
          SIGNED = /\A#{BASE64}--(?:\h{40}|\h{64}|\h{128})\z/
          # Data, nonce of 12 bytes and tag of 16.
          ENCRYPTED = %r{\A#{BASE64}--[A-Za-z0-9+/_-]{16}--[A-Za-z0-9+/_-]{22}(?:==)?\z}
          # CyberTrain's has no mark of its own, so it is one only where Rails
          # sent an encrypted cookie.
          SEALED = /\A[A-Za-z0-9_-]{38,}\z/

          attr_reader :lines

          # +encrypted+ are the names of the cookies the other side encrypted,
          # +at+ is the time of the request.
          def initialize(set_cookies, session_cookie, encrypted: [], at: nil)
            @at = at
            @sessions = [session_cookie, CYBERTRAIN_SESSION]
            @encrypted = encrypted
            @lines = {}
            set_cookies.each { |text| add(text) }
          end

          def sealed_names = lines.select { |_, line| line.marks.any? { |m| m.rule == "encrypted cookie" } }.keys

          private

          def add(text)
            pair, *rest = text.split(";").map(&:strip)
            name, value = pair.to_s.split("=", 2)
            return if name.to_s.empty?

            attributes = rest.to_h { |part| part.split("=", 2).then { |key, val| [key.to_s.downcase, val.to_s] } }
            marks = []
            session = @sessions.include?(name)
            value = session ? hidden("session cookie", value, SESSION, marks) : shown(name, decoded(value.to_s), marks)
            life = life(attributes, marks)
            if life == "deleted"
              # Only its path and domain say which cookie goes.
              value = ""
              attributes = attributes.slice("path", "domain")
            end
            name = SESSION if session
            @lines[name] = Line.new([value, *written(attributes), life].join("; "), marks: marks, raw: text)
          end

          def shown(name, value, marks)
            if value.match?(SIGNED)
              id = Signed.id(value)
              hidden("signed cookie", value, Signed.placeholder("signed", id), marks, id)
            elsif value.match?(ENCRYPTED) || (@encrypted.include?(name) && value.match?(SEALED))
              hidden("encrypted cookie", value, "<encrypted>", marks)
            else
              value
            end
          end

          def hidden(rule, value, placeholder, marks, id = nil)
            marks << Mark.new(rule, value, id)
            placeholder
          end

          def decoded(value)
            text = URI.decode_www_form_component(value)
            text.valid_encoding? ? text : value
          rescue ArgumentError
            value
          end

          def written(attributes)
            out = ["Path=#{attributes["path"]}"]
            out << "Domain=#{attributes["domain"].downcase.delete_prefix(".")}" if attributes["domain"]
            out << "HttpOnly" if attributes.key?("httponly")
            out << "SameSite=#{attributes["samesite"].capitalize}" if attributes["samesite"]
            out << "Secure" if attributes.key?("secure")
            out << "Partitioned" if attributes.key?("partitioned")
            out
          end

          # Max-Age wins over Expires, as in a browser.
          def life(attributes, marks)
            if attributes["max-age"].to_s.match?(/\A-?\d+\z/)
              kept(attributes["max-age"].to_i, attributes["max-age"], marks)
            elsif attributes["expires"]
              kept(until_moment(attributes["expires"]), attributes["expires"], marks)
            else
              "until the browser closes"
            end
          end

          def kept(seconds, written, marks)
            return "deleted" if seconds && !seconds.positive?

            marks << Mark.new("cookie lifetime", written, seconds)
            Signed.placeholder("kept", seconds && duration(seconds))
          end

          # Rounded, so that an entry of accepted.yml says it once and for all.
          def duration(seconds)
            size, unit = [[86_400, "days"], [3600, "hours"], [60, "minutes"]].find { |size, _| seconds >= 2 * size }
            size ? "#{(seconds / size.to_f).round(1).to_s.delete_suffix(".0")} #{unit}" : "#{seconds} seconds"
          end

          # nil when nothing says how far away it is.
          def until_moment(text)
            moment = Time.parse(text).to_i
            return 0 if moment < Times::EPOCHS.begin

            @at && (moment - @at).round
          rescue ArgumentError
            nil
          end
        end
      end
    end
  end
end
