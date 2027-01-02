# The part of Cybertrain::Template::Interpreter that evaluates what few
# expressions are made of: eval_expr hands over every kind that is not among
# its own.
require "cybertrain/template/closures"

module Cybertrain
  module Template
    class Interpreter
      # What a key that is text must not name in the `**hash` of an address, of
      # a translation and of a form (INode, TEXT_ADDRESS and on): only a Symbol
      # does, and text would be a parameter, a value or an attribute in Rails.
      ADDRESS_OPTIONS = %w[host protocol port only_path anchor format params action controller subdomain domain
                           tld_length trailing_slash script_name original_script_name use_route user password
                           _recall].freeze
      TRANSLATION_OPTIONS = %w[default locale scope raise throw format count].freeze

      # Seeded with the kinds of keys and of values.
      MIXED_HASH = { "" => [nil, 0, 0.0, "", true, :a][0], 1 => [nil, 0, 0.0, "", true, :a][0],
                     nil => [nil, 0, 0.0, "", true, :a][0], a: [nil, 0, 0.0, "", true, :a][0] }
      MIXED_HASH.clear

      # A Hash that takes keys and values of any kind.
      def self.empty_hash = MIXED_HASH.dup

      # What `how`, a method's name or a lambda, makes of an item of a
      # collection that a helper was given.
      # @api private
      def item_value__forms(item, how)
        return item if how == :itself || how == "itself"

        case how
        when Closure then return call_closure(how, list_of(item), @helper_node)
        when Symbol then return call_method(item, how, "#{how}", @no_args, @no_kwargs, nil, @no_kwargs, @helper_node)
        when String then return call_method(item, how.to_sym, how, @no_args, @no_kwargs, nil, @no_kwargs, @helper_node)
        end
        raise ArgumentError, "a method's name or a lambda is expected, got #{FormBuilder.value_text(how)}"
      end

      # capture, for a helper that asks gave_text__forms? about it.
      # @api private
      def capture_noting__forms(block, env, arg)
        @gave_text = false
        @printed_nil = false
        capture(block, env, arg)
      end

      # Whether a block that printed nothing gave a text all the same, `{ "" }`
      # or `<%= "" %>`, and not nil or nothing, `{ }`.
      # @api private
      def gave_text__forms?(block)
        return true if @gave_text

        nodes = block.ikids
        !nodes.empty? && nodes[nodes.size - 1].ikind == INode::K_OUT && !@printed_nil
      end

      # The items of `render collection:` and of `render @posts`; a relation is
      # loaded.
      # @api private
      def list_items__partials(value)
        case value
        when nil, Array, Hash, Range then return splat_items(value, @helper_node)
        when Cybertrain::Errors then return value.objects
        when Cybertrain::Relation then return value.to_a
        end
        raise ArgumentError, "render collection: must be an Array, got #{FormBuilder.value_text(value)}"
      end

      # What a lambda without a parameter gives.
      # @api private
      def lambda_value__forms(closure) = call_closure(closure, @no_args, @helper_node)

      private

      def eval_rare(n, env)
        k = n.ikind
        if k >= INode::K_CMP && k <= INode::K_BIT_XOR then eval_operator(n, env)
        elsif k == INode::K_ASSIGN
          value = eval_expr(n.ia, env)
          env[n.istr] = value
          value
        elsif k == INode::K_SEQ then eval_statements(n.ikids, env)
        elsif k == INode::K_UNARY then unary_value(n.istr, eval_expr(n.ia, env), n)
        elsif k == INode::K_RANGE
          range_of(eval_expr(n.ia, env), eval_expr(n.ib, env), n.iint == 1, n)
        elsif k == INode::K_REGEX then n.irx
        elsif k == INode::K_REGEX_DYN then build_regex(n, env)
        elsif k == INode::K_DYNSYM then to_s_value(eval_expr(n.ia, env)).to_sym
        elsif k == INode::K_MIXED_HASH then mixed_hash(n, env)
        elsif k == INode::K_CASE_VALUE then case_value(n, env)
        elsif k == INode::K_DEFINED then defined_as(n.ia, env)
        elsif k == INode::K_LAMBDA then make_closure(n, env)
        elsif k == INode::K_PASSED_CALL then passed_call(env[n.istr], env[n.inames[0]], n, env)
        elsif k == INode::K_SPACED_CALL then spaced_call(n, env)
        elsif k == INode::K_NAME_ARRAY then spaced_index(n, env)
        elsif k == INode::K_READING then eval_expr(local_there?(n, env) ? n.ia : n.ib, env)
        elsif k == INode::K_INDEX2
          index_pair(eval_expr(n.ia, env), eval_expr(n.ib, env), eval_expr(n.ic, env), n)
        elsif k == INode::K_EARLY
          return env[n.istr] if given?(n.istr, env)

          call_helper(n.istr, @no_args, @no_kwargs, nil, n, env)
        elsif k == INode::K_CONST then @helpers.constant(n.istr)
        else eval_statement(n, env)
        end
      end

      # --- lists --------------------------------------------------------------------

      # eval_array and eval_args of a list with a `*value` in it.
      def splat_list(nodes, env)
        items = []
        i = 0
        while i < nodes.size
          node = nodes[i]
          i += 1
          if node.ikind == INode::K_SPLAT
            add_splat(items, node, env)
          else
            items << eval_expr(node, env)
          end
        end
        items
      end

      def add_splat(items, node, env)
        splat_items(eval_expr(node.ia, env), node).each { |item| items << item }
        nil
      end

      # What `*value` stands for: nothing for nil, and itself for what is no
      # list.
      def splat_items(value, node)
        case value
        when nil then return []
        when Array then return value
        when Hash then return hash_pairs(value)
        when Range then return range_items(value, node)
        end
        list_of(value)
      end

      # An Array of one value, of the type every list of arguments has: what a
      # literal's type is depends on what is in it.
      def list_of(value)
        one = []
        one << value
        one
      end

      # splat_kwargs of a method's call: those of a form builder and of `tag`
      # are attributes (but for `escape:`), those of a subsystem's object options of its own, which
      # render a partial too.
      def method_kwargs(recv, n, env)
        case recv
        when HelperObject then return splat_kwargs(n, env, INode::TEXT_NONE)
        when Html::TagBuilder then return splat_kwargs(n, env, INode::TEXT_TAG)
        end
        splat_kwargs(n, env)
      end

      # eval_kwargs of a call with a `**value`. least: a TEXT_ constant, over
      # the one of the `**value` when that is smaller.
      def splat_kwargs(n, env, least = INode::TEXT_FREE)
        keys = n.ipairs
        kwargs = {}
        i = 0
        while i < keys.size
          value = n.ikids2[i]
          if value.ikind == INode::K_DSPLAT
            given = splat_hash(value, env)
            names = splat_names(given, value, value.iint < least ? least : value.iint)
            j = 0
            given.each_value do |v|
              kwargs[names[j]] = v
              j += 1
            end
          else
            kwargs[keys[i]] = eval_expr(value, env)
          end
          i += 1
        end
        kwargs
      end

      # The Hash that node, a `**value`, stands for: an empty one for nil.
      def splat_hash(node, env)
        value = eval_expr(node.ia, env)
        case value
        when nil then return @no_kwargs
        when Hash then return value
        end
        fail_at(node, "no implicit conversion of #{type_name(value)} into Hash")
        @no_kwargs
      end

      # The keys of it as the names of keywords.
      def splat_names(hash, node, rule)
        names = Array.new(0) { "" }
        hash.each_key do |key|
          name = "#{hash_key(key)}"
          case key
          when Symbol then nil
          else refuse_name(name, rule, node)
          end
          names << name
        end
        names
      end

      # Fails when a key that is text, or made of text, names what rule, a
      # TEXT_ constant, keeps for Symbols.
      def refuse_name(name, rule, node)
        return nil if rule == INode::TEXT_FREE

        refused = true
        if rule == INode::TEXT_ADDRESS then refused = ADDRESS_OPTIONS.include?(name)
        elsif rule == INode::TEXT_TRANSLATION then refused = TRANSLATION_OPTIONS.include?(name)
        elsif rule == INode::TEXT_FORM then refused = INode::FORM_OPTIONS.include?(name)
        elsif rule == INode::TEXT_FORM_TAG then refused = INode::FORM_TAG_OPTIONS.include?(name)
        elsif rule == INode::TEXT_TAG then refused = name == "escape"
        elsif rule == INode::TEXT_LINK then refused = INode::LINK_OPTIONS.include?(name)
        elsif rule == INode::TEXT_BUTTON then refused = INode::BUTTON_OPTIONS.include?(name)
        elsif rule == INode::TEXT_ASSET then refused = INode::ASSET_OPTIONS.include?(name)
        end
        return nil unless refused

        fail_at(node, "the option #{name} must not come from text: write '#{name}: value', with a Symbol")
      end

      # A Hash literal with computed keys or `**hash`, every key as it is.
      def mixed_hash(n, env)
        out = MIXED_HASH.dup
        keys = n.ikids2
        i = 0
        while i < keys.size
          value = n.ikids[i]
          if value.ikind == INode::K_DSPLAT
            splat_hash(value, env).each { |name, given| out[name] = given }
          else
            key = exact_key(eval_expr(keys[i], env))
            # `"#{x}": value`, whose Symbol is made of text.
            refuse_name(hash_key(key), n.iint, n) if keys[i].ikind == INode::K_DYNSYM
            out[key] = eval_expr(value, env)
          end
          i += 1
        end
        out
      end

      # Whether the template was given a local of this name (note_given).
      def given?(name, env) = env.key?("=#{name}")

      # Whether the name of n, a K_SPACED_CALL, K_NAME_ARRAY or K_READING, is a
      # local where n stands.
      def local_there?(n, env) = (n.iint & INode::EARLY) == 0 ? env.key?(n.istr) : given?(n.istr, env)

      def spaced_call(n, env)
        return eval_expr(n.ikids[0], env) if local_there?(n, env)

        fail_at(n, "no local '#{n.istr}': write '#{n.istr}(...)' to call a helper here") if (n.iint & 1) == 1
        eval_helper_call(n, env)
      end

      # `name [0]`, when `name` is a local.
      def spaced_index(n, env)
        return eval_array(n, env) unless local_there?(n, env)
        return index(env[n.istr], eval_expr(n.ikids[0], env), n) if n.ikids.size == 1

        index_pair(env[n.istr], eval_expr(n.ikids[0], env), eval_expr(n.ikids[1], env), n)
      end

      # --- values -------------------------------------------------------------------

      # low..high, of what has an order.
      def range_of(low, high, exclusive, node)
        from = exact_key(low)
        to = exact_key(high)
        unless order(from.nil? ? to : from, to.nil? ? from : to) != NO_ORDER || (from.nil? && to.nil?)
          fail_at(node, "bad value for range: #{type_name(low)}..#{type_name(high)}")
        end
        exclusive ? (from...to) : (from..to)
      end

      def build_regex(n, env)
        text = +""
        parts = n.ikids
        i = 0
        while i < parts.size
          part = parts[i]
          i += 1
          if part.ikind == INode::K_STR
            text << part.istr
          else
            text << regex_text(eval_expr(part, env))
          end
        end
        made = INode::NO_REGEX
        message = ""
        begin
          made = Regexp.new("#{text}", n.iint)
        rescue RegexpError => e
          message = e.message
        end
        fail_at(n, "bad regular expression: #{message}") unless message.empty?
        made
      end

      # A Regexp within another keeps its options (`(?i-mx:a)`).
      def regex_text(value)
        case value
        when Regexp then value.to_s
        else to_s_value(value)
        end
      end

      def defined_as(n, env)
        early = n.ikind == INode::K_EARLY
        return "expression" if n.ikind != INode::K_LVAR && n.ikind != INode::K_IVAR && !early
        return env.key?(n.istr) ? "instance-variable" : nil if n.ikind == INode::K_IVAR
        return "local-variable" if early ? given?(n.istr, env) : n.iint == 1 || env.key?(n.istr)

        @helpers.helper_defined?(n.istr, self, env) ? "method" : nil
      end

      # `case` within a tag, for its value.
      def case_value(n, env)
        bare = n.ia.ikind == INode::K_NONE
        subject = bare ? true : eval_expr(n.ia, env)
        branches = n.ikids
        i = 0
        while i + 1 < branches.size
          return eval_expr(branches[i + 1], env) if when_matches?(subject, bare, branches[i].ikids, env)

          i += 2
        end
        eval_expr(n.ic, env)
      end

      # Whether one of a `when`'s values is the subject's; for a `case` alone,
      # whether one is true.
      def when_matches?(subject, bare, values, env)
        i = 0
        while i < values.size
          node = values[i]
          i += 1
          if node.ikind == INode::K_SPLAT
            splat_items(eval_expr(node.ia, env), node).each do |value|
              return true if bare ? truthy?(value) : case_equal?(subject, value)
            end
          else
            value = eval_expr(node, env)
            return true if bare ? truthy?(value) : case_equal?(subject, value)
          end
        end
        false
      end

      # --- lambdas ------------------------------------------------------------------

      def make_closure(n, env)
        closure = Closure.new(n, env, @stack, @name, @digest, @given)
        @stack.stack_closures << closure if closure.open_scopes > 0
        closure
      end

      def closure_method(closure, sym, name, args, node)
        case sym
        when :call, :yield, :[], :=== then call_closure(closure, args, node)
        when :lambda?
          no_args(args, node, name)
          closure.lambda_node.iint == 1
        when :to_proc
          no_args(args, node, name)
          closure
        else undefined(node, name, "Proc")
        end
      end

      # The block that `&x` is, or nil for `&nil`: x's value is kept in env for
      # the K_PASSED_CALL in it. While the block runs, a lambda may come to the
      # same `&x` with another x, so how deep in lambdas it is goes into the name.
      def passed_block(n, env)
        value = eval_expr(n.ia, env)
        case value
        when nil then return nil
        when Closure, Symbol then nil
        else fail_at(n, "wrong argument type #{type_name(value)} (expected Proc)")
        end
        block = n.ib
        return block unless block.ic.ikind == INode::K_PASSED_CALL

        slot = @lambda_depth == 0 ? n.istr : "#{n.istr}:#{@lambda_depth}"
        env[slot] = value
        @lambda_depth == 0 ? block : Compile.passed_as(block, slot)
      end

      def passed_call(given, args, node, env)
        list = []
        case args
        when Array then args.each { |arg| list << arg }
        end
        case given
        when Closure then return call_closure(given, list, node)
        when Symbol
          fail_at(node, "no receiver given") if list.empty?
          recv = list[0]
          rest = []
          i = 1
          while i < list.size
            rest << list[i]
            i += 1
          end
          return call_method(recv, given, given.name, rest, @no_kwargs, nil, env, node)
        end
        nil
      end

      # --- operators ----------------------------------------------------------------

      def eval_operator(n, env)
        k = n.ikind
        return append_value(n, env) if k == INode::K_LSHIFT

        l = eval_expr(n.ia, env)
        r = eval_expr(n.ib, env)
        case k
        when INode::K_CMP
          c = rank(l, r)
          c == NO_ORDER ? nil : c
        when INode::K_MATCH then match_at(l, r, n)
        when INode::K_NMATCH then match_at(l, r, n).nil?
        when INode::K_CASE_EQ then case_equal?(r, l)
        when INode::K_POW then power(l, r, n)
        else bit_operation(k, l, r, n)
        end
      end

      def unary_value(op, v, node)
        case v
        when Integer
          return -v if op == "-"

          return op == "~" ? ~v : v
        when Float
          return -v if op == "-"
          return v if op == "+"
        when String
          return v unless op == "~"
        end
        undefined(node, op == "~" ? "~" : "#{op}@", type_name(v))
      end

      # The arithmetic that few templates have: a format's `%`, `*` of a list,
      # and `+` and `*` of safe text, which stay safe.
      def rare_arithmetic(kind, op, l, r, node)
        case l
        when SafeString
          return SafeString.of(format_text(l.to_s, r, node, true)) if kind == INode::K_MOD

          if kind == INode::K_ADD
            case r
            when nil then return l
            when SafeString, String then return SafeString.of("#{l.to_s}#{to_output_safe(r)}")
            end
          elsif kind == INode::K_MUL
            case r
            when Integer then return SafeString.of(l.to_s * repeat_count(r, node))
            end
          end
        when String
          return format_text(l, r, node, false) if kind == INode::K_MOD
        when Array
          if kind == INode::K_MUL
            case r
            when Integer then return repeat_list(l, repeat_count(r, node))
            when SafeString, String then return join_list(l, r.to_s, @no_args, node)
            end
          end
        end
        fail_at(node, "undefined operation #{type_name(l)} #{op} #{type_name(r)}")
      end

      # The text of a value within safe text.
      def to_output_safe(value)
        case value
        when SafeString then value.to_s
        else escape_html(to_s_value(value))
        end
      end

      def repeat_count(count, node)
        fail_at(node, "argument must be non-negative") if count < 0
        count
      end

      def repeat_list(list, count)
        out = []
        count.times { list.each { |item| out << item } }
        out
      end

      # `"%d of %s" % [1, "x"]`. safe: the format is safe text, in which the
      # values are escaped. Each directive goes to Ruby's own `format` with a
      # value of its type.
      def format_text(text, given, node, safe)
        values = @no_args
        names = @no_kwargs
        case given
        when Array then values = given
        when Hash
          names = given
          values = list_of(given)
        # A safe format takes `Array(given)`, as in Rails.
        when nil then values = list_of(nil) unless safe
        when Range then values = safe ? range_items(given, node) : list_of(given)
        else values = list_of(given)
        end
        out = +""
        at = 0
        i = 0
        while i < text.length
          stop = text.index("%", i)
          if stop.nil?
            out << text[i, text.length - i].to_s
            break
          end
          out << text[i, stop - i].to_s
          i = stop + 1
          flags = +"%"
          name = ""
          while i < text.length && "-+ 0#123456789.<".include?(text[i].to_s)
            if text[i] == "<"
              close = text.index(">", i)
              fail_at(node, "malformed name - unmatched parenthesis") if close.nil?
              name = text[i + 1, close - i - 1].to_s
              i = close
            else
              flags << text[i].to_s
            end
            i += 1
          end
          type = text[i].to_s
          i += 1
          if type == "%"
            fail_at(node, "invalid format character - %") unless flags == "%"
            out << "%"
            next
          end
          if type == "{"
            close = text.index("}", i)
            fail_at(node, "malformed name - unmatched parenthesis") if close.nil?
            value = format_value(names, text[i, close - i].to_s, node)
            shown = safe ? to_output_safe(value) : to_s_value(value)
            out << format("#{flags}s", shown)
            i = close + 1
            next
          end
          if name.empty?
            fail_at(node, "too few arguments") if at >= values.size
            value = values[at]
            at += 1
          else
            value = format_value(names, name, node)
          end
          out << format_one("#{flags}#{type}", type, value, node, safe)
        end
        "#{out}"
      end

      # The value of `%<name>s` and `%{name}`.
      def format_value(names, name, node)
        names.each do |key, value|
          case key
          when Symbol then return value if key.name == name
          end
        end
        fail_at(node, "key<#{name}> not found")
      end

      def format_one(directive, type, value, node, safe)
        case type
        when "s", "p"
          shown = type == "p" ? inspect_value(value) : to_s_value(value)
          shown = to_output_safe(value) if safe && type == "s"
          shown = escape_html(shown) if safe && type == "p"
          return format("#{directive[0, directive.length - 1]}s", shown)
        when "d", "i", "u", "x", "X", "o", "b", "B" then return format(directive, format_integer(value, node))
        when "f", "e", "E", "g", "G", "a", "A" then return format(directive, format_float(value, node))
        when "" then fail_at(node, "incomplete format specifier; use %% (double %) instead")
        end
        unknown_call(node, "the format '#{directive}' is not supported in templates")
        ""
      end

      def format_integer(value, node)
        case value
        when Integer then return value
        when Float then return value.to_i
        when SafeString, String
          text = value.to_s.strip
          return text.to_i if text.match?(/\A[-+]?[1-9][0-9]*\z|\A[-+]?0\z/)

          fail_at(node, "invalid value for Integer(): #{value.to_s.inspect}")
        end
        fail_at(node, "can't convert #{type_name(value)} into Integer")
        0
      end

      def format_float(value, node)
        case value
        when Float then return value
        when Integer then return value.to_f
        when SafeString, String
          text = value.to_s.strip
          return text.to_f if text.match?(/\A[-+]?[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?\z/)

          fail_at(node, "invalid value for Float(): #{value.to_s.inspect}")
        end
        fail_at(node, "can't convert #{type_name(value)} into Float")
        0.0
      end

      def float_order(l, r)
        return NO_ORDER if l != l || r != r
        return 0 if l == r

        l < r ? -1 : 1
      end

      # `<=>`, by which `sort`, `min` and `max` go too: order, and lists, and any
      # two values that are equal.
      def rank(l, r)
        c = order(l, r)
        return c unless c == NO_ORDER

        case l
        when Float then return NO_ORDER
        when Array
          case r
          when Array then return array_order(l, r)
          end
        end
        l == r ? 0 : NO_ORDER
      end

      def sort_order(l, r, node)
        c = rank(l, r)
        fail_at(node, "comparison of #{type_name(l)} with #{type_name(r)} failed") if c == NO_ORDER
        c
      end

      def array_order(l, r)
        return 0 if l.equal?(r)

        i = 0
        while i < l.size && i < r.size
          c = rank(l[i], r[i])
          return c unless c == 0

          i += 1
        end
        l.size <=> r.size
      end

      def power(l, r, node)
        case l
        when Integer
          case r
          when Integer
            unknown_call(node, "a negative power of an Integer is not supported: #{l} ** #{r}") if r < 0
            return l**r
          when Float then return l.to_f**r
          end
        when Float
          case r
          when Integer then return l**r.to_f
          when Float then return l**r
          end
        end
        fail_at(node, "undefined operation #{type_name(l)} ** #{type_name(r)}")
      end

      # `h.compact`: h without the keys whose value is nil.
      def compact_hash(h)
        out = Interpreter.empty_hash
        h.each { |key, value| out[key] = value unless value.nil? }
        out
      end

      # index_by: a Hash from each key to the last item with it.
      def index_values(items, keys)
        out = Interpreter.empty_hash
        i = 0
        while i < items.size
          out[exact_key(keys[i])] = items[i]
          i += 1
        end
        out
      end

      # to_h: a Hash of [key, value] pairs.
      def hash_of(pairs, node)
        out = Interpreter.empty_hash
        i = 0
        while i < pairs.size
          pair = pairs[i]
          case pair
          when Array
            fail_at(node, "wrong array length at #{i} (expected 2, was #{pair.size})") if pair.size != 2
            out[exact_key(pair[0])] = pair[1]
          else fail_at(node, "wrong element type #{type_name(pair)} at #{i} (expected array)")
          end
          i += 1
        end
        out
      end

      def tally_values(items)
        out = Interpreter.empty_hash
        items.each do |item|
          key = exact_key(item)
          seen = out[key]
          case seen
          when Integer then out[key] = seen + 1
          else out[key] = 1
          end
        end
        out
      end

      def bit_operation(kind, l, r, node)
        case l
        when Integer
          case r
          when Integer
            case kind
            when INode::K_BIT_AND then return l & r
            when INode::K_BIT_OR then return l | r
            when INode::K_BIT_XOR then return l ^ r
            when INode::K_RSHIFT then return l >> r
            end
          end
        when Array
          case r
          when Array
            return array_intersection(l, r) if kind == INode::K_BIT_AND
            return uniq_values(l + r) if kind == INode::K_BIT_OR
          end
        when true
          return truthy?(r) if kind == INode::K_BIT_AND
          return true if kind == INode::K_BIT_OR
          return !truthy?(r) if kind == INode::K_BIT_XOR
        when false, nil
          return false if kind == INode::K_BIT_AND
          return truthy?(r) if kind == INode::K_BIT_OR || kind == INode::K_BIT_XOR
        end
        fail_at(node, "undefined operation #{type_name(l)} #{node.istr} #{type_name(r)}")
      end

      def array_intersection(l, r)
        out = []
        uniq_values(l).each do |x|
          found = false
          r.each { |y| found = true if type_name(x) == type_name(y) && x == y }
          out << x if found
        end
        out
      end

      def array_difference(l, r)
        out = []
        l.each do |x|
          found = false
          r.each { |y| found = true if type_name(x) == type_name(y) && x == y }
          out << x unless found
        end
        out
      end

      # `<<`. A String is not changed in place: the variable it was read from
      # gets the longer one.
      def append_value(n, env)
        l = eval_expr(n.ia, env)
        value = appended(l, eval_expr(n.ib, env), n)
        case value
        when SafeString then nil
        when String then append_text(n, value, env)
        end
        value
      end

      def appended(l, r, node)
        case l
        when Integer
          case r
          when Integer then return l << r
          end
        when Array then return append_item(l, r, node)
        when SafeString then undefined(node, "<<", "SafeString")
        when String
          case r
          when SafeString, String then return "#{l}#{r.to_s}"
          end
          fail_at(node, "no implicit conversion of #{type_name(r)} into String")
        end
        undefined(node, "<<", type_name(l))
      end

      def append_item(list, item, node)
        message = ""
        begin
          list << item
        rescue TypeError, FrozenError => e
          message = e.message
        end
        fail_at(node, message) unless message.empty?
        list
      end

      def append_text(n, text, env)
        target = n.ia
        target = target.ia while target.ikind == INode::K_LSHIFT
        case target.ikind
        when INode::K_LVAR, INode::K_IVAR then env[target.istr] = text
        when INode::K_STR, INode::K_INTERP then nil
        else fail_at(n, "'<<' adds to a String only in a local or an instance variable: write a + b")
        end
        nil
      end
    end
  end
end
