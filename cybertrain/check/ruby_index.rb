require "prism"
require "set"

module Cybertrain
  module Check
    # What the application's Ruby (test/ aside) defines and calls, read once
    # by Prism: its classes and modules, its receiverless calls and its I18n
    # calls with where they stand, and every name it could define a method or
    # a template's local by. A rule that says "nothing defines this" asks
    # here, and stays silent where the answer is not known (settled?,
    # dynamic?).
    class RubyIndex
      # A class or a module: name in full, superclass as written (nil without
      # one), what it includes or extends, and its instance methods, each
      # with whether a `def` below no `private` holds it; hidden: those a
      # `private` names.
      Owner = Struct.new(:name, :kind, :superclass, :mixins, :nesting, :methods, :hidden) do
        def public?(method) = methods[method] == true && !hidden.include?(method)
      end

      # A call. method: the instance method it stands in, nil elsewhere;
      # in_def: whether it stands in any method. guarded: a NameError there
      # is rescued. locale_block: in the block of with_locale.
      Site = Struct.new(:source, :node, :owner, :method, :in_def, :guarded, :locale_block)

      # Calls that define, or run code with another self.
      DEFINERS = %i[define_method define_singleton_method].freeze
      OTHER_SELF = %i[instance_eval instance_exec class_eval class_exec module_eval module_exec eval
                      instance_variable_set].freeze

      # @return [Hash{String => Owner}] by full name
      attr_reader :owners
      # @return [Array<Site>] the calls without a receiver (or with `self`),
      #   and those of I18n
      attr_reader :sites
      # Names of methods defined, and all that could name a method or a
      # local: Symbols, String literals, labels and instance variables too.
      # @return [Set<String>]
      attr_reader :methods, :names
      # @return [Set<String>] the methods called on self or named by a Symbol
      #   as an argument (`before_action :x`, `send(:x)`), in app/controllers;
      #   not the names of `only:`, `except:` and `render`
      attr_reader :reached
      # @return [Hash{String => Integer}] how often a constant's name (its
      #   last part) stands in the sources
      attr_reader :constants
      # The calls of a name in SETTINGS, as [name, node, source]; node is nil
      # for `x.name += value`.
      attr_reader :settings

      # What App reads, and what gen writes from it.
      READ = %w[app/ lib/ config/ db/ bin/ test/ gen/].freeze

      SETTINGS = %i[i18n_available_locales= available_locales= i18n_default_locale= default_locale=
                    i18n_available_locales available_locales install_dictionary
                    url_resolver= helpers_builder= component_builder=].freeze

      # @param app [App]
      def initialize(app)
        @app = app
        @owners = {}
        @sites = []
        @methods = Set.new
        @names = Set.new
        @reached = Set.new
        @settings = []
        @constants = Hash.new(0)
        @dynamic = false
        @dynamic_locals = false
        app.ruby_files.reject { |file| file.start_with?("test/") }.each do |file|
          source = app.ruby(file)
          @dynamic = @dynamic_locals = true unless source.valid?
          Reader.new(self, source).visit(source.tree)
        end
      end

      # Whether methods come from names no source holds (method_missing,
      # define_method of a computed name, class_eval, a file that is not
      # read), so that an unknown name proves nothing.
      def dynamic? = @dynamic || @methods.include?("method_missing")

      # Whether a render somewhere gives locals that were not read
      # (`locals: options`).
      def dynamic_locals? = @dynamic_locals

      def dynamic! = @dynamic = true
      def dynamic_locals! = @dynamic_locals = true

      # Whether everything owner's instances get methods from is known: its
      # superclasses and what they include are the application's, the
      # framework's or Ruby's own. For a module, that of every class, since
      # any may include it.
      def settled?(owner)
        return false if owner.nil?

        owner.kind == :module ? all_settled? : !chain(owner).nil?
      end

      # owner and what it inherits from or includes, as full names, the
      # application's own as Owners; nil when one of them is not known.
      # @return [Array<Owner, String>, nil]
      def chain(owner, seen = [])
        return [] if seen.include?(owner.name)

        seen << owner.name
        parents = owner.mixins + [owner.superclass].compact
        parents.reduce([owner]) do |found, name|
          known = resolve(name, owner)
          above = known.is_a?(Owner) ? chain(known, seen) : known && [known]
          return nil if above.nil?

          found + above
        end
      end

      # Whether a class of the application inherits from owner.
      def inherited?(owner)
        @owners.each_value.any? { |other| other.superclass && resolve(other.superclass, other).equal?(owner) }
      end

      private

      def all_settled?
        @all_settled = @owners.each_value.all? { |other| chain(other) } if @all_settled.nil?
        @all_settled
      end

      # The Owner, or the name of a class whose methods are known, of a
      # constant as written in owner; nil for any other.
      def resolve(name, owner)
        return nil if name == :unread

        plain = name.delete_prefix("::")
        scopes = name.start_with?("::") ? [] : owner.nesting
        own = (scopes.map { |scope| "#{scope}::#{plain}" } + [plain]).find do |full|
          @owners.key?(full) && full != owner.name
        end
        return @owners[own] if own
        return plain if plain.start_with?("Cybertrain::") || plain == "ActiveSupport::Concern" ||
                        plain.match?(/\A(Struct\.new|Data\.define)\b/)

        ruby_class?(plain) ? plain : nil
      end

      # One of Ruby's own, which defines no method at run time.
      def ruby_class?(name)
        known = Object.const_get(name)
        known.is_a?(Module) && !known.name.start_with?("SpinelHttp") &&
          (!known.is_a?(Class) || known.instance_method(:method_missing).owner == BasicObject)
      rescue NameError
        false
      end

      # Fills an index from one file.
      class Reader < Prism::Visitor
        def initialize(index, source)
          super()
          @index = index
          @source = source
          @nesting = []
          @owner = nil
          @method = nil
          @in_def = false
          @guarded = false
          @locale_block = false
          @public = true
        end

        def visit_class_node(node)
          parent = node.superclass
          @index.names.merge(symbols_of(parent)) if parent.is_a?(Prism::CallNode)
          enter(node, :class, parent && written(parent)) { super }
        end

        def visit_module_node(node) = enter(node, :module, nil) { super }

        def visit_singleton_class_node(node)
          within(owner: nil, method: nil, public: true) { super }
        end

        def visit_def_node(node)
          name = node.name.to_s
          @index.methods << name
          @index.names << name
          own = node.receiver.nil? && !@in_def
          # `def I18n.t` reopens it as `module I18n` does.
          @index.owners["I18n"] ||= Owner.new("I18n", :module, nil, [], ["I18n"], {}, Set.new) if i18n?(node.receiver)
          @owner.methods[name] = @public if own && @owner
          within(method: own ? name : nil, in_def: true) { super }
        end

        def visit_alias_method_node(node)
          node.new_name.is_a?(Prism::SymbolNode) ? @index.methods << node.new_name.unescaped : @index.dynamic!
          node.old_name.is_a?(Prism::SymbolNode) && @index.reached << node.old_name.unescaped
          super
        end

        def visit_symbol_node(node)
          @index.names << node.unescaped
          super
        end

        def visit_string_node(node)
          @index.names << node.unescaped
          super
        end

        def visit_constant_read_node(node)
          @index.constants[node.name.to_s] += 1
        end

        def visit_constant_path_node(node)
          @index.constants[node.slice[/\w+\z/].to_s] += 1
          super
        end

        # A Symbol made of parts is a name no source holds.
        def visit_interpolated_symbol_node(node)
          @index.dynamic!
          super
        end

        # Each way to assign an instance variable, a template's local.
        %i[write or_write and_write operator_write target].each do |kind|
          define_method(:"visit_instance_variable_#{kind}_node") do |node|
            @index.names << node.name.to_s.delete_prefix("@")
            visit_child_nodes(node)
          end
        end

        # `x.i18n_available_locales += [...]` and its like.
        %i[operator_write or_write and_write].each do |kind|
          define_method(:"visit_call_#{kind}_node") do |node|
            setting(node.write_name, nil)
            visit_child_nodes(node)
          end
        end

        # `defined?(x)` calls nothing.
        def visit_defined_node(node); end

        def visit_begin_node(node)
          clause = node.rescue_clause
          names = []
          while clause
            names.concat(clause.exceptions.map { |exception| exception.slice.delete_prefix("::") })
            # Its name in the Prism of Ruby 3.3 is consequent.
            clause = clause.respond_to?(:subsequent) ? clause.subsequent : clause.consequent
          end
          return super unless names.intersect?(%w[NameError NoMethodError])

          within(guarded: true) { visit(node.statements) }
          [node.rescue_clause, node.else_clause, node.ensure_clause].compact.each { |part| visit(part) }
        end

        def visit_rescue_modifier_node(node)
          within(guarded: true) { visit(node.expression) }
          visit(node.rescue_expression)
        end

        def visit_call_node(node)
          own = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
          if own || i18n?(node.receiver)
            @index.sites << Site.new(@source, node, @owner, @method, @in_def, @guarded, @locale_block)
          end
          setting(node.name, node)
          requires(node) if node.receiver.nil?
          definitions(node)
          reach(node, own) if @source.file.start_with?("app/controllers/")
          locals(node)
          visibility(node) if node.receiver.nil? && !@in_def
          return super unless node.name == :with_locale

          visit(node.receiver)
          visit(node.arguments)
          within(locale_block: true) { visit(node.block) }
        end

        private

        def i18n?(node) = !node.nil? && node.slice.delete_prefix("::") == "I18n"

        def enter(node, kind, superclass)
          name = node.constant_path.slice.delete_prefix("::")
          full = [*@nesting.first, name].join("::")
          owner = @index.owners[full] ||= Owner.new(full, kind, nil, [], [full, *@nesting], {}, Set.new)
          owner.superclass ||= superclass
          saved = @nesting
          @nesting = [full, *@nesting]
          within(owner: owner, method: nil, public: true, in_def: false) { yield }
        ensure
          @nesting = saved
        end

        # Runs the block with these of the reader's variables set.
        def within(**values)
          saved = values.to_h { |name, _| [name, instance_variable_get(:"@#{name}")] }
          values.each { |name, value| instance_variable_set(:"@#{name}", value) }
          yield
        ensure
          saved.each { |name, value| instance_variable_set(:"@#{name}", value) }
        end

        # A superclass or a module as written, :unread when it is computed.
        def written(node)
          case node
          when Prism::ConstantReadNode, Prism::ConstantPathNode then node.slice
          when Prism::CallNode
            text = node.slice
            computed = node.arguments&.arguments.to_a.any? { |argument| argument.is_a?(Prism::SplatNode) }
            text.match?(/\A(::)?(Struct\.new|Data\.define)\b/) && !computed ? text.delete_prefix("::") : :unread
          else :unread
          end
        end

        def setting(name, node)
          @index.settings << [name.to_s, node, @source] if SETTINGS.include?(name)
        end

        # A file of the application's that is not among those read (vendor/)
        # may define anything.
        def requires(node)
          return unless %i[require require_relative load].include?(node.name)

          named = node.arguments&.arguments&.first
          return @index.dynamic! unless named.is_a?(Prism::StringNode)

          from = node.name == :require_relative ? File.dirname(@source.file) : "."
          file = File.expand_path(named.unescaped, "/#{from}").delete_prefix("/").delete_suffix(".rb")
          @index.dynamic! if File.file?("#{file}.rb") && !file.start_with?(*READ)
        end

        def definitions(node)
          arguments = node.arguments&.arguments.to_a
          case node.name
          when *DEFINERS
            @index.dynamic! unless literal?(arguments.first)
          when *OTHER_SELF then @index.dynamic!
          when :attr_reader, :attr_writer, :attr_accessor, :delegate
            @index.dynamic! if arguments.any? { |argument| argument.is_a?(Prism::SplatNode) }
          when :include, :extend, :prepend
            return @index.dynamic! if @owner.nil? || node.receiver || @in_def

            @owner.mixins.concat(arguments.map { |argument| written(argument) })
          end
        end

        def literal?(node) = node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)

        def reach(node, own)
          @index.reached << node.name.to_s if own
          return if node.name == :render

          node.arguments&.arguments.to_a.each do |argument|
            next @index.reached << argument.unescaped if literal?(argument)
            next unless argument.is_a?(Prism::KeywordHashNode)

            argument.elements.grep(Prism::AssocNode).each do |pair|
              next if %w[only: except:].include?(pair.key.slice)

              symbols_of(pair.value).each { |name| @index.reached << name }
            end
          end
        end

        # The Symbols anywhere in node.
        def symbols_of(node)
          found = node.is_a?(Prism::SymbolNode) ? [node.unescaped] : []
          found + node.compact_child_nodes.flat_map { |child| symbols_of(child) }
        end

        # The renders whose locals cannot be read.
        def locals(node)
          arguments = node.arguments&.arguments.to_a
          pairs = arguments.grep(Prism::KeywordHashNode).flat_map(&:elements)
          pairs.each do |pair|
            if pair.is_a?(Prism::AssocNode)
              @index.dynamic_locals! if pair.key.slice == "locals:" && !read_hash?(pair.value)
            elsif node.name.start_with?("render")
              @index.dynamic_locals!
            end
          end
          return unless %i[render_partial render_mail render_detached].include?(node.name)

          @index.dynamic_locals! if arguments[1] && !read_hash?(arguments[1])
        end

        def read_hash?(node)
          return false unless node.is_a?(Prism::HashNode) || node.is_a?(Prism::KeywordHashNode)

          node.elements.all? { |pair| pair.is_a?(Prism::AssocNode) && literal?(pair.key) }
        end

        # `private` alone, before a def, and with names.
        def visibility(node)
          return unless %i[private protected public].include?(node.name) && @owner

          arguments = node.arguments&.arguments.to_a
          return @public = node.name == :public if arguments.empty?

          arguments.each do |argument|
            name = argument.is_a?(Prism::DefNode) ? argument.name.to_s : literal?(argument) && argument.unescaped
            @owner.hidden << name if name && node.name != :public
          end
        end
      end
    end
  end
end
