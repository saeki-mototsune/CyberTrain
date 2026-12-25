require "prism"
require "set"

module Cybertrain
  module Check
    # The classes and modules of the application's Ruby (its tests aside), as
    # Prism reads them: what each inherits from and includes, the methods it
    # defines and the calls its body makes (`before_action :x`). Classes in
    # several files are one, and Cybertrain::Controller is among them, read
    # from the framework's own source.
    #
    # The question a rule asks is "does this class have such a method", and
    # "no" is an answer only where everything the class takes methods from was
    # read: ask Chain#unread first.
    class Classes
      # name in full ("Admin::PostsController"); kind :class or :module.
      # superclass and mixins as written, :unread for a computed one; nesting:
      # the scopes their names are looked up in, nearest first. methods: name
      # => Method. declarations: the calls of the class body, of a concern's
      # `included` block too. unread: why more may be defined in it than was
      # read, nil when nothing is.
      Owner = Struct.new(:name, :kind, :superclass, :mixins, :nesting, :methods, :class_methods, :declarations, :unread)

      # A method. node: the `def`, or the call or alias that defines it.
      # visibility: :public or :hidden (private, protected).
      Method = Struct.new(:name, :node, :source, :owner, :visibility) do
        # What it runs, nil for one without a body of its own.
        def body = node.is_a?(Prism::DefNode) ? node.body : nil
      end

      # A receiverless call of a class body.
      Declaration = Struct.new(:node, :source, :owner) do
        def name = node.name

        # The positional arguments.
        def arguments = node.arguments&.arguments.to_a.grep_v(Prism::KeywordHashNode)
      end

      # What a class is made of, in the order Ruby looks methods up. unread:
      # the first reason not to know all of it, nil when all is known.
      Chain = Struct.new(:owners, :unread) do
        # The method a call of name reaches, nil without one.
        def method(name)
          owners.each { |owner| return owner.methods[name] if owner.methods.key?(name) }
          nil
        end

        def include?(owner) = owners.any? { |other| other.equal?(owner) }
      end

      CONTROLLER = "Cybertrain::Controller"
      # What a class may take methods from without a rule asking more.
      RUBY_OWNERS = %w[Object BasicObject Kernel Comparable Enumerable].freeze
      # The methods every object has.
      OBJECT_METHODS = (Object.instance_methods + Object.private_instance_methods).to_set(&:to_s).freeze
      # The calls any class body may make.
      CLASS_CALLS = (Module.instance_methods + Module.private_instance_methods + Object.private_instance_methods +
                     %i[included class_methods prepended delegate with_options]).to_set.freeze

      # @return [Hash{String => Owner}]
      attr_reader :owners
      # Why nothing in any of them can be called known (a file that does not
      # parse, a class changed through a variable), nil when all can.
      attr_reader :unread
      # The files that do not parse.
      # @return [Array<String>]
      attr_reader :broken
      # Every call of the application, in the order read.
      # @return [Array<Call>]
      attr_reader :calls
      # The names of the methods defined outside every class, which all have.
      # @return [Set<String>]
      attr_reader :object_methods

      # A call anywhere: owner and method are where it stands (nil outside
      # one), blocks the calls whose blocks it stands in, outermost first.
      Call = Struct.new(:node, :source, :owner, :method, :blocks) do
        def name = node.name

        # Whether it is called on self.
        def own? = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)

        def arguments = node.arguments&.arguments.to_a.grep_v(Prism::KeywordHashNode)

        # The keyword arguments, name => value node; :unread when one is
        # splatted or has a computed name.
        def keywords
          Classes.pairs(node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first)
        end
      end

      # A Hash's or a call's `name: value` pairs as name => value node, for a
      # nil node none; :unread when a pair's name is not in the source.
      def self.pairs(node)
        return {} if node.nil?

        node.elements.to_h do |pair|
          return :unread unless pair.is_a?(Prism::AssocNode) && literal(pair.key)

          [literal(pair.key), pair.value]
        end
      end

      # The text of a Symbol or String literal, nil for anything else.
      def self.literal(node)
        case node
        when Prism::SymbolNode, Prism::StringNode then node.unescaped
        end
      end

      # The texts of a literal, or an Array of them; nil for anything else.
      def self.literals(node)
        items = node.is_a?(Prism::ArrayNode) ? node.elements.map { |item| literal(item) } : [literal(node)]
        items.include?(nil) ? nil : items
      end

      # @param app [App]
      def initialize(app)
        @owners = {}
        @calls = []
        @changed = []
        @broken = []
        @chains = {}
        @object_methods = Set.new
        read_framework
        app.ruby_files.each do |file|
          next if file.start_with?("test/")

          source = app.ruby(file)
          source.valid? ? Reader.new(self, source).visit(source.tree) : @broken << file
        end
        unread!("#{@broken.first} does not parse") if @broken.any?
        @changed.each do |written, nesting, reason|
          owner = find(written, nesting)
          owner ? owner.unread ||= reason : unread!(reason)
        end
      end

      # The Owner a constant written in nesting names, nil for none of the
      # application's.
      def find(written, nesting = [])
        return nil if written == :unread

        name = written.delete_prefix("::")
        scopes = written.start_with?("::") ? [] : nesting
        (scopes.map { |scope| "#{scope}::#{name}" } + [name]).each { |full| return @owners[full] if @owners.key?(full) }
        nil
      end

      # @param owner [Owner]
      # @return [Chain]
      def chain(owner)
        @chains[owner.name] ||= begin
          found = []
          reasons = []
          climb(owner, found, reasons)
          Chain.new(found, @unread || reasons.first)
        end
      end

      # Whether owner is a controller class.
      def controller?(owner)
        owner.kind == :class && chain(owner).owners.any? { |other| other.name == CONTROLLER }
      end

      # The application's own classes inside the framework's modules, the
      # controller aside: it changes what a rule takes the framework to do.
      def framework_changed?
        @owners.each_value.any? do |owner|
          next false unless owner.name.start_with?("Cybertrain::") && owner.name != CONTROLLER

          owner.methods.any? || owner.class_methods.any? || owner.unread
        end
      end

      def unread!(reason)
        @unread ||= reason
      end

      # @api private: a class named by a constant is changed from outside it.
      def changed(written, nesting, reason) = @changed << [written, nesting, reason]

      private

      # Cybertrain::Controller, which cybertrain/streams and others reopen.
      def read_framework
        own = Dir.glob(File.expand_path("../*.rb", __dir__)).sort.filter_map do |file|
          text = File.read(file, encoding: "UTF-8")
          RubySource.new(file, text) if text.match?(/^  class Controller$/)
        end
        own.each { |source| Reader.new(self, source).visit(source.tree) }
        controller = @owners.fetch(CONTROLLER)
        controller.unread = nil
        @owners = { CONTROLLER => controller }
        @calls = []
        @changed = []
        @unread = nil
      end

      def climb(owner, found, reasons)
        return if found.any? { |other| other.equal?(owner) }

        found << owner
        reasons << owner.unread if owner.unread
        reasons << "#{owner.name} calls #{unknown_call(owner)}" if unknown_call(owner)
        parents = owner.mixins.reverse + [owner.superclass].compact
        parents.each do |written|
          parent = find(written, owner.nesting)
          if parent
            climb(parent, found, reasons)
          elsif !RUBY_OWNERS.include?(written)
            reasons << "#{owner.name} takes methods from #{written == :unread ? "a computed name" : written}"
          end
        end
      end

      # A call of the class body that nothing read defines: a macro of some
      # package, which may define methods.
      def unknown_call(owner)
        return nil if owner.name == CONTROLLER

        call = owner.declarations.find do |declaration|
          !CLASS_CALLS.include?(declaration.name) && !macro?(declaration.name.to_s)
        end
        call&.name
      end

      # Whether name is a class method of the controller, or one the
      # application defines and that defines no methods itself.
      def macro?(name)
        return true if @owners[CONTROLLER].class_methods.key?(name)

        definers = @owners.each_value.select { |owner| owner.class_methods.key?(name) || owner.methods.key?(name) }
        definers.any? && definers.none?(&:unread)
      end

      # Fills a Classes from one file.
      class Reader < Prism::Visitor
        # Calls that change the class they are made on.
        CHANGES = %i[class_eval class_exec module_eval module_exec include prepend define_method alias_method
                     attr_reader attr_writer attr_accessor remove_method undef_method].freeze
        SENDS = %i[send __send__ public_send].freeze
        ATTRIBUTES = %i[attr_reader attr_accessor delegate].freeze
        VISIBILITIES = %i[private protected public].freeze

        def initialize(classes, source)
          super()
          @classes = classes
          @source = source
          @nesting = []
          @owner = nil
          @method = nil
          @singleton = false
          @visibility = :public
          @blocks = []
          # Whether a call here is the class body's.
          @body = false
        end

        def visit_class_node(node)
          superclass = node.superclass && written(node.superclass)
          enter(node.constant_path, :class, superclass) { visit(node.body) }
        end

        def visit_module_node(node) = enter(node.constant_path, :module, nil) { visit(node.body) }

        def visit_singleton_class_node(node)
          within(singleton: true, visibility: :public) { visit(node.body) }
        end

        # `PostsController = Class.new(ApplicationController)`.
        def visit_constant_write_node(node)
          if node.value.is_a?(Prism::CallNode)
            owner_of([*@nesting.first, node.name].join("::"), :class).unread ||= "#{node.name} is made by a call"
          end
          super
        end

        def visit_def_node(node)
          own = node.receiver.is_a?(Prism::SelfNode) || (node.receiver.nil? && @singleton)
          return super if node.receiver && !own

          name = node.name.to_s
          method = Method.new(name, node, @source, @owner, @visibility)
          if @owner.nil? then @classes.object_methods << name
          elsif own then @owner.class_methods[name] ||= method
          else define(name, node)
          end
          @owner.unread ||= "#{@owner.name} has method_missing" if @owner && name == "method_missing"
          within(method: method, body: false) { super }
        end

        def visit_alias_method_node(node)
          name = Classes.literal(node.new_name)
          name ? define(name, node) : unread!("#{owner_name} has an alias of a computed name")
        end

        def visit_call_node(node)
          own = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
          @classes.calls << Call.new(node, @source, @owner, @method, @blocks.dup)
          @owner.declarations << Declaration.new(node, @source, @owner) if own && @body && !@singleton
          own ? change_self(node) : change_other(node)
          visit(node.receiver)
          visit(node.arguments)
          block = node.block
          return visit(block) unless block.is_a?(Prism::BlockNode)

          @blocks.push(node)
          within(**block_state(node, own)) { visit(block) }
          @blocks.pop
        end

        private

        # The class body goes on in the block of `included do`, and of a loop;
        # the block of a macro (`before_action { }`) runs later, elsewhere.
        def block_state(node, own)
          return {} unless @body && own
          return { singleton: true, visibility: :public } if node.name == :class_methods
          return { visibility: :public } if node.name == :included
          return {} if node.name == :with_options

          { body: false }
        end

        def enter(path, kind, superclass)
          full = [*@nesting.first, path.slice.delete_prefix("::")].join("::")
          owner = owner_of(full, kind)
          owner.superclass ||= superclass
          saved = @nesting
          @nesting = owner.nesting
          within(owner: owner, method: nil, singleton: false, visibility: :public, body: true) { yield }
          @nesting = saved
        end

        def owner_of(full, kind)
          @classes.owners[full] ||= Owner.new(full, kind, nil, [], [full, *@nesting], {}, {}, [], nil)
        end

        # Runs the block with these of the reader's variables set.
        def within(**values)
          saved = values.to_h { |name, _| [name, instance_variable_get(:"@#{name}")] }
          values.each { |name, value| instance_variable_set(:"@#{name}", value) }
          yield
          saved.each { |name, value| instance_variable_set(:"@#{name}", value) }
        end

        def written(node)
          node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode) ? node.slice : :unread
        end

        def define(name, node)
          return if @owner.nil?

          table = @singleton ? @owner.class_methods : @owner.methods
          table[name] = Method.new(name, node, @source, @owner, @visibility)
        end

        def owner_name = @owner ? @owner.name : @source.file

        def unread!(reason) = @owner ? @owner.unread ||= reason : @classes.unread!(reason)

        def change_self(node)
          arguments = node.arguments&.arguments.to_a
          case node.name
          when *VISIBILITIES then @body && set_visibility(node.name, arguments)
          when :eval, :class_eval, :class_exec, :module_eval, :module_exec, :define_singleton_method
            unread!("#{owner_name} calls #{node.name}")
          when *SENDS
            name = Classes.literal(arguments.first)
            unread!("#{owner_name} sends #{name}") if name && CHANGES.include?(name.to_sym)
          when :include, :prepend, :extend then mix(node.name, arguments)
          when :define_method, :alias_method, *ATTRIBUTES then define_all(node, arguments)
          end
        end

        def mix(kind, arguments)
          # `extend` adds no instance method, except to self in a method.
          if @owner.nil? || @method then unread!("#{owner_name} calls #{kind} while it runs")
          elsif kind != :extend && !@singleton
            @owner.mixins.concat(arguments.map { |argument| written(argument) }.reverse)
          end
        end

        def define_all(node, arguments)
          return unread!("#{owner_name} calls #{node.name} while it runs") if @owner.nil? || @method

          arguments = arguments.first(1) if %i[define_method alias_method].include?(node.name)
          arguments.each do |argument|
            next if argument.is_a?(Prism::KeywordHashNode) && node.name == :delegate && !named?(argument, "prefix")

            name = Classes.literal(argument)
            name ? define(name, node) : unread!("#{owner_name} calls #{node.name} with a computed name")
          end
        end

        def named?(pairs, name)
          pairs.elements.any? { |pair| !pair.is_a?(Prism::AssocNode) || pair.key.slice == "#{name}:" }
        end

        # `private` alone, before a def or an attr_reader, and with names.
        def set_visibility(name, arguments)
          visibility = name == :public ? :public : :hidden
          return @visibility = visibility if arguments.empty?

          @source.valid? && arguments.each do |argument|
            # `private def x`, `private :x` and `private attr_reader :x`.
            names = case argument
                    when Prism::DefNode then [argument.name.to_s]
                    when Prism::CallNode then argument.arguments&.arguments.to_a.map { |given| Classes.literal(given) }
                    else Classes.literals(argument) || []
                    end
            # After the def the arguments may hold is read.
            (@later ||= []).concat(names.compact.map { |each| [@owner, each, visibility] })
          end
        end

        # `X.class_eval`, `base.include Y`: a constant names what changes; a
        # variable could be any class.
        def change_other(node)
          name = node.name
          if SENDS.include?(name)
            sent = Classes.literal(node.arguments&.arguments.to_a.first)
            return if sent.nil?

            name = sent.to_sym
          end
          return unless CHANGES.include?(name)
          # `names.prepend("x")` is a String's or an Array's.
          modules = node.arguments&.arguments.to_a.map { |argument| written(argument) } - [:unread]
          return if %i[include prepend].include?(name) && modules.empty?

          reason = "#{@source.file} calls #{name} on #{node.receiver.slice.lines.first.strip}"
          constant = written(node.receiver)
          constant == :unread ? unread!(reason) : @classes.changed(constant, @nesting, reason)
        end

        public

        def visit_program_node(node)
          super
          @later&.each { |owner, name, visibility| owner.methods[name]&.visibility = visibility }
        end
      end
    end
  end
end
