# Cybertrain::Template::Parser -- turns lexer tokens into the AST.
#
# One ExprParser (expr_parser.rb) reads a template from its first tag to its
# last, as the one Ruby program that Rails makes of it: the text between the
# tags is a statement that prints, so a block, an `if` or a loop holds text
# wherever it holds statements, and may end in any later tag.
#
# Anything outside the subset is a SyntaxError "<name>:<line>: <what>".
require "cybertrain/template/ast"
require "cybertrain/template/lexer"
require "cybertrain/template/local_names"
require "cybertrain/template/expr_parser"

module Cybertrain
  module Template
    # What a `<%# locals: (post:, size: 1, **options) %>` comment says.
    class StrictLocals
      # strict_names: every local it names but the `**options`, which is
      # strict_rest ("" without one). strict_required: those without a default.
      # strict_defaults: a LocalDefault for each of the others.
      attr_reader :strict_names, :strict_required, :strict_defaults, :strict_declared
      attr_accessor :strict_rest

      # declared: whether there is such a comment.
      def initialize(declared)
        @strict_declared = declared
        @strict_names = Array.new(0) { "" }
        @strict_required = Array.new(0) { "" }
        @strict_defaults = Node.list
        @strict_rest = ""
      end

      # Whether the template may be given a local of this name.
      def takes?(name) = !@strict_declared || !@strict_rest.empty? || @strict_names.include?(name)
    end

    module Parser
      # The template's statements, those first that give the locals of its
      # `locals:` comment their defaults.
      def self.parse(tokens, name)
        names = LocalNames.new(Lexer.strict_locals?(tokens))
        nodes = Node.list
        declared_locals(tokens, name, names).strict_defaults.each { |node| nodes << node }
        ExprParser.new("", name, 1, names, tags: tokens).parse_template.each { |node| nodes << node }
        nodes
      end

      # @return [StrictLocals]
      def self.strict_locals(tokens, name) = declared_locals(tokens, name, LocalNames.new(true))

      # strict_locals, each name of them declared in names.
      def self.declared_locals(tokens, name, names)
        at = Lexer.locals_comment_index(tokens)
        return StrictLocals.new(false) if at < 0

        comment = tokens[at]
        skip = comment.tag_text.index("(").to_i
        code = comment.tag_text[skip, comment.tag_text.length - skip].to_s
        ExprParser.new(code, name, comment.code_line, names, src_at: comment.src_at + skip).parse_strict_locals
      end

      # One line outside any template: an expression or any other statement,
      # what the console reads. `constants: true`
      # (the console's) parses a capitalised name such as `Article` into a
      # ConstRef, which the interpreter resolves through the helpers'
      # `constant(name)` hook; with the default a constant is the same
      # SyntaxError as in a template.
      def self.parse_statement(source, name, line, constants: false)
        ExprParser.new(source, name, line, LocalNames.new, constants: constants).parse_all
      end
    end
  end
end
