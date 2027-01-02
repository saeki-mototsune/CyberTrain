# Cybertrain::Template AST -- what the parser produces: one readable class
# per construct. The interpreter never walks these; Compile converts them
# once into monomorphic INodes (cybertrain/template/inode.rb), because
# evaluating a class-per-node tree costs a polymorphic dispatch per node
# under Spinel (2.7x slower, spikes/NOTES.md spike 3).
#
# Hash literal pairs and keyword arguments are kept as two parallel typed
# Arrays (keys Array<String>, values Array<Node>) rather than an Array of
# [String, Node] pairs, which Spinel would widen to a polymorphic Array.
#
# The nodes a check of the source reports on (calls, names, literals) keep
# where they were written: `src_at`, a character offset into the template's
# source, -1 for a node made otherwise. Nothing at run time reads it: an
# error names a line. A `%%>` counts as the two
# characters the lexer makes of it (Cybertrain::Check::TemplateSource, which
# turns an offset into a line and a column, puts the third back).
module Cybertrain
  module Template
    class SyntaxError < StandardError
      # Where in the source the template stopped making sense, as a node's
      # src_at; -1 when it was not a parse that raised.
      # @return [Integer]
      attr_reader :src_at

      def initialize(message = "", src_at = -1)
        super(message)
        @src_at = src_at
      end
    end

    class RuntimeError < StandardError
    end

    # A method, or arguments of one, that the interpreter has no table for. It
    # cannot tell a mistake from a method that Ruby has and it lacks, so a
    # `rescue` in a template does not take this one: the page would show the
    # other value and nobody would know. That of nil, true and false is a
    # RuntimeError, as these have next to no methods, and `x.y rescue z` is
    # written for a nil.
    class UnknownCall < RuntimeError
    end

    # Raised by a helper for a call the template wrote wrongly (a block
    # where none is taken, an unknown keyword): the interpreter re-raises it
    # as a SyntaxError carrying the template's name and line, which the
    # helper does not know.
    class CallSyntaxError < SyntaxError
    end

    class Node
      # A typed empty Array<Node> (spikes/NOTES.md rule 9).
      def self.list = Array.new(0) { Node.new }

      # "(+ a (* b c))": a compact dump the parser tests compare against.
      def to_sexp = "?"
    end

    def self.sexp_list(nodes)
      nodes.map { |n| n.to_sexp }.join(" ")
    end

    # One parameter of a block or a lambda. param_kind: "one"; "default", with
    # its value in param_default; "rest" (`*a`, `*`); "group" (`(a, b)`), its
    # own in param_items; "local" (`|a; b|`). Also what a multiple assignment
    # and a `for` assign to: param_name is then "@x" for an instance variable,
    # and "index" is `h[k]`, the IndexNode in param_default.
    class ParamNode < Node
      attr_reader :param_kind, :param_name, :param_default, :param_items

      def initialize(param_kind, param_name, param_default, param_items)
        @param_kind = param_kind
        @param_name = param_name
        @param_default = param_default
        @param_items = param_items
      end

      def to_sexp
        case @param_kind
        when "default" then "#{@param_name} = #{@param_default.to_sexp}"
        when "rest" then "*#{@param_name}"
        when "group" then "(#{@param_items.map { |item| item.to_sexp }.join(", ")})"
        when "local" then ";#{@param_name}"
        when "index" then @param_default.to_sexp
        else @param_name
        end
      end
    end

    # The parameters as written. The nodes of blocks also hold the names
    # alone, in order, those of groups included: for `|(a, b), i|` a, b, i.
    # spreads: `|a, |`, which takes the first item of an Array.
    class ParamList < Node
      attr_reader :param_nodes
      # own_names, later_names: the variables of the block (NameScope).
      attr_accessor :spreads, :own_names, :later_names

      def initialize
        @param_nodes = Node.list
        @spreads = false
        @own_names = Array.new(0) { "" }
        @later_names = Array.new(0) { "" }
      end

      # Whether the names alone say how the block takes its arguments.
      def simple?
        return false if @spreads

        @param_nodes.each { |node| return false unless one?(node) }
        true
      end

      def to_sexp = "#{@param_nodes.map { |node| node.to_sexp }.join(", ")}#{"," if @spreads}"

      private

      def one?(node)
        case node
        when ParamNode then return node.param_kind == "one"
        end
        false
      end
    end

    # "a, b": what stands between a block's pipes in its to_sexp.
    def self.params_sexp(names, list)
      list.simple? ? names.join(", ") : list.to_sexp
    end

    # --- template structure ----------------------------------------------

    class TextNode < Node
      attr_reader :text

      def initialize(text)
        @text = text
      end

      def to_sexp = "(text #{@text.inspect})"
    end

    # <%= expr %> (escaped) and <%== expr %> (raw)
    class OutputNode < Node
      attr_reader :expr, :raw, :line

      def initialize(expr, raw, line)
        @expr = expr
        @raw = raw
        @line = line
      end

      def to_sexp = "(#{@raw ? "raw" : "out"} #{@expr.to_sexp})"
    end

    # <% expr %>: evaluated for its side effect, output discarded.
    class StatementNode < Node
      attr_reader :expr, :line

      def initialize(expr, line)
        @expr = expr
        @line = line
      end

      def to_sexp = "(stmt #{@expr.to_sexp})"
    end

    # <% total = expr %>: sets a template local, or with "@total" as var_name
    # an instance variable. Within an expression its value is the one set.
    # `x += y` is `x = x + y`, and `x ||= y` is `x || x = y`.
    class AssignNode < Node
      attr_reader :var_name, :expr, :src_at

      def initialize(var_name, expr, src_at = -1)
        @var_name = var_name
        @expr = expr
        @src_at = src_at
      end

      def to_sexp = "(= #{@var_name} #{@expr.to_sexp})"
    end

    # h[k] = v, and h[k] += v with store_op "+" ("" for `=`).
    class StoreNode < Node
      attr_reader :store_target, :store_op, :expr, :line, :src_at

      def initialize(store_target, store_op, expr, line, src_at = -1)
        @store_target = store_target
        @store_op = store_op
        @expr = expr
        @line = line
        @src_at = src_at
      end

      def to_sexp = "(#{@store_op}= #{@store_target.to_sexp} #{@expr.to_sexp})"
    end

    # a, (b, *c) = expr: the targets are ParamNodes.
    class MultiAssign < Node
      attr_reader :target_nodes, :expr, :line, :src_at

      def initialize(target_nodes, expr, line, src_at = -1)
        @target_nodes = target_nodes
        @expr = expr
        @line = line
        @src_at = src_at
      end

      def to_sexp = "(= (#{@target_nodes.map { |node| node.to_sexp }.join(", ")}) #{@expr.to_sexp})"
    end

    # What a `locals:` comment gives a local that the partial is not given.
    class LocalDefault < Node
      attr_reader :var_name, :expr, :line, :src_at

      def initialize(var_name, expr, line, src_at = -1)
        @var_name = var_name
        @expr = expr
        @line = line
        @src_at = src_at
      end

      def to_sexp = "(default #{@var_name} #{@expr.to_sexp})"
    end

    # `next x` and `break x`; the value is a NilLit without one.
    class JumpNode < Node
      attr_reader :jump_word, :expr, :line, :src_at

      def initialize(jump_word, expr, line, src_at = -1)
        @jump_word = jump_word
        @expr = expr
        @line = line
        @src_at = src_at
      end

      def to_sexp = "(#{@jump_word} #{@expr.to_sexp})"
    end

    # x rescue y
    class RescueNode < Node
      attr_reader :expr, :rescue_expr, :line, :src_at

      def initialize(expr, rescue_expr, line, src_at = -1)
        @expr = expr
        @rescue_expr = rescue_expr
        @line = line
        @src_at = src_at
      end

      def to_sexp = "(rescue #{@expr.to_sexp} #{@rescue_expr.to_sexp})"
    end

    # while and until (negated), as a loop or behind a statement. body_first:
    # `begin ... end while x`, which runs once before it asks.
    class WhileNode < Node
      attr_reader :cond, :body_nodes, :negated, :body_first, :line, :src_at

      def initialize(cond, body_nodes, negated, body_first, line, src_at = -1)
        @cond = cond
        @body_nodes = body_nodes
        @negated = negated
        @body_first = body_first
        @line = line
        @src_at = src_at
      end

      def to_sexp
        "(#{"do_" if @body_first}#{@negated ? "until" : "while"} #{@cond.to_sexp} " \
          "(#{Cybertrain::Template.sexp_list(@body_nodes)}))"
      end
    end

    # for a, b in expr ... end: the targets are ParamNodes.
    class ForNode < Node
      attr_reader :target_nodes, :iter_expr, :body_nodes, :line, :src_at

      def initialize(target_nodes, iter_expr, body_nodes, line, src_at = -1)
        @target_nodes = target_nodes
        @iter_expr = iter_expr
        @body_nodes = body_nodes
        @line = line
        @src_at = src_at
      end

      def to_sexp
        "(for (#{@target_nodes.map { |node| node.to_sexp }.join(", ")}) #{@iter_expr.to_sexp} " \
          "(#{Cybertrain::Template.sexp_list(@body_nodes)}))"
      end
    end

    # if/elsif/else: the elsif branches are two parallel typed Arrays.
    class IfNode < Node
      attr_reader :cond, :then_nodes, :elsif_conds, :elsif_bodies, :else_nodes, :line

      def initialize(cond, line)
        @cond = cond
        @line = line
        @then_nodes = Node.list
        @elsif_conds = Node.list
        @elsif_bodies = Array.new(0) { Node.list }
        @else_nodes = Node.list
      end

      def to_sexp
        s = +"(if #{@cond.to_sexp} (#{Cybertrain::Template.sexp_list(@then_nodes)})"
        i = -1
        @elsif_conds.each do |c|
          i += 1
          s << " (elsif #{c.to_sexp} (#{Cybertrain::Template.sexp_list(@elsif_bodies[i])}))"
        end
        s << " (else #{Cybertrain::Template.sexp_list(@else_nodes)})" unless @else_nodes.empty?
        s << ")"
        s
      end
    end

    class UnlessNode < Node
      attr_reader :cond, :then_nodes, :else_nodes, :line

      def initialize(cond, line)
        @cond = cond
        @line = line
        @then_nodes = Node.list
        @else_nodes = Node.list
      end

      def to_sexp
        s = +"(unless #{@cond.to_sexp} (#{Cybertrain::Template.sexp_list(@then_nodes)})"
        s << " (else #{Cybertrain::Template.sexp_list(@else_nodes)})" unless @else_nodes.empty?
        s << ")"
        s
      end
    end

    # case subject / when a, b / ... / else / end: the when branches are two
    # parallel typed Arrays (each branch's values, each branch's body). The
    # subject is a NilLit, and bare true, for `case` alone.
    class CaseNode < Node
      attr_reader :subject, :bare, :when_values, :when_bodies, :else_nodes, :line

      def initialize(subject, bare, line)
        @subject = subject
        @bare = bare
        @line = line
        @when_values = Array.new(0) { Node.list }
        @when_bodies = Array.new(0) { Node.list }
        @else_nodes = Node.list
      end

      def to_sexp
        s = +"(case #{@bare ? "_" : @subject.to_sexp}"
        i = -1
        @when_values.each do |values|
          i += 1
          body = Cybertrain::Template.sexp_list(@when_bodies[i])
          s << " (when (#{Cybertrain::Template.sexp_list(values)}) (#{body}))"
        end
        s << " (else #{Cybertrain::Template.sexp_list(@else_nodes)})" unless @else_nodes.empty?
        s << ")"
        s
      end
    end

    # x.each do |a| ... end, x.each do |k, v| ... end,
    # x.each_with_index do |item, i| ... end
    class EachNode < Node
      attr_reader :iter_expr, :vars, :body_nodes, :with_index, :line
      attr_accessor :param_list

      def initialize(iter_expr, vars, with_index, line)
        @iter_expr = iter_expr
        @vars = vars
        @with_index = with_index
        @line = line
        @body_nodes = Node.list
        @param_list = ParamList.new
      end

      def to_sexp
        "(#{@with_index ? "each_with_index" : "each"} #{@iter_expr.to_sexp} " \
          "|#{Cybertrain::Template.params_sexp(@vars, @param_list)}| (#{Cybertrain::Template.sexp_list(@body_nodes)}))"
      end
    end

    # helper(...) do |f| ... end, as <%= %> (output) or <% %> (discarded)
    class BlockCallNode < Node
      attr_reader :call_expr, :params, :body_nodes, :output, :line
      attr_accessor :param_list

      def initialize(call_expr, params, output, line)
        @call_expr = call_expr
        @params = params
        @output = output
        @line = line
        @body_nodes = Node.list
        @param_list = ParamList.new
      end

      def to_sexp
        "(block #{@call_expr.to_sexp} |#{Cybertrain::Template.params_sexp(@params, @param_list)}| " \
          "(#{Cybertrain::Template.sexp_list(@body_nodes)}))"
      end
    end

    # --- expressions -----------------------------------------------------

    # Literal accessors carry distinct names (str_value, int_value, ...):
    # one `value` returning String here and Integer there would share an
    # inferred return type across the Node hierarchy (spikes/NOTES.md rule 10).
    class StrLit < Node
      attr_reader :str_value, :src_at

      def initialize(str_value, src_at = -1)
        @str_value = str_value
        @src_at = src_at
      end

      def to_sexp = @str_value.inspect
    end

    class IntLit < Node
      attr_reader :int_value, :src_at

      def initialize(int_value, src_at = -1)
        @int_value = int_value
        @src_at = src_at
      end

      def to_sexp = @int_value.to_s
    end

    class FloatLit < Node
      attr_reader :float_value, :src_at

      def initialize(float_value, src_at = -1)
        @float_value = float_value
        @src_at = src_at
      end

      def to_sexp = @float_value.to_s
    end

    class SymLit < Node
      attr_reader :sym_name, :src_at   # without the colon

      def initialize(sym_name, src_at = -1)
        @sym_name = sym_name
        @src_at = src_at
      end

      def to_sexp = @sym_name.match?(/\A\w+[?!]?\z/) ? ":#{@sym_name}" : ":#{@sym_name.inspect}"
    end

    # :"a-#{b}"
    class DynamicSym < Node
      attr_reader :sym_text, :src_at

      def initialize(sym_text, src_at = -1)
        @sym_text = sym_text
        @src_at = src_at
      end

      def to_sexp = "(sym #{@sym_text.to_sexp})"
    end

    # /a b/i. regex_parts: what it is written of, StrLits as in the source and
    # the expressions of its interpolations; regex_options: Regexp.new's.
    class RegexLit < Node
      attr_reader :regex_parts, :regex_options, :line, :src_at

      def initialize(regex_parts, regex_options, line, src_at = -1)
        @regex_parts = regex_parts
        @regex_options = regex_options
        @line = line
        @src_at = src_at
      end

      def to_sexp = "(regex #{Cybertrain::Template.sexp_list(@regex_parts)} #{@regex_options})"
    end

    # low..high and low...high; an end left out is a NilLit.
    class RangeLit < Node
      attr_reader :low, :high, :exclusive, :line, :src_at

      def initialize(low, high, exclusive, line, src_at = -1)
        @low = low
        @high = high
        @exclusive = exclusive
        @line = line
        @src_at = src_at
      end

      def to_sexp = "(#{@exclusive ? "..." : ".."} #{@low.to_sexp} #{@high.to_sexp})"
    end

    class NilLit < Node
      attr_reader :src_at

      def initialize(src_at = -1)
        @src_at = src_at
      end

      def to_sexp = "nil"
    end

    class TrueLit < Node
      attr_reader :src_at

      def initialize(src_at = -1)
        @src_at = src_at
      end

      def to_sexp = "true"
    end

    class FalseLit < Node
      attr_reader :src_at

      def initialize(src_at = -1)
        @src_at = src_at
      end

      def to_sexp = "false"
    end

    # index_of: of the Array in `name [0]`, the name (Call#index_call), else "".
    # index_line: then its line.
    class ArrayLit < Node
      attr_reader :items, :src_at
      attr_accessor :index_of, :index_line, :early

      def initialize(items, src_at = -1)
        @items = items
        @src_at = src_at
        @index_of = ""
        @index_line = 0
        @early = false
      end

      def to_sexp = "[#{Cybertrain::Template.sexp_list(@items)}]"
    end

    # (not keys/values/index: accessors named like core Hash/String methods
    # confuse Spinel's dispatch on a polymorphic receiver)
    class HashLit < Node
      # key_nodes: the keys as written. key_ats: each key's src_at.
      # key_names and key_texts: per key its text, and "text" for one written
      # as a String (`"host" => x`), "" for a Symbol, "node" (and the name "")
      # for any other expression, "**" (the name too) for `**hash`, whose
      # value is a DoubleSplat.
      attr_reader :key_nodes, :key_names, :value_nodes, :key_ats, :key_texts, :src_at, :line

      def initialize(key_nodes, key_names, value_nodes, key_ats, key_texts, src_at, line)
        @key_nodes = key_nodes
        @key_names = key_names
        @value_nodes = value_nodes
        @key_ats = key_ats
        @key_texts = key_texts
        @src_at = src_at
        @line = line
      end

      # Whether every key is text, so that key_names are all of them.
      def plain? = !@key_texts.include?("node") && !@key_texts.include?("**")

      def to_sexp
        parts = Array.new(0) { "" }
        i = -1
        @key_names.each do |k|
          i += 1
          value = @value_nodes[i].to_sexp
          if @key_texts[i] == "**"
            parts << value
          else
            parts << (@key_texts[i] == "node" ? "#{@key_nodes[i].to_sexp} => #{value}" : "#{k}: #{value}")
          end
        end
        "{#{parts.join(", ")}}"
      end
    end

    # *list, in an Array, an argument list or a `when`
    class Splat < Node
      attr_reader :splat_expr, :line, :src_at

      def initialize(splat_expr, line, src_at = -1)
        @splat_expr = splat_expr
        @line = line
        @src_at = src_at
      end

      def to_sexp = "*#{@splat_expr.to_sexp}"
    end

    # **hash, in a Hash or an argument list
    class DoubleSplat < Node
      attr_reader :splat_expr, :line, :src_at

      def initialize(splat_expr, line, src_at = -1)
        @splat_expr = splat_expr
        @line = line
        @src_at = src_at
      end

      def to_sexp = "**#{@splat_expr.to_sexp}"
    end

    class IVar < Node
      attr_reader :name, :src_at   # without the "@"

      def initialize(name, src_at = -1)
        @name = name
        @src_at = src_at
      end

      def to_sexp = "@#{@name}"
    end

    # A name alone: a local, or a helper called without arguments. declared:
    # the template assigns it before, so it is a local, nil until then.
    class LVar < Node
      attr_reader :name, :line, :src_at, :declared
      # early: whether the template assigns the name, but only further down.
      attr_accessor :early

      def initialize(name, line, src_at = -1, declared = false)
        @name = name
        @line = line
        @src_at = src_at
        @declared = declared
        @early = false
      end

      def to_sexp = @name
    end

    # A call's block: one written within its tag, `{ |a, b| expr }` or
    # `do |a, b| expr end` (brace: true, brace_expr the expression), or one
    # that spans tags (brace: false, the tags up to `end` in body_nodes).
    # passed: what `&x` passes, for a block that is no more than that; its
    # params and brace_expr are then what calling x comes to.
    class BlockNode < Node
      attr_reader :params, :brace, :brace_expr, :body_nodes, :line
      attr_accessor :param_list, :passed

      def initialize(params, brace, brace_expr, line)
        @params = params
        @brace = brace
        @brace_expr = brace_expr
        @line = line
        @body_nodes = Node.list
        @param_list = ParamList.new
        @passed = nil
      end

      def to_sexp
        given = @passed
        return "&#{given.to_sexp}" unless given.nil?

        inner = @brace ? @brace_expr.to_sexp : "(#{Cybertrain::Template.sexp_list(@body_nodes)})"
        "{|#{Cybertrain::Template.params_sexp(@params, @param_list)}| #{inner}}"
      end
    end

    # ->(x) { expr }, lambda { |x| expr } (strict: as many arguments as
    # parameters) and proc { |x| expr }.
    class LambdaNode < Node
      attr_reader :params, :param_list, :lambda_body, :strict, :line, :src_at

      def initialize(params, param_list, lambda_body, strict, line, src_at = -1)
        @params = params
        @param_list = param_list
        @lambda_body = lambda_body
        @strict = strict
        @line = line
        @src_at = src_at
      end

      def to_sexp
        "(#{@strict ? "lambda" : "proc"} |#{Cybertrain::Template.params_sexp(@params, @param_list)}| " \
          "#{@lambda_body.to_sexp})"
      end
    end

    # Calls what an `&x` was given with the block's arguments: the body of its
    # BlockNode. slot: the name x's value is kept under meanwhile.
    class PassedCall < Node
      attr_reader :slot, :args_name, :line

      def initialize(slot, args_name, line)
        @slot = slot
        @args_name = args_name
        @line = line
      end

      def to_sexp = "(passed #{@slot})"
    end

    # a; b: several statements, whose value is the last one's.
    class Seq < Node
      attr_reader :statements

      def initialize(statements)
        @statements = statements
      end

      def to_sexp = "(seq #{Cybertrain::Template.sexp_list(@statements)})"
    end

    # A `case` within one tag, as a value: CaseNode with an expression for
    # each body.
    class CaseExpr < Node
      attr_reader :subject, :bare, :when_values, :when_exprs, :else_expr, :line

      def initialize(subject, bare, when_values, when_exprs, else_expr, line)
        @subject = subject
        @bare = bare
        @when_values = when_values
        @when_exprs = when_exprs
        @else_expr = else_expr
        @line = line
      end

      def to_sexp
        s = +"(case #{@bare ? "_" : @subject.to_sexp}"
        i = -1
        @when_values.each do |values|
          i += 1
          s << " (when (#{Cybertrain::Template.sexp_list(values)}) #{@when_exprs[i].to_sexp})"
        end
        s << " (else #{@else_expr.to_sexp}))"
        s
      end
    end

    # defined?(x), of a local or an instance variable
    class DefinedNode < Node
      attr_reader :defined_expr, :src_at

      def initialize(defined_expr, src_at = -1)
        @defined_expr = defined_expr
        @src_at = src_at
      end

      def to_sexp = "(defined? #{@defined_expr.to_sexp})"
    end

    # A capitalised name (`Article`, `Foo::Bar`), parsed only with the console's
    # `constants: true` (templates refuse constants). The interpreter asks
    # the helpers' `constant(name)` hook for its value. A distinctive reader
    # name (spikes/NOTES.md rules 10/34).
    class ConstRef < Node
      attr_reader :const_name, :line

      def initialize(const_name, line)
        @const_name = const_name
        @line = line
      end

      def to_sexp = @const_name
    end

    # recv.name(args, key: value), recv&.name, or a helper call name(args)
    # when recv is nil. call_block: the BlockNode of a call with a receiver
    # (`items.map { |x| x }`), else nil. src_at is where the name starts, not
    # the receiver; kwarg_ats holds each keyword's. An argument may be a Splat,
    # and the keyword "**" stands for a `**hash`, its value a DoubleSplat.
    # index_call: `name [0]`, which is the item of a local `name`, as the
    # partial may be given one, and else a call with an Array. index_only: that
    # call is none Ruby would take, so it is an error. index_more: of
    # `name [0], 1`, the name, else "". local_reading: of `show name [0], 1`,
    # which has such a call for its only argument, the call it is when there is
    # a local of that name (its index_more), else nil.
    class Call < Node
      # The methods that do with the block of `x.map.with_index(1) { |a, i| }`
      # what they do with their own.
      WITHOUT_BLOCK = %w[map collect select filter reject group_by sort_by min_by max_by find detect].freeze

      attr_reader :recv, :name, :args, :kwarg_names, :kwarg_values, :safe_nav, :line, :kwarg_ats, :src_at
      attr_accessor :index_call, :index_only, :index_more, :local_reading, :early
      attr_reader :call_block

      def initialize(recv, name, args, kwarg_names, kwarg_values, safe_nav, line, kwarg_ats, src_at = -1)
        @recv = recv
        @name = name
        @args = args
        @kwarg_names = kwarg_names
        @kwarg_values = kwarg_values
        @safe_nav = safe_nav
        @line = line
        @kwarg_ats = kwarg_ats
        @src_at = src_at
        @call_block = nil
        @index_call = false
        @index_only = false
        @index_more = ""
        @early = false
        @local_reading = nil
      end

      # Sets call_block, nil for none, in both readings.
      def take_block(block)
        @call_block = block
        other = @local_reading
        other.take_block(block) unless other.nil?
        nil
      end

      # Whether its arguments are not all written in it.
      def splat?
        return true if @kwarg_names.include?("**")

        @args.each do |arg|
          case arg
          when Splat then return true
          end
        end
        false
      end

      def to_sexp
        s = +"(#{@safe_nav ? "&." : "."}#{@name}"
        r = @recv
        s << " #{r.nil? ? "_" : r.to_sexp}"
        @args.each { |a| s << " #{a.to_sexp}" }
        i = -1
        @kwarg_names.each do |k|
          i += 1
          s << (k == "**" ? " #{@kwarg_values[i].to_sexp}" : " #{k}: #{@kwarg_values[i].to_sexp}")
        end
        b = @call_block
        s << " #{b.to_sexp}" unless b.nil?
        s << ")"
        other = @local_reading
        return "(local? #{other.index_more} #{other.to_sexp} #{s})" unless other.nil?

        s
      end
    end

    # + - * / % ** == != === =~ !~ <=> < > <= >= << >> & | ^ && || (`and` and
    # `or` are && and ||)
    class BinOp < Node
      attr_reader :op, :left, :right, :line

      def initialize(op, left, right, line)
        @op = op
        @left = left
        @right = right
        @line = line
      end

      def to_sexp = "(#{@op} #{@left.to_sexp} #{@right.to_sexp})"
    end

    # -x, +x and ~x
    class UnaryOp < Node
      attr_reader :op, :operand, :line

      def initialize(op, operand, line)
        @op = op
        @operand = operand
        @line = line
      end

      def to_sexp = "(#{@op}@ #{@operand.to_sexp})"
    end

    class NotNode < Node
      attr_reader :expr

      def initialize(expr)
        @expr = expr
      end

      def to_sexp = "(! #{@expr.to_sexp})"
    end

    class Ternary < Node
      attr_reader :cond, :then_expr, :else_expr

      def initialize(cond, then_expr, else_expr)
        @cond = cond
        @then_expr = then_expr
        @else_expr = else_expr
      end

      def to_sexp = "(?: #{@cond.to_sexp} #{@then_expr.to_sexp} #{@else_expr.to_sexp})"
    end

    # "a #{b} c": parts are StrLit pieces and expressions, in order.
    class Interp < Node
      attr_reader :parts, :src_at

      def initialize(parts, src_at = -1)
        @parts = parts
        @src_at = src_at
      end

      def to_sexp = "(str #{Cybertrain::Template.sexp_list(@parts)})"
    end

    # target[index] (not `recv`: Call#recv is nullable, this one is not), and
    # target[index, count], an IndexPair in index_expr.
    class IndexNode < Node
      attr_reader :index_target, :index_expr, :line

      def initialize(target, index_expr, line)
        @index_target = target
        @index_expr = index_expr
        @line = line
      end

      def to_sexp = "([] #{@index_target.to_sexp} #{@index_expr.to_sexp})"
    end

    class IndexPair < Node
      attr_reader :pair_first, :pair_second

      def initialize(pair_first, pair_second)
        @pair_first = pair_first
        @pair_second = pair_second
      end

      def to_sexp = "#{@pair_first.to_sexp} #{@pair_second.to_sexp}"
    end
  end
end
