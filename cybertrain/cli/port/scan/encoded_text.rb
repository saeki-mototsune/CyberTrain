module Cybertrain
  module CLI
    module Port
      # Text of a route that only a percent-encoded path would have
      # (`/%40.*/`). CyberTrain compares a route with the path as it reads,
      # decoded, so such a pattern takes no request a browser sends for the
      # page it is meant for. Rails compares the encoded path. Read by the
      # rule route-encoded-pattern of `cybertrain check` too.
      module EncodedText
        # What `%XX` stands for, as [written, character], in the source of a
        # Regexp each match of which has it; nil for none, or where a match may
        # do without.
        # @param source [String]
        # @return [Array(String, String), nil]
        def self.in_regexp(source)
          return nil if source.include?("|")

          depth = 0
          at = 0
          while at < source.size
            case source[at]
            when "\\" then at += 1
            when "(", "[" then depth += 1
            when ")", "]" then depth -= 1
            when "%"
              found = source[at..][/\A(?:%\h\h)+/] if depth.zero?
              return [found, decoded(found)] if found && !source[at + found.size].to_s.match?(/[?*{]/)
            end
            at += 1
          end
          nil
        end

        def self.in_text(text)
          found = text[/(?:%\h\h)+/]
          found && [found, decoded(found)]
        end

        def self.decoded(found)
          text = [found.delete("%")].pack("H*").force_encoding("UTF-8")
          text.valid_encoding? && text.match?(/\A[[:print:]]+\z/) ? text : ""
        end
        private_class_method :decoded
      end
    end
  end
end
