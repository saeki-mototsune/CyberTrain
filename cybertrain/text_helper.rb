require "cybertrain/blank"
require "cybertrain/style_scrubber"

module Cybertrain
  # The text helpers of Rails' ActionView::Helpers::TextHelper and
  # SanitizeHelper that templates reach as `sanitize`, `strip_tags`,
  # `strip_links`, `simple_format`, `highlight`, `excerpt` and `word_wrap`
  # (docs/design.md D150). Module functions on Strings, so a program can
  # call them without a template.
  #
  # {.sanitize} keeps an allowlist of tags and attributes, as
  # Rails::HTML5::SafeListSanitizer's defaults, and drops the rest: a tag
  # not allowed is left out with its text kept, the elements in
  # {DROP_CONTENT} are left out with their content, comments and
  # declarations are left out, and a URL attribute is kept only when its
  # scheme (read after character references are decoded and blanks and
  # control characters dropped) is one of {URL_SCHEMES} or it has none. Of a
  # `style`, where it is allowed, the safe declarations stay (StyleScrubber).
  # @api public
  module TextHelper
    # Rails::HTML5::SafeListSanitizer.allowed_tags.
    ALLOWED_TAGS = %w[
      a abbr acronym address b big blockquote br cite code dd del dfn div dl dt em
      h1 h2 h3 h4 h5 h6 hr i img ins kbd li mark ol p pre samp small span strike
      strong sub sup time tt ul var
    ].freeze
    # Rails::HTML5::SafeListSanitizer.allowed_attributes.
    ALLOWED_ATTRIBUTES = %w[abbr alt cite class datetime height href lang name src title width xml:lang].freeze
    # Elements left out together with everything inside them.
    DROP_CONTENT = %w[
      script style iframe object embed noscript noembed noframes template textarea title xmp
      plaintext svg math select option frameset frame applet
    ].freeze
    # Elements that never have an end tag.
    VOID_TAGS = %w[area base br col embed hr img input link meta source track wbr].freeze
    # Attributes whose value is a URL, checked against URL_SCHEMES.
    URL_ATTRIBUTES = %w[href src cite action longdesc poster background xlink:href formaction].freeze
    # The schemes a URL attribute may name.
    URL_SCHEMES = %w[http https mailto tel ftp].freeze
    # strip_tags leaves these out with their content (Rails'
    # FullSanitizer removes script and form elements).
    STRIP_DROP = %w[script form].freeze

    # The HTML with only allowed tags and attributes (see the module's
    # text). Text is kept as written except that `>` and a `&` that starts
    # no character reference are escaped; unclosed allowed elements are
    # closed at the end and end tags without a start are left out.
    # @example
    #   TextHelper.sanitize('<b onclick="x()">Hi</b><script>alert(1)</script>')  # => "<b>Hi</b>"
    # @param html [String]
    # @param tags [Array<String>] the allowed tag names
    # @param attributes [Array<String>] the allowed attribute names
    # @return [String]
    # @api public
    def self.sanitize(html, tags = ALLOWED_TAGS, attributes = ALLOWED_ATTRIBUTES)
      TextHelper.scan(html.to_s, tags, attributes, DROP_CONTENT)
    end

    # The HTML's text without any tag, comment or script and form element:
    # Rails' strip_tags. The text stays escaped as {.sanitize} leaves it.
    # @example
    #   TextHelper.strip_tags("<p>Fish &amp; <b>chips</b></p>")  # => "Fish &amp; chips"
    # @param html [String]
    # @return [String]
    # @api public
    def self.strip_tags(html)
      TextHelper.scan(html.to_s, Array.new(0) { "" }, Array.new(0) { "" }, STRIP_DROP)
    end

    # Elements whose content is text, which a `<` begins no tag in.
    TEXT_ELEMENTS = %w[script style textarea title xmp iframe noembed noframes].freeze

    # The HTML without its `<a>` and `</a>` tags: Rails' strip_links. The
    # other tags and the comments are as written. In the text a `<` that
    # begins no tag, a `>` and a `&` that starts no character reference are
    # escaped, so that taking a tag away never makes one of what stood
    # around it. A tag that does not end is left out.
    # @param html [String]
    # @return [String]
    # @api public
    def self.strip_links(html)
      s = html.to_s
      out = +""
      n = s.bytesize
      i = 0
      while i < n
        b = s.getbyte(i)
        if b == 60
          i = TextHelper.link_markup(s, i, out)
        else
          TextHelper.add_byte(s, i, out)
          i += 1
        end
      end
      out
    end

    # The byte at i, a `>` and a bare `&` escaped.
    # @api private
    def self.add_byte(s, i, out)
      b = s.getbyte(i)
      if b == 62 then out << "&gt;"
      elsif b == 38 && !TextHelper.reference?(s, i) then out << "&amp;"
      else out << s.byteslice(i, 1)
      end
      nil
    end

    # strip_links' `<` at i: writes what it begins, and answers where
    # reading goes on.
    # @api private
    def self.link_markup(s, i, out)
      n = s.bytesize
      c = s.getbyte(i + 1)
      closing = c == 47
      at = closing ? i + 2 : i + 1
      c = s.getbyte(at) if closing
      if c.nil? || (!closing && !TextHelper.letter?(c) && c != 33 && c != 63)
        out << "&lt;"
        return i + 1
      end
      if s.byteslice(i, 4) == "<!--"
        stop = TextHelper.byte_find(s, "-->", i + 2)
        return n if stop < 0

        out << s.byteslice(i, stop + 3 - i)
        return stop + 3
      end
      unless TextHelper.letter?(c)
        # `<!DOCTYPE x>`, `<?x ?>` and `</ x>`, which a browser shows nothing of.
        stop = TextHelper.byte_find(s, ">", at)
        return stop < 0 ? n : stop + 1
      end
      stop = TextHelper.link_tag_end(s, at)
      return n if stop < 0

      name, _ended = TextHelper.read_name(s, at)
      return stop if name == "a"

      if !closing && TEXT_ELEMENTS.include?(name)
        ended = TextHelper.find_end_tag(s, name, stop)
        ended = n if ended < 0
        out << s.byteslice(i, ended - i)
        return ended
      end
      while i < stop
        if s.getbyte(i) == 38 then TextHelper.add_byte(s, i, out)
        else out << s.byteslice(i, 1)
        end
        i += 1
      end
      stop
    end

    # The byte after the `>` of the tag whose name begins at i, -1 without
    # one. A quote counts where a value begins.
    # @api private
    def self.link_tag_end(s, i)
      n = s.bytesize
      quote = 0
      before = 0
      while i < n
        b = s.getbyte(i)
        if quote != 0
          quote = 0 if b == quote
          before = b
        elsif b == 62
          return i + 1
        elsif (b == 34 || b == 39) && before == 61
          quote = b
        elsif !TextHelper.space?(b)
          before = b
        end
        i += 1
      end
      -1
    end

    # Rails' simple_format: paragraphs split on blank lines, each in
    # `<wrapper_tag>` with `attrs`, a single newline inside one becoming
    # `\n<br />`. sanitize: false leaves the text as given (not escaped,
    # as in Rails).
    # @param text [String]
    # @param attrs [String] the opening tag's attributes, already built
    # @param sanitize [Boolean]
    # @param wrapper_tag [String]
    # @return [String]
    # @api public
    def self.simple_format(text, attrs = "", sanitize = true, wrapper_tag = "p")
      body = sanitize ? TextHelper.sanitize(text) : text.to_s
      return "<#{wrapper_tag}#{attrs}></#{wrapper_tag}>" if Blank.text?(body)

      paragraphs = TextHelper.paragraphs(body.gsub("\r\n", "\n").gsub("\r", "\n"))
      out = +""
      idx = -1
      paragraphs.each do |para|
        idx += 1
        out << "\n\n" if idx > 0
        out << "<#{wrapper_tag}#{attrs}>" << TextHelper.line_breaks(para) << "</#{wrapper_tag}>"
      end
      out
    end

    # The text split on runs of two or more newlines, as Ruby's
    # `split(/\n\n+/)` (trailing empty pieces dropped).
    # @api private
    def self.paragraphs(text)
      out = Array.new(0) { "" }
      n = text.bytesize
      start = 0
      i = 0
      while i < n
        if text.getbyte(i) == 10 && text.getbyte(i + 1) == 10
          out << text.byteslice(start, i - start).to_s
          i += 1 while i < n && text.getbyte(i) == 10
          start = i
        else
          i += 1
        end
      end
      out << text.byteslice(start, n - start).to_s
      out.pop while !out.empty? && out[out.size - 1].empty?
      out
    end

    # "a\nb" -> "a\n<br />b": a newline between two other characters.
    # @api private
    def self.line_breaks(text)
      out = +""
      n = text.bytesize
      i = 0
      while i < n
        b = text.getbyte(i)
        out << text.byteslice(i, 1)
        if b == 10 && i > 0 && text.getbyte(i - 1) != 10 && i + 1 < n && text.getbyte(i + 1) != 10
          out << "<br />"
        end
        i += 1
      end
      out
    end

    # Rails' highlight: each phrase (compared ignoring ASCII case) found
    # outside a tag is put in `highlighter`, its `\1` the text found.
    # @param text [String] HTML (sanitize it first)
    # @param phrases [Array<String>]
    # @param highlighter [String]
    # @return [String]
    # @api public
    def self.highlight(text, phrases, highlighter = "<mark>\\1</mark>")
      s = text.to_s
      wanted = Array.new(0) { "" }
      phrases.each { |p| wanted << TextHelper.ascii_down(p) unless p.empty? }
      return s if wanted.empty?

      low = TextHelper.ascii_down(s)
      out = +""
      n = s.bytesize
      i = 0
      in_tag = false
      while i < n
        b = s.getbyte(i)
        if in_tag
          in_tag = false if b == 62
        elsif b == 60
          in_tag = true
        else
          found = TextHelper.phrase_at(low, i, wanted)
          if found > 0
            out << TextHelper.marked(highlighter, s.byteslice(i, found).to_s)
            i += found
            next
          end
        end
        out << s.byteslice(i, 1)
        i += 1
      end
      out
    end

    # `highlighter` with the text found in it, read as Ruby's gsub reads a
    # replacement: `\1`, `\0` and `\&` are the text, the other digits
    # nothing and `\\` one backslash.
    # @api private
    def self.marked(highlighter, found)
      out = +""
      n = highlighter.bytesize
      start = 0
      i = 0
      while i < n
        if highlighter.getbyte(i) != 92 || i + 1 == n
          i += 1
          next
        end
        b = highlighter.getbyte(i + 1).to_i
        digit = b >= 48 && b <= 57
        if digit || b == 38 || b == 92
          out << highlighter.byteslice(start, i - start)
          out << found if b == 49 || b == 48 || b == 38
          out << "\\" if b == 92
          start = i + 2
        end
        i += 2
      end
      out << highlighter.byteslice(start, n - start)
      out
    end

    # {.highlight} of Regexps: `sources` are their texts (Regexp#to_s, or
    # Regexp.escape of a phrase), each with its own flags, and `\\1` in the
    # highlighter is what was found.
    # @api private
    def self.highlight_pattern(text, sources, highlighter)
      return text if text.empty? || sources.empty?

      pattern = Regexp.new("(#{sources.join("|")})", Regexp::IGNORECASE)
      out = +""
      text.scan(/<[^>]*|[^<]+/) do |segment|
        piece = "#{segment}"
        out << (piece.start_with?("<") ? piece : piece.gsub(pattern, highlighter))
      end
      out
    end

    # The byte length of the first phrase (in the order given) that `low`
    # holds at byte i, 0 for none.
    # @api private
    def self.phrase_at(low, i, wanted)
      wanted.each do |w|
        len = w.bytesize
        return len if low.byteslice(i, len) == w
      end
      0
    end

    # Rails' excerpt: the text around the first match of phrase (ignoring
    # ASCII case), `radius` characters (or, with a separator, pieces) on
    # each side, `omission` where it was cut. nil when the phrase is not
    # found.
    # @param text [String]
    # @param phrase [String]
    # @param radius [Integer]
    # @param omission [String]
    # @param separator [String]
    # @return [String, nil]
    # @api public
    def self.excerpt(text, phrase, radius = 100, omission = "...", separator = "")
      s = text.to_s
      want = TextHelper.ascii_down(phrase.to_s)
      at = TextHelper.ascii_down(s).index(want)
      return nil if at.nil? || want.empty?

      found = s.byteslice(TextHelper.byte_at(s, at), want.bytesize).to_s
      unless separator.empty?
        s.split(separator).each do |piece|
          if TextHelper.ascii_down(piece).include?(want)
            found = piece
            break
          end
        end
      end
      TextHelper.excerpt_around(s, found, radius, omission, separator)
    end

    # {.excerpt} of what a Regexp finds.
    # @return [String, nil]
    # @api private
    def self.excerpt_pattern(text, pattern, radius, omission, separator)
      match = pattern.match(text)
      return nil if match.nil?

      found = "#{match[0]}"
      unless separator.empty?
        text.split(separator).each do |piece|
          if pattern.match?(piece)
            found = piece
            break
          end
        end
      end
      TextHelper.excerpt_around(text, found, radius, omission, separator)
    end

    # The excerpt around the first `found` in s.
    # @api private
    def self.excerpt_around(s, found, radius, omission, separator)
      cut = s.index(found)
      first = cut.nil? ? "" : s[0, cut].to_s
      second = cut.nil? ? "" : s[(cut + found.length)..].to_s
      prefix, first_part = TextHelper.excerpt_part(true, first, separator, radius, omission)
      postfix, second_part = TextHelper.excerpt_part(false, second, separator, radius, omission)
      before = first_part.empty? ? "" : separator
      after = second_part.empty? ? "" : separator
      affix = "#{first_part}#{before}#{found}#{after}#{second_part}".strip
      "#{prefix}#{affix}#{postfix}"
    end

    # One side of excerpt: [omission or "", the kept pieces joined].
    # @api private
    def self.excerpt_part(first, part, separator, radius, omission)
      pieces = separator.empty? ? part.chars : part.split(separator)
      kept = Array.new(0) { "" }
      pieces.each { |p| kept << p unless p.empty? }
      affix = kept.size > radius ? omission : ""
      kept = first ? kept.last(radius) : kept.first(radius)
      [affix, kept.join(separator)]
    end

    # Rails' word_wrap: each line longer than line_width broken at the last
    # blank that fits (a longer word kept whole), with break_sequence between
    # the lines in place of a new line.
    # @param text [String]
    # @param line_width [Integer]
    # @param break_sequence [String]
    # @return [String]
    # @api public
    def self.word_wrap(text, line_width = 80, break_sequence = "\n")
      # gsub(/(.{1,w})(?:[^\S\n]+\n?|\n*\Z|\n)|\n/, "\\1#{break_sequence}") by
      # hand, without the break at the end.
      chars = text.to_s.chars
      n = chars.size
      return "" if n == 0

      out = +""
      pos = 0
      while pos < n
        if chars[pos] == "\n"
          out << break_sequence
          pos += 1
          next
        end
        len = 0
        len += 1 while len < line_width && pos + len < n && chars[pos + len] != "\n"
        stop = -1
        while len >= 1 && stop < 0
          stop = TextHelper.line_end(chars, pos + len)
          len -= 1 if stop < 0
        end
        if stop < 0
          out << chars[pos]
          pos += 1
        else
          out << chars[pos, len].join << break_sequence
          pos = stop
        end
      end
      out.delete_suffix(break_sequence)
    end

    # Where the next line begins when one may end before `at`: behind the
    # blanks there and one new line, behind the new lines that end the text,
    # or behind one new line. -1 in a word.
    # @api private
    def self.line_end(chars, at)
      n = chars.size
      return n if at == n

      stop = at
      stop += 1 while stop < n && TextHelper.blank_char?(chars[stop])
      if stop > at
        stop += 1 if stop < n && chars[stop] == "\n"
        return stop
      end
      return -1 unless chars[at] == "\n"

      stop += 1 while stop < n && chars[stop] == "\n"
      stop == n ? n : at + 1
    end

    # @api private
    def self.blank_char?(c)
      c == " " || c == "\t" || c == "\r" || c == "\f" || c == "\v"
    end

    # Text for between the quotes of a String of JavaScript, in a `<script>`
    # too: the quotes, a backslash, a backtick, `$` and a new line escaped,
    # `</` written `<\/`, and U+2028 and U+2029, which end a line of older
    # JavaScript, as `&#x2028;` and `&#x2029;`: Rails' escape_javascript.
    # @param value [String]
    # @return [String]
    # @api public
    def self.escape_javascript(value)
      s = value.to_s
      out = +""
      n = s.bytesize
      i = 0
      start = 0
      while i < n
        b = s.getbyte(i)
        size = 1
        text = ""
        case b
        when 92 then text = "\\\\"
        when 34 then text = "\\\""
        when 39 then text = "\\'"
        when 96 then text = "\\`"
        when 36 then text = "\\$"
        when 10 then text = "\\n"
        when 13
          text = "\\n"
          size = 2 if s.getbyte(i + 1) == 10
        when 60
          if s.getbyte(i + 1) == 47
            text = "<\\/"
            size = 2
          end
        when 226
          if s.getbyte(i + 1) == 128 && (s.getbyte(i + 2) == 168 || s.getbyte(i + 2) == 169)
            text = s.getbyte(i + 2) == 168 ? "&#x2028;" : "&#x2029;"
            size = 3
          end
        end
        unless text.empty?
          out << s.byteslice(start, i - start) if i > start
          out << text
          start = i + size
        end
        i += size
      end
      out << s.byteslice(start, n - start) if n > start
      out
    end

    # The value percent-encoded as ERB::Util.url_encode does: everything
    # but ASCII letters, digits and `-._~`.
    # @param value [String]
    # @return [String]
    # @api public
    def self.url_encode(value)
      s = value.to_s
      out = +""
      hex = "0123456789ABCDEF"
      n = s.bytesize
      i = 0
      while i < n
        b = s.getbyte(i)
        unreserved = b == 45 || b == 46 || b == 95 || b == 126
        if (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || unreserved
          out << s.byteslice(i, 1)
        else
          out << "%" << hex[b >> 4] << hex[b & 15]
        end
        i += 1
      end
      out
    end

    # The byte offset of character index `at` in s.
    # @api private
    def self.byte_at(s, at)
      s[0, at].to_s.bytesize
    end

    # s with ASCII letters lowercased, other bytes as they are (so byte
    # offsets match s's).
    # @api private
    def self.ascii_down(s)
      text = s.to_s
      out = +""
      n = text.bytesize
      i = 0
      while i < n
        b = text.getbyte(i)
        out << (b >= 65 && b <= 90 ? (b + 32).chr : text.byteslice(i, 1))
        i += 1
      end
      out.force_encoding(text.encoding)
    end

    # @api private
    def self.space?(b)
      b == 32 || b == 9 || b == 10 || b == 12 || b == 13
    end

    # @api private
    def self.name_byte?(b)
      (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || (b >= 48 && b <= 57) || b == 45 || b == 58 || b == 95
    end

    # The byte after the `>` that ends the tag whose name starts at i
    # (quoted attribute values may hold `>`); n when there is none.
    # @api private
    def self.tag_end(s, i)
      n = s.bytesize
      quote = 0
      while i < n
        b = s.getbyte(i)
        if quote != 0
          quote = 0 if b == quote
        elsif b == 34 || b == 39
          quote = b
        elsif b == 62
          return i + 1
        end
        i += 1
      end
      n
    end

    # The sanitizer's one pass. tags / attributes: allowed; drop: elements
    # left out with their content.
    # @api private
    def self.scan(s, tags, attributes, drop)
      out = +""
      open = Array.new(0) { "" }
      counts = { "" => 0 }
      n = s.bytesize
      i = 0
      while i < n
        b = s.getbyte(i)
        if b == 60
          i = TextHelper.markup(s, i, out, open, counts, tags, attributes, drop)
        elsif b == 62
          out << "&gt;"
          i += 1
        elsif b == 38
          out << (TextHelper.reference?(s, i) ? "&" : "&amp;")
          i += 1
        else
          out << s.byteslice(i, 1)
          i += 1
        end
      end
      k = open.size - 1
      while k >= 0
        out << "</" << open[k] << ">"
        k -= 1
      end
      out.force_encoding(s.encoding)
    end

    # Handles the `<` at i; answers where scanning goes on.
    # @api private
    def self.markup(s, i, out, open, counts, tags, attributes, drop)
      n = s.bytesize
      nb = s.getbyte(i + 1)
      if nb == 33
        if s.byteslice(i, 4) == "<!--"
          stop = TextHelper.byte_find(s, "-->", i + 4)
          return stop < 0 ? n : stop + 3
        end
        return TextHelper.tag_end(s, i + 2)
      end
      return TextHelper.tag_end(s, i + 2) if nb == 63
      if nb == 47
        c = s.getbyte(i + 2)
        if !c.nil? && TextHelper.letter?(c)
          name, at = TextHelper.read_name(s, i + 2)
          stop = TextHelper.tag_end(s, at)
          TextHelper.close_tag(name, out, open, counts) if tags.include?(name)
          return stop
        end
        out << "&lt;"
        return i + 1
      end
      if nb.nil? || !TextHelper.letter?(nb)
        out << "&lt;"
        return i + 1
      end
      name, at = TextHelper.read_name(s, i + 1)
      return TextHelper.skip_element(s, name, at) if drop.include?(name)

      allowed = tags.include?(name)
      tag = +""
      tag << "<" << name if allowed
      seen = Array.new(0) { "" }
      self_closing = false
      while at < n
        b = s.getbyte(at)
        if TextHelper.space?(b)
          at += 1
        elsif b == 62
          at += 1
          break
        elsif b == 47
          self_closing = true if s.getbyte(at + 1) == 62
          at += 1
        elsif b == 34 || b == 39 || b == 61
          at += 1
        else
          attr, at = TextHelper.read_name(s, at)
          if attr.empty?
            at += 1
            next
          end
          at += 1 while at < n && TextHelper.space?(s.getbyte(at))
          value = ""
          has_value = false
          if s.getbyte(at) == 61
            at += 1
            at += 1 while at < n && TextHelper.space?(s.getbyte(at))
            value, at = TextHelper.read_value(s, at)
            has_value = true
          end
          if allowed && attributes.include?(attr) && !seen.include?(attr)
            seen << attr
            if attr == "style"
              tag << " style=\"" << TextHelper.safe_style(value) << "\""
            elsif !URL_ATTRIBUTES.include?(attr) || TextHelper.safe_url?(value)
              tag << " " << attr
              tag << "=\"" << TextHelper.attr_escape(value) << "\"" if has_value
            end
          end
        end
      end
      if allowed
        tag << ">"
        out << tag
        unless self_closing || VOID_TAGS.include?(name)
          open << name
          counts[name] = counts[name].to_i + 1
        end
      end
      at
    end

    # @api private
    def self.letter?(b)
      (b >= 97 && b <= 122) || (b >= 65 && b <= 90)
    end

    # [name downcased, the byte after it].
    # @api private
    def self.read_name(s, i)
      n = s.bytesize
      start = i
      i += 1 while i < n && TextHelper.name_byte?(s.getbyte(i))
      [s.byteslice(start, i - start).to_s.downcase, i]
    end

    # [the attribute value as written, the byte after it].
    # @api private
    def self.read_value(s, i)
      n = s.bytesize
      q = s.getbyte(i)
      if q == 34 || q == 39
        stop = i + 1
        stop += 1 while stop < n && s.getbyte(stop) != q
        value = s.byteslice(i + 1, stop - i - 1).to_s
        return [value, stop < n ? stop + 1 : n]
      end
      stop = i
      stop += 1 while stop < n && !TextHelper.space?(s.getbyte(stop)) && s.getbyte(stop) != 62
      [s.byteslice(i, stop - i).to_s, stop]
    end

    # Pops open elements down to the last `name`, closing each; nothing
    # when name is not open. counts: how many of each name are open, so that
    # an end tag without a start costs no walk over them.
    # @api private
    def self.close_tag(name, out, open, counts)
      return nil if counts[name].to_i == 0

      while !open.empty?
        top = "#{open.pop}"
        counts[top] = counts[top].to_i - 1
        out << "</" << top << ">"
        break if top == name
      end
      nil
    end

    # The byte after the end tag of the element `name` whose start tag's
    # name ends at `at` (case ignored); the end of s when it is not closed.
    # @api private
    def self.skip_element(s, name, at)
      start_end = TextHelper.tag_end(s, at)
      stop = TextHelper.find_end_tag(s, name, start_end)
      return s.bytesize if stop < 0

      TextHelper.tag_end(s, stop + 2)
    end

    # The byte offset of the first `</name` in s at or after byte `from`, in any
    # case of its letters; -1 for none. Nothing is copied: a text may have as
    # many elements as it has room for.
    # @param name [String] in lower case
    # @api private
    def self.find_end_tag(s, name, from)
      size = name.bytesize
      last = s.bytesize - size - 2
      i = from
      while i <= last
        if s.getbyte(i) == 60 && s.getbyte(i + 1) == 47
          k = 0
          while k < size
            b = s.getbyte(i + 2 + k).to_i
            b += 32 if b >= 65 && b <= 90
            break if b != name.getbyte(k)

            k += 1
          end
          return i if k == size
        end
        i += 1
      end
      -1
    end

    # The byte offset of the first `needle` in s at or after byte `from`;
    # -1 for none.
    # @api private
    def self.byte_find(s, needle, from)
      len = needle.bytesize
      last = s.bytesize - len
      i = from
      while i <= last
        return i if s.getbyte(i) == needle.getbyte(0) && s.byteslice(i, len) == needle
        i += 1
      end
      -1
    end

    # Whether the `&` at i starts a character reference (`&name;`, `&#9;`,
    # `&#x9;`).
    # @api private
    def self.reference?(s, i)
      n = s.bytesize
      j = i + 1
      if s.getbyte(j) == 35
        j += 1
        hex = s.getbyte(j) == 120 || s.getbyte(j) == 88
        j += 1 if hex
        start = j
        while j < n
          b = s.getbyte(j)
          digit = (b >= 48 && b <= 57) || (hex && ((b >= 97 && b <= 102) || (b >= 65 && b <= 70)))
          break unless digit

          j += 1
        end
        return j > start && s.getbyte(j) == 59
      end
      start = j
      j += 1 while j < n && TextHelper.letter?(s.getbyte(j))
      j > start && s.getbyte(j) == 59
    end

    # An attribute value as written, its `"`, `<` and `>` escaped and a `&`
    # that starts no reference escaped.
    # @api private
    def self.attr_escape(value)
      out = +""
      n = value.bytesize
      i = 0
      while i < n
        b = value.getbyte(i)
        if b == 34
          out << "&quot;"
        elsif b == 60
          out << "&lt;"
        elsif b == 62
          out << "&gt;"
        elsif b == 38
          out << (TextHelper.reference?(value, i) ? "&" : "&amp;")
        else
          out << value.byteslice(i, 1)
        end
        i += 1
      end
      out.force_encoding(value.encoding)
    end

    # What stays of a `style`, as the value of the attribute.
    # @api private
    def self.safe_style(value)
      css = TextHelper.without_references(value)
      TextHelper.attr_escape(StyleScrubber.scrub(css).gsub("&", "&amp;"))
    end

    # The value with the references decoded that {.reference_code} knows; the
    # others are text.
    # @api private
    def self.without_references(value)
      return value unless value.include?("&")

      out = +""
      n = value.bytesize
      i = 0
      start = 0
      while i < n
        if value.getbyte(i) == 38
          code, stop = TextHelper.reference_code(value, i)
          if stop > i
            out << value.byteslice(start, i - start)
            out << TextHelper.character(code)
            i = stop
            start = i
            next
          end
        end
        i += 1
      end
      out << value.byteslice(start, n - start)
      out.force_encoding(value.encoding)
    end

    # The character of a code point, U+FFFD for what is none.
    # @api private
    def self.character(code)
      code = 0xFFFD if code == 0 || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)
      [code].pack("U")
    end

    # Whether a URL attribute's value is relative or names an allowed
    # scheme, read after decoding character references and dropping
    # blanks and control characters (`java&#x09;script:`, ` javascript:`).
    # @api private
    def self.safe_url?(value)
      plain = TextHelper.ascii_down(TextHelper.url_bytes(value))
      n = plain.bytesize
      i = 0
      while i < n
        b = plain.getbyte(i)
        return URL_SCHEMES.include?(plain.byteslice(0, i).to_s) if b == 58
        return true if b == 47 || b == 63 || b == 35

        i += 1
      end
      true
    end

    # The value's ASCII bytes with references decoded (a non-ASCII one as
    # `?`) and bytes up to space dropped.
    # @api private
    def self.url_bytes(value)
      out = +""
      n = value.bytesize
      i = 0
      while i < n
        b = value.getbyte(i)
        if b == 38
          code, stop = TextHelper.reference_code(value, i)
          if stop > i
            out << (code > 32 && code < 127 ? code.chr : (code > 127 ? "?" : ""))
            i = stop
            next
          end
        end
        out << value.byteslice(i, 1) if b > 32
        i += 1
      end
      out
    end

    # Named references a URL check must see through.
    NAMED = { "colon" => 58, "tab" => 9, "newline" => 10, "amp" => 38, "lt" => 60, "gt" => 62,
              "quot" => 34, "apos" => 39, "sol" => 47, "num" => 35, "quest" => 63, "lpar" => 40,
              "rpar" => 41, "period" => 46, "semi" => 59 }.freeze

    # [code point, byte after] of the reference at i (the `;` optional, as
    # browsers read one); [0, i] when there is none.
    # @api private
    def self.reference_code(s, i)
      n = s.bytesize
      j = i + 1
      if s.getbyte(j) == 35
        j += 1
        hex = s.getbyte(j) == 120 || s.getbyte(j) == 88
        j += 1 if hex
        start = j
        code = 0
        while j < n
          b = s.getbyte(j)
          if b >= 48 && b <= 57
            code = code * (hex ? 16 : 10) + (b - 48)
          elsif hex && b >= 97 && b <= 102
            code = code * 16 + (b - 87)
          elsif hex && b >= 65 && b <= 70
            code = code * 16 + (b - 55)
          else
            break
          end
          code = 1_114_112 if code > 1_114_111
          j += 1
        end
        return [0, i] if j == start

        j += 1 if s.getbyte(j) == 59
        return [code, j]
      end
      start = j
      j += 1 while j < n && TextHelper.letter?(s.getbyte(j))
      name = s.byteslice(start, j - start).to_s.downcase
      code = NAMED[name]
      return [0, i] if code.nil?

      j += 1 if s.getbyte(j) == 59
      [code, j]
    end
  end

  # One named `cycle` of a render: its values and the next position.
  # @api private
  class TextCycle
    attr_reader :cycle_values

    # marked: which of the values are HTML already.
    def initialize(values, marked = Array.new(0) { false })
      @cycle_values = values
      @marked = marked
      @index = 0
      @current = nil
    end

    # The next value, wrapping around.
    def next_value
      v = @cycle_values[@index]
      @index = (@index + 1) % @cycle_values.size
      @current = v
      v
    end

    # The value answered last; nil before the first and after reset.
    def current_value = @current

    # Whether the value answered last is HTML.
    def marked?
      at = (@index - 1) % @cycle_values.size
      at < @marked.size && @marked[at]
    end

    def restart
      @index = 0
      @current = nil
      nil
    end
  end
end
