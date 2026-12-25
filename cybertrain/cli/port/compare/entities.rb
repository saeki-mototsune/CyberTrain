module Cybertrain
  module CLI
    module Port
      module Compare
        # Character references of HTML, decoded and written back in one way.
        module Entities
          NAMED = {
            "amp" => "&", "lt" => "<", "gt" => ">", "quot" => '"', "apos" => "'", "nbsp" => "\u00A0",
            "copy" => "\u00A9", "reg" => "\u00AE", "trade" => "\u2122", "hellip" => "\u2026", "middot" => "\u00B7",
            "bull" => "\u2022", "ndash" => "\u2013", "mdash" => "\u2014", "lsquo" => "\u2018", "rsquo" => "\u2019",
            "ldquo" => "\u201C", "rdquo" => "\u201D", "laquo" => "\u00AB", "raquo" => "\u00BB",
            "lsaquo" => "\u2039", "rsaquo" => "\u203A", "larr" => "\u2190", "uarr" => "\u2191",
            "rarr" => "\u2192", "darr" => "\u2193", "times" => "\u00D7", "divide" => "\u00F7", "minus" => "\u2212",
            "plusmn" => "\u00B1", "deg" => "\u00B0", "para" => "\u00B6", "sect" => "\u00A7", "euro" => "\u20AC",
            "pound" => "\u00A3", "yen" => "\u00A5", "cent" => "\u00A2", "check" => "\u2713", "shy" => "\u00AD",
            "ensp" => "\u2002", "emsp" => "\u2003", "thinsp" => "\u2009", "zwj" => "\u200D", "zwnj" => "\u200C"
          }.freeze
          REFERENCE = /&(?:\#(\d{1,7})|\#[xX](\h{1,6})|([A-Za-z][A-Za-z0-9]*));|&/
          SPECIAL = { "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\u00A0" => "&nbsp;", '"' => "&quot;",
                      "\n" => "&#10;" }.freeze

          # +text+ with every reference that has a character in its canonical
          # spelling. A name that is not in the table stays as it is written,
          # which is not how a doubly escaped one (`&amp;name;`) reads.
          def self.canonical(text, special)
            out = +""
            at = 0
            while (m = REFERENCE.match(text, at))
              out << escape(text[at...m.begin(0)], special)
              char = character(m)
              out << (char ? escape(char, special) : unknown(m))
              at = m.end(0)
            end
            out << escape(text[at..], special)
          end

          def self.in_text(text) = canonical(text, /[&<>\u00A0]/)
          def self.in_attribute(text) = canonical(text, /[&<>\u00A0"\n]/)

          def self.escape(text, special) = text.gsub(special, SPECIAL)

          def self.unknown(found) = found[0] == "&" ? "&amp;" : found[0]

          def self.character(found)
            return NAMED[found[3]] if found[3]

            code = found[1] ? found[1].to_i : found[2]&.hex
            # 0 to 31 and 128 to 159 mean something else to a browser.
            return if code.nil? || (code < 32 && code != 10 && code != 9) || code.between?(127, 159)
            return if code > 0x10FFFF || code.between?(0xD800, 0xDFFF)

            [code].pack("U")
          end
          private_class_method :canonical, :escape, :unknown, :character
        end
      end
    end
  end
end
