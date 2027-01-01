require "cybertrain/inflector_words"
require "cybertrain/truncate_bytes"

# What a String answers as Active Support's does. The inflections are Rails'
# default English ones (cybertrain/generator/inflector).
class String
  # The String without white space at its ends and with one space for every run
  # of it within: `<<~SQL.squish` is one line.
  # @return [String]
  # @api public
  def squish
    spaced = gsub(/[[:space:]]+/, " ")
    spaced.strip
  end

  # {#squish} in place.
  # @return [self]
  # @api public
  def squish! = replace(squish)

  # At most `length` characters, `omission` included: `title.truncate(20)`.
  # With `separator:` (a String or a Regexp) the cut is at the last one that
  # fits, so that `truncate(20, separator: " ")` ends with a whole word.
  # @param length [Integer]
  # @param omission [String] what a cut String ends with
  # @param separator [String, Regexp, nil]
  # @return [String]
  # @api public
  def truncate(length, omission: "...", separator: nil)
    return dup if size <= length

    room = length - omission.size
    return omission.dup if room <= 0

    stop = separator.nil? ? room : (rindex(separator, room) || room)
    "#{self[0, stop]}#{omission}"
  end

  # The first `count` words, and `omission` when there are more.
  # @param count [Integer]
  # @param omission [String]
  # @param separator [String, nil] what is between two words; white space
  #   by default
  # @return [String]
  # @api public
  def truncate_words(count, omission: "...", separator: nil)
    # The end of the last word kept, looked for one word after another.
    at = 0
    kept = 0
    while kept < count
      # A word has a character at least.
      found = separator.nil? ? index(/\s+/, at + 1) : index(separator, at + 1)
      return dup if found.nil?

      kept += 1
      return "#{self[0, found]}#{omission}" if kept == count

      at = separator.nil? ? found + self[found, size].to_s[/\A\s+/].to_s.size : found + separator.size
    end
    dup
  end

  # @return [String] "post" → "posts"; the same String when `count` is 1
  # @api public
  def pluralize(count = nil) = count == 1 ? dup : Cybertrain::Inflector.pluralize(self)

  # @return [String] "posts" → "post"
  # @api public
  def singularize = Cybertrain::Inflector.singularize(self)

  # @param first_letter [Symbol] `:lower` for "blogPost"
  # @return [String] "blog_post" → "BlogPost"
  # @raise [ArgumentError] for any other `first_letter` than :upper and :lower
  # @api public
  def camelize(first_letter = :upper)
    case first_letter
    when :upper then Cybertrain::Inflector.camelize(self)
    when :lower then Cybertrain::Inflector.camelize_lower(self)
    else raise ArgumentError, "Invalid option, use either :upper or :lower."
    end
  end

  # @return [String] {#camelize}
  # @api public
  def camelcase(first_letter = :upper) = camelize(first_letter)

  # @return [String] "BlogPost" → "blog_post"
  # @api public
  def underscore = Cybertrain::Inflector.underscore(self)

  # @return [String] "blog_post" → "blog-post"
  # @api public
  def dasherize = tr("_", "-")

  # @return [String] "Admin::Post" → "Post"
  # @api public
  def demodulize = Cybertrain::Inflector.demodulize(self)

  # @return [String] "Admin::Post" → "Admin"
  # @api public
  def deconstantize = Cybertrain::Inflector.deconstantize(self)

  # @return [String] "BlogPost" → "blog_posts"
  # @api public
  def tableize
    name = Cybertrain::Inflector.underscore(self)
    Cybertrain::Inflector.pluralize(name)
  end

  # @return [String] "blog_posts" → "BlogPost"
  # @api public
  def classify = Cybertrain::Inflector.classify(self)

  # @return [String] "author_id" → "Author", "published_at" → "Published at"
  # @api public
  def humanize(capitalize: true, keep_id_suffix: false)
    Cybertrain::Inflector.humanize(self, capitalize, keep_id_suffix)
  end

  # @return [String] "the last_stand" → "The Last Stand"
  # @api public
  def titleize(keep_id_suffix: false) = Cybertrain::Inflector.titleize(self, keep_id_suffix)

  # @return [String] {#titleize}
  # @api public
  def titlecase(keep_id_suffix: false) = titleize(keep_id_suffix: keep_id_suffix)

  # The String for a URL: "Crème Brûlée!" → "creme-brulee". Letters with no
  # ASCII form go, so Japanese text comes back empty, as in Rails.
  # @param separator [String, nil] what stands for every other character
  # @param preserve_case [Boolean]
  # @return [String]
  # @api public
  def parameterize(separator: "-", preserve_case: false)
    Cybertrain::Inflector.parameterize(self, separator, preserve_case)
  end

  # @return [String] with the first letter in upper case, the rest as it is
  # @api public
  def upcase_first = Cybertrain::Inflector.upcase_first(self)

  # @return [String] with the first letter in lower case, the rest as it is
  # @api public
  def downcase_first = Cybertrain::Inflector.downcase_first(self)

  # @return [Boolean] `start_with?`
  # @api public
  def starts_with?(*beginnings) = beginnings.any? { |text| start_with?(text) }

  # @return [Boolean] `end_with?`
  # @api public
  def ends_with?(*ends) = ends.any? { |text| end_with?(text) }

  # The String without the indentation of its least indented line.
  # @return [String]
  # @api public
  def strip_heredoc
    least = -1
    each_line do |line|
      text = line.lstrip
      next if text.empty?

      indent = line[/\A[ \t]*/].to_s.size
      least = indent if least < 0 || indent < least
    end
    return dup if least <= 0

    out = +""
    each_line { |line| out << (line[0, least].to_s.match?(/\A[ \t]+\z/) ? line[least, line.size].to_s : line) }
    out
  end
end

class Integer
  # @return [String] "st", "nd", "rd" or "th"
  # @api public
  def ordinal = Cybertrain::Inflector.ordinal(self)

  # @return [String] 1 → "1st", 22 → "22nd"
  # @api public
  def ordinalize = "#{self}#{Cybertrain::Inflector.ordinal(self)}"
end
