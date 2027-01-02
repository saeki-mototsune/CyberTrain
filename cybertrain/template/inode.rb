# Cybertrain::Template::INode -- the tree the interpreter actually walks.
#
# The parser's class-per-node AST reads well but costs a polymorphic dispatch
# per node under Spinel (2.7x slower, spikes/NOTES.md spike 3). Compile
# converts it once into INodes: one class, an Integer kind, and typed slots
# whose meaning depends on the kind. Absent children are the LEAF / NO_KIDS
# sentinels, never nil, so every slot keeps a single static type.
#
# Every accessor carries an "i" prefix (ikind, istr, ia ...): the interpreter
# reads INodes out of polymorphic Arrays, and Spinel types `n.kind` as the
# union of every class's `kind` (Token#kind is a Symbol), which turned each
# kind test into a boxed comparison (spikes/NOTES.md rule 10).
#
#   ikind          slots used
#   K_TEXT         istr (the text)
#   K_OUT(_RAW)    ia (expression)
#   K_STMT         ia (expression, value discarded)
#   K_ASSIGN       istr (the local's name, or an instance variable's with its "@"), ia (expression); a statement,
#                  or a value in an expression
#   K_IF/K_UNLESS  ia (condition), ikids (then), ikids2 (else; an elsif is a nested K_IF)
#   K_CASE         ia (subject, LEAF for `case` alone), ikids (the branches, two slots each: a K_ARRAY whose ikids
#                  are the `when` values, then a K_BODY whose ikids are the branch's body),
#                  ikids2 (else)
#   K_BODY         ikids (a list of statements; only ever a K_CASE branch, never evaluated)
#   K_EACH         ia (collection), inames (block params), ikids (body), iint (1 = each_with_index),
#                  ipairs (the block's variables: those the template assigns first in it),
#                  ilater (those of them that a block around it assigns too, further down),
#                  ib (K_PARAMS, see below; also of K_BLOCK_CALL, K_BLOCK and K_LAMBDA)
#   K_BLOCK_CALL   ia (the K_CALL), inames (block params), ikids (body), iint (1 = <%= %>), ipairs, ilater
#   K_CALL         ia (receiver, LEAF for a helper call), istr/isym (method name),
#                  ikids (positional args), ipairs/ikids2 (keyword names/values), iint (1 = &.),
#                  ib (the K_BLOCK of `name { |x| ... }` / `do |x| ... end`, or a K_BLOCK_PASS, else LEAF)
#   K_BLOCK        inames (block params), ipairs and ilater (as K_EACH),
#                  ikids (what Interpreter#capture renders: the body, its last statement as
#                  K_VALUE_OUT), ic (what gives the block's value: that last statement itself),
#                  ikids2 (the statements before it)
#   K_STR/INT/FLOAT/SYM   istr / iint / iflt / isym
#   K_IVAR/K_LVAR  istr (the name; an instance variable's with its "@") ; K_LVAR iint (1 = assigned
#                  before in the template, so never a helper call)
#   K_ARRAY        ikids ; K_INTERP ikids
#   K_HASH         ikids2 (the keys, K_SYM or K_STR) + ikids (the values)
#   binary ops     ia, ib ; istr (the operator, for error messages)
#   K_NOT          ia ; K_TERNARY ia ? ib : ic ; K_INDEX ia[ib] ; K_INDEX2 ia[ib, ic]
#   K_UNARY        istr (-, + or ~), ia
#   K_SEQ          ikids (evaluated in order; the last one's value)
#   K_RANGE        ia, ib (K_NIL for an open end), iint (1 = ...)
#   K_REGEX        irx (built once, here) ; K_REGEX_DYN ikids (as K_INTERP), iint (Regexp.new's options)
#   K_DYNSYM       ia (the text)
#   K_SPLAT        ia (*list: in K_ARRAY, the arguments of K_CALL, the values of a `when`)
#   K_DSPLAT       ia (**hash: a value of K_CALL's ikids2 or of K_MIXED_HASH), iint (a TEXT_ constant: which text
#                  keys the call refuses in it)
#   K_MIXED_HASH   K_HASH with any keys (LEAF beside a K_DSPLAT), iint (a TEXT_ constant: what `"#{x}": value` may
#                  not name)
#   K_CASE_VALUE   ia (as K_CASE), ikids (two slots each: a K_ARRAY of `when` values, an expression), ic (else)
#   K_DEFINED      ia (a K_LVAR or K_IVAR)
#   K_PARAMS       ikids (K_PARAMs), iint (1 = takes a lone Array argument apart). LEAF when inames, two names
#                  at most, say it all
#   K_PARAM        iint (a PARAM_ constant), istr (the name), ia (PARAM_DEFAULT's value, PARAM_INDEX's K_INDEX),
#                  ib (PARAM_GROUP's K_PARAMS)
#   K_LAMBDA       inames, ib, ipairs, ilater (as K_BLOCK), ic (the body), iint (1 = strict about its arguments)
#   K_BLOCK_PASS   ia (what `&x` gives), istr (the name its value is kept under), ib (the K_BLOCK that calls it)
#   K_PASSED_CALL  istr (that name), inames (one: the block's arguments as an Array)
#   K_EARLY        a K_LVAR of a name that the template assigns only further down: in a loop that variable may be
#                  there already, and Ruby does not see it here. istr (the name: a given local, or a helper)
#   K_SPACED_CALL  `name [0]`, a K_CALL that is ikids[0] when `name` is a local ; iint (bits: 1 = an error when it is
#                  none, EARLY = the name is as in K_EARLY)
#   K_NAME_ARRAY   its K_ARRAY: istr (the name), the item of that local when it is one ; iint (EARLY)
#   K_VALUE_OUT    ia (the last statement of a helper's block: where the block printed only blanks, they make way
#                  for its value, a String, or for nothing)
#   K_JUMP         iint (JUMP_NEXT or JUMP_BREAK), ia (its value)
#   K_FLOW         ia (a statement that a `next` or `break` may leave, so that what follows it must ask), ikids (it)
#   K_WHILE        ia (condition), ikids (body), iint (bits: 1 = until, 2 = the body runs before the first question)
#   K_FOR          ia (collection), ib (K_PARAMS: what its items are assigned to), ikids (body)
#   K_RESCUE       ia, ib (the value when ia raises)
#   K_MULTI        ia (the value taken apart), ib (K_PARAMS: what it is assigned to)
#   K_STORE        ia (a K_INDEX: what is set), ib (value), iint (the kind of `+` in `+=`, 0 for `=`), istr (`+`)
#   K_DEFAULT      istr (a local of a `locals:` comment), ia (what it is unless given)
#   K_LOOP         ib (the K_BLOCK of `loop do`)
#   K_NUMBERED     `x.map.with_index(1) { }`: a K_CALL of `map` on x; ikids (the first number, none for 0), iint as
#                  K_CALL, iflt (1.0 = `x.map.each { }`, which has no numbers)
#   K_READING      `show name [0], 1`: istr (the name), ia (the call when it is a local), ib (the call when it is
#                  not), iint (EARLY)
#   K_CONST        istr (the constant's name; console only, Parser constants: true)
# isplat: whether a K_SPLAT or K_DSPLAT is among the ikids of a K_ARRAY, a K_NAME_ARRAY or a call, or the ikids2 of a
# call: those that have none, most, are evaluated without a question per item.
# iline is the template line for error messages (0 where none is needed).
require "cybertrain/blank"
require "cybertrain/template/ast"

module Cybertrain
  module Template
    class INode
      # Frequent kinds first: the interpreter tests them in this order.
      K_TEXT = 0
      K_OUT = 1
      K_CALL = 2
      K_LVAR = 3
      K_IVAR = 4
      K_STR = 5
      K_OUT_RAW = 6
      K_IF = 7
      K_UNLESS = 8
      K_EACH = 9
      K_BLOCK_CALL = 10
      K_STMT = 11
      K_ASSIGN = 12
      K_INT = 13
      K_FLOAT = 14
      K_SYM = 15
      K_NIL = 16
      K_TRUE = 17
      K_FALSE = 18
      K_ARRAY = 19
      K_HASH = 20
      K_AND = 21
      K_OR = 22
      K_EQ = 23
      K_NEQ = 24
      K_LT = 25
      K_GT = 26
      K_LE = 27
      K_GE = 28
      K_ADD = 29
      K_SUB = 30
      K_MUL = 31
      K_DIV = 32
      K_MOD = 33
      K_NOT = 34
      K_TERNARY = 35
      K_INTERP = 36
      K_INDEX = 37
      K_NONE = 38   # LEAF: "no node here"
      K_CASE = 39
      K_BODY = 40
      K_BLOCK = 41
      # Rarely evaluated: Interpreter#eval_rare and #eval_operator.
      K_SEQ = 42
      K_UNARY = 43
      K_RANGE = 44
      K_REGEX = 45
      K_REGEX_DYN = 46
      K_DYNSYM = 47
      K_SPLAT = 48
      K_DSPLAT = 49
      K_MIXED_HASH = 50
      K_CASE_VALUE = 51
      K_DEFINED = 52
      K_PARAMS = 53
      K_PARAM = 54
      K_LAMBDA = 55
      K_BLOCK_PASS = 56
      K_PASSED_CALL = 57
      K_SPACED_CALL = 58
      K_NAME_ARRAY = 59
      K_VALUE_OUT = 60
      K_INDEX2 = 61
      K_FLOW = 62
      K_JUMP = 63
      K_WHILE = 64
      K_FOR = 65
      K_RESCUE = 66
      K_MULTI = 67
      K_STORE = 68
      K_DEFAULT = 69
      # Binary operators, a run of their own.
      K_CMP = 70
      K_MATCH = 71
      K_NMATCH = 72
      K_CASE_EQ = 73
      K_POW = 74
      K_LSHIFT = 75
      K_RSHIFT = 76
      K_BIT_AND = 77
      K_BIT_OR = 78
      K_BIT_XOR = 79
      K_LOOP = 80
      K_NUMBERED = 81
      K_READING = 82
      K_EARLY = 83
      # Console only (ExprParser constants: true). Numbered apart from the
      # template kinds so that kinds added to templates keep their own run.
      K_CONST = 90

      PARAM_ONE = 0
      PARAM_DEFAULT = 1
      PARAM_REST = 2
      PARAM_GROUP = 3
      PARAM_LOCAL = 4
      # `h[k]`, in a multiple assignment.
      PARAM_INDEX = 5

      # A bit beside 1.
      EARLY = 2

      JUMP_NEXT = 1
      JUMP_BREAK = 2

      # Shared, never mutated: Compile always builds new Arrays for real lists.
      # The seed blocks never run; they only give the Arrays their element
      # type (spikes/NOTES.md rule 9).
      NO_NAMES = Array.new(0) { "" }
      NO_KIDS = Array.new(0) { INode.new(K_NONE, 0) }
      NO_REGEX = Regexp.new("(?!)")

      # What the keys of a call's `**hash` that are text, so maybe a request's,
      # must not name (Compile.text_rule): nothing, or the options that a Symbol
      # names in an address, in a translation and in form_with, or anything.
      TEXT_FREE = 0
      TEXT_ADDRESS = 1
      TEXT_TRANSLATION = 2
      TEXT_FORM = 3
      TEXT_NONE = 4
      # `escape:` of `tag.p`, which Rails reads as a Symbol alone.
      TEXT_TAG = 5
      # What link_to and button_to read themselves, LINK_OPTIONS and
      # BUTTON_OPTIONS.
      TEXT_LINK = 6
      TEXT_BUTTON = 7
      # Where an asset is asked for, ASSET_OPTIONS.
      TEXT_ASSET = 8
      # FORM_TAG_OPTIONS.
      TEXT_FORM_TAG = 9
      LINK_OPTIONS = %w[method remote].freeze
      BUTTON_OPTIONS = %w[method remote params form form_class authenticity_token].freeze
      ASSET_OPTIONS = %w[host protocol].freeze
      # What form_tag reads itself, as `html:` of form_with does, and what
      # form_with and form_for read.
      FORM_TAG_OPTIONS = %w[method multipart remote authenticity_token enforce_utf8 action].freeze
      FORM_OPTIONS = (FORM_TAG_OPTIONS + %w[model scope url format html local namespace index as
                                            skip_enforcing_utf8]).freeze

      attr_accessor :ikind, :istr, :iint, :iflt, :isym, :ia, :ib, :ic, :ikids, :ikids2, :inames, :ipairs, :iline,
                    :irx, :isplat, :ilater

      # The child slots start out pointing at the node itself so that they
      # are never nil (LEAF is built this way); Compile.node then points them
      # at LEAF.
      def initialize(kind, line)
        @ikind = kind
        @iline = line
        @istr = ""
        @iint = 0
        @iflt = 0.0
        @isym = :_
        @ia = self
        @ib = self
        @ic = self
        @ikids = NO_KIDS
        @ikids2 = NO_KIDS
        @inames = NO_NAMES
        @ipairs = NO_NAMES
        @ilater = NO_NAMES
        @irx = NO_REGEX
        @isplat = false
      end

      # A fresh, typed, empty Array<INode>.
      def self.list = Array.new(0) { INode.new(K_NONE, 0) }
    end

    INode::LEAF = INode.new(INode::K_NONE, 0)

    module Compile
      def self.convert(nodes)
        out = INode.list
        nodes.each do |n|
          made = convert_node(n)
          out << (left?(made) ? flow(made) : made)
        end
        out
      end

      # An item of a list of nodes, typed: Spinel does not know what is in an
      # Array of objects, and a slot of INode one such value is stored in would
      # be a boxed one in every node.
      def self.inode_of(item)
        case item
        when INode then return item
        end
        INode::LEAF
      end

      # Names out of the AST, typed as those of INode are for the same reason.
      # Frozen: the interpreter stores a value under a keyword's name on every
      # evaluation (eval_kwargs), and a Hash copies an unfrozen String key.
      def self.names_of(list)
        out = Array.new(0) { "" }
        list.each { |name| out << "#{name}".freeze }
        out
      end

      def self.flow(n)
        t = unary(INode::K_FLOW, inode_of(n), 0)
        one = INode.list
        one << n
        t.ikids = one
        t
      end

      # Whether a `next` or `break` in the statement n ends the list it is in,
      # so none of a block or a loop within n. The lists in n are converted:
      # what ends them is a K_FLOW.
      def self.left?(n)
        case n.ikind
        when INode::K_JUMP, INode::K_FLOW then true
        when INode::K_STMT then left?(n.ia)
        when INode::K_TERNARY then left?(n.ib) || left?(n.ic)
        when INode::K_AND, INode::K_OR then left?(n.ib)
        when INode::K_RESCUE then left?(n.ia) || left?(n.ib)
        when INode::K_SEQ then any_left?(n.ikids)
        when INode::K_IF, INode::K_UNLESS then any_left?(n.ikids) || any_left?(n.ikids2)
        when INode::K_CASE then any_left?(n.ikids2) || n.ikids.any? { |branch| any_left?(branch.ikids) }
        when INode::K_CASE_VALUE then left?(n.ic) || any_left?(n.ikids)
        else false
        end
      end

      def self.splat?(nodes)
        nodes.each { |n| return true if n.ikind == INode::K_SPLAT || n.ikind == INode::K_DSPLAT }
        false
      end

      def self.any_left?(nodes)
        nodes.each { |n| return true if left?(n) }
        false
      end

      # A block's body as a helper renders it: where it prints nothing but
      # blanks, the last statement's value counts instead of them, and nothing
      # is left of them when that is no text. Of a body with text of its own
      # that cannot be.
      def self.printing(nodes)
        out = INode.list
        return nodes if text_in?(nodes)

        last = nodes.size - 1
        i = 0
        while i <= last
          out << (i == last ? printed(nodes[i]) : nodes[i])
          i += 1
        end
        # An `if` without an `else` is nil then.
        out << unary(INode::K_VALUE_OUT, node(INode::K_NIL, 0), 0) if out.empty?
        out
      end

      def self.text_in?(nodes)
        nodes.each { |n| return true if n.ikind == INode::K_TEXT && !Blank.text?(n.istr) }
        false
      end

      def self.printed(n)
        case n.ikind
        when INode::K_STMT then return unary(INode::K_VALUE_OUT, inode_of(n.ia), n.iline)
        when INode::K_FLOW then return flow(printed(n.ia))
        when INode::K_IF, INode::K_UNLESS, INode::K_CASE then nil
        else return unary(INode::K_VALUE_OUT, inode_of(n), n.iline)
        end
        t = unary(n.ikind, inode_of(n.ia), n.iline)
        t.ikids2 = printing(n.ikids2)
        if n.ikind == INode::K_CASE
          branches = INode.list
          n.ikids.each { |branch| branches << (branch.ikind == INode::K_BODY ? body_of(branch) : branch) }
          t.ikids = branches
        else
          t.ikids = printing(n.ikids)
        end
        t
      end

      def self.body_of(branch)
        t = node(INode::K_BODY, branch.iline)
        t.ikids = printing(branch.ikids)
        t
      end

      def self.node(kind, line)
        n = INode.new(kind, line)
        n.ia = INode::LEAF
        n.ib = INode::LEAF
        n.ic = INode::LEAF
        n
      end

      def self.unary(kind, a, line)
        n = node(kind, line)
        n.ia = a
        n
      end

      def self.binary_kind(op)
        case op
        when "&&" then INode::K_AND
        when "||" then INode::K_OR
        when "==" then INode::K_EQ
        when "!=" then INode::K_NEQ
        when "<" then INode::K_LT
        when ">" then INode::K_GT
        when "<=" then INode::K_LE
        when ">=" then INode::K_GE
        when "+" then INode::K_ADD
        when "-" then INode::K_SUB
        when "*" then INode::K_MUL
        when "/" then INode::K_DIV
        when "%" then INode::K_MOD
        when "<=>" then INode::K_CMP
        when "=~" then INode::K_MATCH
        when "!~" then INode::K_NMATCH
        when "===" then INode::K_CASE_EQ
        when "**" then INode::K_POW
        when "<<" then INode::K_LSHIFT
        when ">>" then INode::K_RSHIFT
        when "&" then INode::K_BIT_AND
        when "|" then INode::K_BIT_OR
        when "^" then INode::K_BIT_XOR
        else raise SyntaxError, "cannot compile the operator #{op}"
        end
      end

      def self.convert_node(n)
        case n
        when TextNode
          t = node(INode::K_TEXT, 0)
          t.istr = n.text
          t
        when OutputNode
          unary(n.raw ? INode::K_OUT_RAW : INode::K_OUT, convert_node(n.expr), n.line)
        when StatementNode
          unary(INode::K_STMT, convert_node(n.expr), n.line)
        when AssignNode
          t = unary(INode::K_ASSIGN, convert_node(n.expr), 0)
          t.istr = n.var_name
          t
        when IfNode then convert_if(n)
        when CaseNode then convert_case(n)
        when UnlessNode
          t = unary(INode::K_UNLESS, convert_node(n.cond), n.line)
          t.ikids = convert(n.then_nodes)
          t.ikids2 = convert(n.else_nodes)
          t
        when EachNode
          t = unary(INode::K_EACH, convert_node(n.iter_expr), n.line)
          t.inames = names_of(n.vars)
          t.ib = convert_params(n.vars, n.param_list)
          t.ikids = convert(n.body_nodes)
          block_variables(t, n.param_list)
          t.iint = n.with_index ? 1 : 0
          item_only(t) if !n.with_index && indexed?(n.iter_expr)
          t
        when BlockCallNode
          t = unary(INode::K_BLOCK_CALL, convert_node(n.call_expr), n.line)
          refuse_text_before_block(t.ia)
          t.inames = names_of(n.params)
          t.ib = convert_params(n.params, n.param_list)
          t.ikids = printing(convert(n.body_nodes))
          block_variables(t, n.param_list)
          t.iint = n.output ? 1 : 0
          t
        when Call then convert_call(n)
        when LVar
          t = node(n.early ? INode::K_EARLY : INode::K_LVAR, n.line)
          t.istr = n.name
          t.iint = n.declared ? 1 : 0
          t
        when IVar
          t = node(INode::K_IVAR, 0)
          t.istr = "@#{n.name}"
          t
        when ConstRef
          t = node(INode::K_CONST, n.line)
          t.istr = n.const_name
          t
        when StrLit
          t = node(INode::K_STR, 0)
          t.istr = n.str_value
          t
        when IntLit
          t = node(INode::K_INT, 0)
          t.iint = n.int_value
          t
        when FloatLit
          t = node(INode::K_FLOAT, 0)
          t.iflt = n.float_value
          t
        when SymLit
          t = node(INode::K_SYM, 0)
          t.isym = n.sym_name.to_sym
          t
        when NilLit then node(INode::K_NIL, 0)
        when TrueLit then node(INode::K_TRUE, 0)
        when FalseLit then node(INode::K_FALSE, 0)
        when ArrayLit
          t = node(n.index_of.empty? ? INode::K_ARRAY : INode::K_NAME_ARRAY, n.index_line)
          t.istr = n.index_of
          t.iint = INode::EARLY if n.early
          t.ikids = convert(n.items)
          t.isplat = splat?(t.ikids)
          t
        when HashLit
          # What is stored in an empty one (`h[1] = x`) may have any key.
          plain = n.plain? && !n.key_names.empty?
          t = node(plain ? INode::K_HASH : INode::K_MIXED_HASH, n.line)
          t.ikids2 = convert_keys(n)
          t.ikids = convert(n.value_nodes)
          t
        when BinOp
          t = node(binary_kind(n.op), n.line)
          t.istr = n.op
          t.ia = convert_node(n.left)
          t.ib = convert_node(n.right)
          t
        when NotNode then unary(INode::K_NOT, convert_node(n.expr), 0)
        when Ternary
          t = unary(INode::K_TERNARY, convert_node(n.cond), 0)
          t.ib = convert_node(n.then_expr)
          t.ic = convert_node(n.else_expr)
          t
        when Interp
          t = node(INode::K_INTERP, 0)
          t.ikids = convert(n.parts)
          t
        when IndexNode then convert_index(n)
        else convert_rare(n)
        end
      end

      def self.convert_index(n)
        t = unary(INode::K_INDEX, convert_node(n.index_target), n.line)
        key = n.index_expr
        case key
        when IndexPair
          t.ikind = INode::K_INDEX2
          t.ib = convert_node(key.pair_first)
          t.ic = convert_node(key.pair_second)
        else t.ib = convert_node(key)
        end
        t
      end

      def self.convert_rare(n)
        case n
        when Seq
          t = node(INode::K_SEQ, 0)
          t.ikids = convert(n.statements)
          t
        when UnaryOp
          t = unary(INode::K_UNARY, convert_node(n.operand), n.line)
          t.istr = n.op
          t
        when RangeLit
          t = unary(INode::K_RANGE, convert_node(n.low), n.line)
          t.ib = convert_node(n.high)
          t.iint = n.exclusive ? 1 : 0
          t
        when RegexLit then convert_regex(n)
        when DynamicSym then unary(INode::K_DYNSYM, convert_node(n.sym_text), 0)
        when Splat then unary(INode::K_SPLAT, convert_node(n.splat_expr), n.line)
        when DoubleSplat then unary(INode::K_DSPLAT, convert_node(n.splat_expr), n.line)
        when CaseExpr then convert_case_value(n)
        when DefinedNode then unary(INode::K_DEFINED, convert_node(n.defined_expr), 0)
        when LambdaNode
          t = node(INode::K_LAMBDA, n.line)
          t.inames = names_of(n.params)
          t.ib = convert_params(n.params, n.param_list)
          t.ic = convert_node(n.lambda_body)
          block_variables(t, n.param_list)
          t.iint = n.strict ? 1 : 0
          t
        when PassedCall
          t = node(INode::K_PASSED_CALL, n.line)
          t.istr = n.slot
          names = Array.new(0) { "" }
          names << "#{n.args_name}"
          t.inames = names
          t
        else convert_flow(n)
        end
      end

      def self.convert_flow(n)
        case n
        when JumpNode
          t = unary(INode::K_JUMP, convert_node(n.expr), n.line)
          t.iint = n.jump_word == "next" ? INode::JUMP_NEXT : INode::JUMP_BREAK
          t
        when WhileNode
          t = unary(INode::K_WHILE, convert_node(n.cond), n.line)
          t.ikids = convert(n.body_nodes)
          t.iint = (n.negated ? 1 : 0) + (n.body_first ? 2 : 0)
          t
        when ForNode
          t = unary(INode::K_FOR, convert_node(n.iter_expr), n.line)
          t.ib = convert_param_list(n.target_nodes, false)
          t.ikids = convert(n.body_nodes)
          t
        when RescueNode
          t = unary(INode::K_RESCUE, convert_node(n.expr), n.line)
          t.ib = convert_node(n.rescue_expr)
          t
        when MultiAssign
          t = unary(INode::K_MULTI, convert_node(n.expr), n.line)
          t.ib = convert_param_list(n.target_nodes, true)
          t
        when StoreNode
          t = unary(INode::K_STORE, convert_node(n.store_target), n.line)
          t.ib = convert_node(n.expr)
          t.istr = n.store_op
          t.iint = binary_kind(n.store_op) unless n.store_op.empty?
          t
        when LocalDefault
          t = unary(INode::K_DEFAULT, convert_node(n.expr), n.line)
          t.istr = n.var_name
          unary(INode::K_STMT, t, n.line)
        else
          raise SyntaxError, "cannot compile #{n.to_sexp}"
        end
      end

      # A regular expression without an interpolation is built here, once.
      def self.convert_regex(n)
        text = +""
        plain = true
        n.regex_parts.each do |part|
          case part
          when StrLit then text << part.str_value
          else plain = false
          end
        end
        t = node(plain ? INode::K_REGEX : INode::K_REGEX_DYN, n.line)
        t.iint = n.regex_options
        if plain
          t.irx = Regexp.new("#{text}", n.regex_options)
        else
          t.ikids = convert(n.regex_parts)
        end
        t
      end

      def self.convert_keys(n)
        out = INode.list
        i = 0
        while i < n.key_nodes.size
          key = n.key_texts[i] == "**" ? INode::LEAF : convert_node(n.key_nodes[i])
          # Frozen, as names_of has it.
          key.istr = "#{key.istr}".freeze if key.ikind == INode::K_STR
          out << key
          i += 1
        end
        out
      end

      # The K_PARAMS of a block's or a lambda's parameters, LEAF when the
      # names say it all.
      def self.convert_params(names, list)
        return INode::LEAF if list.simple? && names.size <= 2

        params = list.param_nodes
        if params.empty?
          # `_1` to `_3`, which the body alone names.
          params = Node.list
          names.each { |name| params << ParamNode.new("one", name, NilLit.new, Node.list) }
        end
        convert_param_list(params, list.spreads)
      end

      def self.convert_param_list(params, spreads)
        t = node(INode::K_PARAMS, 0)
        kids = INode.list
        count = 0
        params.each do |param|
          case param
          when ParamNode
            kids << convert_param(param)
            count += 1 unless param.param_kind == "local"
          end
        end
        t.ikids = kids
        t.iint = count > 1 || spreads ? 1 : 0
        t
      end

      def self.convert_param(param)
        t = node(INode::K_PARAM, 0)
        t.istr = param.param_name
        case param.param_kind
        when "one" then t.iint = INode::PARAM_ONE
        when "default"
          t.iint = INode::PARAM_DEFAULT
          t.ia = convert_node(param.param_default)
        when "rest" then t.iint = INode::PARAM_REST
        when "group"
          t.iint = INode::PARAM_GROUP
          t.ib = convert_param_list(param.param_items, true)
        when "index"
          t.iint = INode::PARAM_INDEX
          t.ia = convert_node(param.param_default)
        else t.iint = INode::PARAM_LOCAL
        end
        t
      end

      # Gives t, a K_EACH, K_BLOCK_CALL, K_BLOCK or K_LAMBDA, the variables of
      # its block.
      def self.block_variables(t, list)
        t.ipairs = names_of(list.own_names)
        t.ilater = names_of(list.later_names)
        nil
      end

      # Adds to out the names that the interpreter asks of whether the template
      # was given them: the ilater names of nodes, those read early, and all in
      # them.
      def self.later_names(nodes, out)
        nodes.each { |node| later_names_in(node, out) }
        nil
      end

      def self.later_names_in(node, out)
        kind = node.ikind
        return nil if kind == INode::K_NONE || kind == INode::K_TEXT

        node.ilater.each { |name| out << "#{name}" unless out.include?(name) }
        out << "#{node.istr}" if early?(node) && !out.include?(node.istr)
        later_names_in(node.ia, out)
        # The other slots of a K_FLOW hold the same node once more.
        return nil if kind == INode::K_FLOW

        later_names_in(node.ib, out)
        later_names_in(node.ic, out)
        later_names(node.ikids2, out)
        # Those of a K_BLOCK are what ic and ikids2 hold.
        later_names(node.ikids, out) unless kind == INode::K_BLOCK
      end

      def self.early?(node)
        case node.ikind
        when INode::K_EARLY then true
        when INode::K_SPACED_CALL, INode::K_NAME_ARRAY, INode::K_READING then (node.iint & INode::EARLY) != 0
        else false
        end
      end

      # Whether nodes hold what needs the blocks around it on the interpreter's
      # stack: a K_LAMBDA or a K_RESCUE.
      def self.tracks?(nodes)
        nodes.each { |node| return true if tracks_in?(node) }
        false
      end

      def self.tracks_in?(node)
        kind = node.ikind
        return true if kind == INode::K_LAMBDA || kind == INode::K_RESCUE
        return false if kind == INode::K_NONE
        return true if tracks_in?(node.ib)
        # The other slots of these hold the same nodes once more.
        return tracks?(node.ikids) if kind == INode::K_BLOCK
        return tracks_in?(node.ia) if kind == INode::K_FLOW

        tracks_in?(node.ia) || tracks_in?(node.ic) || tracks?(node.ikids) || tracks?(node.ikids2)
      end

      # The helpers that take an address, a Hash with the options of one
      # included. Their names are reserved, so no application's helper is one.
      URL_CALLS = %w[link_to link_to_if link_to_unless link_to_unless_current button_to url_for current_page?
                     polymorphic_path polymorphic_url edit_polymorphic_path edit_polymorphic_url
                     new_polymorphic_path new_polymorphic_url auto_discovery_link_tag form_tag].freeze

      # The helpers that write the keywords they do not know as attributes, or
      # read their own by any kind of key, as Rails' do. The links and button_to
      # have link_rule.
      TEXT_KEYWORDS = %w[mail_to phone_to sms_to tag content_tag
                         time_tag turbo_frame_tag class_names token_list select_tag label_tag text_field_tag
                         hidden_field_tag check_box_tag submit_tag email_field_tag password_field_tag search_field_tag
                         url_field_tag telephone_field_tag phone_field_tag date_field_tag time_field_tag
                         datetime_field_tag datetime_local_field_tag month_field_tag week_field_tag color_field_tag
                         checkbox_tag button_tag radio_button_tag text_area_tag textarea_tag file_field_tag
                         number_field_tag range_field_tag field_set_tag fieldset_tag image_submit_tag image_tag video_tag audio_tag picture_tag
                         favicon_link_tag preload_link_tag csp_meta_tag javascript_tag number_with_delimiter number_with_precision
                         number_to_human number_to_percentage number_to_currency number_to_human_size].freeze

      # Those that take the address of an asset, beside the names that end as a
      # route's do.
      ASSET_CALLS = %w[stylesheet_link_tag javascript_include_tag path_to_asset path_to_image path_to_javascript
                       path_to_stylesheet path_to_font path_to_audio path_to_video url_to_asset url_to_image
                       url_to_javascript url_to_stylesheet url_to_font url_to_audio url_to_video].freeze

      # Which keys that are text a helper refuses in its `**hash`: text may be a
      # request's, and a Symbol is the template's or the application's own
      # (docs/design.md D271). An application's helper and a component have
      # keywords, which text never names in Ruby.
      def self.text_rule(name, args)
        case name
        when "url_for" then return INode::TEXT_ADDRESS
        when "t", "translate", "l", "localize" then return INode::TEXT_TRANSLATION
        when "form_with", "form_for" then return INode::TEXT_FORM
        # Behind a partial's name they are locals.
        when "render" then return args.empty? || splat?(args) ? INode::TEXT_NONE : INode::TEXT_FREE
        # Behind its attributes they are options.
        when "simple_format" then return args.size > 1 || splat?(args) ? INode::TEXT_NONE : INode::TEXT_FREE
        end
        return INode::TEXT_ADDRESS if name.end_with?("_path") || name.end_with?("_url")
        return INode::TEXT_ASSET if ASSET_CALLS.include?(name)

        TEXT_KEYWORDS.include?(name) ? INode::TEXT_FREE : INode::TEXT_NONE
      end

      # The place of the address among the arguments of a link helper or
      # button_to, -1 for any other helper. With a block link_to and button_to
      # take no name before it.
      def self.address_place(name, block)
        case name
        when "link_to", "button_to" then block ? 0 : 1
        when "form_tag" then 0
        when "link_to_unless_current", "auto_discovery_link_tag" then 1
        when "link_to_if", "link_to_unless" then 2
        else -1
        end
      end

      # text_rule of a call with its address at `place`: the keywords are the
      # address themselves when nothing stands there. Behind a `*list` it
      # cannot be told.
      def self.link_rule(name, args, place)
        return INode::TEXT_NONE if splat?(args)
        return INode::TEXT_ADDRESS if args.size <= place

        case name
        when "button_to" then INode::TEXT_BUTTON
        when "form_tag" then INode::TEXT_FORM_TAG
        when "auto_discovery_link_tag" then INode::TEXT_FREE
        else INode::TEXT_LINK
        end
      end

      # Gives the `**hash` among the keywords of t, a helper's K_CALL, its rule, and the
      # Hash literals in it that are an address theirs. block: whether it has one.
      def self.refuse_text(t, block)
        name = t.istr
        place = address_place(name, block)
        at = -1
        if URL_CALLS.include?(name)
          t.ikids.each do |arg|
            at += 1
            option_keys(arg, place >= 0 && at > place ? link_rule(name, t.ikids, place) : INode::TEXT_ADDRESS)
          end
        end
        # Without a partial's name the Hash in braces is the call's own options.
        t.ikids.each { |arg| option_keys(arg, INode::TEXT_NONE) } if name == "render" && t.ikids.size == 1
        rule = -1
        i = -1
        t.ikids2.each do |value|
          i += 1
          option_keys(value, INode::TEXT_ADDRESS) if %w[form_with form_for].include?(name) && t.ipairs[i] == "url"
          next unless value.ikind == INode::K_DSPLAT

          rule = place < 0 ? text_rule(name, t.ikids) : link_rule(name, t.ikids, place) if rule < 0
          value.iint = rule
          next unless value.ia.ikind == INode::K_MIXED_HASH

          # A Symbol made of text is one, for a keyword of the application's.
          value.ia.iint = rule == INode::TEXT_NONE && name != "render" ? INode::TEXT_FREE : rule
        end
        nil
      end

      # refuse_text once more for the call of `<%= helper do %>`, which is
      # converted before its block is known.
      def self.refuse_text_before_block(t)
        if t.ikind == INode::K_READING
          refuse_text_before_block(t.ia)
          refuse_text_before_block(t.ib)
        elsif t.ikind == INode::K_CALL && t.ia.ikind == INode::K_NONE
          refuse_text(t, true)
        end
        nil
      end

      # A Symbol made of text among the keywords of t, a method's call, which
      # may be one on `tag`; Interpreter#method_kwargs refuses the text itself.
      def self.refuse_escape(t)
        t.ikids2.each { |value| option_keys(value.ia, INode::TEXT_TAG) if value.ikind == INode::K_DSPLAT }
        nil
      end

      # Gives rule to the Hash literal that node is, or may give.
      def self.option_keys(node, rule)
        case node.ikind
        when INode::K_MIXED_HASH then node.iint = rule
        when INode::K_TERNARY
          option_keys(node.ib, rule)
          option_keys(node.ic, rule)
        when INode::K_OR, INode::K_AND
          option_keys(node.ia, rule)
          option_keys(node.ib, rule)
        end
        nil
      end

      # The method Symbol is interned here, once per call site, so the
      # interpreter's dispatch `case`s compare Symbols instead of Strings.
      def self.convert_call(n)
        other = n.local_reading
        unless other.nil?
          t = unary(INode::K_READING, convert_call(other), n.line)
          t.istr = other.index_more
          t.iint = INode::EARLY if other.early
          t.ib = convert_plain_call(n)
          return t
        end
        convert_plain_call(n)
      end

      def self.convert_plain_call(n)
        b = n.call_block
        unless b.nil?
          made = convert_loop(n, b)
          return made unless made.ikind == INode::K_NONE
        end
        t = node(n.index_call ? INode::K_SPACED_CALL : INode::K_CALL, n.line)
        t.istr = n.name
        t.isym = n.name.to_sym
        r = n.recv
        t.ia = convert_node(r) unless r.nil?
        t.ikids = convert(n.args)
        t.ipairs = names_of(n.kwarg_names)
        t.ikids2 = convert(n.kwarg_values)
        t.isplat = splat?(t.ikids) || splat?(t.ikids2)
        r.nil? ? refuse_text(t, !b.nil?) : refuse_escape(t)
        t.iint = n.safe_nav || n.index_only ? 1 : 0
        t.iint |= INode::EARLY if n.index_call && n.early
        return t if b.nil?

        t.ib = convert_block(b)
        item_only(t.ib) if ITEM_ONLY.include?(n.name) && indexed?(r)
        t
      end

      # What an Enumerator of pairs gives a block its two values one by one for,
      # so that a single parameter is the first. All else gives it the pair.
      ITEM_ONLY = %w[each map collect any? all? none? count].freeze

      # Whether n is `x.each_with_index` or `x.each.with_index`.
      def self.indexed?(n)
        case n
        when Call
          named = n.name == "each_with_index" || n.name == "with_index"
          return named && !n.recv.nil? && n.call_block.nil?
        end
        false
      end

      # Has t, a K_EACH or a block, take a pair apart whatever its parameters.
      def self.item_only(t)
        block = t.ikind == INode::K_BLOCK_PASS ? t.ib : t
        if block.ib.ikind == INode::K_PARAMS
          block.ib.iint = 1
        elsif block.inames.size == 1
          block.inames << "&index"
        end
        nil
      end

      # `loop do` and `x.map.with_index(1) do`, LEAF for any other call.
      def self.convert_loop(n, b)
        plain = n.kwarg_names.empty?
        from = n.recv
        if from.nil?
          return INode::LEAF unless n.name == "loop" && plain && n.args.empty?

          t = node(INode::K_LOOP, n.line)
          t.ib = convert_block(b)
          return t
        end
        return INode::LEAF unless plain && %w[with_index each_with_index each].include?(n.name)

        case from
        when Call then return convert_numbered(n, from, b)
        end
        INode::LEAF
      end

      def self.convert_numbered(n, from, b)
        list = from.recv
        plain = from.args.empty? && from.kwarg_names.empty? && from.call_block.nil?
        return INode::LEAF if list.nil? || !plain || !Call::WITHOUT_BLOCK.include?(from.name)

        t = unary(INode::K_NUMBERED, convert_node(list), n.line)
        t.istr = from.name
        t.isym = from.name.to_sym
        t.ikids = convert(n.args)
        t.isplat = splat?(t.ikids)
        t.ib = convert_block(b)
        t.iint = from.safe_nav ? 1 : 0
        t.iflt = 1.0 if n.name == "each"
        t
      end

      # The block of a call (slot layout at the top).
      def self.convert_block(b)
        t = node(INode::K_BLOCK, b.line)
        t.inames = names_of(b.params)
        t.ib = convert_params(b.params, b.param_list)
        block_variables(t, b.param_list)
        if b.brace
          expr = convert_node(b.brace_expr)
          t.ic = expr
          body = INode.list
          body << unary(INode::K_VALUE_OUT, expr, b.line)
          t.ikids = body
          given = b.passed
          return t if given.nil? || expr.ikind != INode::K_PASSED_CALL

          pass = unary(INode::K_BLOCK_PASS, convert_node(given), b.line)
          pass.istr = expr.istr
          pass.ib = t
          return pass
        end
        body = convert(b.body_nodes)
        t.ikids = printing(body)
        last = body.size - 1
        t.ic = last < 0 ? node(INode::K_NIL, 0) : inode_of(body[last])
        before = INode.list
        i = 0
        while i < last
          before << body[i]
          i += 1
        end
        t.ikids2 = before
        t
      end

      # The block of an `&x`, t, with its value kept under slot.
      def self.passed_as(t, slot)
        call = node(INode::K_PASSED_CALL, t.ic.iline)
        call.istr = slot
        call.inames = t.ic.inames
        made = node(INode::K_BLOCK, t.iline)
        made.inames = t.inames
        made.ib = t.ib
        made.ipairs = t.ipairs
        made.ilater = t.ilater
        made.ic = call
        body = INode.list
        body << unary(INode::K_VALUE_OUT, call, t.iline)
        made.ikids = body
        made
      end

      # case: the slot layout is in the table at the top of this file.
      def self.convert_case(n)
        t = unary(INode::K_CASE, n.bare ? INode::LEAF : convert_node(n.subject), n.line)
        branches = INode.list
        i = -1
        n.when_values.each do |values|
          i += 1
          v = node(INode::K_ARRAY, n.line)
          v.ikids = convert(values)
          branches << v
          body = node(INode::K_BODY, n.line)
          body.ikids = convert(n.when_bodies[i])
          branches << body
        end
        t.ikids = branches
        t.ikids2 = convert(n.else_nodes)
        t
      end

      def self.convert_case_value(n)
        t = unary(INode::K_CASE_VALUE, n.bare ? INode::LEAF : convert_node(n.subject), n.line)
        branches = INode.list
        i = 0
        while i < n.when_values.size
          values = node(INode::K_ARRAY, n.line)
          values.ikids = convert(n.when_values[i])
          branches << values
          branches << convert_node(n.when_exprs[i])
          i += 1
        end
        t.ikids = branches
        t.ic = convert_node(n.else_expr)
        t
      end

      # elsif chains become nested K_IFs in the else slot.
      def self.convert_if(n)
        t = unary(INode::K_IF, convert_node(n.cond), n.line)
        t.ikids = convert(n.then_nodes)
        tail = convert(n.else_nodes)
        i = n.elsif_conds.size - 1
        while i >= 0
          branch = unary(INode::K_IF, convert_node(n.elsif_conds[i]), n.line)
          branch.ikids = convert(n.elsif_bodies[i])
          branch.ikids2 = tail
          tail = INode.list
          tail << branch
          i -= 1
        end
        t.ikids2 = tail
        t
      end
    end
  end
end
