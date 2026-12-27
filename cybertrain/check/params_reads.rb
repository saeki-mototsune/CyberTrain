require "prism"
require "cybertrain/check/action_runs"

module Cybertrain
  module Check
    # What an action reads of the request's parameters: the names, those of
    # each level (`params.require(:post)`), and the lists of `permit` and
    # `expect`. The method of the action is followed, the methods it calls on
    # itself, and every callback that may run for it.
    #
    # Where `params`, or a level of it, goes somewhere that is not followed,
    # the action, or the level, is open: it may read any name.
    class ParamsReads
      # A `permit` or an `expect`. filters: name => nil, or for a nested level
      # its own filters ({} for a list, ANY for `meta: {}`); nil when some are
      # not literal.
      Site = Struct.new(:node, :source, :level, :filters)

      # A level. read: the names read one by one. open: whether any may be.
      Level = Struct.new(:read, :sites, :open) do
        # @param list [Boolean, nil] whether the name's value is a list
        def takes?(path, list)
          open || read.include?(path.first) || sites.any? { |site| ParamsReads.listed?(site.filters, path, list) }
        end

        # The names its lists hold.
        def listed = sites.flat_map { |site| site.filters.to_h.keys }.uniq
      end

      # What one action reads. top: the names of the first level read by
      # themselves. levels: name => Level. required: name => the call without
      # which the action answers 400, whatever else is sent. words: every
      # Symbol and String of the code outside the lists.
      Reads = Struct.new(:top, :levels, :required, :words, :open)

      # The methods that read the one name they are given.
      READERS = %i[[] fetch list upload uploads attachable attachables key? has_key? include? member? delete
                   page_number].freeze
      # A nested level with whatever is in it.
      ANY = :any
      # Those that say something of a whole level, and read no name of it.
      WHOLE = %i[empty? nil? present? blank? any?].freeze
      # What a request holds its parameters in too.
      RAW = %i[params body raw_body query query_string query_parameters request_parameters form].freeze

      # Whether a filter list lets a path of names through: `:x` one value,
      # `x: []` a list, `x: [:y]` the level below.
      def self.listed?(filters, path, list)
        return true if filters.nil?

        name = path.first
        return false unless filters.key?(name)

        inner = filters[name]
        return true if inner == ANY
        return list.nil? || list == !inner.nil? if path.size == 1
        return false if inner.nil? || inner.empty?

        # The place of a record among several: comments_attributes[0][body].
        rest = path.drop(1)
        rest = rest.drop(1) if rest.size > 1 && !inner.key?(rest.first)
        listed?(inner, rest, list)
      end

      # The filters of a list's arguments as Site#filters.
      def self.filters(nodes)
        found = {}
        nodes.each do |node|
          case node
          when Prism::SymbolNode, Prism::StringNode then found[node.unescaped] = nil
          # `permit([:title, :body])`, and the records of `items: [[:name]]`.
          when Prism::ArrayNode
            inner = filters(node.elements) or return nil
            found.merge!(inner)
          when Prism::KeywordHashNode, Prism::HashNode
            node.elements.each do |pair|
              name = pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key)
              inner = name && below(pair.value) or return nil
              found[name] = inner
            end
          else return nil
          end
        end
        found
      end

      # The filters of one level: `[:name]`, `:name` and `{}`.
      def self.below(node)
        case node
        when Prism::ArrayNode then filters(node.elements)
        when Prism::SymbolNode, Prism::StringNode then filters([node])
        when Prism::HashNode then node.elements.empty? ? ANY : nil
        end
      end

      # @param app [App]
      def initialize(app)
        @app = app
        @routed = app.routed_controllers
        @classes = app.classes
        @reads = {}
        @values = {}.compare_by_identity
      end

      # @param controller [Controllers::Controller]
      # @param action [String] as the route names it
      # @return [Reads]
      def of(controller, action)
        @reads[[controller.name, action]] ||= Walk.new(self, @app, controller, action).reads
      end

      # The names that a helper, a template or anything else but a controller
      # reads of the first level; nil when one may read any.
      # @return [Set<String>, nil]
      def outside
        return @outside if defined?(@outside)

        @outside = outside_names
      end

      # What a value of the application's Ruby is of the parameters: [:top],
      # [:level, name], [:permitted, Site, names taken away], or nil.
      # @param owners [Array<Classes::Owner>] what a call on self reaches
      # @param method [Classes::Method, nil] the one it stands in
      def value(node, owners, method, depth = 0)
        return nil if depth > 8

        case node
        when Prism::ParenthesesNode then value(node.body, owners, method, depth)
        when Prism::StatementsNode then value(node.body.last, owners, method, depth)
        when Prism::LocalVariableReadNode then local(node.name, owners, method, depth)
        when Prism::CallNode
          node.receiver.nil? ? own(node, owners, depth) : of_receiver(node, owners, method, depth)
        end
      end

      # The method of the application's that a bare name calls on self; nil for
      # a call with arguments or a block, and for none.
      # @return [Classes::Method, nil]
      def called(node, owners)
        return nil if node.receiver || node.arguments || node.block

        found = owners.filter_map { |owner| owner.methods[node.name.to_s] }.first
        found unless found.nil? || found.owner.name == Classes::CONTROLLER
      end

      # The one value the method's code gives a local variable, nil when there
      # are several, or another way.
      def written(name, method)
        body = method&.node
        return nil if body.nil?

        @values[body] ||= Locals.new.tap { |found| body.accept(found) }.found
        given = @values[body][name]
        given.size == 1 ? given.first : nil
      end

      # Whether the method compares one of the expressions with something, a
      # list of what it allows say.
      # @param asked [Array<String>] the expressions as they are written
      def compared?(asked, method)
        body = method&.node
        return false if body.nil?

        Compared.new(asked).tap { |found| body.accept(found) }.found
      end

      private

      def local(name, owners, method, depth)
        given = written(name, method)
        given && value(given, owners, method, depth + 1)
      end

      def own(node, owners, depth)
        return nil if node.arguments || node.block

        found = called(node, owners)
        return node.name == :params ? [:top] : nil if found.nil?
        return nil unless found.body.is_a?(Prism::StatementsNode)

        value(found.body, owners, found, depth + 1)
      end

      def of_receiver(node, owners, method, depth)
        on = value(node.receiver, owners, method, depth + 1)
        return nil if on.nil?

        given = node.arguments&.arguments.to_a
        name = Classes.literal(given.first)
        case [on.first, node.name]
        in [:top, :[] | :fetch | :dig | :require | :required | :nested]
          one = given.size == 1 || node.name == :fetch
          one && name && node.block.nil? ? [:level, name] : nil
        in [:level, :permit] then [:permitted, Site.new(node, nil, on.last, self.class.filters(given)), []]
        in [:top, :expect] then expected(node, given)
        in [:permitted, :to_h | :merge | :compact | :dup] then on
        in [:permitted, :except]
          names = given.map { |each| Classes.literal(each) }
          names.include?(nil) ? nil : [:permitted, on[1], on[2] + names]
        else nil
        end
      end

      def expected(node, given)
        pairs = given.first
        return nil unless given.size == 1 && pairs.is_a?(Prism::KeywordHashNode) && pairs.elements.size == 1

        pair = pairs.elements.first
        name = pair.is_a?(Prism::AssocNode) && Classes.literal(pair.key)
        return nil unless name
        # `ids: []` answers the list itself.
        return nil if pair.value.is_a?(Prism::ArrayNode) && pair.value.elements.empty?

        inner = self.class.below(pair.value)
        [:permitted, Site.new(node, nil, name, inner == ANY ? nil : inner), []]
      end

      def outside_names
        names = Set.new
        bare = 0
        @classes.calls.each do |call|
          next if in_controller?(call.owner)

          bare += 1 if params?(call.node)
          next unless (READERS.include?(call.name) || call.name == :dig) && params?(call.node.receiver)

          name = Classes.literal(call.arguments.first) or return nil
          names << name
          bare -= 1
        end
        bare.zero? && in_templates(names) ? names : nil
      end

      def params?(node) = node.is_a?(Prism::CallNode) && node.name == :params && node.receiver.nil? && !node.arguments

      def in_controller?(owner) = owner && (@classes.controller?(owner) || @app.render_sites.concern?(owner))

      # `params[:q]`, `params.fetch(:q, "")`, `params.dig(:q, :name)`.
      IN_TEMPLATE = /(?<![\w.@])params(?:\[|\.(?:fetch|dig|key\?|has_key\?|include\?|member\?)\()
                     \s*(?::(\w+)|"([^"]*)"|'([^']*)')\s*[\]),]/x
      private_constant :IN_TEMPLATE

      # Adds what the templates read; false when one may read any name.
      def in_templates(names)
        @app.templates.select(&:valid?).all? do |source|
          next true unless source.text.include?("params")

          text = source.text.gsub(IN_TEMPLATE) do
            names << ($1 || $2 || $3)
            ""
          end
          !text.match?(/(?<![\w.@:-])params(?![\w:-])/)
        end
      end

      # The values given to each local variable of a method.
      class Locals < Prism::Visitor
        attr_reader :found

        def initialize
          super
          @found = Hash.new { |all, name| all[name] = [] }
        end

        def visit_local_variable_write_node(node)
          @found[node.name] << node.value
          super
        end

        def visit_local_variable_target_node(node) = @found[node.name].push(nil, nil)

        %i[or and operator].each do |kind|
          define_method(:"visit_local_variable_#{kind}_write_node") do |node|
            @found[node.name].push(nil, nil)
            super(node)
          end
        end

        def visit_required_parameter_node(node) = @found[node.name].push(nil, nil)
        def visit_optional_parameter_node(node) = @found[node.name].push(nil, nil)
        def visit_required_keyword_parameter_node(node) = @found[node.name].push(nil, nil)
        def visit_optional_keyword_parameter_node(node) = @found[node.name].push(nil, nil)
      end

      # Notes whether a method compares one of the expressions, given as they
      # are written, or looks it up in a table of its own (`QUERIES[q]`). One
      # with nil or "" only tells whether anything was sent.
      class Compared < Prism::Visitor
        # The methods that compare what they are called on, or are given.
        ASKING = %i[include? member? key? has_key? cover? === == != =~ !~ eql? equal? match match? in? any? all? none?
                    start_with? end_with? casecmp? fetch index].to_set.freeze

        attr_reader :found

        def initialize(asked)
          super()
          @asked = asked
          @found = false
        end

        def visit_call_node(node)
          given = [node.receiver, *node.arguments&.arguments]
          @found ||= if node.name == :[]
                       given.drop(1).any? { |each| asked?(each) }
                     elsif ASKING.include?(node.name)
                       given.any? { |each| asked?(each) } && given.none? { |each| nothing?(each) }
                     end
          super
        end

        # The part of each that is compared.
        SUBJECTS = { case: :predicate, case_match: :predicate, match_predicate: :value, match_required: :value }.freeze

        SUBJECTS.each do |kind, part|
          define_method(:"visit_#{kind}_node") do |node|
            @found ||= asked?(node.public_send(part)) && !only_nothing?(node)
            super(node)
          end
        end

        private

        # nil, "", or a list of them.
        def nothing?(node)
          case node
          when Prism::NilNode then true
          when Prism::StringNode then node.unescaped.empty?
          when Prism::ArrayNode then node.elements.all? { |each| nothing?(each) }
          else false
          end
        end

        # A `case` whose every `when` is for nothing sent.
        def only_nothing?(node)
          return false unless node.is_a?(Prism::CaseNode)

          node.conditions.flat_map(&:conditions).all? { |each| nothing?(each) }
        end

        # The expression, or a method without arguments called on it.
        def asked?(node)
          return false if node.nil?

          @asked.include?(node.slice) ||
            (node.is_a?(Prism::CallNode) && node.arguments.nil? && asked?(node.receiver))
        end
      end

      # The words of a file outside its lists.
      class Mentions < Prism::Visitor
        def self.in(source) = new.tap { |found| source.tree.accept(found) }.words

        attr_reader :words

        def initialize
          super
          @words = Set.new
        end

        def visit_symbol_node(node) = @words << node.unescaped
        def visit_string_node(node) = @words << node.unescaped

        def visit_call_node(node)
          return node.receiver&.accept(self) if %i[permit expect].include?(node.name)

          super
        end
      end

      # Reads one action.
      class Walk < Prism::Visitor
        attr_reader :reads

        def initialize(facts, app, controller, action)
          super()
          @facts = facts
          @owners = controller.chain.owners.reject { |owner| owner.name == Classes::CONTROLLER }
          @reads = Reads.new(Set.new, {}, {}, Set.new, controller.unread || overridden)
          @seen = {}
          @known = Set.new.compare_by_identity
          @unsure = 0
          spec = controller.routes.find { |route| route.action == action }
          run(controller.method_name(spec))
          callbacks(app.routed_controllers, controller, action)
        end

        def visit_def_node(_node) = nil

        %i[case_match while until rescue rescue_modifier lambda block for].each do |kind|
          define_method(:"visit_#{kind}_node") { |node| unsure { super(node) } }
        end

        # What is asked first always runs, and the rest may.
        { if: :predicate, unless: :predicate, case: :predicate, and: :left, or: :left }.each do |kind, first|
          define_method(:"visit_#{kind}_node") do |node|
            asked = node.public_send(first)
            # Whether it is there; `a || b` may be the value itself.
            @known << asked if %i[if unless and].include?(kind)
            asked&.accept(self)
            unsure { node.compact_child_nodes.each { |child| child.accept(self) unless child.equal?(asked) } }
            @unsure += 1 if halts?(node)
          end
        end

        # What rescues an error of the body: a missing level is no 400 there.
        def visit_begin_node(node)
          node.rescue_clause ? unsure { super } : super
        end

        def visit_symbol_node(node) = @reads.words << node.unescaped
        def visit_string_node(node) = @reads.words << node.unescaped

        # The value it is given is read where the variable is.
        def visit_local_variable_write_node(node)
          @known << node.value if @facts.written(node.name, @method)
          super
        end

        def visit_local_variable_read_node(node) = escape(node)

        def visit_statements_node(node)
          # What a statement answers goes nowhere; the last one is the
          # method's value, read where that is called.
          node.body.each { |each| @known << each }
          super
        end

        # `return post_params`.
        def visit_return_node(node)
          node.arguments&.arguments.to_a.each { |each| @known << each }
          super
        end

        def visit_super_node(node) = above(node)
        def visit_forwarding_super_node(node) = above(node)

        def visit_self_node(node)
          # `Service.new(self)`: it may read what it likes.
          @reads.open = true unless @known.include?(node)
        end

        def visit_call_node(node)
          on = node.receiver
          @known << on if on
          @reads.open = true if RAW.include?(node.name) && on.is_a?(Prism::CallNode) && on.name == :request
          called(node) if on.nil? || on.is_a?(Prism::SelfNode)
          level = on && @facts.value(on, @owners, @method)
          # The names of a list are no words of the code's.
          return on.accept(self) if level && read(node, level) == :list

          escape(node)
          super
        end

        private

        def overridden = @owners.any? { |owner| owner.methods.key?("params") }

        def callbacks(routed, controller, action)
          routed.declarations(controller).each do |declaration|
            keywords = routed.keywords(declaration)
            block = declaration.node.block
            only, except = routed.actions_of(declaration)
            applies = Controllers::Callback.new(nil, nil, nil, only, except, nil).applies?(action)
            next if applies == false && Controllers::CALLBACKS.key?(declaration.name)

            names = declaration.arguments.map { |node| Classes.literal(node) }
            names += keywords.values.map { |node| Classes.literal(node) } if keywords.is_a?(Hash)
            names += routed.names(declaration).map { |_, node| node.unescaped }
            unsure do
              names.compact.uniq.each { |name| run(name) }
              # A closure may be an argument, or an option's value.
              [*declaration.around, declaration.node].each { |node| node.arguments&.accept(self) }
              block.accept(self) if block.is_a?(Prism::BlockNode)
            end
          end
        end

        # Every definition of the name the controller has: the first may call
        # the others with super.
        def run(name)
          return if @seen[name] == true || (@seen.key?(name) && @unsure.positive?)

          @seen[name] = @unsure.zero? || :unsure
          saved = @method, @unsure
          @owners.each do |owner|
            method = owner.methods[name] or next
            @method = method
            method.body&.accept(self)
          end
          @method, @unsure = saved
        end

        def unsure
          @unsure += 1
          yield
          @unsure -= 1
        end

        # Whether the request may end there because of what it was sent.
        def halts?(node)
          found = [node]
          leaves = params = false
          while (each = found.pop)
            leaves ||= each.is_a?(Prism::ReturnNode)
            params ||= each.is_a?(Prism::CallNode) && @facts.value(each, @owners, @method)
            found.concat(each.compact_child_nodes)
          end
          leaves && params
        end

        def called(node)
          run(node.name.to_s)
          given = node.arguments&.arguments.to_a
          sends = %i[send public_send __send__ method].include?(node.name)
          @reads.open = true if sends && !Classes.literal(given.first)
          given.each { |each| run(each.unescaped) if each.is_a?(Prism::SymbolNode) }
          request = given.any? { |each| each.is_a?(Prism::CallNode) && each.name == :request && !each.receiver }
          @reads.open = true if request
        end

        def above(node)
          node.is_a?(Prism::SuperNode) && node.arguments&.accept(self)
        end

        # A value that is `params` or a level of it, and goes somewhere else
        # than a method of its own.
        def escape(node)
          return if @known.include?(node)

          kind, name = @facts.value(node, @owners, @method)
          case kind
          when :top then @reads.open = true
          when :level then level(name).open = true
          end
        end

        def level(name) = @reads.levels[name] ||= Level.new(Set.new, [], false)

        # What a call on the parameters reads; :list when its arguments are the
        # names of one.
        def read(node, (kind, name))
          return if kind == :permitted || WHOLE.include?(node.name)

          given = node.arguments&.arguments.to_a
          level = kind == :level ? level(name) : nil
          if READERS.include?(node.name)
            key = node.name == :page_number && given.empty? ? "page" : Classes.literal(given.first)
            return open(level) if key.nil?
            return level.read << key if level

            # `params.delete(:user)` and `params.fetch(:user) { }` are not followed.
            level(key).open = true if %i[fetch delete].include?(node.name) && @facts.value(node, @owners, @method).nil?
            return @reads.top << key
          end
          return dig(level, given) if node.name == :dig

          level ? of_level(node, given, level, name) : of_top(node, given)
        end

        def open(level) = (level || @reads).open = true

        # `params.dig(:user, :name)` reads name of user, and `dig(:user)` user.
        def dig(level, given)
          names = given.map { |each| Classes.literal(each) }
          return open(level) if names.empty? || names.first(level ? 1 : 2).include?(nil)
          return level.read << names.first if level
          return @reads.top << names.first if names.size == 1

          level(names.first).read << names[1]
        end

        def of_level(node, given, level, name)
          return open(level) unless node.name == :permit

          list(name, node, ParamsReads.filters(given))
        end

        def of_top(node, given)
          case node.name
          when :require, :required, :nested then required(node, given)
          when :expect then expect(node, given)
          when :permit then permit(node, ParamsReads.filters(given))
          else open(nil)
          end
        end

        # `require(:post)`, which may be a level or one value, and
        # `require([:email, :password])`.
        def required(node, given)
          list = given.first.is_a?(Prism::ArrayNode)
          keys = list ? given.first.elements : given.first(1)
          keys = keys.map { |each| Classes.literal(each) }
          return open(nil) if keys.empty? || keys.include?(nil)

          keys.each do |key|
            # What a list of them answers is not followed.
            list ? level(key).open = true : level(key)
            next if node.name == :nested

            @reads.top << key
            require(key, node)
          end
        end

        # The names of the first level a list has, and the levels.
        def permit(node, filters)
          return open(nil) if filters.nil?

          filters.each do |key, inner|
            if inner == ANY then level(key).open = true
            elsif inner.nil? || inner.empty? then @reads.top << key
            else list(key, node, inner)
            end
          end
          :list
        end

        def expect(node, given)
          filters = ParamsReads.filters(given)
          if filters
            filters.each { |key, inner| require(key, node) if inner.is_a?(Hash) && inner.any? }
            return permit(node, filters)
          end
          # One level, whose own names are not all literal.
          kind, site = @facts.value(node, @owners, @method)
          return open(nil) unless kind == :permitted

          require(site.level, node)
          list(site.level, node, site.filters)
        end

        def list(key, node, filters)
          sites = level(key).sites
          if sites.none? { |site| site.node.equal?(node) && site.level == key }
            sites << Site.new(node, @method&.source, key, filters)
          end
          :list
        end

        def require(key, node)
          @reads.required[key] ||= [node, @method&.source] if @unsure.zero?
        end
      end
    end
  end
end
