require "cybertrain/route_pattern"

module Cybertrain
  # Finds where the parts of a pattern with several values ("/*a/x/*b",
  # "/:from-:to/:id") end in one path, as the pattern's Regexp would
  # (RoutePattern#regexp_source): the optional parts are taken first, a
  # segment takes all it can, a glob as little as it can (all it can where no
  # extension follows). A Regexp tries again what stands behind a value for
  # every end of each one before it, and a compiled one stops at its limit of
  # steps; this one asks once whether the rest of the pattern takes the path
  # from a byte on, so its work grows with the path and no faster. For a
  # pattern without constraints: what a value takes is then the same from
  # wherever it starts.
  class RouteSpans
    # Longer ones are none, so that not every "." of a path is asked.
    MAX_ASKED_EXTENSION = 200

    # Where the extension starts, after its "."; -1 for none.
    attr_reader :extension_from

    # @param extension [Regexp] what it must match
    # @param extensions [Boolean] whether the route takes one
    def initialize(pattern, text, extension, extensions)
      @part_kinds = pattern.kinds
      @part_texts = pattern.texts
      @path_text = text.to_s # a fresh String for the byte reads (NOTES rule 62)
      @path_size = @path_text.bytesize
      @extension = extension
      @extensions = extensions
      @greedy = !extensions && !pattern.segment?("format")
      @extension_from = -1
      size = @part_kinds.size
      @starts = Array.new(size) { -1 }
      @stops = Array.new(size) { -1 }
      # From where on a part has been tried, and for a segment up to where it
      # could go: nothing behind it took the path then.
      @tried_from = Array.new(size) { @path_size + 1 }
      @tried_to = Array.new(size) { -1 }
      @found = rest_from?(0, 0)
    end

    def spans_found? = @found

    # What part i took, nil for one that was left out.
    def part_value(i)
      @starts[i] < 0 ? nil : @path_text.byteslice(@starts[i], @stops[i] - @starts[i]).to_s
    end

    def extension_text
      @extension_from < 0 ? "" : @path_text.byteslice(@extension_from, @path_size - @extension_from).to_s
    end

    private

    # Whether the parts from i on take all of the path from `at` on.
    def rest_from?(i, at)
      return ends_at?(at) if i >= @part_kinds.size

      case @part_kinds[i]
      when RoutePattern::OPEN then rest_from?(i + 1, at) || rest_from?(closing_of(i) + 1, at)
      when RoutePattern::CLOSE then rest_from?(i + 1, at)
      when RoutePattern::TEXT
        text = @part_texts[i]
        text_at?(text, at) && rest_from?(i + 1, at + text.bytesize)
      when RoutePattern::GLOB then glob_from?(i, at)
      else segment_from?(i, at)
      end
    end

    def closing_of(open)
      depth = 0
      i = open
      while i < @part_kinds.size
        depth += 1 if @part_kinds[i] == RoutePattern::OPEN
        depth -= 1 if @part_kinds[i] == RoutePattern::CLOSE
        return i if depth == 0

        i += 1
      end
      i
    end

    def text_at?(text, at)
      size = text.bytesize
      return false if at + size > @path_size

      k = 0
      while k < size
        return false if @path_text.getbyte(at + k) != text.getbyte(k)

        k += 1
      end
      true
    end

    def ends_at?(at)
      if @extensions && at < @path_size - 1 && @path_size - at <= MAX_ASKED_EXTENSION && @path_text.getbyte(at) == 46 &&
         @extension.match?(@path_text.byteslice(at + 1, @path_size - at - 1).to_s)
        @extension_from = at + 1
        return true
      end
      at == @path_size
    end

    # A byte inside a character is no place for a part to end.
    def character_end?(at)
      return true if at >= @path_size

      byte = @path_text.getbyte(at).to_i
      byte < 128 || byte >= 192
    end

    def took?(i, at, stop)
      return false unless character_end?(stop) && rest_from?(i + 1, stop)

      @starts[i] = at
      @stops[i] = stop
      true
    end

    # The ends behind the former start have been tried.
    def glob_from?(i, at)
      last = @tried_from[i]
      return false if at >= last || at >= @path_size

      last = @path_size if last > @path_size
      @tried_from[i] = at
      size = last - at
      k = 1
      while k <= size
        return true if took?(i, at, @greedy ? last - k + 1 : at + k)

        k += 1
      end
      false
    end

    def segment_from?(i, at)
      from = @tried_from[i]
      return false if at >= from && at <= @tried_to[i]

      last = at
      last += 1 while last < @path_size && last != from && !value_end?(last)
      if last == from && last <= @tried_to[i]
        # The same segment from a byte before: its ends behind `from` failed.
        @tried_from[i] = at
      else
        @tried_from[i] = at
        @tried_to[i] = last
      end
      while last > at
        return true if took?(i, at, last)

        last -= 1
      end
      false
    end

    # A "/" or a ".".
    def value_end?(at)
      byte = @path_text.getbyte(at)
      byte == 47 || byte == 46
    end
  end
end
