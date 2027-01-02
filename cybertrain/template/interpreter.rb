# Cybertrain::Template::Interpreter -- evaluates a compiled template.
#
# Values are plain Ruby objects (nil, true/false, Integer, Float, String,
# Symbol, SafeString, Time, Array, Hash, Range, Regexp, MatchData, Closure,
# Model, Errors, Params) held in the
# environment Hash<String, value>: "@post" is the instance variable, "post"
# the local. A name that starts with "__" is the framework's ("__content").
# Method calls go through per-type allow-lists (call_method), because Spinel
# has no `send`; helper calls (no receiver) go to the HelperBase object.
require "cybertrain/blank"
require "cybertrain/html"
require "cybertrain/value_text"
require "cybertrain/errors"
require "cybertrain/params"
require "cybertrain/model"
require "cybertrain/trace_sink"
require "cybertrain/template/ast"
require "cybertrain/template/inode"
require "cybertrain/template/limits"
require "cybertrain/template/helper_object"

module Cybertrain
  module Views
    # A helper that needs a request (csrf_token, params, ...) called while
    # rendering outside one (Views.render_partial, render_component). Defined
    # here, not in cybertrain/views.rb, because Interpreter#call_helper lets
    # it through unchanged (every other helper error gets the template's
    # "name:line:" prefix and becomes a Template::RuntimeError).
    # @api public
    class OutsideRequest < StandardError
    end
  end

  # Defined here for the same reason as Views::OutsideRequest (the class
  # body is in cybertrain/component.rb): `render component:` of an unknown
  # name reaches the caller as Component::Unknown, not as a
  # Template::RuntimeError.
  class Component
    # @api public
    class Unknown < StandardError
    end
  end

  module Template
    # What templates call without a receiver (link_to, form_with, render ...).
    # Template::Helpers (cybertrain/template/helpers.rb) implements the real
    # set.
    class HelperBase
      # block: the K_BLOCK_CALL INode for `helper do |f| ... end`, else nil;
      # render its body with interp.capture(block, env, arg).
      def helper_call(name, args, kwargs, block, interp, env)
        message = HelperBase.undefined_helper(name, env)
        # `title rescue "-"` is for a local that may not be given.
        raise UnknownCall, message unless args.empty? && kwargs.empty? && block.nil?

        raise RuntimeError, message
      end

      # Around the block of a partial that a component's template renders: the
      # names in it are the component's again.
      # @api private
      def enter_block__partials = nil

      # @api private
      def leave_block__partials = nil

      # Whether helper_call answers the name, found out without calling it.
      def helper_defined?(name, interp, env)
        false
      end

      # The message for a name that is neither a local nor a helper.
      def self.undefined_helper(name, env)
        hint = env.key?("@#{name}") ? " (did you mean @#{name}?)" : ""
        "undefined helper '#{name}'#{hint}"
      end

      # A method call on a value the interpreter has no table for (a
      # FormBuilder, the `tag` builder): subclasses narrow `recv` with `case`
      # and dispatch. block: the call's K_BLOCK INode (`tag.div do ... end`,
      # `x.y { |a| ... }`), else nil; render it with interp.capture(block, env).
      def call_object_method(recv, name_sym, name_str, args, kwargs, block, interp, env)
        raise UnknownCall, "undefined method '#{name_str}' for #{recv.class.name}"
      end

      # The value of a constant (a K_CONST node, which only the console's
      # parser produces: Parser.parse_statement(..., constants: true)).
      # Console::Helpers resolves model names; templates have none.
      def constant(name)
        raise RuntimeError, "constants are not supported: '#{name}'"
      end

      # Whether a method call on a record goes to call_object_method instead
      # of the record's attribute table (the console's update / destroy /
      # save). Templates read records only.
      def model_call?(name_sym)
        false
      end
    end

    class Interpreter
      # max_depth: Views.configure(root, max_render_depth: n) for an app whose
      # partials legitimately recurse (threaded comments, a tree menu) past
      # the default; the page is depth 1 (the layout renders after the page
      # has returned, so it never nests on top of it). The
      # default is Template::MAX_RENDER_DEPTH (template/limits.rb, where the
      # reasoning for 12 lives), the one name the limit has: written bare
      # here and in Engine because `Template::` inside module
      # Cybertrain::Template names the Template class (engine.rb), not the
      # module; the lexical lookup reaches the constant.
      def initialize(helpers, max_depth = MAX_RENDER_DEPTH)
        @helpers = helpers
        @max_depth = max_depth
        @name = ""
        @digest = ""
        # Renders currently open on this interpreter (typed Integer counter).
        @depth = 0
        @last_error = ""
        # The call of the helper that runs (item_value__forms).
        @helper_node = INode::LEAF
        # What `yield` prints in the template that renders now.
        @given = Yielded::NONE
        # Whether <%= %> escapes: false while a `.text.erb` template
        # renders (a mail's text part, docs/design.md D98), as Rails leaves
        # text/plain unescaped.
        @escape = true
        # Whether the blocks that run are kept in @stack: for the lambdas and
        # the `rescue`s of a template, so not where it has none (closures.rb).
        # The blocks around the lambda called now are counted in @lambda_depth.
        @tracks = true
        @stack = BlockStack.new
        @lambda_depth = 0
        # INode::JUMP_NEXT or JUMP_BREAK while a `next` or `break` with the
        # value @flow_value is on its way out of its block or loop, else 0
        # (control.rb).
        @flow = 0
        @flow_value = nil
        # What the block that runs gave, and the one that ended last, for
        # gave_text__forms? (rare_values.rb).
        @gave_text = false
        @printed_nil = false
        @block_text = false
        @block_nil = false
        # The output buffer lives in an ivar rather than being passed down:
        # Spinel strings are immutable C strings that `<<` replaces, and a
        # String parameter appended to inside a nested block call is not
        # written back to the caller.
        @out = String.new
        # Shared empty args/kwargs, seeded with a value and emptied so that
        # Spinel types them Array<value> / Hash<String, value> (rule 9).
        @no_args = []
        @no_args << nil
        @no_args.clear
        @no_kwargs = {}
        @no_kwargs[""] = @no_args
        @no_kwargs.clear
        @no_args.freeze
        @no_kwargs.freeze
      end

      # Renders template into a fresh String. Re-entrant: a helper rendering
      # a partial calls render again on the same interpreter. Every
      # template a program renders comes through here (pages, layouts,
      # partials, components, mailer views), so this is where the telemetry
      # sink is told of them (docs/design.md D220): one question to it when
      # it observes none.
      # given: what its `yield` prints, in a partial with a block or a layout.
      def render(template, env, given = Yielded::NONE)
        # A `break` left the block that a helper still renders for.
        return String.new if @flow != 0

        # Checked before anything is saved or changed, so the raise leaves
        # @depth/@name/@out untouched. @name is still the calling template
        # here; the caller's call_helper then adds its "name:line:" prefix.
        if @depth >= @max_depth
          raise RuntimeError, "partial nesting too deep (> #{@max_depth}): #{template.name} rendered from #{@name} (max_render_depth is #{@max_depth}; raise Config#max_render_depth for partials that legitimately recurse deeper)"
        end

        saved_name = @name
        saved_digest = @digest
        saved_out = @out
        saved_escape = @escape
        saved_tracks = @tracks
        saved_stack = @stack
        saved_given = @given
        @given = given
        @tracks = template.tracks_blocks?
        @stack = BlockStack.new if @tracks
        note_given(template.later_names, env) unless template.later_names.empty?
        @name = template.name
        @digest = template.digest
        @out = String.new
        @escape = !template.name.end_with?(".text.erb")
        @depth = @depth + 1
        sink = Cybertrain.trace_sink
        observed = sink.observes_renders?
        mono = 0
        if observed
          sink.render_started(template.name, sink.sink_micros)
          mono = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
        end
        begin
          exec_nodes(template.nodes, env)
          result = @out
        ensure
          sink.render_finished(Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) - mono) if observed
          @depth = @depth - 1
          @name = saved_name
          @digest = saved_digest
          @out = saved_out
          @escape = saved_escape
          @tracks = saved_tracks
          @stack = saved_stack
          @given = saved_given
        end
        result
      end

      # The name of the template rendering now ("posts/_form.html.erb",
      # "__components/card_component.html.erb"; "" outside a render): the
      # template `t` helper's lazy lookup scope.
      # @return [String]
      def current_template_name = @name

      # Appends HTML to the output of the template or block rendering now
      # (the `cache` helper, D153, which answers nil as Rails').
      def append_raw(html)
        @out << html
        nil
      end

      # The source digest of the template rendering now ("" outside a
      # render): the `cache` helper's key (D153).
      # @return [String]
      def current_template_digest = @digest

      # Renders a helper block's body, binding its first block parameter
      # (`|f|`) to arg; the environment is restored afterwards, also when the
      # body raises, as a `rescue` may go on from there.
      # list: all the arguments, for a block that takes more than one.
      def capture(block, env, arg = nil, list = nil)
        return String.new if @flow != 0

        names = block.inames
        hidden = hidden_by(names, block.ilater, env)
        saved = save_locals(env, hidden)
        fresh = fresh_locals(env, block.ipairs, block.ilater)
        depth = @tracks ? open_scope(hidden, fresh, saved) : -1
        saved_out = @out
        @out = String.new
        noted_text = @gave_text
        noted_nil = @printed_nil
        @gave_text = false
        @printed_nil = false
        begin
          if !list.nil? then bind_arguments(block, env, list)
          elsif block.ib.ikind == INode::K_PARAMS || names.size > 1
            # Without one a lambda (`&f`) is called with none.
            args = []
            args << arg unless arg.nil?
            bind_arguments(block, env, args)
          elsif names.size == 1
            env[names[0]] = arg
          end
          exec_nodes(block.ikids, env)
          print_value(end_flow) if @flow == INode::JUMP_NEXT
          result = @out
          @block_text = @gave_text
          @block_nil = @printed_nil
        ensure
          @out = saved_out
          @gave_text = noted_text
          @printed_nil = noted_nil
          end_block(env, depth, hidden, fresh, saved)
        end
        result
      end

      # Whether a `break` left the block rendered last: what it printed is no
      # result then, and the value of the call that took it is the `break`'s.
      def left_block? = @flow != 0

      # Copies to env what a template rendered in scope, made from env,
      # leaves for the rest of the view: its instance variables and its
      # content_for blocks. Its locals stay its own.
      def share_view_state(scope, env)
        scope.each_key { |key| env[key] = scope[key] if key.start_with?("@") || key.start_with?("__content_") }
        nil
      end

      # A `case` instead of `v == false`: `==` on a polymorphic value goes
      # through the generic (and, for models, user-defined) equality.
      def truthy?(v)
        case v
        when nil then false
        when false then false
        else true
        end
      end

      # <%= %>: nil prints nothing, SafeString passes through, the rest is
      # escaped (not in a `.text.erb` template: @escape).
      def to_output(v)
        case v
        when nil
          @printed_nil = true
          ""
        when SafeString then v.to_s
        when Cybertrain::Model
          # A RichText prints its sanitized HTML (D168).
          return v.html_output__view if v.html_output__view?

          text = to_s_value(v)
          @escape ? escape_html(text) : text
        else
          text = to_s_value(v)
          @escape ? escape_html(text) : text
        end
      end

      # Html.escape's parameter is polymorphic program-wide (SafeString#+
      # passes it one), which makes each of its byte comparisons a boxed
      # one. Most values need no escaping, so they are scanned here with a
      # String-typed parameter and only dirty ones go to Html.escape
      # (measured 286 -> 222 us for a 32 KB page).
      def escape_html(str)
        n = str.bytesize
        i = 0
        while i < n
          b = str.getbyte(i)
          return Html.escape(str) if b == 38 || b == 60 || b == 62 || b == 34 || b == 39
          i += 1
        end
        str
      end

      # Every branch is statically a String: a bare `v` stays polymorphic and
      # drags every `<<` of the result onto Spinel's boxed slow path. Strings
      # and SafeStrings go through to_s, which is typed (every to_s in the
      # program returns a String, see Html.escape) and returns the String
      # itself where an interpolation would copy it. Spinel's interpolation
      # does not call a user-defined to_s, hence "#{v.to_s}" for objects.
      def to_s_value(v)
        case v
        when SafeString then v.to_s
        when String then v.to_s
        when nil then ""
        when Integer then "#{v}"
        when Float then "#{v}"
        when true then "true"
        when false then "false"
        when Symbol then "#{v}"
        when Time then "#{v}"
        when Array, Hash then ValueText.inspected(v)
        when Cybertrain::Model then "#<#{v.class.name} id: #{v.id}>"
        when Range then "#{to_s_value(v.begin)}#{v.exclude_end? ? "..." : ".."}#{to_s_value(v.end)}"
        when MatchData then v[0].to_s
        else "#{v.to_s}"
        end
      end

      # The value of expression node n in env: a literal, a local or ivar
      # of the template, a helper or method call, an operator, an Array or
      # Hash literal. Recursive, and called for every expression a template
      # evaluates, so it holds no block (see the Hash literal case). An
      # unknown node kind raises RuntimeError through fail_at.
      def eval_expr(n, env)
        k = n.ikind
        if k == INode::K_CALL then eval_call(n, env)
        elsif k == INode::K_LVAR
          v = env[n.istr]
          return v unless v.nil? && !env.key?(n.istr)
          # Assigned in the template, but not on the way here.
          return nil if n.iint == 1

          call_helper(n.istr, eval_args(n, env), eval_kwargs(n, env), nil, n, env)
        elsif k == INode::K_IVAR then env[n.istr]
        elsif k == INode::K_STR then n.istr
        elsif k == INode::K_INT then n.iint
        elsif k == INode::K_SYM then n.isym
        elsif k == INode::K_NIL then nil
        elsif k == INode::K_TRUE then true
        elsif k == INode::K_FALSE then false
        elsif k == INode::K_AND
          l = eval_expr(n.ia, env)
          truthy?(l) ? eval_expr(n.ib, env) : l
        elsif k == INode::K_OR
          l = eval_expr(n.ia, env)
          truthy?(l) ? l : eval_expr(n.ib, env)
        elsif k == INode::K_NOT then !truthy?(eval_expr(n.ia, env))
        elsif k == INode::K_EQ then eval_expr(n.ia, env) == eval_expr(n.ib, env)
        elsif k == INode::K_NEQ then !(eval_expr(n.ia, env) == eval_expr(n.ib, env))
        elsif k >= INode::K_LT && k <= INode::K_GE
          c = compare(eval_expr(n.ia, env), eval_expr(n.ib, env), n)
          case k
          when INode::K_LT then c < 0
          when INode::K_GT then c > 0
          when INode::K_LE then c <= 0
          else c >= 0
          end
        elsif k >= INode::K_ADD && k <= INode::K_MOD
          arithmetic(k, n.istr, eval_expr(n.ia, env), eval_expr(n.ib, env), n)
        elsif k == INode::K_TERNARY
          truthy?(eval_expr(n.ia, env)) ? eval_expr(n.ib, env) : eval_expr(n.ic, env)
        elsif k == INode::K_INTERP
          buf = +""
          parts = n.ikids
          j = 0
          while j < parts.size
            buf << to_s_value(eval_expr(parts[j], env))
            j += 1
          end
          buf
        elsif k == INode::K_INDEX then index(eval_expr(n.ia, env), eval_expr(n.ib, env), n)
        elsif k == INode::K_FLOAT then n.iflt
        elsif k == INode::K_ARRAY then eval_array(n, env)
        elsif k == INode::K_HASH
          # while, not each_with_index: a block that captures n, env and
          # hash makes Spinel allocate a heap cell for each of them on every
          # call of eval_expr, Hash literal or not (three objects per
          # expression evaluated; docs/performance-next.md 9).
          hash = {}
          keys = n.ikids2
          vals = n.ikids
          j = 0
          while j < keys.size
            key = keys[j]
            if key.ikind == INode::K_SYM
              hash[key.isym] = eval_expr(vals[j], env)
            else
              hash[key.istr] = eval_expr(vals[j], env)
            end
            j += 1
          end
          hash
        else eval_rare(n, env)
        end
      end

      # block: the call's K_BLOCK INode (`items.map { |x| ... }`), else nil.
      # Array and Hash take blocks on a fixed set of methods
      # (array_block_method, hash_block_method); objects with no table get
      # the block in call_object_method; any other block is a SyntaxError.
      def call_method(recv, name_sym, name_str, args, kwargs, block, env, node)
        case name_sym
        when :nil?, :present?, :blank?, :presence, :in?
          no_block(node, type_name(recv), name_str) unless block.nil?
          return any_method(recv, name_sym, name_str, args, node)
        end

        unless block.nil?
          # A method the type does not have at all is the ordinary
          # "undefined method" (the blockless call raises it); one it has
          # takes no block. Time before Array (spikes/NOTES.md rule 8).
          case recv
          when Time
            call_method(recv, name_sym, name_str, args, kwargs, nil, env, node)
            no_block(node, "Time", name_str)
          when Array then return array_block_method(recv, name_sym, name_str, args, block, env, node, @no_args)
          when Hash then return hash_block_method(recv, name_sym, name_str, args, block, env, node, @no_args)
          when Range then return range_block_method(recv, name_sym, name_str, args, block, env, node)
          when Cybertrain::Errors
            return array_block_method(recv.objects, name_sym, name_str, args, block, env, node, @no_args)
          when Integer
            return integer_block_method(recv, name_sym, name_str, args, kwargs, block, env, node)
          when Cybertrain::Params then return params_block_method(recv, name_sym, name_str, args, block, env, node)
          when SafeString, String
            return string_block_method(recv, name_sym, name_str, args, block, env, node)
          when nil
            # nil is the answer of `try` alone, which takes a block.
            return nil if nil_method(name_sym, name_str, args, node).nil?

            no_block(node, "nil", name_str)
          when Float, Symbol, Regexp, MatchData, Closure, Cybertrain::AttributeError,
            Cybertrain::Model, true, false
            call_method(recv, name_sym, name_str, args, kwargs, nil, env, node)
            no_block(node, type_name(recv), name_str)
          end
        end

        # nil/true/false last: Spinel tests them with a generic equality.
        case recv
        when SafeString then safe_string_method(recv, name_sym, name_str, args, node)
        when String then string_method(recv, name_sym, name_str, args, node)
        when Integer then integer_method(recv, name_sym, name_str, args, kwargs, node)
        when Float then float_method(recv, name_sym, name_str, args, node)
        when Symbol
          undefined(node, name_str, "Symbol") unless name_sym == :to_s
          no_args(args, node, name_str)
          recv.to_s
        # Time before Array, the order spikes/NOTES.md rule 8 asks for (seen
        # on Spinel 2026.09.12; status 8 has its probe on the pinned build).
        when Time then time_method(recv, name_sym, name_str, args, node)
        when Array then array_method(recv, name_sym, name_str, args, node)
        when Hash then hash_method(recv, name_sym, name_str, args, node)
        when Cybertrain::Errors then errors_method(recv, name_sym, name_str, args, node)
        when Cybertrain::AttributeError then record_error_method(recv, name_sym, name_str, node)
        when Cybertrain::Params then params_method(recv, name_sym, name_str, args, node)
        when Cybertrain::Model
          if @helpers.model_call?(name_sym)
            return object_method(recv, name_sym, name_str, args, kwargs, block, env, node)
          end

          v = model_method(recv, name_sym, name_str, node)
          no_args(args, node, name_str)
          v
        when Range then range_method(recv, name_sym, name_str, args, node)
        when Regexp then regexp_method(recv, name_sym, name_str, args, node)
        when MatchData then match_method(recv, name_sym, name_str, args, node)
        when Closure then closure_method(recv, name_sym, name_str, args, node)
        when nil then nil_method(name_sym, name_str, args, node)
        when true, false then truth_method(recv, name_sym, name_str, args, env, node)
        else
          other_method__form(recv, name_sym, name_str, args, kwargs, block, env, node)
        end
      end

      # cybertrain/form_object/templates.rb answers a form object's here.
      # @api private
      def other_method__form(recv, name_sym, name_str, args, kwargs, block, env, node)
        object_method(recv, name_sym, name_str, args, kwargs, block, env, node)
      end

      # A call the helpers answer (HelperBase#call_object_method), with what
      # it raises relocated to this template's line.
      def object_method(recv, name_sym, name_str, args, kwargs, block, env, node)
        result = nil
        @helper_node = node
        begin
          result = @helpers.call_object_method(recv, name_sym, name_str, args, kwargs, block, self, env)
        rescue Cybertrain::Template::CallSyntaxError => e
          raise SyntaxError, "#{@name}:#{node.iline}: #{e.message}"
        rescue Cybertrain::Template::SyntaxError => e
          raise e
        rescue StandardError => e
          # A `break` has left the helper already.
          relocate(e, node) if @flow == 0
        end
        result
      end

      private

      def exec_nodes(nodes, env)
        idx = 0
        count = nodes.size
        while idx < count
          n = nodes[idx]
          idx += 1
          k = n.ikind
          if k == INode::K_TEXT then @out << n.istr
          elsif k == INode::K_OUT
            # First, as the expression may print itself (`<%= x.each do %>`).
            text = to_output(eval_expr(n.ia, env))
            @out << text
          elsif k == INode::K_OUT_RAW
            text = to_s_value(eval_expr(n.ia, env))
            @out << text
          elsif k == INode::K_IF
            exec_nodes(truthy?(eval_expr(n.ia, env)) ? n.ikids : n.ikids2, env)
          elsif k == INode::K_EACH then exec_each(n, env)
          elsif k == INode::K_UNLESS
            exec_nodes(truthy?(eval_expr(n.ia, env)) ? n.ikids2 : n.ikids, env)
          elsif k == INode::K_BLOCK_CALL then exec_block_call(n, env)
          elsif k == INode::K_STMT then eval_expr(n.ia, env)
          elsif k == INode::K_ASSIGN then env[n.istr] = eval_expr(n.ia, env)
          elsif k == INode::K_CASE then exec_nodes(case_branch(n, env), env)
          elsif k == INode::K_FLOW
            exec_nodes(n.ikids, env)
            return nil if @flow != 0
          elsif k == INode::K_VALUE_OUT then print_value(eval_expr(n.ia, env))
          end
        end
        nil
      end

      # `<%= helper do %>` and `<% helper do %>`; answers the helper's value.
      def exec_block_call(n, env)
        call = n.ia
        call = local_there?(call, env) ? call.ia : call.ib if call.ikind == INode::K_READING
        v = call_helper(call.istr, eval_args(call, env), eval_kwargs(call, env), n, call, env)
        v = end_flow if @flow != 0
        @out << to_output(v) if n.iint == 1
        v
      end

      # The value of a helper's block, as Rails' capture prints it: where the
      # block printed only blanks, a String takes their place, escaped unless it
      # is safe, and anything else leaves nothing.
      def print_value(v)
        return nil unless Blank.text?(@out)

        @out = String.new
        case v
        when SafeString, String
          @gave_text = true
          @out << to_output(v)
        end
        nil
      end

      # case/when: the subject is evaluated once, then each branch's values in
      # order until one matches it (when_matches?); the else branch when none
      # does. The slot layout is in cybertrain/template/inode.rb.
      def case_branch(n, env)
        bare = n.ia.ikind == INode::K_NONE
        subject = bare ? true : eval_expr(n.ia, env)
        branches = n.ikids
        i = 0
        while i + 1 < branches.size
          return branches[i + 1].ikids if when_matches?(subject, bare, branches[i].ikids, env)

          i += 2
        end
        n.ikids2
      end

      # `r === l`: the template's `==`, with numbers compared by value (Integer
      # 1 matches Float 1.0, as Ruby's `1.0 === 1` does), and what a Range, a
      # regular expression and a lambda make of it.
      def case_equal?(l, r)
        case l
        when SafeString, String
          case r
          when SafeString, String then return l.to_s == r.to_s
          end
        when Integer
          case r
          when Integer then return l == r
          when Float then return l.to_f == r
          end
        when Float
          case r
          when Integer then return l == r.to_f
          when Float then return l == r
          end
        end
        case r
        when Range then return range_cover?(r, l)
        when Regexp then return regex_matches?(r, l)
        when Closure then return truthy?(call_closure(r, list_of(l), r.lambda_node))
        end
        l == r
      end

      # Answers the collection, or the value of a `break`.
      def exec_each(n, env)
        given = eval_expr(n.ia, env)
        coll = given
        names = n.inames
        one = !names.empty?
        two = names.size > 1
        patterns = n.ib.ikind == INode::K_PARAMS
        case coll
        when Range then coll = range_items(coll, n) unless integer_range?(coll)
        when Cybertrain::Errors then coll = coll.objects
        end
        hidden = hidden_by(names, n.ilater, env)
        saved = save_locals(env, hidden)
        fresh = fresh_locals(env, n.ipairs, n.ilater)
        depth = @tracks ? open_scope(hidden, fresh, saved) : -1
        # A block whose locals are its parameters has nothing to do between turns.
        turns = @tracks || !fresh.empty?
        case coll
        when Array
          i = 0
          while i < coll.size
            item = coll[i]
            next_turn(env, fresh) if turns
            if patterns
              bind_turn(n, env, item, i)
            elsif n.iint == 1
              env[names[0]] = item if one
              env[names[1]] = i if two
            elsif two
              case item
              when Array
                env[names[0]] = item[0]
                env[names[1]] = item[1]
              else
                env[names[0]] = item
                env[names[1]] = nil
              end
            elsif one
              env[names[0]] = item
            end
            exec_nodes(n.ikids, env)
            break if @flow != 0 && left_loop?

            i += 1
          end
        when Hash then exec_each_pair(n, env, coll, fresh)
        when Range then exec_each_number(n, env, coll, fresh)
        when nil then undefined(n, "each", "nil")
        else undefined(n, "each", type_name(coll))
        end
        end_block(env, depth, hidden, fresh, saved)
        @flow == 0 ? given : end_flow
      end

      # exec_each over a Hash. Apart from it, as what a block captures costs the
      # method it is in an allocation each, whatever the collection is.
      def exec_each_pair(n, env, coll, fresh)
        names = n.inames
        patterns = n.ib.ikind == INode::K_PARAMS
        i = 0
        coll.each do |key, value|
          next_turn(env, fresh)
          if names.size > 1 && n.iint == 0 && !patterns
            env[names[0]] = key
            env[names[1]] = value
          else
            pair = []
            pair << key
            pair << value
            if patterns
              bind_turn(n, env, pair, i)
            else
              env[names[0]] = pair unless names.empty?
              env[names[1]] = i if names.size > 1
            end
          end
          exec_nodes(n.ikids, env)
          break if @flow != 0 && left_loop?

          i += 1
        end
        nil
      end

      # One turn's arguments, for parameters that are not one or two names.
      def bind_turn(n, env, item, i)
        args = []
        args << item
        args << i if n.iint == 1
        bind_arguments(n, env, args)
      end

      # Block parameters shadow outer names only inside the block.
      def save_locals(env, names)
        saved = {}
        i = 0
        while i < names.size
          name = names[i]
          saved[name] = env[name] if env.key?(name)
          i += 1
        end
        saved
      end

      def restore_locals(env, names, saved)
        i = 0
        while i < names.size
          name = names[i]
          if saved.key?(name)
            env[name] = saved[name]
          else
            env.delete(name)
          end
          i += 1
        end
        nil
      end

      # Gives the names a block hid their values back, and its own are gone.
      # depth: where it stands in @stack, -1 when it is not kept there.
      def end_block(env, depth, names, fresh, saved)
        return leave_scopes(env, depth) if depth >= 0

        drop_locals(env, fresh)
        restore_locals(env, names, saved)
      end

      # The next turn of a block: its variables are nil.
      def next_turn(env, fresh)
        keep_variables(env) if @tracks
        i = 0
        while i < fresh.size
          env[fresh[i]] = nil
          i += 1
        end
        nil
      end

      # What a block hides while it runs: its parameters, names, and the variables
      # around it that only come further down, later (INode, ilater), unless the
      # template was given a local of that name. render notes those in env.
      def hidden_by(names, later, env)
        return names if later.empty?

        out = Array.new(0) { "" }
        names.each { |name| out << "#{name}" }
        later.each { |name| out << "#{name}" unless env.key?("=#{name}") }
        out
      end

      # The variables of a block, its ipairs and ilater: it begins without them,
      # and they are gone after it. One that env has all the same is a local that
      # the template was given, which its parser cannot know: an assignment to it
      # stays. Called when save_locals has what hidden_by says.
      def fresh_locals(env, names, later)
        return names if names.empty?

        drop_later(later, env) unless later.empty?
        i = 0
        while i < names.size
          return names.reject { |name| env.key?(name) } if env.key?(names[i])

          i += 1
        end
        names
      end

      def drop_later(names, env)
        names.each { |name| env.delete(name) unless env.key?("=#{name}") }
        nil
      end

      # Notes which of the names (Template#later_names) the template was given.
      def note_given(names, env)
        names.each do |name|
          if env.key?(name)
            env["=#{name}"] = true
          else
            env.delete("=#{name}")
          end
        end
        nil
      end

      def drop_locals(env, fresh)
        i = 0
        while i < fresh.size
          env.delete(fresh[i])
          i += 1
        end
        nil
      end

      def eval_call(n, env)
        return eval_helper_call(n, env) if n.ia.ikind == INode::K_NONE

        recv = eval_expr(n.ia, env)
        return nil if recv.nil? && n.iint == 1
        return index(recv, n.istr, n) if flash_reader?(n, recv)

        return keyword_call(recv, n, env) unless n.ipairs.empty?

        block = n.ib.ikind == INode::K_NONE ? nil : call_block_of(n, env)
        v = call_method(recv, n.isym, n.istr, eval_args(n, env), @no_kwargs, block, env, n)
        @flow == 0 ? v : end_flow
      end

      # A method call with keywords. Of the values with a table here only an
      # Integer reads any, `1.step(by: 2, to: 9)`, and a list's to_sentence; the
      # others must not lose them.
      def keyword_call(recv, n, env)
        kwargs = n.isplat ? method_kwargs(recv, n, env) : eval_kwargs(n, env)
        if n.isym == :to_sentence && recv.is_a?(Array) && n.ikids.empty?
          return @helpers.list_sentence__text(recv, kwargs)
        end

        v = call_method(recv, n.isym, n.istr, eval_args(n, env), kwargs, call_block_of(n, env), env, n)
        return end_flow if @flow != 0
        return v if kwargs.empty?

        case recv
        when Integer then return v if n.isym == :step
        when nil then return v if n.isym == :try
        when Cybertrain::Model then return v if @helpers.model_call?(n.isym)
        when Time, SafeString, String, Float, Symbol, Array, Hash, Range, Regexp, MatchData, Closure,
          Cybertrain::Errors, Cybertrain::Params, nil, true, false then nil
        else return v
        end
        fail_at(n, "'#{n.istr}' of #{type_name(recv)} takes no keywords")
      end

      # The K_BLOCK of a call, else nil. Most calls have none: the two frequent
      # ones ask that themselves.
      def call_block_of(n, env)
        blk = n.ib
        return nil if blk.ikind == INode::K_NONE

        blk.ikind == INode::K_BLOCK ? blk : passed_block(blk, env)
      end

      # `flash.notice` and `flash.alert`: `flash` is a Hash in a template.
      def flash_reader?(n, recv)
        return false unless n.isym == :notice || n.isym == :alert
        return false unless recv.is_a?(Hash) && n.ikids.empty? && n.ipairs.empty?

        from = n.ia
        return false unless from.istr == "flash"

        from.ikind == INode::K_LVAR || (from.ikind == INode::K_CALL && from.ia.ikind == INode::K_NONE)
      end

      def eval_helper_call(n, env)
        return eval_yield(n, env) if n.istr == "yield"

        block = n.ib.ikind == INode::K_NONE ? nil : call_block_of(n, env)
        v = call_helper(n.istr, eval_args(n, env), eval_kwargs(n, env), block, n, env)
        @flow == 0 ? v : end_flow
      end

      def call_helper(name, args, kwargs, block, node, env)
        result = nil
        @helper_node = node
        begin
          result = @helpers.helper_call(name, args, kwargs, block, self, env)
        rescue Cybertrain::Template::CallSyntaxError => e
          raise SyntaxError, "#{@name}:#{node.iline}: #{e.message}"
        rescue Cybertrain::Template::SyntaxError => e
          # A partial that failed to parse: already "<partial>:<line>: ...".
          raise e
        rescue Cybertrain::Views::OutsideRequest => e
          # Kept as is, so a broadcast's caller can rescue it by class.
          raise e
        rescue Cybertrain::Component::Unknown => e
          # Kept as is too (the message names the file to add).
          raise e
        rescue StandardError => e
          # A `break` has left the helper already.
          relocate(e, node) if @flow == 0
        end
        result
      end

      # The items of an Array literal.
      def eval_array(n, env)
        return splat_list(n.ikids, env) if n.isplat

        elems = n.ikids
        items = []
        i = 0
        while i < elems.size
          items << eval_expr(elems[i], env)
          i += 1
        end
        items
      end

      # Calls without arguments (most of them) share one empty Array / Hash
      # instead of allocating a fresh pair per call; helpers must not mutate
      # args or kwargs.
      def eval_args(n, env)
        return @no_args if n.ikids.empty?
        return splat_list(n.ikids, env) if n.isplat

        # while, not each: a block here was a Proc and its closure cells per
        # call, and this runs for nearly every call in a template.
        kids = n.ikids
        args = []
        i = 0
        while i < kids.size
          args << eval_expr(kids[i], env)
          i += 1
        end
        args
      end

      def eval_kwargs(n, env)
        return @no_kwargs if n.ipairs.empty?
        return splat_kwargs(n, env) if n.isplat

        keys = n.ipairs
        values = n.ikids2
        kwargs = {}
        i = 0
        while i < keys.size
          kwargs[keys[i]] = eval_expr(values[i], env)
          i += 1
        end
        kwargs
      end

      # --- errors -----------------------------------------------------------

      def fail_at(node, message)
        @last_error = "#{@name}:#{node.iline}: #{message}"
        raise RuntimeError, @last_error
      end

      def undefined(node, name, type)
        message = "undefined method '#{name}' for #{type}"
        case type
        when "nil", "true", "false" then fail_at(node, message)
        end
        unknown_call(node, message)
      end

      # fail_at with what a `rescue` lets through.
      def unknown_call(node, message)
        @last_error = "#{@name}:#{node.iline}: #{message}"
        raise UnknownCall, @last_error
      end

      # A block given to a method that takes none: the template is wrong
      # whatever the data, so it is reported as a SyntaxError (at run time:
      # only then is the receiver's type known).
      def no_block(node, type, name)
        raise SyntaxError, "#{@name}:#{node.iline}: #{type}##{name} takes no block"
      end

      # Any StandardError raised by a helper (a plain `raise "no routes"`,
      # ArgumentError, KeyError, MissingTemplate ...) becomes a
      # Template::RuntimeError with this template's name and line and the
      # original message, unless it already carries a location (it came from
      # a nested render, which set @last_error).
      def relocate(error, node)
        raise error if error.message == @last_error

        case error
        when UnknownCall then unknown_call(node, error.message)
        end
        fail_at(node, error.message)
      end

      def type_name(v)
        case v
        when nil then "nil"
        when SafeString then "SafeString"
        when String then "String"
        when Integer then "Integer"
        when Float then "Float"
        when true then "true"
        when false then "false"
        when Symbol then "Symbol"
        when Time then "Time"
        when Array then "Array"
        when Hash then "Hash"
        when Cybertrain::Errors then "Errors"
        when Cybertrain::AttributeError then "Error"
        when Cybertrain::Params then "Params"
        when Range then "Range"
        when Regexp then "Regexp"
        when MatchData then "MatchData"
        when Closure then "Proc"
        else v.class.name
        end
      end

      def inspect_value(v) = ValueText.inspected(v)

      def blank?(v)
        case v
        when nil then true
        when false then true
        when SafeString then Blank.text?(v.to_s)
        when String then Blank.text?(v)
        when Array then v.empty?
        when Hash then v.empty?
        when Cybertrain::Errors then v.empty?
        when Cybertrain::Params then v.empty?
        else false
        end
      end

      # The trailing "" / 0 are never reached; with them the return type is
      # a plain String / Integer. Time#strftime with a polymorphic argument
      # compiles to a NoMethodError.
      def string_arg(args, i, node, name)
        fail_at(node, "wrong number of arguments for '#{name}'") if args.size <= i
        a = args[i]
        # Interpolated: a bare `a` or `a.to_s` would stay polymorphic.
        case a
        when SafeString then return "#{a.to_s}"
        when String then return "#{a}"
        end
        fail_at(node, "'#{name}' expects a String, got #{type_name(a)}")
        ""
      end

      def int_arg(args, i, node, name)
        fail_at(node, "wrong number of arguments for '#{name}'") if args.size <= i
        a = args[i]
        case a
        when Integer then return a
        end
        fail_at(node, "'#{name}' expects an Integer, got #{type_name(a)}")
        0
      end

      # --- operators --------------------------------------------------------

      def arithmetic(kind, op, l, r, node)
        case l
        when Integer
          case r
          when Integer then return int_op(kind, l, r, node)
          when Float then return float_op(kind, l.to_f, r)
          end
        when Float
          case r
          when Integer then return float_op(kind, l, r.to_f)
          when Float then return float_op(kind, l, r)
          end
        when String
          if kind == INode::K_ADD
            case r
            when SafeString then return l + r.to_s
            when String then return l + r
            end
          elsif kind == INode::K_MUL
            case r
            when Integer
              fail_at(node, "argument must be non-negative") if r < 0
              return l * r
            end
          end
        when Array
          case r
          when Array
            return l + r if kind == INode::K_ADD
            return array_difference(l, r) if kind == INode::K_SUB
          end
        end
        rare_arithmetic(kind, op, l, r, node)
      end

      def int_op(kind, l, r, node)
        case kind
        when INode::K_ADD then l + r
        when INode::K_SUB then l - r
        when INode::K_MUL then l * r
        when INode::K_DIV
          fail_at(node, "divided by 0") if r == 0
          l / r
        else
          fail_at(node, "divided by 0") if r == 0
          l % r
        end
      end

      def float_op(kind, l, r)
        case kind
        when INode::K_ADD then l + r
        when INode::K_SUB then l - r
        when INode::K_MUL then l * r
        when INode::K_DIV then l / r
        else l % r
        end
      end

      # What order and rank answer for two values that have none.
      NO_ORDER = 2

      # -1, 0 or 1, as `<` and its kin compare; NO_ORDER for values that they do
      # not.
      def order(l, r)
        case l
        when Integer
          case r
          when Integer then return l <=> r
          when Float then return float_order(l.to_f, r)
          end
        when Float
          case r
          when Integer then return float_order(l, r.to_f)
          when Float then return float_order(l, r)
          end
        when SafeString, String
          case r
          when SafeString, String then return l.to_s <=> r.to_s
          end
        when Time
          case r
          when Time then return l <=> r
          end
        when Symbol
          case r
          when Symbol then return l.name <=> r.name
          end
        end
        NO_ORDER
      end

      # order, and a template error where there is none.
      def compare(l, r, node)
        case l
        when Integer
          case r
          when Integer then return l <=> r
          end
        end
        c = order(l, r)
        return c unless c == NO_ORDER

        fail_at(node, "comparison of #{type_name(l)} with #{type_name(r)} failed")
        0
      end

      def index(recv, key, node)
        case recv
        when Array
          case key
          when Integer then return recv[key]
          when Range then return array_slice(recv, key, node)
          end
          fail_at(node, "no implicit conversion of #{type_name(key)} into Integer")
        when Hash then return recv[exact_key(key)]
        when Cybertrain::Errors then return recv[symbol_key(key)]
        when Cybertrain::Params then return recv[hash_key(key)]
        when SafeString, String then return string_index(recv.to_s, key, node)
        when MatchData then return match_group(recv, key, node)
        when Closure
          args = []
          args << key
          return call_closure(recv, args, node)
        # `request.headers["Accept"]`.
        when HelperObject
          args = []
          args << key
          return object_method(recv, :[], "[]", args, @no_kwargs, nil, Cast.empty_hash, node)
        when nil then undefined(node, "[]", "nil")
        else undefined(node, "[]", type_name(recv))
        end
      end

      # The text of a key of what is read by Symbol and String alike: params.
      def hash_key(key)
        case key
        when String then key
        when Symbol then key.name
        else to_s_value(key)
        end
      end

      # A Hash's key: itself, as in Ruby, where a SafeString is a String.
      def exact_key(key)
        case key
        when SafeString then key.to_s
        else key
        end
      end

      def symbol_key(key)
        case key
        when Symbol then key
        when String then key.to_sym
        else to_s_value(key).to_sym
        end
      end

      # --- per-type method tables -------------------------------------------

      # A safe text's own; the answers of the others are no longer safe, as in
      # Rails.
      def safe_string_method(s, sym, name, args, node)
        case sym
        when :to_s, :html_safe
          no_args(args, node, name)
          s
        when :html_safe?
          no_args(args, node, name)
          true
        else string_method(s.to_s, sym, name, args, node)
        end
      end

      def string_method(s, sym, name, args, node)
        unless args.empty?
          case sym
          when :to_s, :upcase, :downcase, :capitalize, :strip, :size, :length, :empty?, :to_i, :html_safe, :html_safe?
            no_args(args, node, name)
          when :include? then most_args(args, 1, node, name)
          end
        end
        case sym
        when :to_s then s
        when :upcase then s.upcase
        when :downcase then s.downcase
        when :capitalize then s.capitalize
        when :strip then s.strip
        when :size, :length then s.length
        when :empty? then s.empty?
        when :to_i then s.to_i
        when :html_safe then SafeString.of(s.to_s)
        when :html_safe? then false
        when :include? then s.include?(string_arg(args, 0, node, name))
        when :start_with?, :end_with?
          i = 0
          while i < args.size
            text = string_arg(args, i, node, name)
            return true if sym == :start_with? ? s.start_with?(text) : s.end_with?(text)

            i += 1
          end
          false
        when :match?, :match, :sub, :gsub, :scan, :split, :[], :=~, :===
          string_pattern_method(s, sym, name, args, node)
        else undefined(node, name, "String")
        end
      end

      def integer_method(n, sym, name, args, kwargs, node)
        unless args.empty?
          case sym
          when :to_s, :to_i, :to_f, :zero?, :positive?, :negative?, :abs then no_args(args, node, name)
          end
        end
        case sym
        when :to_s then n.to_s
        when :to_i then n
        when :to_f then n.to_f
        when :zero? then n == 0
        when :positive? then n > 0
        when :negative? then n < 0
        when :abs then n.abs
        when :times, :upto, :downto, :step then integer_items(n, sym, name, args, kwargs, node)
        else undefined(node, name, "Integer")
        end
      end

      def float_method(f, sym, name, args, node)
        unless args.empty?
          case sym
          when :to_s, :to_i, :to_f, :zero?, :positive?, :negative?, :abs, :floor, :ceil
            no_args(args, node, name)
          when :round then most_args(args, 1, node, name)
          end
        end
        case sym
        when :to_s then f.to_s
        when :to_i then f.to_i
        when :to_f then f
        when :zero? then f == 0.0
        when :positive? then f > 0.0
        when :negative? then f < 0.0
        when :abs then f.abs
        when :round then args.empty? ? f.round : f.round(int_arg(args, 0, node, name))
        when :floor then f.floor
        when :ceil then f.ceil
        else undefined(node, name, "Float")
        end
      end

      def time_method(t, sym, name, args, node)
        unless args.empty?
          case sym
          when :year, :month, :day, :hour, :min, :sec, :to_s, :to_i then no_args(args, node, name)
          when :strftime then most_args(args, 1, node, name)
          end
        end
        case sym
        when :year then t.year
        when :month then t.month
        when :day then t.day
        when :hour then t.hour
        when :min then t.min
        when :sec then t.sec
        when :strftime then t.strftime(string_arg(args, 0, node, name))
        when :to_s then t.to_s
        when :to_i then t.to_i
        else undefined(node, name, "Time")
        end
      end

      def array_method(a, sym, name, args, node)
        unless args.empty?
          case sym
          when :size, :length, :count, :empty?, :any?, :none?, :reverse, :to_a, :to_s, :sum, :min, :max, :sort, :uniq,
            :compact, :flatten, :to_sentence, :reverse_each, :each, :find_each, :each_with_index, :to_h, :tally
            no_args(args, node, name)
          when :include?, :join, :with_index, :zip then most_args(args, 1, node, name)
          end
        end
        case sym
        when :size, :length, :count then a.size
        when :empty? then a.empty?
        when :any?, :none?
          found = false
          a.each { |x| found = true if truthy?(x) }
          found == (sym == :any?)
        when :first then args.empty? ? a.first : array_method(a, :take, name, args, node)
        when :last
          return a.last if args.empty?

          count = size_arg(args, node, name)
          a[a.size > count ? a.size - count : 0, count]
        when :reverse then a.reverse
        # Array#include? on a polymorphic receiver mis-dispatches
        # (spikes/NOTES.md rule 14): compare element by element.
        when :include?
          fail_at(node, "wrong number of arguments for 'include?'") if args.empty?
          needle = args[0]
          found = false
          a.each { |x| found = true if x == needle }
          found
        when :join
          join_list(a, args.empty? ? "" : string_arg(args, 0, node, name), @no_args, node)
        when :to_sentence then @helpers.list_sentence__text(a, @no_kwargs)
        when :to_a then a
        when :to_s then to_s_value(a)
        when :sum then sum_values(a, node)
        when :min then extreme(a, a, -1, node)
        when :max then extreme(a, a, 1, node)
        when :sort then pick_indices(a, sorted_indices(a, node))
        when :uniq then uniq_values(a)
        when :compact
          out = []
          a.each do |x|
            case x
            when nil then nil
            else out << x
            end
          end
          out
        when :flatten
          out = []
          flatten_into(out, a, @no_args, node)
          out
        when :take
          n = size_arg(args, node, name)
          out = []
          i = 0
          while i < n && i < a.size
            out << a[i]
            i += 1
          end
          out
        when :drop
          out = []
          i = size_arg(args, node, name)
          while i < a.size
            out << a[i]
            i += 1
          end
          out
        # What goes over the items without a block answers them, so that the
        # method called on it finds them (`list.each_with_index.map { }`).
        when :each_slice then slices(a, args, node)
        when :each_cons then runs_of(a, args, node)
        when :reverse_each then a.reverse
        when :each, :find_each then a
        when :each_with_index, :with_index
          zip_values(a, numbers(a.size, sym == :with_index ? first_number(args, node) : 0, 1))
        when :zip
          fail_at(node, "wrong number of arguments for 'zip'") if args.empty?
          other = args[0]
          case other
          when Array then return zip_values(a, other)
          end
          fail_at(node, "'zip' expects an Array, got #{type_name(other)}")
        when :to_h then hash_of(a, node)
        when :tally then tally_values(a)
        else undefined(node, name, "Array")
        end
      end

      # --- blocks ------------------------------------------------------------

      # The methods an Array takes a block on. seconds: what the block is given
      # beside each item (the numbers of `map.with_index`), or an empty Array.
      def array_block_method(a, sym, name, args, block, env, node, seconds)
        # Few of them take an argument: `sum(0.0) { ... }` would silently drop
        # the 0.0, so it is refused as `sum(10)` is.
        case sym
        when :map, :collect, :select, :filter, :reject, :find, :detect, :any?, :all?, :none?, :count, :sum, :sort_by,
          :min_by, :max_by, :group_by, :index_by, :to_h, :each, :each_with_index, :reverse_each, :find_each
          no_args(args, node, name)
        end
        case sym
        when :map, :collect then block_values(block, env, a, seconds, WANT_VALUES)
        when :select, :filter then pick_truthy(a, block_values(block, env, a, seconds, WANT_VALUES), true)
        when :reject then pick_truthy(a, block_values(block, env, a, seconds, WANT_VALUES), false)
        when :find, :detect
          found = block_values(block, env, a, seconds, WANT_TRUE)
          found.empty? ? nil : found[0]
        when :any? then !block_values(block, env, a, seconds, WANT_TRUE).empty?
        when :all? then block_values(block, env, a, seconds, WANT_FALSE).empty?
        when :none? then block_values(block, env, a, seconds, WANT_TRUE).empty?
        when :count then pick_truthy(a, block_values(block, env, a, seconds, WANT_VALUES), true).size
        when :sum then sum_values(block_values(block, env, a, seconds, WANT_VALUES), node)
        when :sort_by
          pick_indices(a, sorted_indices(block_values(block, env, a, seconds, WANT_VALUES), node))
        when :min_by then extreme(a, block_values(block, env, a, seconds, WANT_VALUES), -1, node)
        when :max_by then extreme(a, block_values(block, env, a, seconds, WANT_VALUES), 1, node)
        when :group_by then group_values(a, block_values(block, env, a, seconds, WANT_VALUES))
        when :index_by then index_values(a, block_values(block, env, a, seconds, WANT_VALUES))
        when :to_h then hash_of(block_values(block, env, a, seconds, WANT_VALUES), node)
        when :each, :find_each
          block_values(block, env, a, @no_args, WANT_NONE)
          a
        when :each_with_index
          block_values(block, env, a, numbers(a.size, 0, 1), WANT_NONE)
          a
        when :with_index
          block_values(block, env, a, numbers(a.size, first_number(args, node), 1), WANT_NONE)
          a
        when :each_with_object
          memo = memo_of(args, node)
          block_values(block, env, a, repeated(memo, a.size), WANT_NONE)
          memo
        when :reverse_each
          block_values(block, env, a.reverse, @no_args, WANT_NONE)
          a
        when :each_slice, :each_cons
          block_values(block, env, array_method(a, sym, name, args, node), @no_args, WANT_NONE)
          a
        else
          array_method(a, sym, name, args, node)
          no_block(node, "Array", name)
        end
      end

      # A Hash's block methods see [key, value] pairs (two block parameters
      # take them apart); select and reject answer a Hash, the rest what the
      # Array method does over the pairs.
      def hash_block_method(h, sym, name, args, block, env, node, seconds)
        case sym
        when :fetch
          fail_at(node, "wrong number of arguments for 'fetch'") if args.empty?
          key = exact_key(args[0])
          h.key?(key) ? h[key] : block_value(args[0], block, env)
        when :select, :filter, :reject
          no_args(args, node, name)
          pairs = hash_pairs(h)
          # These give a block a key and a value, the others a pair.
          firsts = seconds.empty? ? h.keys : pairs
          others = seconds.empty? ? h.values : seconds
          keep = pick_truthy(pairs, block_values(block, env, firsts, others, WANT_VALUES), sym != :reject)
          out = {}
          keep.each do |pair|
            case pair
            when Array then out[pair[0]] = pair[1]
            end
          end
          out
        when :each, :each_with_index, :reverse_each, :each_slice, :each_cons
          array_block_method(hash_pairs(h), sym, name, args, block, env, node, seconds)
          h
        when :each_pair, :each_key, :each_value
          block_values(block, env, hash_method(h, sym, name, args, node), @no_args, WANT_NONE)
          h
        when :map, :collect, :find, :detect, :any?, :all?, :none?, :count, :sum, :sort_by, :min_by, :max_by,
          :group_by, :index_by, :to_h, :each_with_object
          array_block_method(hash_pairs(h), sym, name, args, block, env, node, seconds)
        else
          hash_method(h, sym, name, args, node)
          no_block(node, "Hash", name)
        end
      end

      def hash_pairs(h)
        pairs = []
        h.each do |key, value|
          pair = []
          pair << key
          pair << value
          pairs << pair
        end
        pairs
      end

      def pick_truthy(items, values, want)
        out = []
        i = 0
        while i < items.size
          out << items[i] if truthy?(values[i]) == want
          i += 1
        end
        out
      end

      def pick_indices(items, indices)
        out = []
        i = 0
        while i < indices.size
          out << items[indices[i]]
          i += 1
        end
        out
      end

      # Integers add to an Integer; from the first Float on the sum is a
      # Float, added with Kahan-Babuska compensation as CRuby's Array#sum
      # does (so [0.1, 0.2, 0.3].sum is 0.6 on both runtimes); an empty list
      # is 0. Strings are refused (Ruby's sum would need a "" start).
      def sum_values(values, node)
        int_total = 0
        f = 0.0
        c = 0.0
        float = false
        i = 0
        while i < values.size
          v = values[i]
          x = 0.0
          case v
          when Integer
            if float
              x = v.to_f
            else
              int_total += v
            end
          when Float
            unless float
              float = true
              f = int_total.to_f
            end
            x = v
          when SafeString, String then fail_at(node, "sum: use join for Strings")
          else fail_at(node, "sum: cannot add #{type_name(v)}")
          end
          if float
            # NaN and infinities as CRuby: x - x is NaN for both.
            if f != f
              nil
            elsif x != x
              f = x
            elsif x - x != 0.0
              f = (f - f != 0.0 && (f > 0.0) != (x > 0.0)) ? 0.0 / 0.0 : x
            elsif f - f != 0.0
              nil
            else
              t = f + x
              if f.abs >= x.abs
                c += (f - t) + x
              else
                c += (x - t) + f
              end
              f = t
            end
          end
          i += 1
        end
        return f + c if float

        int_total
      end

      def no_args(args, node, name)
        unknown_call(node, "wrong number of arguments for '#{name}'") unless args.empty?
        nil
      end

      def most_args(args, most, node, name)
        unknown_call(node, "wrong number of arguments for '#{name}'") if args.size > most
        nil
      end

      # The item whose key is smallest (dir -1) or largest (dir 1), the first
      # of equals, or nil for no items; keys compare as `<=>` does.
      def extreme(items, keys, dir, node)
        return nil if items.empty?

        best = 0
        i = 1
        while i < keys.size
          best = i if sort_order(keys[i], keys[best], node) * dir > 0
          i += 1
        end
        items[best]
      end

      # The indices of keys in ascending order, equal keys keeping their
      # order: a merge sort of our own, so that CRuby and Spinel agree on
      # ties (neither runtime's sort is stable).
      def sorted_indices(keys, node)
        n = keys.size
        src = Array.new(0) { 0 }
        i = 0
        while i < n
          src << i
          i += 1
        end
        width = 1
        while width < n
          dst = Array.new(0) { 0 }
          lo = 0
          while lo < n
            mid = lo + width
            mid = n if mid > n
            hi = lo + width + width
            hi = n if hi > n
            a = lo
            b = mid
            while a < mid && b < hi
              if sort_order(keys[src[a]], keys[src[b]], node) > 0
                dst << src[b]
                b += 1
              else
                dst << src[a]
                a += 1
              end
            end
            while a < mid
              dst << src[a]
              a += 1
            end
            while b < hi
              dst << src[b]
              b += 1
            end
            lo = hi
          end
          src = dst
          width += width
        end
        src
      end

      # group_by: a Hash from each key to the items with that key, in
      # first-seen order.
      def group_values(items, keys)
        groups = Interpreter.empty_hash
        i = 0
        while i < items.size
          key = exact_key(keys[i])
          list = groups[key]
          if list.nil?
            list = []
            groups[key] = list
          end
          list << items[i]
          i += 1
        end
        groups
      end

      # Ruby's uniq compares with eql?: 1 and 1.0 stay apart.
      def uniq_values(a)
        out = []
        a.each do |x|
          seen = false
          out.each { |y| seen = true if type_name(x) == type_name(y) && x == y }
          out << x unless seen
        end
        out
      end

      # around: the lists that a is in.
      def flatten_into(out, a, around, node)
        a.each do |x|
          case x
          when Array
            flatten_into(out, x, lists_around(x, a, around, "tried to flatten recursive array", node), node)
          else out << x
          end
        end
        nil
      end

      # `a.join(sep)`, which joins the lists in a alike.
      def join_list(a, sep, around, node)
        out = +""
        i = 0
        while i < a.size
          x = a[i]
          out << sep if i > 0
          case x
          when String then out << x
          when Array
            out << join_list(x, sep, lists_around(x, a, around, "recursive array join", node), node)
          else out << to_s_value(x)
          end
          i += 1
        end
        out
      end

      # around and a, the lists that x is in, which x must not be one of.
      def lists_around(x, a, around, message, node)
        lists = []
        around.each { |list| lists << list }
        lists << a
        fail_at(node, message) if ValueText.in_itself?(x, lists)
        lists
      end

      def slices(a, args, node)
        most_args(args, 1, node, "each_slice")
        n = int_arg(args, 0, node, "each_slice")
        fail_at(node, "'each_slice' expects a positive size, got #{n}") if n <= 0
        out = []
        i = 0
        while i < a.size
          slice = []
          j = i
          while j < i + n && j < a.size
            slice << a[j]
            j += 1
          end
          out << slice
          i += n
        end
        out
      end

      # each_cons
      def runs_of(a, args, node)
        most_args(args, 1, node, "each_cons")
        n = int_arg(args, 0, node, "each_cons")
        fail_at(node, "'each_cons' expects a positive size, got #{n}") if n <= 0
        out = []
        i = 0
        while i + n <= a.size
          out << a[i, n]
          i += 1
        end
        out
      end

      def zip_values(a, other)
        out = []
        i = 0
        while i < a.size
          pair = []
          pair << a[i]
          pair << other[i]
          out << pair
          i += 1
        end
        out
      end

      def size_arg(args, node, name)
        most_args(args, 1, node, name)
        n = int_arg(args, 0, node, name)
        fail_at(node, "'#{name}' expects a non-negative size, got #{n}") if n < 0
        n
      end

      def hash_method(h, sym, name, args, node)
        unless args.empty?
          case sym
          when :size, :length, :count, :empty?, :any?, :none?, :keys, :each_key, :values, :each_value, :to_a, :to_h,
            :to_s, :compact, :each, :each_pair
            no_args(args, node, name)
          when :[], :key?, :has_key?, :include?, :member? then most_args(args, 1, node, name)
          when :fetch then most_args(args, 2, node, name)
          end
        end
        case sym
        when :[]
          fail_at(node, "wrong number of arguments for '[]'") if args.empty?
          h[exact_key(args[0])]
        when :key?, :has_key?, :include?, :member?
          fail_at(node, "wrong number of arguments for '#{name}'") if args.empty?
          h.key?(exact_key(args[0]))
        when :fetch
          fail_at(node, "wrong number of arguments for 'fetch'") if args.empty?
          key = exact_key(args[0])
          return h[key] if h.key?(key)
          return args[1] if args.size > 1
          fail_at(node, "key not found: #{inspect_value(args[0])}")
        when :dig
          fail_at(node, "wrong number of arguments for 'dig'") if args.empty?
          value = h[exact_key(args[0])]
          i = 1
          while i < args.size && !value.nil?
            value = index(value, args[i], node)
            i += 1
          end
          value
        when :size, :length, :count then h.size
        when :empty?, :none? then h.empty?
        when :any? then !h.empty?
        when :compact then compact_hash(h)
        when :to_s then to_s_value(h)
        when :keys, :each_key then h.keys
        when :values, :each_value then h.values
        when :to_a, :each, :each_pair then hash_pairs(h)
        when :to_h then h
        when :each_with_index, :reverse_each, :each_slice, :each_cons
          array_method(hash_pairs(h), sym, name, args, node)
        else undefined(node, name, "Hash")
        end
      end

      def errors_method(e, sym, name, args, node)
        unless args.empty?
          case sym
          when :any?, :empty?, :count, :size, :full_messages then no_args(args, node, name)
          when :[], :key?, :include? then most_args(args, 1, node, name)
          end
        end
        case sym
        when :any? then !e.empty?
        when :empty?, :none?, :blank? then e.empty?
        when :count, :size, :length then e.size
        when :full_messages, :to_a then e.full_messages
        when :attribute_names, :keys then e.attribute_names
        when :messages, :to_hash then named_messages(e)
        when :details then named_details(e)
        when :objects, :each then e.objects
        when :first, :take, :drop, :zip then array_method(e.objects, sym, name, args, node)
        when :[], :messages_for then e[error_attribute(args, name, node)]
        when :key?, :include?, :has_key? then e.key?(error_attribute(args, name, node))
        when :full_messages_for then e.full_messages_for(error_attribute(args, name, node))
        when :added?, :of_kind?
          attribute = error_attribute(args, name, node)
          type = args.size > 1 ? args[1] : :invalid
          sym == :added? ? e.added?(attribute, type) : e.of_kind?(attribute, type)
        else undefined(node, name, "Errors")
        end
      end

      def params_block_method(p, sym, name, args, block, env, node)
        params_method(p, sym, name, args, node) unless sym == :fetch && !args.empty?
        no_block(node, "Params", name) unless sym == :fetch
        key = hash_key(args[0])
        p.key?(key) ? p[key] : block_value(args[0], block, env)
      end

      # What a block makes of one value.
      def block_value(value, block, env) = block_values(block, env, list_of(value), @no_args, WANT_VALUES)[0]

      # The Hashes of errors with a Symbol for each key, as Rails answers them.
      def named_messages(e)
        out = { :_ => Array.new(0) { "" } }
        out.delete(:_)
        e.attribute_names.each { |attribute| out[attribute] = e[attribute] }
        out
      end

      def named_details(e)
        out = { :_ => [named_options(Cybertrain::Errors::NO_OPTIONS)] }
        out.delete(:_)
        e.attribute_names.each do |attribute|
          out[attribute] = e.where(attribute).map { |error| named_options(error.details) }
        end
        out
      end

      def named_options(options)
        out = { :_ => ["", 0, 0.0, true, nil, :x][0] }
        out.delete(:_)
        options.each { |key, value| out[key] = value }
        out
      end

      def error_attribute(args, name, node)
        fail_at(node, "wrong number of arguments for '#{name}'") if args.empty?
        symbol_key(args[0])
      end

      def record_error_method(e, sym, name, node)
        case sym
        when :attribute then e.attribute
        when :type then e.type
        when :message then e.message
        when :full_message then e.full_message
        when :options then named_options(e.options)
        when :details then named_options(e.details)
        else undefined(node, name, "Error")
        end
      end

      def params_method(p, sym, name, args, node)
        unless args.empty?
          case sym
          when :empty? then no_args(args, node, name)
          when :[], :key?, :has_key?, :include?, :member? then most_args(args, 1, node, name)
          when :fetch then most_args(args, 2, node, name)
          end
        end
        case sym
        when :[]
          fail_at(node, "wrong number of arguments for '[]'") if args.empty?
          p[hash_key(args[0])]
        when :key?, :has_key?, :include?, :member?
          fail_at(node, "wrong number of arguments for '#{name}'") if args.empty?
          p.key?(hash_key(args[0]))
        when :fetch
          fail_at(node, "wrong number of arguments for 'fetch'") if args.empty?
          key = hash_key(args[0])
          # A missing key raises ParameterMissing (a 400), as in a controller.
          args.size > 1 ? p.fetch(key, args[1]) : p.fetch(key)
        when :dig
          fail_at(node, "wrong number of arguments for 'dig'") if args.empty?
          Cybertrain::Params.dig_into(p[hash_key(args[0])], args.drop(1))
        when :empty? then p.empty?
        else undefined(node, name, "Params")
        end
      end

      # A record answers by name through the reference contract
      # Cybertrain::Model declares (cybertrain/validated.rb, "what a template
      # may read"): columns (read_attribute), then associations
      # (read_association), then the arity-0 methods the model generator
      # found in app/models (call_view_method). A name all three answer nil
      # for is a nil value when the model knows the name
      # (attribute_or_method?), else an undefined method.
      def model_method(rec, sym, name, node)
        case sym
        when :id then return rec.id
        when :persisted? then return rec.persisted?
        when :new_record? then return rec.new_record?
        when :destroyed? then return rec.destroyed?
        when :marked_for_destruction? then return rec.marked_for_destruction?
        when :to_param then return rec.to_param
        when :errors then return rec.errors
        end
        v = rec.read_attribute(sym)
        return v unless v.nil?

        v = rec.read_association(sym)
        return v unless v.nil?

        v = rec.call_view_method(sym)
        return v unless v.nil?

        undefined(node, name, rec.class.name) unless rec.attribute_or_method?(sym) || rec.selected_name__sql?(name)
        nil
      end
    end
  end
end

require "cybertrain/template/rare_values"
require "cybertrain/template/yielded"
require "cybertrain/template/value_methods"
require "cybertrain/template/control"
require "cybertrain/template/pattern_methods"
