require "json"
require "cybertrain/cli/port/compare/line"

module Cybertrain
  module CLI
    module Port
      module Compare
        # The values that each application makes for itself, wherever they
        # stand in a text: the digest in an asset's path and signed ids. Each
        # becomes a placeholder, so a value that is missing, empty or in
        # another place still differs.
        class Values
          SIGNATURE = /\h{40}(?:\h{24}|\h{88})?/
          # `payload--signature` (Rails) and `id--expiry--signature`
          # (CyberTrain). Rails' Base64 may hold a slash; it is taken only
          # after the start of a payload Rails writes, or a token at the end
          # of a path would take the path with it.
          SIGNED = %r{(?<![\w%+-])(?:(?:eyJ|BAh)[\w%+/-]+={0,2}|[\w%+-]+={0,2})--#{SIGNATURE}(?![\w-])}
          # A date in a file's name has 8 hexadecimal digits too.
          DATE = /(?:19|20)\d\d(?:0[1-9]|1[0-2])(?:[0-2]\d|3[01])\./
          DIGEST = /-(?!#{DATE})(\h{8,64})(?=\.\w)/
          CYBERTRAIN_ASSETS = "/assets".freeze

          # +asset_prefix+ is the one of the side these values come from.
          def initialize(asset_prefix)
            prefix = asset_prefix.to_s.chomp("/")
            prefix = CYBERTRAIN_ASSETS if prefix.empty?
            @asset = %r{(?<![\w./-])((?:https?:)?//[\w.:-]+)?#{Regexp.escape(prefix)}(/[^\s"'()<>?\#&,]*?)#{DIGEST}}
          end

          def line(text, marks: [], raw: text)
            marks = marks.dup
            text = text.gsub(@asset) do
              host = Regexp.last_match(1)
              path = Regexp.last_match(2)
              marks << Mark.new("asset digest", Regexp.last_match(3))
              "#{host}#{CYBERTRAIN_ASSETS}#{path}-<digest>"
            end
            text = text.gsub(SIGNED) do |token|
              id = Signed.id(token)
              marks << Mark.new("signed value", token, id)
              id ? "<signed:#{id}>" : "<signed>"
            end
            Line.new(text, marks: marks, raw: raw)
          end
        end

        # What a signed value says without its key. It is read, never
        # trusted: a picture or a link signed for another record would
        # otherwise look like the right one.
        module Signed
          # The record's id, or nil when the payload does not say.
          def self.id(token)
            payload = token.gsub(/%(\h\h)/) { Regexp.last_match(1).hex.chr }.split("--").first.to_s
            return payload if payload.match?(/\A\d+\z/)

            text = decode(payload)
            id_of(text && message(text))
          end

          # The ids of the records in a signed stream name: Rails joins global
          # ids with colons, CyberTrain `table:id` with commas.
          def self.stream_ids(token)
            text = decode(token.to_s.split("--").first.to_s).to_s
            name = parse(text)
            ids = if name.is_a?(String)
                    name.split(":").filter_map { |part| decode(part)&.slice(%r{\Agid://[^/]+/[^/]+/(\d+)\z}, 1) }
                  else
                    text.split(",").filter_map { |part| part[/\A\w+:(\d+)\z/, 1] }
                  end
            ids.empty? ? nil : ids.join(",")
          end

          def self.message(text)
            value = parse(text)
            return text if value.nil?

            envelope = value["_rails"] if value.is_a?(Hash)
            return value unless envelope.is_a?(Hash)
            return envelope["data"] if envelope.key?("data")

            inner = decode(envelope["message"].to_s)
            inner && (parse(inner) || inner)
          end

          def self.id_of(value)
            value = value.first if value.is_a?(Array)
            text = value.to_s
            return text if text.match?(/\A\d+\z/)

            text[%r{\Agid://[^/]+/[^/]+/(\d+)}, 1] || marshalled(text)
          end

          # An Integer in Ruby's own format, read by hand: Marshal.load would
          # build whatever objects the text names.
          def self.marshalled(text)
            bytes = text.b
            return unless bytes.start_with?("\x04\bi".b) && (size = bytes.getbyte(3))
            return (size - 5).to_s if size.between?(6, 127) && bytes.size == 4

            digits = bytes[4..].bytes
            digits.each_with_index.sum { |byte, i| byte << (8 * i) }.to_s if size.between?(1, 4) && digits.size == size
          end

          def self.decode(text)
            text.tr("-_", "+/").delete("=").then { |s| s + ("=" * (-s.size % 4)) }.unpack1("m0")
          rescue ArgumentError
            nil
          end

          def self.parse(text)
            JSON.parse(text.dup.force_encoding(Encoding::UTF_8))
          rescue JSON::ParserError, EncodingError
            nil
          end
          private_class_method :message, :id_of, :marshalled, :decode, :parse
        end
      end
    end
  end
end
