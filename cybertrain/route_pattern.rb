module Cybertrain
  # The path of a route as config/routes.rb writes it, taken apart once for
  # all who ask: the router, the helpers, gen and `cybertrain check`. The
  # syntax is Rails': `:name` is a segment, or a part of one between other
  # text ("/@:name", "/:year-:month"); `*name` the rest of a path, slashes
  # included; `(...)` a part that may be missing, one in another; a
  # backslash before ":" or a parenthesis takes it as text. The extension
  # that most routes take is not in it (`Route#takes_format`).
  class RoutePattern
    # The kinds of its parts.
    TEXT = 0
    SEGMENT = 1
    GLOB = 2
    OPEN = 3
    CLOSE = 4
    # What `:name` takes without a constraint, and an extension.
    VALUE = "[^/.]+".freeze
    EXTENSION = "[A-Za-z0-9_]{1,20}".freeze

    # The parts in order: a kind, and its text or its name.
    attr_reader :kinds, :texts
    # Its text, tidied: one "/" in front, none at the end.
    attr_reader :pattern_text

    def initialize(text)
      @kinds = Array.new(0) { 0 }
      @texts = Array.new(0) { "" }
      @problem = ""
      read_text(text)
      @pattern_text = text
    end

    # What is wrong with the text, "" for nothing.
    def pattern_problem = @problem

    # "/posts/" and "posts" are "/posts"; an optional part takes the "/"
    # before it along ("/posts/(:id)" is "/posts(/:id)"), as Rails'
    # Mapper.normalize_path.
    def self.tidy(path)
      out = "/#{path}"
      out = out.gsub("//", "/") while out.include?("//")
      out = out[0, out.size - 1].to_s if out.size > 1 && out.end_with?("/")
      return out unless out.include?("(")

      out = out.gsub(/\/(\(+)\/?/) { "#{$1}/" }
      out = "/#{out}".sub(/\A\/(\(+)\//) { "/#{$1}" } if out.match?(/\A\(+[^)]+\)(\(+\/:[^)]+\))*\z/)
      out
    end

    # The names of its segments and globs in order, each once.
    def segment_names
      out = Array.new(0) { "" }
      i = -1
      @kinds.each do |kind|
        i += 1
        out << @texts[i] if dynamic?(kind) && !out.include?(@texts[i])
      end
      out
    end

    # Those outside of every optional part.
    def required_names
      depth = 0
      out = Array.new(0) { "" }
      i = -1
      @kinds.each do |kind|
        i += 1
        depth += 1 if kind == OPEN
        depth -= 1 if kind == CLOSE
        out << @texts[i] if depth == 0 && dynamic?(kind) && !out.include?(@texts[i])
      end
      out
    end

    def segment?(name) = segment_names.include?(name)

    def glob_name?(name)
      i = -1
      @kinds.each do |kind|
        i += 1
        return true if kind == GLOB && @texts[i] == name
      end
      false
    end

    # Whether the path is text alone.
    def all_text? = @kinds.all? { |kind| kind == TEXT }

    # Whether each part between two slashes is one text, one segment or one
    # glob, with one glob at most: what the router compares part by part.
    def by_parts?
      globs = 0
      last = @kinds.size - 1
      i = -1
      @kinds.each do |kind|
        i += 1
        return false if kind == OPEN || kind == CLOSE
        next unless dynamic?(kind)

        globs += 1 if kind == GLOB
        return false if i == 0 || !@texts[i - 1].end_with?("/") || @kinds[i - 1] != TEXT
        return false if i < last && (@kinds[i + 1] != TEXT || !@texts[i + 1].start_with?("/"))
      end
      globs < 2
    end

    # Whether one of its values may end in more than one place with another
    # behind it, which {RouteSpans} is for.
    def several_values? = @kinds.count { |kind| dynamic?(kind) } > 1

    # Its parts between the slashes, as written, for one that is {#by_parts?}.
    def pattern_parts
      out = Array.new(0) { "" }
      plain = +""
      i = -1
      @kinds.each do |kind|
        i += 1
        plain << (kind == GLOB ? "*" : ":") if dynamic?(kind)
        plain << @texts[i]
      end
      plain.split("/").each { |part| out << part unless part.empty? }
      out
    end

    # Each way to write it: with and without every optional part.
    # @return [Array<RoutePattern>] itself alone, where it has none
    def pattern_variants
      open = @kinds.index(OPEN)
      return [self] if open.nil?

      depth = 0
      close = open
      i = -1
      @kinds.each do |kind|
        i += 1
        next if i < open

        depth += 1 if kind == OPEN
        depth -= 1 if kind == CLOSE
        if depth == 0
          close = i
          break
        end
      end
      with = without_range(open, open, close, close)
      without = without_range(open, close, close, close)
      with.pattern_variants + without.pattern_variants
    end

    # The source of the Regexp the whole path matches, as Rails' Journey
    # builds it: a group for each segment in the order of the parts, one more
    # for the extension. `names` are those of the constraints and `sources`
    # what they ask; extension is "" for a route that takes none.
    def regexp_source(names, sources, extension)
      # Without an extension a segment by itself takes a "." too, which
      # `format: false` is for; between other text it is Rails' always.
      value = extension.empty? && by_parts? ? "[^/]+" : VALUE
      # A glob leaves an extension what the rest of the path needs.
      rest = extension.empty? && !segment?("format") ? "(?m:.+)" : "(?m:.+?)"
      out = +"\\A"
      i = -1
      @kinds.each do |kind|
        i += 1
        text = @texts[i]
        case kind
        when OPEN then out << "(?:"
        when CLOSE then out << ")?"
        when TEXT then out << Regexp.escape(text)
        else
          at = names.index(text)
          own = kind == GLOB ? rest : value
          out << "(" << (at.nil? ? own : sources[at]) << ")"
        end
      end
      out << "(?:\\.(#{extension}))?" unless extension.empty? || @pattern_text == "/"
      out << "\\z"
      "#{out}"
    end

    # The path with each value in its place: `values` holds them escaped, by
    # name, and an optional part that lacks one is left out.
    # @param values [Hash{String => String}]
    # @return [String]
    def text_with(values)
      outer = Array.new(0) { "" }
      whole = Array.new(0) { true }
      out = +""
      complete = true
      i = -1
      @kinds.each do |kind|
        i += 1
        case kind
        when OPEN
          outer << "#{out}"
          whole << complete
          out = +""
          complete = true
        when CLOSE
          before = outer.pop.to_s
          out = +"#{before}#{complete ? out : ""}"
          complete = whole.pop ? true : false
        when TEXT then out << RoutePattern.escape_text(@texts[i])
        else
          value = values[@texts[i]]
          value.nil? ? complete = false : out << value
        end
      end
      out.empty? ? "/" : "#{out}"
    end

    # The text of a pattern as it stands in a URL: what is no ASCII and what
    # a URL has no place for is percent-encoded, "@" and its like are not.
    def self.escape_text(text)
      return text if text.match?(/\A[A-Za-z0-9\-._~!$&'()*+,;=:@\/]*\z/)

      out = +""
      text.each_byte do |byte|
        plain = byte < 128 && byte.chr.match?(/[A-Za-z0-9\-._~!$&'()*+,;=:@\/]/)
        out << (plain ? byte.chr : format("%%%02X", byte))
      end
      "#{out}"
    end

    private

    def dynamic?(kind) = kind == SEGMENT || kind == GLOB

    def add_part(kind, text)
      if kind == TEXT && !@kinds.empty? && @kinds.last == TEXT
        @texts[@texts.size - 1] = "#{@texts.last}#{text}"
      else
        @kinds << kind
        @texts << text
      end
      nil
    end

    # Those before `a`, between `b` and `c`, and after `d`.
    def without_range(a, b, c, d)
      out = RoutePattern.new("")
      i = -1
      @kinds.each do |kind|
        i += 1
        next if i == a || i == d || (i > a && i <= b) || (i >= c && i < d)

        out.share_part(kind, @texts[i])
      end
      out
    end

    # Rails' scanner: a name is letters, digits and "_"; a "*" begins one
    # only where text does not run on ("a*b" is text).
    def read_text(text)
      i = 0
      depth = 0
      fresh = true
      while i < text.size
        ch = text[i].to_s
        after = text[i + 1].to_s
        if ch == "\\" && (after == ":" || after == "(" || after == ")")
          add_part(TEXT, after)
          fresh = false
          i += 2
          next
        end
        if (ch == ":" && !["", ".", "/", "(", ")", "|", ":", "*"].include?(after)) || (ch == "*" && fresh)
          size = 1
          size += 1 while i + size < text.size && text[i + size].to_s.match?(/\A[A-Za-z0-9_]\z/)
          name = text[i + 1, size - 1].to_s
          @problem = "#{(ch + name).inspect} is no name of a segment" if name.empty? && @problem.empty?
          add_part(ch == ":" ? SEGMENT : GLOB, name)
          fresh = true
          i += size
          next
        end
        if ch == "("
          depth += 1
          add_part(OPEN, "")
        elsif ch == ")"
          depth -= 1
          @problem = "a \")\" too many" if depth < 0 && @problem.empty?
          add_part(CLOSE, "")
        else
          add_part(TEXT, ch)
        end
        fresh = [":", "/", ".", "(", ")"].include?(ch)
        i += 1
      end
      @problem = "a \"(\" without its \")\"" if depth > 0 && @problem.empty?
      nil
    end

    public

    # A part more, for the patterns {#variants} makes.
    # @api private
    def share_part(kind, text)
      add_part(kind, text)
      plain = +""
      i = -1
      @kinds.each do |each|
        i += 1
        plain << ["", ":", "*", "(", ")"][each].to_s << @texts[i]
      end
      @pattern_text = "#{plain}"
      nil
    end
  end
end
