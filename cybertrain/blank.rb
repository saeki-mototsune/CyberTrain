require "cybertrain/cast"

module Cybertrain
  # What Rails' `blank?` takes for no text (docs/design.md D285).
  # @api private
  module Blank
    # The white space beyond ASCII that Ruby's [[:space:]] has.
    WIDE_SPACES = "\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a" \
                  "\u2028\u2029\u202f\u205f\u3000"

    # Whether `value` holds nothing but white space.
    # @param value [String]
    # @return [Boolean]
    def self.text?(value)
      text = value.to_s # NOTES rule 62
      return true if Cast.blank_text?(text)
      # The first byte tells for most text: it is no space, or starts one of
      # WIDE_SPACES.
      first = text.getbyte(0).to_i
      return false if first > 32 && ![0xc2, 0xe1, 0xe2, 0xe3].include?(first)
      return false unless text.valid_encoding?

      text.each_char { |ch| return false unless WIDE_SPACES.include?(ch) || Cast.blank_text?(ch) }
      true
    end

    # What `deep_dup` answers.
    def self.deep_copy(value)
      case value
      when Hash
        copy = {}
        value.each { |key, item| copy[key] = deep_copy(item) }
        copy
      when Array then value.map { |item| deep_copy(item) }
      else value.dup
      end
    end

    # Why `try` cannot call a method: gen writes a table of the calls it read
    # (Gen::TryEmitter).
    def self.unknown_try(name, count)
      takes = count == 0 ? "" : " with #{count} argument#{"s" if count > 1}"
      "try(:#{name})#{takes}: no call in app/, lib/, config/, db/ or test/ has this written out, and a compiled " \
        "program calls no method by a computed name. Write `value&.#{name}`, or a `case` on the name"
    end
  end
end
