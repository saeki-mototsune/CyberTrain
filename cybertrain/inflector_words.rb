require "cybertrain/generator/inflector"

# The rest of ActiveSupport::Inflector: texts for people and for URLs, which
# String's `humanize`, `titleize`, `parameterize` and others
# (cybertrain/core_ext/string) and the template helpers share. With Rails'
# defaults: no acronyms, no `inflect.human` rules, English.
module Cybertrain
  module Inflector
    # "author_id" -> "Author", "published_at" -> "Published at".
    def self.humanize(word, capitalize, keep_id_suffix)
      text = word.to_s
      # Each step has its own local: in a threaded program an unnamed result
      # can be collected while the next call reads it (see underscore).
      spaced = text.tr("_", " ")
      spaced = spaced.lstrip
      spaced = spaced.delete_suffix(" id") if !keep_id_suffix && text.end_with?("_id")
      lowered = spaced.downcase
      capitalize ? upcase_first(lowered) : lowered
    end

    # "x-men: the_last stand" -> "X Men: The Last Stand". A letter after an
    # apostrophe or a bracket that follows a word stays small: "Ann's".
    def self.titleize(word, keep_id_suffix)
      words = humanize(underscore(word.to_s), true, keep_id_suffix)
      out = +""
      before = ""
      last = ""
      words.each_char do |ch|
        starts = !last.match?(/[[:alnum:]_]/) && !(last.match?(/['’`()]/) && before.match?(/\w/))
        out << (starts ? ch.capitalize : ch)
        before = last
        last = ch
      end
      out
    end

    # "Donald E. Knuth" -> "donald-e-knuth".
    def self.parameterize(text, separator, preserve_case)
      mark = separator.to_s
      plain = transliterate(text.to_s)
      out = +""
      # Whether the last thing written is a separator: several in a row
      # are one.
      plain.each_char do |ch|
        out << (ch.match?(/[a-zA-Z0-9\-_]/) ? ch : "\n")
      end
      joined = out.gsub(/\n+/, mark)
      joined = trimmed(joined, mark) unless mark.empty?
      preserve_case ? joined : joined.downcase
    end

    # `text` with one `mark` for several in a row and none at its ends.
    def self.trimmed(text, mark)
      double = mark + mark
      found = text
      found = found.gsub(double, mark) while found.include?(double)
      found = found.delete_prefix(mark)
      found.delete_suffix(mark)
    end

    # The text in ASCII letters, as far as ActiveSupport has one for a
    # letter: "Ærøskøbing" -> "AEroskobing"; any other character is `?`.
    def self.transliterate(text)
      out = +""
      text.each_char do |ch|
        if ch.ascii_only?
          out << ch
        elsif ch.ord < 0x300 || ch.ord > 0x36F
          # A combining mark is dropped: the letter before it stays.
          out << ascii_letter(ch)
        end
      end
      out
    end

    # I18n's default approximations.
    def self.ascii_letter(ch)
      case ch
      when "À", "Á", "Â", "Ã", "Ä", "Å", "Ā", "Ă", "Ą" then "A"
      when "Æ" then "AE"
      when "Ç", "Ć", "Ĉ", "Ċ", "Č" then "C"
      when "È", "É", "Ê", "Ë", "Ē", "Ĕ", "Ė", "Ę", "Ě" then "E"
      when "Ì", "Í", "Î", "Ï", "Ĩ", "Ī", "Ĭ", "Į", "İ" then "I"
      when "Ð", "Ď", "Đ" then "D"
      when "Ñ", "Ń", "Ņ", "Ň" then "N"
      when "Ò", "Ó", "Ô", "Õ", "Ö", "Ø", "Ō", "Ŏ", "Ő", "Ǫ", "Ǭ" then "O"
      when "×" then "x"
      when "Ù", "Ú", "Û", "Ü", "Ũ", "Ū", "Ŭ", "Ů", "Ű", "Ų" then "U"
      when "Ý", "Ŷ", "Ÿ" then "Y"
      when "Þ" then "Th"
      when "ß" then "ss"
      when "ẞ" then "SS"
      when "à", "á", "â", "ã", "ä", "å", "ā", "ă", "ą" then "a"
      when "æ" then "ae"
      when "ç", "ć", "ĉ", "ċ", "č" then "c"
      when "è", "é", "ê", "ë", "ē", "ĕ", "ė", "ę", "ě" then "e"
      when "ì", "í", "î", "ï", "ĩ", "ī", "ĭ", "į", "ı" then "i"
      when "ð", "ď", "đ" then "d"
      when "ñ", "ń", "ņ", "ň" then "n"
      when "ò", "ó", "ô", "õ", "ö", "ø", "ō", "ŏ", "ő", "ǫ", "ǭ" then "o"
      when "ù", "ú", "û", "ü", "ũ", "ū", "ŭ", "ů", "ű", "ų" then "u"
      when "ý", "ÿ", "ŷ" then "y"
      when "þ" then "th"
      when "Ĝ", "Ğ", "Ġ", "Ģ" then "G"
      when "ĝ", "ğ", "ġ", "ģ" then "g"
      when "Ĥ", "Ħ" then "H"
      when "ĥ", "ħ" then "h"
      when "Ĳ" then "IJ"
      when "ĳ" then "ij"
      when "Ĵ" then "J"
      when "ĵ" then "j"
      when "Ķ" then "K"
      when "ķ", "ĸ" then "k"
      when "Ĺ", "Ļ", "Ľ", "Ŀ", "Ł" then "L"
      when "ĺ", "ļ", "ľ", "ŀ", "ł" then "l"
      when "ŉ" then "'n"
      when "Ŋ" then "NG"
      when "ŋ" then "ng"
      when "Œ" then "OE"
      when "œ" then "oe"
      when "Ŕ", "Ŗ", "Ř" then "R"
      when "ŕ", "ŗ", "ř" then "r"
      when "Ś", "Ŝ", "Ş", "Š" then "S"
      when "ś", "ŝ", "ş", "š" then "s"
      when "Ţ", "Ť", "Ŧ" then "T"
      when "ţ", "ť", "ŧ" then "t"
      when "Ŵ" then "W"
      when "ŵ" then "w"
      when "Ź", "Ż", "Ž" then "Z"
      when "ź", "ż", "ž" then "z"
      else "?"
      end
    end

    # "Admin::Post" -> "Post".
    def self.demodulize(path)
      at = path.rindex("::")
      at.nil? ? path.dup : path[at + 2, path.size].to_s
    end

    # "Admin::Post" -> "Admin", "Post" -> "".
    def self.deconstantize(path)
      at = path.rindex("::")
      at.nil? ? "" : path[0, at].to_s
    end

    # "admin.blog_posts" -> "BlogPost".
    def self.classify(table_name)
      at = table_name.rindex(".")
      name = at.nil? ? table_name : table_name[at + 1, table_name.size].to_s
      camelize(singularize(name))
    end

    # "blog_post" -> "blogPost".
    def self.camelize_lower(term)
      return camelize(term) unless term.match?(/\A[A-Za-z]/)

      downcase_first(camelize(term))
    end

    def self.upcase_first(text)
      text.empty? ? "" : "#{text[0].to_s.upcase}#{text[1, text.size]}"
    end

    def self.downcase_first(text)
      text.empty? ? "" : "#{text[0].to_s.downcase}#{text[1, text.size]}"
    end

    # 1 -> "st", 2 -> "nd", 3 -> "rd", 11 -> "th".
    def self.ordinal(number)
      last_two = number.abs % 100
      return "th" if last_two >= 11 && last_two <= 13

      case last_two % 10
      when 1 then "st"
      when 2 then "nd"
      when 3 then "rd"
      else "th"
      end
    end
  end
end
