# Cybertrain::ValueText -- the text of a list or a Hash where a page prints
# one, as Ruby 3.4's `inspect` writes it, on CRuby and compiled alike. A
# record in it is `#<Post id: 7>`, as a record alone is: Ruby's own text would
# hold its instance variables, a password's digest among them.
require "cybertrain/html"

module Cybertrain
  # @api private
  module ValueText
    # Typed for any value (spikes/NOTES.md rule 9).
    NOTHING_AROUND = [nil, 0, 0.0, "", true, :a, [nil]]
    NOTHING_AROUND.clear

    # `value.inspect` of a value of a page.
    # @return [String]
    def self.inspected(value) = within(value, NOTHING_AROUND)

    # around: the lists and Hashes that value is in. One that is in itself
    # shows as `[...]`.
    def self.within(value, around)
      case value
      when SafeString then "#{value.to_s.inspect}"
      when String then "#{value.inspect}"
      when nil then "nil"
      when Symbol, Regexp, MatchData then "#{value.inspect}"
      # Time before Array (spikes/NOTES.md rule 8).
      when Time then "#{value}"
      when Array
        return "[...]" if in_itself?(value, around)

        inner = around.dup
        inner << value
        "[#{value.map { |item| within(item, inner) }.join(", ")}]"
      when Hash
        return "{...}" if in_itself?(value, around)

        inner = around.dup
        inner << value
        parts = Array.new(0) { "" }
        value.each { |key, item| parts << "#{key_within(key, inner)}#{within(item, inner)}" }
        "{#{parts.join(", ")}}"
      when Model then "#<#{value.class.name} id: #{value.id}>"
      when Range
        low = value.begin.nil? ? "" : within(value.begin, around)
        high = value.end.nil? ? "" : within(value.end, around)
        "#{low}#{value.exclude_end? ? "..." : ".."}#{high}"
      else "#{value.to_s}"
      end
    end

    # Whether value is one of around. Not `include?`, which would compare what
    # is in them.
    def self.in_itself?(value, around)
      i = 0
      while i < around.size
        return true if around[i].equal?(value)

        i += 1
      end
      false
    end

    # `a: `, `"a b": ` or `"a" => `
    def self.key_within(key, around)
      case key
      when Symbol
        name = key.name
        return name.match?(/\A[A-Za-z_\u0080-\u{10ffff}][A-Za-z0-9_\u0080-\u{10ffff}]*[?!]?\z/) ? "#{name}: " : "#{name.inspect}: "
      end
      "#{within(key, around)} => "
    end
  end
end
