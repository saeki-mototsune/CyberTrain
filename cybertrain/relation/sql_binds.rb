require "cybertrain/cast"
require "cybertrain/key"
require "cybertrain/db/base"

module Cybertrain
  # The placeholders of a condition's SQL text (`where("score > :min AND
  # kind IN (:kinds)", min: 3, kinds: ["a", "b"])`, `where("id IN (?)",
  # ids)`), as Rails takes them: each becomes one `?` a value, a list as many
  # as it has values, NULL when it has none. The text itself is the
  # developer's; the values are bound, never written into it.
  # @api private
  module SqlBinds
    # `sql` with one `?` per bind, the binds appended to `out` in the order
    # of the text. `values` is one value per `?`, or one Hash of the
    # `:name`s. A `?` or a `:name` inside quotes or a comment, and `::`, are
    # text. A placeholder without a value and a value without a
    # placeholder raise ArgumentError. Text with SQLite's numbered
    # parameters (`?1`), which name a bind by its place, stays as it is.
    # @param sql [String]
    # @param values [Array<Object>]
    # @param out [Array<Object>] a Cast.empty_binds
    # @return [String]
    def self.expand(sql, values, out)
      text = sql.to_s
      starts = Array.new(0) { 0 }
      stops = Array.new(0) { 0 }
      return numbered(text, values, out) if find_placeholders(text, starts, stops)
      return text if starts.empty? && values.empty?

      names = Array.new(0) { "" }
      i = 0
      while i < starts.size
        names << text.byteslice(starts[i] + 1, stops[i] - starts[i] - 1).to_s if text.getbyte(starts[i]) == 58
        i += 1
      end
      given = Cast.empty_hash
      by_name = !names.empty?
      if values.size == 1 && (by_name || starts.empty?)
        first = values[0]
        case first
        when Hash
          by_name = true
          first.each { |k, v| given[Key.string_of(k)] = v }
        end
      end
      if by_name
        check_names(text, names, given, names.size < starts.size)
      elsif starts.size != values.size
        raise ArgumentError, "where: #{counted(values.size, "value")} for #{counted(starts.size, "placeholder")} " \
                             "in #{text.inspect}"
      end

      done = +""
      from = 0
      i = 0
      while i < starts.size
        done << text.byteslice(from, starts[i] - from).to_s
        done << marks(by_name ? given[names[i]] : values[i], out)
        from = stops[i]
        i += 1
      end
      done << text.byteslice(from, text.bytesize - from).to_s
      done
    end

    # expand, for a method other than `where`, which an error names.
    def self.expand_for(method, sql, values, out)
      expand(sql, values, out)
    rescue ArgumentError => e
      raise ArgumentError, e.message.sub("where:", "#{method}:")
    end

    # `text`, whose `?1` stand for one value each: the values bound in order.
    def self.numbered(text, values, out)
      values.each do |v|
        case v
        when Array, Relation, Hash
          raise ArgumentError, "where: a list is no value of a numbered parameter in #{text.inspect}"
        else marks(v, out)
        end
      end
      text
    end

    def self.check_names(text, names, given, positional)
      raise ArgumentError, "where: both ? and :#{names[0]} in #{text.inspect}" if positional

      names.each do |name|
        raise ArgumentError, "where: no value for :#{name} in #{text.inspect}" unless given.key?(name)
      end
      given.each_key do |name|
        raise ArgumentError, "where: :#{name} is not in #{text.inspect}" unless names.include?(name)
      end
      nil
    end

    def self.counted(n, word) = "#{n} #{word}#{"s" unless n == 1}"

    # What stands for one placeholder of the text, its binds onto `out`: a
    # record is its id, a Relation its subquery.
    def self.marks(value, out)
      case value
      when Array
        return "NULL" if value.empty?

        list = Array.new(0) { "" }
        value.each do |v|
          case v
          when Array then raise ArgumentError, "where: a list inside a list is no value of a placeholder"
          else list << marks(v, out)
          end
        end
        list.join(", ")
      when Relation
        inner = value.subquery_sql__where
        Relation.append_binds(out, value.subquery_binds__where)
        inner
      when GroupedRelation
        raise ArgumentError, "where: a grouped relation is no value of a placeholder; give it the values"
      when Range
        raise ArgumentError, "where: a Range is no value of a placeholder; compare its two ends"
      when SqlLiteral
        raise ArgumentError, "where: Arel.sql is no value of a placeholder; write it in the text"
      when Params, UploadedFile
        raise ArgumentError, "where: a bind is one value, got #{value.class.name}: a request can send a level or a file"
      when Hash
        raise ArgumentError, "where: a bind is one value, got a Hash: give each `?` its own value"
      when Model
        # An unsaved record has no id: NULL, which nothing equals.
        out << (value.no_key__id? ? nil : value.id)
        "?"
      else
        out << Cast.to_sql(value)
        "?"
      end
    end

    # The byte positions of every placeholder of `text`: a `?`, or a `:` and
    # the name after it. Answers whether the text has a numbered parameter.
    def self.find_placeholders(text, starts, stops)
      n = text.bytesize
      numbered = false
      i = 0
      while i < n
        b = text.getbyte(i).to_i
        after = i + 1 < n ? text.getbyte(i + 1).to_i : 0
        past = after_comment(text, i, n)
        if past > i
          i = past
        elsif b == 39 || b == 34 || b == 96 # ' " `
          i = after_quote(text, i, b, n)
        elsif b == 63 # ?
          numbered = true if digit?(after) && Cybertrain::DB::Dialect.relation_numbered_parameters?
          starts << i
          i += 1
          stops << i
        elsif b == 58 && after == 58 # ::
          i += 2
        elsif b == 58 && letter?(after)
          starts << i
          i += 1
          i += 1 while i < n && word_byte?(text.getbyte(i).to_i)
          stops << i
        else
          i += 1
        end
      end
      numbered
    end

    # The position after the comment that opens at `i`, `i` when none does.
    # The end of the line is no part of a comment to it.
    def self.after_comment(text, i, n)
      b = text.getbyte(i).to_i
      after = i + 1 < n ? text.getbyte(i + 1).to_i : 0
      third = i + 2 < n ? text.getbyte(i + 2).to_i : 10
      if Cybertrain::DB::Dialect.relation_line_comment?(b, after, third)
        i += 1 while i < n && text.getbyte(i) != 10
      elsif b == 47 && after == 42 # /*
        i += 3
        i += 1 while i < n && !(text.getbyte(i) == 47 && text.getbyte(i - 1) == 42)
        i += 1
      end
      i > n ? n : i
    end

    # The position after the quoted text that opens at `i`. A doubled quote
    # closes it and opens the next one, which comes to the same.
    def self.after_quote(text, i, quote, n)
      escapes = quote != 96 && Cybertrain::DB::Dialect.relation_backslash_escapes?
      i += 1
      while i < n
        b = text.getbyte(i)
        return i + 1 if b == quote

        i += b == 92 && escapes ? 2 : 1
      end
      n
    end

    def self.letter?(b) = (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || b == 95
    def self.word_byte?(b) = letter?(b) || digit?(b)
    def self.digit?(b) = b >= 48 && b <= 57
  end
end
