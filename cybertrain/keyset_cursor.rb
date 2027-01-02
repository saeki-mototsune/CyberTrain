# Cybertrain::KeysetCursor and KeysetTerm -- the cursor text and the order
# terms of keyset pagination ({Relation#keyset_page}, docs/design.md D196).
require "base64"
require "cybertrain/cast"
require "cybertrain/pagination"

module Cybertrain
  # The cursor of {Relation#keyset_page}: the last row's order values and id
  # as text. For an order by id alone it is the id (`"42"`); for any other
  # it is unpadded URL-safe Base64 of the order's fingerprint and one field
  # per term, `<tag><bytesize>:<bytes>`: n (NULL), i (Integer), f (Float) or
  # s (String). It is not signed: whoever holds it can read the values, and
  # what it holds is only ever bound.
  module KeysetCursor
    # The bytes of the fingerprint (8 hex digits) a cursor starts with.
    MARK_BYTES = 8
    # Integer's largest value, compared as text: String#to_i raises past it
    # under Spinel (spikes/NOTES.md rule 25).
    MAX_INTEGER = "9223372036854775807"

    # The cursor for `values` (raw cells, the id last) under `order`.
    # @param order [String] what the cursor is made for (Relation#keyset_order_text)
    # @param values [Array<Object>] nil, Integer, Float or String
    # @return [String]
    def self.dump(order, values)
      return values[0].to_s if values.size == 1 && values[0].is_a?(Integer)

      out = +""
      out << mark(order)
      i = 0
      while i < values.size
        value = values[i]
        case value
        when nil then out << "n0:"
        when Integer then out << field("i", value.to_s)
        when Float then out << field("f", value.to_s)
        else out << field("s", value.to_s)
        end
        i += 1
      end
      Base64.urlsafe_encode64(out, padding: false)
    end

    def self.field(tag, text) = "#{tag}#{text.bytesize}:#{text}"

    # The `count` values of cursor `text`, the id last: an Integer, or a String
    # with `text_key`.
    # @return [Array<Object>]
    # @raise [CursorInvalid] for text dump did not write, or wrote for
    #   another order
    def self.load(order, count, text, text_key)
      out = Cast.empty_binds
      if count == 1 && !text_key
        invalid! unless integer?(text)
        out << text.to_i
        return out
      end

      raw = decode(text)
      invalid! if raw.bytesize < MARK_BYTES
      unless raw.byteslice(0, MARK_BYTES).to_s == mark(order)
        raise CursorInvalid, "after: the cursor is not one of this list's order"
      end

      pos = MARK_BYTES
      size = raw.bytesize
      while pos < size
        tag = raw.getbyte(pos)
        colon = raw.byteindex(":", pos)
        invalid! if colon.nil? || colon - pos < 2 || colon - pos > 8
        digits = raw.byteslice(pos + 1, colon - pos - 1).to_s
        invalid! unless Cast.digits?(digits)
        bytes = digits.to_i
        invalid! if colon + 1 + bytes > size
        # Cut through a character by a forged length: not valid text.
        value = raw.byteslice(colon + 1, bytes).to_s
        invalid! unless value.valid_encoding?
        case tag
        when 110 then out << nil # n
        when 105 # i
          invalid! unless integer?(value)
          out << value.to_i
        when 102 # f
          out << float(value)
        when 115 then out << value # s
        else invalid!
        end
        pos = colon + 1 + bytes
      end
      invalid! unless out.size == count
      case out[count - 1]
      when Integer then invalid! if text_key
      when String then invalid! unless text_key
      else invalid!
      end
      out
    end

    def self.invalid!
      raise CursorInvalid, "after: not a cursor"
    end

    # `text` decoded as valid UTF-8. The alphabet is checked here: what the
    # library decoder does with other bytes is not relied on.
    def self.decode(text)
      i = 0
      while i < text.bytesize
        b = text.getbyte(i)
        ok = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 95
        invalid! unless ok
        i += 1
      end
      invalid! if text.bytesize % 4 == 1
      raw = Base64.urlsafe_decode64(text).dup.force_encoding("UTF-8")
      invalid! unless raw.valid_encoding?
      raw
    end

    # Whether `text` is an Integer that fits 64 bits, as Integer#to_s writes
    # it.
    def self.integer?(text)
      digits = text.start_with?("-") ? text.byteslice(1, text.bytesize - 1).to_s : text
      return false if digits.empty? || !Cast.digits?(digits)
      return true if digits.bytesize < MAX_INTEGER.bytesize
      return false if digits.bytesize > MAX_INTEGER.bytesize

      # -2**63 is one past it.
      digits <= MAX_INTEGER || text == "-9223372036854775808"
    end

    # The Float Float#to_s wrote as `text`.
    def self.float(text)
      return 1.0 / 0.0 if text == "Infinity"
      return -1.0 / 0.0 if text == "-Infinity"

      value = text.to_f
      invalid! unless value.to_s == text
      value
    end

    # 32 bits of FNV-1a over `order`, as hex: enough to tell a list's orders
    # apart. It is no protection, and needs none.
    def self.mark(order)
      h = 2_166_136_261
      i = 0
      while i < order.bytesize
        h = ((h ^ order.getbyte(i)) * 16_777_619) & 0xffffffff
        i += 1
      end
      h.to_s(16).rjust(MARK_BYTES, "0")
    end
  end

  # One term of a keyset order: a column of the relation's table.
  # @api private
  class KeysetTerm
    attr_reader :keyset_column

    # `key`: whether it is the primary key.
    def initialize(keyset_column, descending, key)
      @keyset_column = keyset_column
      @descending = descending
      @key = key
    end

    def descending? = @descending

    # The key is never NULL, and its index is in the plain order.
    def order_sql_text
      nulls = @key ? "" : Cybertrain::DB::Dialect.relation_nulls_first(@descending)
      "#{quoted_column} #{@descending ? "DESC" : "ASC"}#{nulls}"
    end

    # Marked as the relation's own (Relation::OWN), for a relation that joins.
    def quoted_column = Relation::OWN + Relation.quote_ident(@keyset_column)
  end
end
