# Turns a message's plain text into HTML for RoomsHelper#format_body:
# everything is escaped first; then http(s) links become <a> elements,
# @mentions become <span class="mention">, and newlines become <br>.
# A mention is "@" and one of the names given (the room's members,
# longest first, compared ignoring case), or else "@" and one word.
# A byte scan, as Spinel has no regular expressions at run time.
module MessageFormat
  def self.html(text, names)
    out = +""
    s = text.to_s
    n = s.bytesize
    i = 0
    while i < n
      if link_at?(s, i)
        j = word_end(s, i)
        url = s.byteslice(i, j - i).to_s
        out << Cybertrain::Html.tag("a", { href: url, rel: "noopener noreferrer nofollow", target: "_blank" }, url).to_s
        i = j
      elsif s.getbyte(i) == 64 && (i == 0 || space?(s.getbyte(i - 1))) && i + 1 < n && !space?(s.getbyte(i + 1))
        j = mention_end(s, i + 1, names)
        out << Cybertrain::Html.tag("span", { class: "mention" }, s.byteslice(i, j - i).to_s).to_s
        i = j
      elsif s.getbyte(i) == 10
        out << "<br>"
        i += 1
      else
        j = i + 1
        j += 1 while j < n && !special?(s, j)
        out << Cybertrain::Html.escape(s.byteslice(i, j - i).to_s)
        i = j
      end
    end
    out
  end

  def self.special?(s, i)
    b = s.getbyte(i)
    b == 10 || b == 64 || (b == 104 && link_at?(s, i))
  end

  def self.link_at?(s, i)
    return false unless i == 0 || space?(s.getbyte(i - 1))

    rest = s.byteslice(i, 8).to_s
    rest.start_with?("https://") || rest.start_with?("http://")
  end

  # Where a mention starting at i (after the "@") ends: after the first
  # of names that the text continues with, followed by a space, the end
  # or punctuation; else at the end of the word.
  def self.mention_end(s, i, names)
    rest = s.byteslice(i, s.bytesize - i).to_s.downcase
    names.each do |name|
      n = name.downcase
      next if n.empty? || !rest.start_with?(n)

      after = i + n.bytesize
      return after if after >= s.bytesize || !word_byte?(s.getbyte(after))
    end
    word_end(s, i)
  end

  def self.word_byte?(b)
    (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b >= 128
  end

  def self.word_end(s, i)
    n = s.bytesize
    j = i
    j += 1 while j < n && !space?(s.getbyte(j))
    j
  end

  def self.space?(b)
    b == 32 || b == 10 || b == 9 || b == 13
  end
end
