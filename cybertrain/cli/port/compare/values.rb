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

          # +asset_prefix+ is the one of the side these values come from, +at+
          # when the recording was made.
          def initialize(asset_prefix, at = nil)
            @at = at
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
              Signed.placeholder("signed", id)
            end
            Line.new(text, marks: marks, raw: raw, at: @at)
          end
        end

        # What a signed value says without its key. It is read, never
        # trusted: a picture, a link or a stream signed for another record
        # would otherwise look like the right one.
        module Signed
          RECORD = %r{\Agid://[^/]+/([^/?]+)/([^/?]+)}
          # Made anew in each application, so two of them say the same.
          RANDOM = /\A(?=.*\d)(?=.*[A-Za-z])[\w-]{20,}\z/
          ANY = "*".freeze

          # The record's id ("5", or "User/5" where the class stands there
          # too), or else the value as text; nil when it cannot be read.
          def self.id(token)
            payload = unescaped(token).split("--").first.to_s
            return payload if payload.match?(/\A\d+\z/)

            text = decode(payload)
            text && said(message(text))
          end

          # The parts of a signed stream name. Rails joins global ids and
          # names with colons, CyberTrain `table:id` and names with commas. A
          # class and its table have different names, so a class is ANY.
          def self.stream_parts(token)
            text = decode(token.to_s.split("--").first.to_s).to_s
            name = parse(text)
            return parts(text) unless name.is_a?(String)

            parts(name).flat_map { |part| (id = decode(part).to_s[RECORD, 2]) ? [ANY, id] : [part] }
          end

          def self.same?(ours, theirs)
            return true if ours == theirs

            pair = [ours, theirs].sort_by(&:size)
            pair[0].match?(/\A\d+\z/) && pair[1].match?(%r{\A[A-Z][\w:]*/#{pair[0]}\z})
          end

          def self.same_stream?(ours, theirs)
            ours.size == theirs.size && ours.zip(theirs).all? { |a, b| a == b || a == ANY || b == ANY }
          end

          # +name+ with what was read, for a line of the comparison.
          def self.placeholder(name, said)
            return "<#{name}>" if said.nil?

            "<#{name}:#{said.gsub(/[<>%[:cntrl:]]/) { |char| format("%%%02X", char.ord) }}>"
          end

          def self.unescaped(text) = text.gsub(/%(\h\h)/) { Regexp.last_match(1).hex.chr }

          def self.parts(text)
            text = text.dup.force_encoding(Encoding::UTF_8)
            text.valid_encoding? ? text.split(/[:,]/) : [ANY]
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

          def self.said(value)
            case value
            when nil then nil
            when String then said_by_text(value)
            when Array
              # A token for a record: its id, then what makes the token expire.
              first = said(value.first)
              first&.match?(%r{\A(?:[A-Z][\w:]*/)?\d+\z}) ? first : JSON.generate(value)
            when Hash then JSON.generate(value.sort_by { |key, _| key.to_s }.to_h)
            else value.to_s
            end
          end

          def self.said_by_text(value)
            text = value.dup.force_encoding(Encoding::UTF_8)
            return marshalled(value) if !text.valid_encoding? || text.start_with?("\x04\b")
            return "(random)" if text.match?(RANDOM)

            record = text.match(RECORD)
            record ? "#{record[1]}/#{record[2]}" : text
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
          private_class_method :parts, :message, :said, :said_by_text, :marshalled, :decode, :parse
        end
      end
    end
  end
end
