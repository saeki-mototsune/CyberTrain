require "cybertrain/check/finding"
require "cybertrain/template/lexer"
require "cybertrain/template/parser"

module Cybertrain
  module Check
    # A template as the framework's own lexer and parser read it, with the
    # line and column of what they return.
    class TemplateSource
      # The engine's name for it: "posts/show.html.erb",
      # "__components/card_component.html.erb".
      attr_reader :key
      # Its path in the application.
      attr_reader :file
      attr_reader :text
      # The lexer's tokens, [] when a tag does not close.
      attr_reader :tokens
      # The parser's nodes (cybertrain/template/ast.rb), nil when it does not
      # parse.
      attr_reader :nodes
      # What its `locals:` comment says (Template::StrictLocals), nil without
      # one.
      attr_reader :strict
      # The Template::SyntaxError that stopped the parse, else nil.
      attr_reader :error

      def initialize(key, file, text)
        @key = key
        @file = file
        @text = text
        @tokens = []
        return unless text.valid_encoding?

        @tokens = Template::Lexer.tokenize(text, key)
        @nodes = Template::Parser.parse(@tokens, key)
        @strict = Template::Parser.strict_locals(@tokens, key) if Template::Lexer.strict_locals?(@tokens)
      rescue Template::SyntaxError => e
        @error = e
        @nodes = nil
      end

      # Whether there are nodes to judge: a rule passes over a template that
      # has none (template-syntax reports it).
      def valid? = !@nodes.nil?

      # The names the comment gives: its locals, its `**options` among them.
      # nil without one.
      def strict_locals = @strict && (@strict.strict_names + [@strict.strict_rest]).reject(&:empty?)

      # The span of length characters at a node's or a token's src_at.
      def span(src_at, length = 0)
        from = source_offset(src_at)
        Span.new(@file, position(from), position(from + length))
      end

      # The span of name alone, for an edit: what a node's src_at or an entry
      # of kwarg_ats points at without its quote, `:` or `@`. nil when the
      # source spells it another way (an escape in a String).
      def name_span(src_at, name)
        return nil if src_at.negative?

        from = source_offset(src_at)
        [from, from + 1].each do |at|
          return Span.new(@file, position(at), position(at + name.length)) if @text[at, name.length] == name
        end
        nil
      end

      # The disable comments' places (Disables): the comment tags.
      # @return [Array<Array(String, Span)>] the text and the whole tag
      def comments
        @tokens.select { |token| comment?(token) }.map do |token|
          from = @text.rindex("<%", source_offset(token.src_at))
          [token.tag_text.sub(/\A#+\s*/, ""), Span.new(@file, position(from), position(tag_end(token)))]
        end
      end

      # The lines a comment may stand beside to speak for line: those of the
      # tags line is in, since no comment fits inside a tag.
      def anchor_lines(line)
        tag_lines.select { |lines| lines.include?(line) }.flat_map(&:to_a).push(line).uniq
      end

      private

      # `<%# x %>`, and `<% # x %>`, whose code is a Ruby comment alone.
      def comment?(token)
        token.kind == :comment || (token.kind == :code && token.tag_text.match?(/\A#.*\z/))
      end

      def tag_lines
        @tag_lines ||= @tokens.reject { |token| token.kind == :text }.map do |token|
          position(source_offset(token.src_at)).line..position(tag_end(token)).line
        end
      end

      # Just past the tag's `%>`.
      def tag_end(token)
        at = @text.index("%>", source_offset(token.src_at))
        at = @text.index("%>", at + 2) while at && at.positive? && @text[at - 1] == "%"
        at.nil? ? @text.length : at + 2
      end

      # The parser counts a tag's `%%>` as the two characters it stands for.
      def source_offset(src_at)
        return 0 if src_at.negative?

        token = @tokens.reverse_each.find { |t| t.kind != :text && t.src_at <= src_at }
        return src_at if token.nil? || !token.tag_text.include?("%>")

        left = src_at - token.src_at
        at = token.src_at
        while left.positive?
          at += 1 if @text[at, 3] == "%%>"
          at += 1
          left -= 1
        end
        at
      end

      def position(offset)
        starts = line_starts
        line = starts.bsearch_index { |start| start > offset } || starts.size
        Position.new(line, offset - starts[line - 1] + 1)
      end

      def line_starts
        @line_starts ||= @text.each_line.reduce([0]) { |starts, line| starts << starts.last + line.length }
      end
    end
  end
end
