# Cybertrain::InboundMail -- a received email, parsed (docs/design.md D169):
# the reading half of what Rails gets from the mail gem, for Action Mailbox
# (cybertrain/mailbox) and for any program that reads RFC 5322 messages.
#
#   mail = Cybertrain::InboundMail.parse(File.binread("message.eml"))
#   mail.from          # ["ann@example.com"]
#   mail.to            # ["support@example.com"]
#   mail.subject       # "Re: 注文について" (RFC 2047 words decoded)
#   mail.message_id    # "abc@example.com" (no angle brackets)
#   mail.text_part.decoded   # the text/plain part, transfer encoding undone
#   mail.html_part.decoded
#   mail.attachments.each { |a| a.filename; a.mime_type; a.decoded }
#
# What is parsed: header fields (unfolded; names matched without case),
# address lists (the addr-spec of each mailbox, groups flattened), RFC 2047
# encoded words (B and Q) and RFC 2231 parameters (filename*=), MIME
# multipart bodies to any depth up to MAX_DEPTH, base64 and
# quoted-printable. Text is UTF-8: a UTF-8 or US-ASCII part is checked
# (invalid bytes become U+FFFD); ISO-8859-1, windows-1252, ISO-2022-JP,
# Shift_JIS (read as Windows-31J) and EUC-JP are converted, the Japanese
# ones through the table in inbound_mail/jis_table.rb (Spinel has no
# String#encode for them; D181), a byte sequence the charset does not
# define becoming U+FFFD; any other charset (GB2312, EUC-KR, ...) is kept
# as its bytes, flagged by Part#converted? = false.
#
# Every bound is explicit, since the bytes come from anyone who can send
# mail: MAX_BYTES of message, MAX_PARTS parts, MAX_DEPTH nesting, and
# MAX_HEADER_BYTES of header block per part. A message past a bound raises
# InboundMail::TooLarge; nothing else raises: malformed input is read as
# well as it can be (a missing boundary leaves the body one part).
require "base64"
require "cybertrain/inbound_mail/jis_table"

module Cybertrain
  # See the file comment.
  # @api public
  class InboundMail
    MAX_BYTES = 26_214_400
    MAX_PARTS = 256
    MAX_DEPTH = 16
    MAX_HEADER_BYTES = 262_144

    # Raised by {InboundMail.parse} for a message past a bound.
    # @api public
    class TooLarge < StandardError
    end

    # One MIME entity: the message itself or one of its parts.
    # @api public
    class Part
      # @return [Array<Array<String>>] [[name, raw value], ...] in order
      attr_reader :fields
      # @return [String] the raw body (transfer encoding not undone)
      attr_reader :raw_body
      # @return [Array<InboundMail::Part>] a multipart's parts
      attr_reader :parts

      def initialize(fields, raw_body)
        @fields = fields
        @raw_body = raw_body
        @parts = Array.new(0) { self }
      end

      # @api private
      def assign_parts__mail(parts)
        @parts = parts
        nil
      end

      # The empty part (what text_part answers when there is none).
      # @api private
      def self.blank = Part.new(Array.new(0) { Array.new(0) { "" } }, "")

      # A typed empty Array of parts.
      # @api private
      def self.none = Array.new(0) { Part.blank }

      # The first field named `name` (any case), "" when there is none;
      # encoded words decoded.
      # @param name [String]
      # @return [String]
      def header(name)
        raw = raw_header(name)
        raw.empty? ? "" : InboundMail.decode_words(raw)
      end

      # The first field named `name` as received.
      # @param name [String]
      # @return [String]
      def raw_header(name)
        want = name.downcase
        @fields.each { |f| return f[1] if f[0].downcase == want }
        ""
      end

      # Every field named `name`, as received.
      # @param name [String]
      # @return [Array<String>]
      def raw_headers(name)
        want = name.downcase
        out = Array.new(0) { "" }
        @fields.each { |f| out << f[1] if f[0].downcase == want }
        out
      end

      # The media type, lower case ("text/plain" when none is given, as
      # RFC 2045 says).
      # @return [String]
      def mime_type
        raw = raw_header("Content-Type")
        return "text/plain" if raw.empty?

        semi = raw.index(";")
        t = (semi.nil? ? raw : raw[0, semi]).strip.downcase
        t.include?("/") ? t : "text/plain"
      end

      # A Content-Type parameter ("" when absent).
      # @param name [String]
      # @return [String]
      def type_param(name) = InboundMail.param(raw_header("Content-Type"), name)

      # @return [String] the charset, lower case ("" when none)
      def charset = type_param("charset").downcase

      # @return [Boolean]
      def multipart? = mime_type.start_with?("multipart/")

      # The file name: Content-Disposition's filename, else Content-Type's
      # name ("" for neither).
      # @return [String]
      def filename
        name = InboundMail.param(raw_header("Content-Disposition"), "filename")
        name = type_param("name") if name.empty?
        InboundMail.decode_words(name)
      end

      # Whether the part is an attachment: Content-Disposition attachment,
      # or inline with a file name, or a non-text part with a file name.
      # @return [Boolean]
      def attachment?
        return false if multipart?

        disposition = raw_header("Content-Disposition").strip.downcase
        return true if disposition.start_with?("attachment")
        return false if filename.empty?

        disposition.start_with?("inline") || !mime_type.start_with?("text/")
      end

      # The body with its transfer encoding undone: bytes for a non-text
      # part, UTF-8 text for a text part (see the file comment).
      # @return [String]
      def decoded
        bytes = InboundMail.transfer_decode(@raw_body, raw_header("Content-Transfer-Encoding"))
        return bytes unless mime_type.start_with?("text/")

        InboundMail.to_utf8(bytes, charset)
      end

      # Whether {#decoded} is UTF-8 converted from the part's charset
      # (false for a charset kept as bytes).
      # @return [Boolean]
      def converted? = InboundMail.known_charset?(charset)

      # The first part (depth first) of `type` that is not an attachment.
      # @param type [String]
      # @return [InboundMail::Part] Part.blank when there is none
      def first_of(type)
        unless multipart?
          return self if mime_type == type && !attachment?

          return Part.blank
        end
        @parts.each do |p|
          found = p.first_of(type)
          return found unless found.blank?
        end
        Part.blank
      end

      # @return [Boolean] whether this is the empty part
      def blank? = @fields.empty? && @raw_body.empty? && @parts.empty?

      # Every attachment, depth first.
      # @return [Array<InboundMail::Part>]
      def attachments
        out = Part.none
        collect_attachments(out)
        out
      end

      # @api private
      def collect_attachments(out)
        if multipart?
          @parts.each { |p| p.collect_attachments(out) }
        elsif attachment?
          out << self
        end
        nil
      end
    end

    # @return [String] the message as received
    attr_reader :source
    # @return [InboundMail::Part] the top-level entity
    attr_reader :root

    def initialize(source, root)
      @source = source
      @root = root
    end

    # Parses a message.
    # @param source [String] the message's bytes (CRLF or LF line ends)
    # @return [InboundMail]
    # @raise [InboundMail::TooLarge]
    def self.parse(source)
      bytes = source.b
      raise TooLarge, "the message is over #{MAX_BYTES} bytes" if bytes.bytesize > MAX_BYTES

      count = [0]
      InboundMail.new(bytes, InboundMail.parse_part(bytes, 0, count))
    end

    # @return [String] a field, encoded words decoded
    def header(name) = @root.header(name)

    # @return [String]
    def subject = @root.header("Subject")

    # @return [Array<String>] the From addresses
    def from = InboundMail.addresses(@root.raw_header("From"))
    # @return [Array<String>]
    def to = InboundMail.addresses_of(@root.raw_headers("To"))
    # @return [Array<String>]
    def cc = InboundMail.addresses_of(@root.raw_headers("Cc"))
    # @return [Array<String>]
    def bcc = InboundMail.addresses_of(@root.raw_headers("Bcc"))
    # @return [Array<String>]
    def reply_to = InboundMail.addresses(@root.raw_header("Reply-To"))

    # Every address the message was sent to, as Action Mailbox routes on:
    # To, Cc, Bcc, X-Original-To and Delivered-To, in that order, once each.
    # @return [Array<String>]
    def recipients
      out = Array.new(0) { "" }
      ["To", "Cc", "Bcc", "X-Original-To", "Delivered-To"].each do |name|
        InboundMail.addresses_of(@root.raw_headers(name)).each { |a| out << a unless out.include?(a) }
      end
      out
    end

    # @return [String] Message-ID without its angle brackets ("" for none)
    def message_id = InboundMail.strip_angles(@root.raw_header("Message-ID"))
    # @return [String]
    def in_reply_to = InboundMail.strip_angles(@root.raw_header("In-Reply-To"))
    # @return [String] the Date field as received
    def date = @root.raw_header("Date").strip

    # @return [Boolean]
    def multipart? = @root.multipart?
    # @return [String]
    def mime_type = @root.mime_type
    # @return [InboundMail::Part] the first text/plain part (Part.blank for none)
    def text_part = @root.first_of("text/plain")
    # @return [InboundMail::Part]
    def html_part = @root.first_of("text/html")
    # @return [Array<InboundMail::Part>]
    def attachments = @root.attachments

    # The body as text: the text part of a multipart message, else the
    # message's own body.
    # @return [String]
    def decoded
      return text_part.decoded if multipart?

      @root.decoded
    end

    # ---- parsing ------------------------------------------------------------

    # @api private
    def self.parse_part(bytes, depth, count)
      count[0] += 1
      raise TooLarge, "the message has over #{MAX_PARTS} parts" if count[0] > MAX_PARTS
      raise TooLarge, "the message nests over #{MAX_DEPTH} levels" if depth > MAX_DEPTH

      split = InboundMail.head_end(bytes)
      head = split[0] < 0 ? bytes : bytes[0, split[0]]
      body = split[0] < 0 ? "".b : bytes[split[1], bytes.bytesize - split[1]]
      raise TooLarge, "a header block is over #{MAX_HEADER_BYTES} bytes" if head.bytesize > MAX_HEADER_BYTES

      fields = InboundMail.parse_fields(head)
      part = Part.new(fields, body)
      return part unless part.multipart?

      boundary = part.type_param("boundary")
      return part if boundary.empty?

      parts = Part.none
      InboundMail.split_multipart(body, boundary).each do |piece|
        parts << InboundMail.parse_part(piece, depth + 1, count)
      end
      part.assign_parts__mail(parts)
      part
    end

    # [end of the header block, start of the body]; [-1, -1] without a
    # blank line (then the whole entity is header).
    # @api private
    def self.head_end(bytes)
      return [0, 2] if bytes.start_with?("\r\n")
      return [0, 1] if bytes.start_with?("\n")

      crlf = bytes.index("\r\n\r\n")
      lf = bytes.index("\n\n")
      return [-1, -1] if crlf.nil? && lf.nil?
      return [lf, lf + 2] if crlf.nil? || (!lf.nil? && lf < crlf)

      [crlf, crlf + 4]
    end

    # The fields of a header block, unfolded.
    # @api private
    def self.parse_fields(head)
      fields = Array.new(0) { Array.new(0) { "" } }
      head.split("\n").each do |line|
        l = line.end_with?("\r") ? line[0, line.bytesize - 1] : line
        next if l.empty?

        if (l.start_with?(" ") || l.start_with?("\t")) && !fields.empty?
          fields[fields.size - 1][1] = "#{fields[fields.size - 1][1]} #{l.strip}"
          next
        end
        colon = l.index(":")
        next if colon.nil? || colon == 0

        fields << [l[0, colon].strip, l[colon + 1, l.bytesize - colon - 1].strip]
      end
      fields
    end

    # The bodies between `--boundary` lines, up to `--boundary--`.
    # @api private
    def self.split_multipart(body, boundary)
      out = Array.new(0) { "" }
      delimiter = "--#{boundary}"
      current = +""
      inside = false
      body.split("\n").each do |line|
        l = line.end_with?("\r") ? line[0, line.bytesize - 1] : line
        if l.start_with?(delimiter)
          rest = l[delimiter.bytesize, l.bytesize - delimiter.bytesize].strip
          if rest.empty? || rest == "--"
            out << InboundMail.chomp_line(current) if inside
            current = +""
            inside = rest.empty?
            break if rest == "--"

            next
          end
        end
        next unless inside

        current << line << "\n"
      end
      out << InboundMail.chomp_line(current) if inside && !current.empty?
      out
    end

    # Drops the line break that belongs to the next delimiter.
    # @api private
    def self.chomp_line(s)
      return s[0, s.bytesize - 2] if s.end_with?("\r\n")
      return s[0, s.bytesize - 1] if s.end_with?("\n")

      s
    end

    # ---- fields -------------------------------------------------------------

    # A parameter of a Content-Type or Content-Disposition value: quoted or
    # not, its name matched without case; `name*` (RFC 2231:
    # charset'lang'percent-encoded) and `name*0*`, `name*1*`... joined.
    # @api private
    def self.param(value, name)
      want = name.downcase
      plain = ""
      extended = +""
      found_extended = false
      InboundMail.param_pairs(value).each do |pair|
        key = pair[0]
        if key == want
          plain = pair[1]
        elsif key == "#{want}*"
          extended = +pair[1]
          found_extended = true
        elsif key.start_with?("#{want}*") && key.length > want.length + 1
          extended << pair[1]
          found_extended = true
        end
      end
      return InboundMail.rfc2231(extended) if found_extended

      plain
    end

    # [[name lower case, value unquoted], ...] of the `; name=value` list
    # after the first item.
    # @api private
    def self.param_pairs(value)
      out = Array.new(0) { Array.new(0) { "" } }
      pieces = Array.new(0) { "" }
      current = +""
      quoted = false
      i = 0
      while i < value.bytesize
        c = value.byteslice(i, 1)
        if c == "\"" && (i == 0 || value.byteslice(i - 1, 1) != "\\")
          quoted = !quoted
        elsif c == ";" && !quoted
          pieces << current
          current = +""
          i += 1
          next
        end
        current << c
        i += 1
      end
      pieces << current
      k = 1
      while k < pieces.size
        piece = pieces[k]
        eq = piece.index("=")
        unless eq.nil?
          v = piece[eq + 1, piece.length - eq - 1].strip
          v = v[1, v.length - 2].gsub("\\\"", "\"") if v.length >= 2 && v.start_with?("\"") && v.end_with?("\"")
          out << [piece[0, eq].strip.downcase, v]
        end
        k += 1
      end
      out
    end

    # `UTF-8''%E6%B3%A8.txt` -> the text (a known charset), else the bytes.
    # @api private
    def self.rfc2231(value)
      first = value.index("'")
      return value if first.nil?

      second = value.index("'", first + 1)
      return value if second.nil?

      charset = value[0, first].downcase
      encoded = value[second + 1, value.length - second - 1]
      InboundMail.to_utf8(InboundMail.percent_decode(encoded), charset)
    end

    # @api private
    def self.percent_decode(s)
      out = "".b
      i = 0
      while i < s.bytesize
        b = s.getbyte(i)
        if b == 37 && i + 2 < s.bytesize && InboundMail.hex_value(s.getbyte(i + 1)) >= 0 &&
           InboundMail.hex_value(s.getbyte(i + 2)) >= 0
          out << (InboundMail.hex_value(s.getbyte(i + 1)) * 16 + InboundMail.hex_value(s.getbyte(i + 2))).chr
          i += 3
        else
          out << b.chr
          i += 1
        end
      end
      out
    end

    # The addr-specs of an address list: `"Ann" <ann@x>, bob@y, Team: c@z;`
    # -> ["ann@x", "bob@y", "c@z"]. Comments and display names dropped.
    # @api private
    def self.addresses(value)
      out = Array.new(0) { "" }
      InboundMail.split_addresses(value).each do |item|
        s = item.strip
        colon = s.index(":")
        lt = s.index("<")
        s = s[colon + 1, s.length - colon - 1].strip if !colon.nil? && (lt.nil? || colon < lt) && !s.include?("@\"")
        s = s[0, s.length - 1].strip if s.end_with?(";")
        lt = s.rindex("<")
        gt = s.rindex(">")
        if !lt.nil? && !gt.nil? && gt > lt
          s = s[lt + 1, gt - lt - 1].strip
        else
          s = InboundMail.drop_comments(s).strip
        end
        out << s if s.include?("@")
      end
      out
    end

    # @api private
    def self.addresses_of(values)
      out = Array.new(0) { "" }
      values.each { |v| InboundMail.addresses(v).each { |a| out << a } }
      out
    end

    # An address list split at commas outside quotes, angle brackets and
    # comments.
    # @api private
    def self.split_addresses(value)
      out = Array.new(0) { "" }
      current = +""
      quoted = false
      angle = 0
      paren = 0
      i = 0
      while i < value.bytesize
        c = value.byteslice(i, 1)
        quoted = !quoted if c == "\"" && paren == 0
        unless quoted
          angle += 1 if c == "<"
          angle -= 1 if c == ">" && angle > 0
          paren += 1 if c == "("
          paren -= 1 if c == ")" && paren > 0
        end
        if c == "," && !quoted && angle == 0 && paren == 0
          out << current
          current = +""
        else
          current << c
        end
        i += 1
      end
      out << current
      out
    end

    # @api private
    def self.drop_comments(s)
      out = +""
      depth = 0
      i = 0
      while i < s.bytesize
        c = s.byteslice(i, 1)
        if c == "("
          depth += 1
        elsif c == ")" && depth > 0
          depth -= 1
        elsif depth == 0
          out << c
        end
        i += 1
      end
      out
    end

    # @api private
    def self.strip_angles(value)
      v = value.strip
      v = v[1, v.length - 1] if v.start_with?("<")
      gt = v.index(">")
      v = v[0, gt] unless gt.nil?
      v.strip
    end

    # ---- decoding -----------------------------------------------------------

    # RFC 2047: every `=?charset?B|Q?text?=` decoded; the blanks between two
    # adjacent encoded words dropped.
    # @api private
    def self.decode_words(value)
      return value unless value.include?("=?")

      out = +""
      i = 0
      last_encoded_end = -1
      while i < value.bytesize
        start = value.index("=?", i)
        if start.nil?
          out << value[i, value.bytesize - i]
          break
        end
        word = InboundMail.encoded_word_at(value, start)
        if word[0] < 0
          out << value[i, start + 2 - i]
          i = start + 2
          next
        end
        gap = value[i, start - i]
        out << gap unless last_encoded_end == i && gap.strip.empty?
        out << InboundMail.decode_word(value[start, word[0] - start])
        i = word[0]
        last_encoded_end = i
      end
      out
    end

    # [the end of the encoded word at `start`] or [-1].
    # @api private
    def self.encoded_word_at(value, start)
      q1 = value.index("?", start + 2)
      return [-1] if q1.nil?

      q2 = value.index("?", q1 + 1)
      return [-1] if q2.nil? || q2 != q1 + 2

      close = value.index("?=", q2 + 1)
      return [-1] if close.nil?

      [close + 2]
    end

    # One encoded word, `=?utf-8?B?...?=`.
    # @api private
    def self.decode_word(word)
      inner = word[2, word.length - 4]
      q1 = inner.index("?")
      charset = inner[0, q1].downcase
      star = charset.index("*")
      charset = charset[0, star] unless star.nil?
      encoding = inner[q1 + 1, 1].upcase
      text = inner[q1 + 3, inner.length - q1 - 3]
      bytes = encoding == "B" ? Base64.decode64(text) : InboundMail.q_decode(text.gsub("_", " "))
      InboundMail.to_utf8(bytes, charset)
    end

    # The body with its Content-Transfer-Encoding undone.
    # @api private
    def self.transfer_decode(body, encoding)
      case encoding.strip.downcase
      when "base64" then Base64.decode64(body).b
      when "quoted-printable" then InboundMail.q_decode(body)
      else body.b
      end
    end

    # Quoted-printable: `=XX` bytes, `=` at a line end joins the lines.
    # @api private
    def self.q_decode(s)
      out = "".b
      i = 0
      n = s.bytesize
      while i < n
        b = s.getbyte(i)
        if b == 61
          if i + 1 < n && s.getbyte(i + 1) == 10
            i += 2
            next
          end
          if i + 2 < n && s.getbyte(i + 1) == 13 && s.getbyte(i + 2) == 10
            i += 3
            next
          end
          if i + 2 < n && InboundMail.hex_value(s.getbyte(i + 1)) >= 0 &&
             InboundMail.hex_value(s.getbyte(i + 2)) >= 0
            out << (InboundMail.hex_value(s.getbyte(i + 1)) * 16 + InboundMail.hex_value(s.getbyte(i + 2))).chr
            i += 3
            next
          end
        end
        out << b.chr
        i += 1
      end
      out
    end

    # @api private
    def self.hex_value(b)
      return b - 48 if b >= 48 && b <= 57
      return b - 55 if b >= 65 && b <= 70
      return b - 87 if b >= 97 && b <= 102

      -1
    end

    # @api private
    def self.known_charset?(charset)
      ["", "utf-8", "utf8", "us-ascii", "ascii", "iso-8859-1", "latin1", "windows-1252", "cp1252"].include?(charset) ||
        ISO_2022_JP_NAMES.include?(charset) || SHIFT_JIS_NAMES.include?(charset) || EUC_JP_NAMES.include?(charset)
    end

    # The charset names read with the JIS table (lower case, as #charset).
    ISO_2022_JP_NAMES = %w[iso-2022-jp csiso2022jp iso-2022-jp-ms cp50220 cp50221 cp50222].freeze
    SHIFT_JIS_NAMES = %w[shift_jis shift-jis sjis x-sjis csshiftjis ms_kanji windows-31j cp932 ms932].freeze
    EUC_JP_NAMES = %w[euc-jp x-euc-jp eucjp cseucpkdfmtjapanese eucjp-ms cp51932].freeze

    # windows-1252's 0x80..0x9F (0: none, read as U+FFFD).
    CP1252_HIGH = [0x20AC, 0, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
                   0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0, 0x017D, 0,
                   0, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
                   0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0, 0x017E, 0x0178].freeze

    @jis_cells = Array.new(0) { 0 }

    # JIS_TABLE's cells as code points, decoded at the first use.
    # @api private
    def self.jis_cells
      if @jis_cells.empty?
        raw = Base64.decode64(JIS_TABLE)
        cells = Array.new(0) { 0 }
        i = 0
        while i + 1 < raw.bytesize
          cells << ((raw.getbyte(i) << 8) | raw.getbyte(i + 1))
          i += 2
        end
        @jis_cells = cells
      end
      @jis_cells
    end

    # The character at JIS row and cell (1-based), U+FFFD where none is;
    # sjis: true reads it as Windows-31J does.
    # @api private
    def self.jis_char(row, cell, sjis)
      cells = InboundMail.jis_cells
      index = (row - 1) * 94 + (cell - 1)
      cp = index >= 0 && index < cells.size ? cells[index] : 0
      if sjis
        over = SJIS_OVERRIDES[index]
        cp = over unless over.nil?
      end
      cp.zero? ? "\uFFFD" : cp.chr(Encoding::UTF_8)
    end

    # ISO-2022-JP (RFC 1468, with CP50221's half-width katakana and the
    # Windows-31J cells): the escape sequences switch between ASCII / JIS
    # X 0201 Roman, JIS X 0208 and half-width katakana; JIS X 0212 (ESC $ ( D)
    # reads as U+FFFD.
    # @api private
    def self.iso2022jp_to_utf8(bytes)
      out = +""
      mode = 0 # 0 ASCII, 1 JIS X 0208, 2 katakana, 3 JIS X 0212
      i = 0
      n = bytes.bytesize
      while i < n
        b = bytes.getbyte(i)
        if b == 0x1B
          rest = bytes.byteslice(i + 1, 3) || ""
          if rest.start_with?("(B") || rest.start_with?("(J")
            mode = 0
            i += 3
          elsif rest.start_with?("$@") || rest.start_with?("$B")
            mode = 1
            i += 3
          elsif rest.start_with?("(I")
            mode = 2
            i += 3
          elsif rest.start_with?("$(D")
            mode = 3
            i += 4
          else
            out << "\uFFFD"
            i += 1
          end
        elsif b == 0x0A || b == 0x0D
          out << b.chr
          i += 1
        elsif mode == 0
          out << (b < 0x80 ? b.chr : "\uFFFD")
          i += 1
        elsif mode == 2
          out << (b >= 0x21 && b <= 0x5F ? (0xFF40 + b).chr(Encoding::UTF_8) : "\uFFFD")
          i += 1
        elsif i + 1 < n
          b2 = bytes.getbyte(i + 1)
          ok = b >= 0x21 && b <= 0x7E && b2 >= 0x21 && b2 <= 0x7E
          out << (ok && mode == 1 ? InboundMail.jis_char(b - 0x20, b2 - 0x20, false) : "\uFFFD")
          i += 2
        else
          out << "\uFFFD"
          i += 1
        end
      end
      out
    end

    # Shift_JIS, read as Windows-31J (what mail labelled Shift_JIS is):
    # half-width katakana in 0xA1..0xDF, two-byte characters for lead bytes
    # 0x81..0x9F and 0xE0..0xFC.
    # @api private
    def self.sjis_to_utf8(bytes)
      out = +""
      i = 0
      n = bytes.bytesize
      while i < n
        b = bytes.getbyte(i)
        if b < 0x80
          out << b.chr
          i += 1
        elsif b >= 0xA1 && b <= 0xDF
          out << (0xFEC0 + b).chr(Encoding::UTF_8)
          i += 1
        elsif ((b >= 0x81 && b <= 0x9F) || (b >= 0xE0 && b <= 0xFC)) && i + 1 < n
          t = bytes.getbyte(i + 1)
          if t >= 0x40 && t <= 0xFC && t != 0x7F
            row = (b <= 0x9F ? b - 0x81 : b - 0xC1) * 2 + 1
            cell = 0
            if t >= 0x9F
              row += 1
              cell = t - 0x9E
            else
              cell = t < 0x7F ? t - 0x3F : t - 0x40
            end
            out << InboundMail.jis_char(row, cell, true)
            i += 2
          else
            out << "\uFFFD"
            i += 1
          end
        else
          out << "\uFFFD"
          i += 1
        end
      end
      out
    end

    # EUC-JP: JIS X 0208 in two bytes of 0xA1..0xFE, half-width katakana
    # after 0x8E; JIS X 0212 (after 0x8F) reads as U+FFFD.
    # @api private
    def self.eucjp_to_utf8(bytes)
      out = +""
      i = 0
      n = bytes.bytesize
      while i < n
        b = bytes.getbyte(i)
        b2 = i + 1 < n ? bytes.getbyte(i + 1) : 0
        if b < 0x80
          out << b.chr
          i += 1
        elsif b == 0x8E && b2 >= 0xA1 && b2 <= 0xDF
          out << (0xFEC0 + b2).chr(Encoding::UTF_8)
          i += 2
        elsif b == 0x8F && i + 2 < n
          out << "\uFFFD"
          i += 3
        elsif b >= 0xA1 && b <= 0xFE && b2 >= 0xA1 && b2 <= 0xFE
          out << InboundMail.jis_char(b - 0xA0, b2 - 0xA0, false)
          i += 2
        else
          out << "\uFFFD"
          i += 1
        end
      end
      out
    end

    # Bytes in `charset` as UTF-8 (see the file comment).
    # @api private
    def self.to_utf8(bytes, charset)
      case charset
      when "iso-8859-1", "latin1", "windows-1252", "cp1252"
        windows = charset == "windows-1252" || charset == "cp1252"
        out = +""
        i = 0
        while i < bytes.bytesize
          b = bytes.getbyte(i)
          if b < 128
            out << b.chr
          elsif windows && b < 0xA0
            cp = CP1252_HIGH[b - 0x80]
            out << (cp.zero? ? "\uFFFD" : cp.chr(Encoding::UTF_8))
          else
            out << b.chr(Encoding::UTF_8)
          end
          i += 1
        end
        out
      when "", "utf-8", "utf8", "us-ascii", "ascii"
        text = bytes.dup.force_encoding("UTF-8")
        text.valid_encoding? ? text : text.scrub("\uFFFD")
      else
        if ISO_2022_JP_NAMES.include?(charset)
          InboundMail.iso2022jp_to_utf8(bytes)
        elsif SHIFT_JIS_NAMES.include?(charset)
          InboundMail.sjis_to_utf8(bytes)
        elsif EUC_JP_NAMES.include?(charset)
          InboundMail.eucjp_to_utf8(bytes)
        else
          bytes.b
        end
      end
    end
  end
end
