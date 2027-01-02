# Cybertrain::StyleScrubber -- a `style` attribute of somebody's HTML with the
# safe declarations alone, for TextHelper.sanitize where `style` is allowed.
#
# The properties, keywords and functions are those that Loofah, the sanitizer
# of Rails, keeps, and so is the text of what is kept. It reads less of CSS: a
# declaration that it is not sure of is left out, and so is all that follows
# what may change how the rest reads (a backslash, a comment, a brace, a text
# without its end). It never keeps what Loofah does not.
module Cybertrain
  # @api private
  module StyleScrubber
    # The properties that may be there.
    PROPERTIES = %w[
      azimuth align-content align-items align-self aspect-ratio background-color border-bottom-color border-collapse
      border-color border-left-color border-right-color border-top-color clear color cursor direction display
      elevation flex flex-basis flex-direction flex-flow flex-grow flex-shrink flex-wrap float font font-family
      font-size font-style font-variant font-weight height justify-content letter-spacing line-height list-style
      list-style-type max-height max-width min-height min-width order overflow overflow-x overflow-y
      page-break-after page-break-before page-break-inside pause pause-after pause-before pitch pitch-range richness
      speak speak-header speak-numeral speak-punctuation speech-rate stress text-align text-decoration text-indent
      unicode-bidi vertical-align voice-family volume white-space width fill fill-opacity fill-rule stroke
      stroke-width stroke-linecap stroke-linejoin stroke-opacity
    ].freeze
    # Those whose whole family may: background-image, border-top. Of their values
    # only the words of KEYWORDS and COLORS are kept.
    FAMILIES = %w[background border margin padding].freeze
    # The words of a family's values.
    KEYWORDS = %w[
      auto block bold both bottom center collapse dashed dotted double groove hidden inherit initial inset italic
      left medium none normal nowrap outset pointer revert ridge right separate solid thick thin top transparent
      underline unset
    ].freeze
    # The names of colors.
    COLORS = %w[
      aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue blueviolet brown burlywood
      cadetblue chartreuse chocolate coral cornflowerblue cornsilk crimson cyan darkblue darkcyan darkgoldenrod
      darkgray darkgreen darkgrey darkkhaki darkmagenta darkolivegreen darkorange darkorchid darkred darksalmon
      darkseagreen darkslateblue darkslategray darkslategrey darkturquoise darkviolet deeppink deepskyblue dimgray
      dimgrey dodgerblue firebrick floralwhite forestgreen fuchsia gainsboro ghostwhite gold goldenrod gray green
      greenyellow grey honeydew hotpink indianred indigo ivory khaki lavender lavenderblush lawngreen lemonchiffon
      lightblue lightcoral lightcyan lightgoldenrodyellow lightgray lightgreen lightgrey lightpink lightsalmon
      lightseagreen lightskyblue lightslategray lightslategrey lightsteelblue lightyellow lime limegreen linen
      magenta maroon mediumaquamarine mediumblue mediumorchid mediumpurple mediumseagreen mediumslateblue
      mediumspringgreen mediumturquoise mediumvioletred midnightblue mintcream mistyrose moccasin navajowhite navy
      oldlace olive olivedrab orange orangered orchid palegoldenrod palegreen paleturquoise palevioletred papayawhip
      peachpuff peru pink plum powderblue purple red rosybrown royalblue saddlebrown salmon sandybrown seagreen
      seashell sienna silver skyblue slateblue slategray slategrey snow springgreen steelblue tan teal thistle
      tomato turquoise violet wheat white whitesmoke yellow yellowgreen
    ].freeze
    # The functions that load nothing.
    FUNCTIONS = %w[
      attr blur brightness calc circle contrast counter counters cubic-bezier drop-shadow ellipse grayscale hsl hsla
      hue-rotate hwb inset invert linear-gradient matrix matrix3d opacity perspective polygon radial-gradient
      repeating-linear-gradient repeating-radial-gradient rgb rgba rotate rotate3d rotatex rotatey rotatez saturate
      sepia scale scale3d scalex scaley scalez skew skewx skewy symbols translate translate3d translatex translatey
      translatez
    ].freeze
    # The units that are a word on their own too.
    UNITS = %w[ch cm em ex in lh mm pc pt px Q rem vmax vmin vw vh].freeze

    # What reading a value came to: go on, leave the declaration out, or leave
    # out it and all that follows.
    KEPT = 0
    DOUBTFUL = 1
    LOST = 2

    # The declarations of `css` that are safe, each with its `;`, "" for none.
    # @param css [String] the attribute's value, its references decoded
    # @return [String]
    def self.scrub(css)
      return "" unless css.valid_encoding?

      out = +""
      # CSS reads a carriage return as a new line.
      reader = Reader.new(css.include?("\r") ? css.gsub("\r\n", "\n").tr("\r", "\n") : css)
      out << reader.declaration while reader.more?
      out
    end

    # Whether declarations of the property, in lower case, may stay.
    def self.property?(name) = PROPERTIES.include?(name) || StyleScrubber.family?(name)

    def self.family?(name) = FAMILIES.include?(name.split("-").first.to_s)

    # Whether a word of a family's value may stay.
    def self.word?(word) = KEYWORDS.include?(word) || COLORS.include?(word) || UNITS.include?(word)

    # The one pass over a style.
    class Reader
      def initialize(css)
        @css = css
        @size = css.bytesize
        @at = 0
        @state = KEPT
        # What is kept of the value being read.
        @value = +""
        # Whether the piece read last was left out.
        @gap = false
        # Whether a `!` stands before the next word.
        @bang = false
      end

      def more? = @at < @size

      # Reads on to behind the next `;`.
      # @return [String] the declaration, "" for one that is left out
      def declaration
        skip_blanks
        name = "#{read_word.downcase}"
        skip_blanks
        safe = !name.empty? && byte == 58 && StyleScrubber.property?(name)
        @at += 1 if byte == 58
        @state = KEPT
        @value = +""
        @gap = false
        @bang = false
        family = StyleScrubber.family?(name)
        piece(family) while more? && byte != 59
        @at += 1
        return "" unless safe && @state == KEPT

        text = "#{@value.strip}"
        text = important(text) if text.include?("!")
        text.empty? ? "" : "#{name}:#{text};"
      end

      private

      def byte = byte_at(@at)

      # The byte at a place, 0 behind the end.
      def byte_at(at) = at < @size ? @css.getbyte(at).to_i : 0

      def skip_blanks
        @at += 1 while blank?(byte)
      end

      def blank?(b) = b == 32 || b == 10 || b == 9

      def digit?(b) = b >= 48 && b <= 57

      def letter?(b) = (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || b == 95 || b >= 128

      # A backslash or a control character, which no text and no function has.
      def unreadable?(b) = b == 92 || b == 127 || (b < 32 && !blank?(b))

      # The name that begins here, "" for none.
      def read_word
        start = @at
        at = start
        at += 1 if byte_at(at) == 45
        return "" unless letter?(byte_at(at)) || (at > start && byte_at(at) == 45)

        at += 1 while letter?(byte_at(at)) || digit?(byte_at(at)) || byte_at(at) == 45
        @at = at
        @css.byteslice(start, at - start).to_s
      end

      def piece(family)
        b = byte
        if blank?(b)
          skip_blanks
          @value << " "
          @gap = false
        elsif b == 34 || b == 39 then quoted(b)
        elsif number_follows? then number
        elsif letter?(b) || b == 45 then word(family)
        elsif b == 35 then hash_sign
        elsif b == 33 || b == 44 || (b == 47 && byte_at(@at + 1) != 42)
          @at += 1
          keep(@at - 1)
          @bang = b == 33
        elsif b == 61 || b == 43 || b == 42 || b == 46 || b == 37 || b == 58 || b == 38 || b == 60 || b == 62
          doubt
          @at += 1
        else lose
        end
        nil
      end

      # Keeps what was read from `start` on.
      def keep(start)
        doubt if @gap
        @bang = false
        @value << @css.byteslice(start, @at - start).to_s
        nil
      end

      # Leaves out what was read last. The value reads the same without it
      # only where a blank or an end is on both sides; elsewhere its
      # neighbours might join to one.
      def leave_out
        doubt unless @value.empty? || @value.end_with?(" ")
        @gap = true
        nil
      end

      def doubt
        @state = DOUBTFUL if @state == KEPT
        nil
      end

      def lose
        @state = LOST
        @at = @size
        nil
      end

      # A text between quotes, which goes when it is empty or holds the other
      # quote.
      def quoted(quote)
        start = @at
        other = skip_quoted(quote)
        return nil if @state == LOST

        other || @at == start + 2 ? leave_out : keep(start)
      end

      # Reads to behind the quote that ends a text. Whether it holds another.
      def skip_quoted(quote)
        other = false
        @at += 1
        while more? && byte != quote
          b = byte
          other = true if b == 34 || b == 39
          if unreadable?(b) || b == 10 then lose
          else @at += 1
          end
        end
        more? ? @at += 1 : lose
        other
      end

      def number_follows?
        at = @at
        at += 1 if byte_at(at) == 43 || byte_at(at) == 45
        at += 1 if byte_at(at) == 46
        digit?(byte_at(at))
      end

      # A number with its unit or `%`.
      def number
        start = @at
        @at += 1 if byte == 43 || byte == 45
        @at += 1 while digit?(byte)
        if byte == 46 && digit?(byte_at(@at + 1))
          @at += 1
          @at += 1 while digit?(byte)
        end
        if byte == 37 then @at += 1
        else read_word
        end
        keep(start)
      end

      # `#` and the name behind it.
      def hash_sign
        start = @at
        @at += 1
        @at += 1 while letter?(byte) || digit?(byte) || byte == 45
        doubt if @at == start + 1
        keep(start)
      end

      def word(family)
        start = @at
        text = read_word
        if text.empty?
          doubt
          @at += 1
        elsif byte == 40 then call("#{text.downcase}", start)
        elsif !family || @bang || StyleScrubber.word?(text) then keep(start)
        else leave_out
        end
      end

      # The function whose `(` is next, its name in lower case.
      def call(name, start)
        return address if name == "url" && !quote_follows?

        plain = arguments
        return nil if @state == LOST
        return leave_out unless FUNCTIONS.include?(name)

        plain ? keep(start) : doubt
      end

      def quote_follows?
        at = @at + 1
        at += 1 while blank?(byte_at(at))
        byte_at(at) == 34 || byte_at(at) == 39
      end

      # `url(...)` without quotes, which ends at the first `)`.
      def address
        doubt
        while more? && byte != 41
          return lose if unreadable?(byte)

          @at += 1
        end
        more? ? @at += 1 : lose
        nil
      end

      # Reads to behind the `)` of a function. Whether there are only numbers,
      # words and functions of FUNCTIONS between.
      def arguments
        plain = true
        depth = 0
        while more?
          b = byte
          if b == 34 || b == 39
            plain = false
            skip_quoted(b)
            next
          elsif letter?(b) || b == 45
            text = "#{read_word.downcase}"
            # An address inside has its own end.
            if byte == 40 && text == "url" then lose
            elsif byte == 40 && !text.empty? && !FUNCTIONS.include?(text) then plain = false
            end
            next unless text.empty?
          elsif b == 40 then depth += 1
          elsif b == 41 then depth -= 1
          elsif unreadable?(b) || b == 91 || b == 93 || b == 123 || b == 125 || (b == 47 && byte_at(@at + 1) == 42)
            lose
          elsif b == 59 || b == 58 || b == 61 || b == 33 || b == 38 || b == 60 || b == 62 || b == 64 then plain = false
          end
          @at += 1
          return plain if depth == 0 && @state != LOST
        end
        lose
        false
      end

      # A value with a `!`, which only `!important` at its end may have.
      def important(text)
        at = text.index("!").to_i
        return "" unless text[at + 1, text.size - at].to_s.strip.downcase == "important"

        value = "#{text[0, at].to_s.strip}"
        value.empty? ? "" : "#{value} !important"
      end
    end
  end
end
