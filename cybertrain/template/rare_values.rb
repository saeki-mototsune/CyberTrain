# The part of Cybertrain::Template::Interpreter that evaluates what few
# expressions are made of: eval_expr hands over every kind that is not among
# its own.
require "cybertrain/template/closures"

module Cybertrain
  module Template
    class Interpreter
      # The options of an address, and those of a translation, that a `**hash`
      # must not give: the keys of a Hash are text here, which may be a
      # request's, and as text they would be parameters in Rails
      # (docs/design.md D271).
      OPTION_KEYS = %w[host protocol port only_path anchor format params action controller subdomain domain tld_length
                       trailing_slash script_name original_script_name use_route user password _recall default locale
                       scope raise throw].freeze

      # Seeded with the kinds of keys and of values.
      MIXED_HASH = { "" => [nil, 0, 0.0, "", true, :a][0], 1 => [nil, 0, 0.0, "", true, :a][0],
                     nil => [nil, 0, 0.0, "", true, :a][0], a: [nil, 0, 0.0, "", true, :a][0] }
      MIXED_HASH.clear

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
        elsif k == INode::K_READING then eval_expr(env.key?(n.istr) ? n.ia : n.ib, env)
        elsif k == INode::K_INDEX2
          index_pair(eval_expr(n.ia, env), eval_expr(n.ib, env), eval_expr(n.ic, env), n)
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

      # eval_kwargs of a call with a `**value`.
      def splat_kwargs(n, env)
        keys = n.ipairs
        kwargs = {}
        i = 0
        while i < keys.size
          value = n.ikids2[i]
          if value.ikind == INode::K_DSPLAT
            given = splat_hash(value, env)
            names = splat_names(given, value)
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

      # The keys of it, which are text.
      def splat_names(hash, node)
        names = Array.new(0) { "" }
        hash.each_key do |key|
          name = "#{hash_key(key)}"
          option_key!(name, node) if node.iint == 1
          names << name
        end
        names
      end

      def option_key!(name, node)
        return nil unless OPTION_KEYS.include?(name)

        fail_at(node, "`**` must not give the option #{name}: write '#{name}: value' in the call")
      end

      # A Hash literal with computed keys or `**hash`. A key that is text or a
      # Symbol is text in it, as in every Hash of a template, and another
      # (`1 => x`) is kept.
      def mixed_hash(n, env)
        out = MIXED_HASH.dup
        keys = n.ipairs
        i = 0
        while i < keys.size
          value = n.ikids[i]
          if value.ikind == INode::K_DSPLAT
            given = splat_hash(value, env)
            names = splat_names(given, value)
            j = 0
            given.each_value do |v|
              out[names[j]] = v
              j += 1
            end
          elsif n.inames[i] == "node"
            key = eval_expr(n.ikids2[i], env)
            out[computed_key(key, n)] = eval_expr(value, env)
          elsif n.iint == 1 && n.inames[i] != "text"
            out[keys[i].to_sym] = eval_expr(value, env)
          else
            out[keys[i]] = eval_expr(value, env)
          end
          i += 1
        end
        out
      end

      def computed_key(key, node)
        case key
        when Symbol
          option_key!(key.name, node) if node.iint == 1
          key.name
        when SafeString then key.to_s
        else key
        end
      end

      def spaced_call(n, env)
        return eval_expr(n.ikids[0], env) if env.key?(n.istr)

        fail_at(n, "no local '#{n.istr}': write '#{n.istr}(...)' to call a helper here") if n.iint == 1
        eval_helper_call(n, env)
      end

      # `name [0]`, when `name` is a local.
      def spaced_index(n, env)
        return eval_array(n, env) unless env.key?(n.istr)
        return index(env[n.istr], eval_expr(n.ikids[0], env), n) if n.ikids.size == 1

        index_pair(env[n.istr], eval_expr(n.ikids[0], env), eval_expr(n.ikids[1], env), n)
      end

      # --- values -------------------------------------------------------------------

      # low..high, of what Ruby makes a Range of.
      def range_of(low, high, exclusive, node)
        unless low.nil? || high.nil? || !order(low, high).nil?
          fail_at(node, "bad value for range: #{type_name(low)}..#{type_name(high)}")
        end
        exclusive ? (low...high) : (low..high)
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
        return "expression" if n.ikind != INode::K_LVAR && n.ikind != INode::K_IVAR
        return env.key?(n.istr) ? "instance-variable" : nil if n.ikind == INode::K_IVAR
        return "local-variable" if n.iint == 1 || env.key?(n.istr)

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
        closure = Closure.new(n, env, @stack, @name, @digest)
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
      # the K_PASSED_CALL in it.
      def passed_block(n, env)
        value = eval_expr(n.ia, env)
        case value
        when nil then return nil
        when Closure, Symbol then env[n.istr] = value
        else fail_at(n, "wrong argument type #{type_name(value)} (expected Proc)")
        end
        n.ib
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
        when INode::K_CMP then order(l, r)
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

      # -1, 0 or 1, and nil for values that have no order.
      def order(l, r)
        case l
        when Integer
          case r
          when Integer then return l <=> r
          when Float then return l.to_f <=> r
          end
        when Float
          case r
          when Integer then return l <=> r.to_f
          when Float then return l <=> r
          end
        when SafeString, String
          case r
          when SafeString, String then return l.to_s <=> r.to_s
          end
        when Symbol
          case r
          when Symbol then return l.name <=> r.name
          end
        when Time
          case r
          when Time then return l <=> r
          end
        when Array
          case r
          when Array then return array_order(l, r)
          end
        end
        l == r ? 0 : nil
      end

      def array_order(l, r)
        i = 0
        while i < l.size && i < r.size
          c = order(l[i], r[i])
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
