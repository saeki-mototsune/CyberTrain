require "prism"
require "set"
require "cybertrain/check/elsewhere"
require "cybertrain/rails_error_names"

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
    # read: ask Chain#unread first. A rule for which the framework's and
    # Ruby's own methods are another matter (Elsewhere#framework_method?)
    # asks settled? instead.
    class Classes
      # name in full ("Admin::PostsController"); kind :class or :module.
      # superclass and mixins as written, :unread for a computed one; nesting:
      # the scopes their names are looked up in, nearest first. methods: name
      # => Method. declarations: the calls of the class body, of a concern's
      # `included` block too. unread: why more may be defined in it than was
      # read, nil when nothing is. made: whether it is a constant given the
      # value of a call, most often no class at all (`SIZES = [1, 2].freeze`).
      # extends: the modules whose methods the class itself has, as written.
      Owner = Struct.new(:name, :kind, :superclass, :mixins, :nesting, :methods, :class_methods, :declarations, :unread,
                         :made, :extends)

      # A method. node: the `def`, or the call or alias that defines it.
      # visibility: :public or :hidden (private, protected).
      Method = Struct.new(:name, :node, :source, :owner, :visibility) do
        # What it runs, nil for one without a body of its own.
        def body = node.is_a?(Prism::DefNode) ? node.body : nil
      end

      # A receiverless call of a class body, or one that a class method called
      # there makes (Controllers#declarations). around: the `with_options`
      # calls it stands in, outermost first. maybe: whether it may not run as
      # often as it is written.
      Declaration = Struct.new(:node, :source, :owner, :around, :maybe) do
        def name = node.name

        # The positional arguments.
        def arguments = node.arguments&.arguments.to_a.grep_v(Prism::KeywordHashNode)
      end

      # What a class is made of, in the order Ruby looks methods up. unread:
      # the first reason not to know all of it, nil when all is known; beyond:
      # the same, where classes of the framework and of Ruby are no reason.
      Chain = Struct.new(:owners, :unread, :beyond) do
        # The method a call of name reaches, nil without one.
        def method(name)
          owners.each { |owner| return owner.methods[name] if owner.methods.key?(name) }
          nil
        end

        def include?(owner) = owners.any? { |other| other.equal?(owner) }
      end

      CONTROLLER = "Cybertrain::Controller"
      # The framework's classes an application's controllers may inherit from.
      CONTROLLER_BASES = [CONTROLLER, "ActionController::Base", "ActionController::API"].freeze
      # Calls that run code with another self, or define methods by names that
      # no source holds, on whatever object.
      LOOSE = %i[instance_eval instance_exec class_eval class_exec module_eval module_exec eval].freeze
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
      # Every Symbol and String of the application and every name it defines:
      # a name that is not among them is given to nothing by its Ruby.
      # @return [Set<String>]
      attr_reader :words
      # The names set by `x.name += value` and its like.
      # @return [Set<Symbol>]
      attr_reader :rewritten
      # The constants given a method from outside (`def I18n.t`).
      # @return [Set<String>]
      attr_reader :patched
      # The names of methods that a call may reach another definition of than
      # the one its class seems to have: defined twice, in a block that makes
      # a class or on one object, or by a module that is prepended or extended.
      # @return [Set<String>]
      attr_reader :unsure
      # The names of the modules that are prepended, or extend an object.
      # @return [Set<String>]
      attr_reader :mixed

      # A call anywhere: owner and method are where it stands (nil outside
      # one), blocks the calls whose blocks it stands in, outermost first.
      # guarded: a NameError or an ArgumentError there is rescued by name;
      # rescued: some error is, whichever.
      # stray: self there is not the owner's, but some other object's
      # (`Struct.new(:id) do def label = ... end`, `def article.shout`).
      Call = Struct.new(:node, :source, :owner, :method, :blocks, :guarded, :rescued, :stray) do
        def name = node.name

        # Whether it is called on self.
        def own? = !stray && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))

        def arguments = node.arguments&.arguments.to_a.grep_v(Prism::KeywordHashNode)

        # Whether it stands in a method of its owner's instances, the one that
        # a call of the name reaches there.
        def in_instance?
          !stray && !owner.nil? && !method.nil? && owner.methods[method.name]&.node.equal?(method.node)
        end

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
        @words = Set.new
        @rewritten = Set.new
        @patched = Set.new
        @unsure = Set.new
        @mixed = Set.new
        @mixing = []
        @strays = []
        @elsewhere = app.elsewhere
        read_framework
        app.ruby_files.each do |file|
          next if file.start_with?("test/")

          source = app.ruby(file)
          if source.valid? then Reader.new(self, source).visit(source.tree)
          elsif !file.match?(App::TEXTS) then @broken << file
          end
        end
        unread!("#{@broken.first} does not parse") if @broken.any?
        @changed.each do |written, nesting, reason|
          owner = find(written, nesting)
          owner ? owner.unread ||= reason : unread!(reason)
        end
        # A method that a block defines may be the class's after all
        # (`%w[a b].each { def ... }`), but never in place of its own.
        @strays.each { |owner, own, method| (own ? owner.class_methods : owner.methods)[method.name] ||= method }
        class_methods_modules
        mix_modules
      end

      # The Owner a constant written in nesting names, nil for none of the
      # application's; never the one given as but, which is not yet there
      # when its own superclass is looked up.
      def find(written, nesting = [], but: nil)
        return nil if written == :unread

        name = written.delete_prefix("::")
        scopes = written.start_with?("::") ? [] : nesting
        (scopes.map { |scope| "#{scope}::#{name}" } + [name]).each do |full|
          return @owners[full] if @owners.key?(full) && full != but
        end
        nil
      end

      # @param owner [Owner]
      # @return [Chain]
      def chain(owner)
        @chains[owner.name] ||= begin
          found = []
          reasons = []
          beyond = []
          climb(owner, found, reasons, beyond)
          Chain.new(found, @unread || reasons.first, @unread || beyond.first)
        end
      end

      # Whether every method owner's instances have is the application's, the
      # framework's or Ruby's own, by a name some source holds. Of a module,
      # which any class may include: whether that is so of every class.
      def settled?(owner)
        return false if owner.nil? || @unread || @loose || wild?

        owner.kind == :module ? all_settled? : chain(owner).beyond.nil?
      end

      # How many classes and modules give their instances a method of this
      # name: with one, no class below overrides it.
      def definitions(name) = @owners.each_value.count { |owner| owner.methods.key?(name) }

      # Whether the application defines a method of this name anywhere.
      def defines?(name)
        @object_methods.include?(name) || @owners.each_value.any? do |owner|
          method = owner.methods[name] || owner.class_methods[name]
          # The framework's own sources are named in full.
          method && !method.source.file.start_with?("/")
        end
      end

      # Whether the application sets one of these (:component_builder=).
      def sets?(*names)
        names.any? { |name| @rewritten.include?(name) } || @calls.any? { |call| names.include?(call.name) }
      end

      # Whether name is one of the framework's declarations in a controller.
      def controller_macro?(name) = @owners[CONTROLLER]&.class_methods&.key?(name.to_s)

      # The keywords a declaration of the framework's takes; nil when it takes
      # any.
      # @return [Array<String>, nil]
      def controller_options(name)
        given = @owners[CONTROLLER].class_methods[name.to_s]&.node&.parameters
        given.nil? || given.keyword_rest ? nil : given.keywords.map { |each| each.name.to_s }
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

      # Whether some object may answer names no source holds.
      def loose? = @loose

      # Whether some class of the application's has methods no source names.
      def answers_by_code? = wild?

      # @api private
      def loose! = @loose = true

      # @api private: a module that is prepended, or extends an object.
      def mixing(written, nesting) = @mixing << [written, nesting]

      # @api private: a method defined where self is not known to be the owner.
      def stray(owner, own, method)
        @unsure << method.name
        @strays << [owner, own, method] if owner
      end

      # @api private: a class named by a constant is changed from outside it.
      def changed(written, nesting, reason) = @changed << [written, nesting, reason]

      private

      # Cybertrain::Controller, which cybertrain/rate_limit and others reopen,
      # a package's cybertrain/streams among them.
      def read_framework
        files = Dir.glob(File.expand_path("../*.rb", __dir__)).sort + Elsewhere.framework_package_files
        own = files.filter_map do |file|
          text = File.read(file, encoding: "UTF-8")
          RubySource.new(file, text) if text.match?(/^  class Controller$|^module ActionController$/)
        end
        own.each { |source| Reader.new(self, source).visit(source.tree) }
        @owners = CONTROLLER_BASES.to_h { |name| [name, @owners.fetch(name)] }
        @owners.each_value { |owner| owner.unread = nil }
        @calls = []
        @changed = []
        @unread = nil
        @loose = false
        [@words, @rewritten, @patched, @unsure, @mixing, @strays].each(&:clear)
      end

      # The methods of `module ClassMethods` in a concern are its class
      # methods, as those of its `class_methods do` are: ActiveSupport::Concern
      # extends the including class with it, and so does the hook
      # `def self.included(base)` (Gen::ConcernMethods, Gen::ConcernHook).
      def class_methods_modules
        @owners.each_value do |owner|
          given = @owners["#{owner.name}::ClassMethods"]
          next unless given && owner.kind == :module
          next unless owner.extends.any? { |written| written.to_s.delete_prefix("::") == "ActiveSupport::Concern" } ||
                      owner.class_methods.key?("included")

          owner.class_methods.merge!(given.methods) { |_, own, _| own }
        end
      end

      def mix_modules
        @mixing.each do |written, nesting|
          found = find(written, nesting) or next
          chain(found).owners.each do |owner|
            next if owner.kind == :class && !owner.equal?(found)

            @mixed << owner.name
            @unsure.merge(owner.methods.keys, owner.class_methods.keys)
          end
        end
      end

      # Whether some class or module may have methods that were not read.
      def wild?
        @wild = @owners.each_value.any? { |owner| owner.unread && !owner.made } if @wild.nil?
        @wild
      end

      def all_settled?
        @all_settled = @owners.each_value.all? { |owner| owner.made || chain(owner).beyond.nil? } if @all_settled.nil?
        @all_settled
      end

      # Fills found with what owner is made of, and with why that is not all:
      # reasons and beyond, as Chain's.
      def climb(owner, found, reasons, beyond)
        return if found.any? { |other| other.equal?(owner) }

        found << owner
        [reasons, beyond].each { |list| list << owner.unread } if owner.unread
        unknown_calls(owner).each do |name|
          reasons << "#{owner.name} calls #{name}"
          beyond << reasons.last unless @elsewhere.framework_method?(name)
        end
        parents = owner.mixins.reverse + [owner.superclass].compact
        parents.each do |written|
          parent = find(written, owner.nesting, but: owner.name)
          next climb(parent, found, reasons, beyond) if parent
          next if RUBY_OWNERS.include?(written)

          reasons << "#{owner.name} takes methods from #{written == :unread ? "a computed name" : written}"
          beyond << reasons.last unless known_outside?(written)
        end
      end

      # The calls of the class body that nothing read defines: macros of some
      # package, which may define methods.
      def unknown_calls(owner)
        return [] if CONTROLLER_BASES.include?(owner.name)

        names = owner.declarations.map(&:name).uniq - CLASS_CALLS.to_a
        names.map(&:to_s).reject { |name| macro?(name) }
      end

      # Whether name is a class method of the controller, or one the
      # application defines and that defines no methods itself.
      def macro?(name)
        return true if @owners[CONTROLLER].class_methods.key?(name)

        definers = @owners.each_value.select { |owner| owner.class_methods.key?(name) || owner.methods.key?(name) }
        definers.any? && definers.none?(&:unread)
      end

      # Whether a class that is not the application's is the framework's, or
      # one of Ruby's that answers no name at run time.
      def known_outside?(written)
        return false if written == :unread

        name = written.delete_prefix("::")
        return true if name.start_with?("Cybertrain::") || RAILS_NAMES.include?(name) || name.match?(MADE)

        known = Object.const_get(name)
        known.is_a?(Module) && !known.name.start_with?("SpinelHttp") &&
          (!known.is_a?(Class) || known.instance_method(:method_missing).owner == BasicObject)
      rescue NameError
        false
      end

      # The framework's classes by the names Rails gives them.
      RAILS_NAMES = (%w[ActiveSupport::Concern ActiveRecord::Base ActiveModel::Validator
                        ActiveModel::EachValidator] + RailsErrorNames::OWN.keys).freeze
      private_constant :RAILS_NAMES

      # A superclass whose members are written out.
      MADE = /\A(::)?(Struct\.new|Data\.define)\b/
      private_constant :MADE

      # Fills a Classes from one file.
      class Reader < Prism::Visitor
        # Calls that change the class they are made on.
        CHANGES = %i[class_eval class_exec module_eval module_exec include prepend define_method alias_method
                     attr_reader attr_writer attr_accessor remove_method undef_method].freeze
        SENDS = %i[send __send__ public_send].freeze
        ATTRIBUTES = %i[attr_reader attr_writer attr_accessor delegate].freeze
        WRITERS = %i[attr_writer attr_accessor].freeze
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
          @guarded = false
          @rescued = false
          # Whether a call here is the class body's.
          @body = false
          # Whether a `def` here is the owner's no more than perhaps, and
          # whether self is another object than the owner's.
          @aside = false
          @stray = false
          # Whether the code here may not run: it stands in an `if`.
          @maybe = false
        end

        def visit_class_node(node)
          parent = node.superclass
          # The members of `Struct.new(:title)` are words too.
          visit(parent) if parent.is_a?(Prism::CallNode)
          enter(node.constant_path, :class, parent && (struct(parent) || written(parent))) { visit(node.body) }
        end

        def visit_module_node(node) = enter(node.constant_path, :module, nil) { visit(node.body) }

        def visit_singleton_class_node(node)
          return within(singleton: true, visibility: :public) { visit(node.body) } if itself?(node.expression)

          # `class << article`.
          visit(node.expression)
          changed = written(node.expression)
          within(singleton: true, visibility: :public, aside: true, stray: true, body: false, other: changed) do
            visit(node.body)
          end
        end

        # `PostsController = Class.new(ApplicationController)`.
        def visit_constant_write_node(node)
          if node.value.is_a?(Prism::CallNode)
            owner = owner_of([*@nesting.first, node.name].join("::"), :class)
            owner.made = true if owner.unread.nil?
            owner.unread ||= "#{node.name} is made by a call"
          end
          super
        end

        def visit_def_node(node)
          own = itself?(node.receiver) || (node.receiver.nil? && @singleton)
          name = node.name.to_s
          @classes.words << name
          method = Method.new(name, node, @source, @owner, @visibility)
          if node.receiver && !own
            @classes.patched << node.receiver.slice.delete_prefix("::")
            @classes.stray(nil, false, method)
            return within(method: method, body: false, aside: true, stray: true) { super }
          end

          if @owner.nil? && !@aside then @classes.object_methods << name
          else define(name, node, own: own)
          end
          @owner.unread ||= "#{@owner.name} has method_missing" if @owner && name == "method_missing"
          within(method: method, body: false, stray: @stray || @aside) { super }
        end

        def visit_alias_method_node(node)
          name = Classes.literal(node.new_name)
          @classes.words << name if name
          name ? define(name, node) : unread!("#{owner_name} has an alias of a computed name")
        end

        def visit_call_node(node)
          own = node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
          given = @body && !@singleton && options_call?(node)
          @classes.calls << Call.new(node, @source, @owner, @method, @blocks.dup, @guarded,
                                     @rescued, @stray)
          @classes.loose! if LOOSE.include?(node.name) || (node.name == :extend && !own)
          singleton(node.arguments&.arguments.to_a.first) if node.name == :define_singleton_method
          if (own && @body && !@singleton) || given
            around = @blocks.select { |block| block.name == :with_options }
            @owner.declarations << Declaration.new(node, @source, @owner, around, @maybe)
          end
          own ? change_self(node) : change_other(node)
          visit(node.receiver)
          visit(node.arguments)
          block = node.block
          return visit(block) unless block.is_a?(Prism::BlockNode)

          @blocks.push(node)
          within(**block_state(node, own || given)) { visit(block) }
          @blocks.pop
        end

        %i[if unless case case_match and or while until for].each do |kind|
          define_method(:"visit_#{kind}_node") { |node| within(maybe: true) { super(node) } }
        end

        # `scope :recent, -> { order(:id) }`: no call of the class body's.
        def visit_lambda_node(_node) = within(body: false) { super }

        def visit_symbol_node(node) = @classes.words << node.unescaped

        def visit_string_node(node) = @classes.words << node.unescaped

        # A name made of parts is one no source holds.
        def visit_interpolated_symbol_node(node)
          @classes.loose!
          super
        end

        # `x.i18n_available_locales += [:fr]` and its like.
        %i[operator_write or_write and_write].each do |kind|
          define_method(:"visit_call_#{kind}_node") do |node|
            @classes.rewritten << node.write_name
            visit_child_nodes(node)
          end
        end

        # `defined?(x)` calls nothing, and code that asks it knows that x may
        # not be there: x is a word.
        def visit_defined_node(node)
          left = [node.value]
          while (each = left.pop)
            @classes.words << each.name.to_s if each.is_a?(Prism::CallNode)
            @classes.words << each.unescaped if each.is_a?(Prism::SymbolNode) || each.is_a?(Prism::StringNode)
            left.concat(each.compact_child_nodes)
          end
        end

        # The errors whose rescue makes a call of a name that is not there,
        # or one short of an argument, no fault.
        EXPECTED = %w[NameError NoMethodError ArgumentError].freeze

        def visit_begin_node(node)
          clause = node.rescue_clause
          names = []
          while clause
            names.concat(clause.exceptions.map { |exception| exception.slice.delete_prefix("::") })
            # Its name in the Prism of Ruby 3.3 is consequent.
            clause = clause.respond_to?(:subsequent) ? clause.subsequent : clause.consequent
          end
          return super if node.rescue_clause.nil?

          within(guarded: @guarded || names.intersect?(EXPECTED), rescued: true) { visit(node.statements) }
          [node.rescue_clause, node.else_clause, node.ensure_clause].compact.each { |part| visit(part) }
        end

        # `x rescue y`.
        def visit_rescue_modifier_node(node)
          within(guarded: true, rescued: true, maybe: true) { visit(node.expression) }
          visit(node.rescue_expression)
        end

        private

        # `on.before_action :x` in `with_options if: :y do |on|`, of a
        # declaration of the controllers'.
        def options_call?(node)
          return false unless node.receiver.is_a?(Prism::LocalVariableReadNode)
          return false unless node.name == :with_options || @classes.controller_macro?(node.name)

          @blocks.any? do |block|
            given = block.name == :with_options && block.block.parameters
            given.is_a?(Prism::BlockParametersNode) && given.parameters&.requireds&.first&.slice == node.receiver.slice
          end
        end

        # The class body goes on in the block of `included do`, and of a loop;
        # the block of a macro (`before_action { }`) runs later, elsewhere.
        def block_state(node, own)
          return { body: false, aside: true } unless @body && own
          return { singleton: true, visibility: :public } if node.name == :class_methods
          return { visibility: :public } if node.name == :included
          return {} if node.name == :with_options

          { body: false, aside: true }
        end

        # Whether a receiver is the class itself: `self`, or its own name.
        def itself?(node)
          return true if node.is_a?(Prism::SelfNode)

          name = written(node) unless node.nil?
          !@owner.nil? && name.is_a?(String) && !@aside && @method.nil? &&
            (name.delete_prefix("::") == @owner.name || @owner.name.end_with?("::#{name}"))
        end

        # `article.define_singleton_method(:shout) { }`.
        def singleton(given)
          name = Classes.literal(given)
          name ? @classes.unsure << name : @classes.loose!
        end

        def enter(path, kind, superclass)
          full = [*@nesting.first, path.slice.delete_prefix("::")].join("::")
          owner = owner_of(full, kind)
          owner.superclass ||= superclass
          saved = @nesting
          @nesting = owner.nesting
          within(owner: owner, method: nil, singleton: false, visibility: :public, body: true, aside: false,
                 stray: false, maybe: false, other: nil) { yield }
          @nesting = saved
        end

        def owner_of(full, kind)
          @classes.owners[full] ||= Owner.new(full, kind, nil, [], [full, *@nesting], {}, {}, [], nil,
                                               nil, [])
        end

        # Runs the block with these of the reader's variables set.
        def within(**values)
          saved = values.to_h { |name, _| [name, instance_variable_get(:"@#{name}")] }
          values.each { |name, value| instance_variable_set(:"@#{name}", value) }
          yield
          saved.each { |name, value| instance_variable_set(:"@#{name}", value) }
        end

        # `Struct.new(:title)` as written, nil for anything else.
        def struct(node)
          return nil unless node.is_a?(Prism::CallNode) && node.slice.match?(MADE)
          return nil if node.arguments&.arguments.to_a.any? { |argument| argument.is_a?(Prism::SplatNode) }

          node.slice
        end

        def visit_undef_node(node) = node.names.each { |each| gone(each) }

        # `undef show`, `remove_method :show`: another method may answer then.
        def gone(node)
          name = Classes.literal(node)
          name ? @classes.unsure << name : unread!("#{owner_name} takes a method away with a computed name")
        end

        def written(node)
          node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode) ? node.slice : :unread
        end

        def define(name, node, own: @singleton)
          method = Method.new(name, node, @source, @owner, @visibility)
          return @classes.stray(@stray ? nil : @owner, own, method) if @aside
          return if @owner.nil?

          table = own ? @owner.class_methods : @owner.methods
          @classes.unsure << name if table.key?(name)
          # A class's own first one is kept.
          own && node.is_a?(Prism::DefNode) ? table[name] ||= method : table[name] = method
        end

        def owner_name = @owner ? @owner.name : @source.file

        def unread!(reason) = @owner ? @owner.unread ||= reason : @classes.unread!(reason)

        def change_self(node)
          arguments = node.arguments&.arguments.to_a
          case node.name
          when *VISIBILITIES then @body && set_visibility(node.name, arguments)
          when :module_function then @owner && @classes.mixing(@owner.name, [])
          when :eval, :class_eval, :class_exec, :module_eval, :module_exec, :define_singleton_method
            unread!("#{owner_name} calls #{node.name}")
          when *SENDS
            name = Classes.literal(arguments.first)
            unread!("#{owner_name} sends #{name}") if name && CHANGES.include?(name.to_sym)
          when :include, :prepend, :extend then mix(node.name, arguments)
          when :define_method, :alias_method, *ATTRIBUTES then define_all(node, arguments)
          when :remove_method, :undef_method then arguments.each { |argument| gone(argument) }
          end
        end

        def mix(kind, arguments)
          modules = arguments.map do |argument|
            argument.is_a?(Prism::SelfNode) && @owner ? @owner.name : written(argument)
          end
          mixed(modules) if kind != :include || @singleton || @aside || @method
          # `extend` adds no instance method, except to self in a method.
          if @stray && !@method
            @other.is_a?(String) && @classes.changed(@other, @nesting, "#{@source.file} opens #{@other}")
          elsif @owner.nil? || @method then unread!("#{owner_name} calls #{kind} while it runs")
          elsif kind == :extend || @singleton then @owner.extends.concat(modules)
          # In a block, perhaps the owner's: looked at last.
          elsif @aside then @owner.mixins.unshift(*modules)
          else @owner.mixins.concat(modules.reverse)
          end
        end

        def mixed(modules) = modules.each { |written| @classes.mixing(written, @nesting) }

        def define_all(node, arguments)
          return unread!("#{owner_name} calls #{node.name} while it runs") if (@owner.nil? && !@stray) || @method

          arguments = arguments.first(1) if %i[define_method alias_method].include?(node.name)
          arguments.each do |argument|
            next if argument.is_a?(Prism::KeywordHashNode) && node.name == :delegate && !named?(argument, "prefix")

            name = Classes.literal(argument)
            next unread!("#{owner_name} calls #{node.name} with a computed name") if name.nil?

            define(name, node) unless node.name == :attr_writer
            define("#{name}=", node) if WRITERS.include?(node.name)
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
          given = node.arguments&.arguments.to_a.dup
          if SENDS.include?(name)
            sent = Classes.literal(given.shift)
            return if sent.nil?

            name = sent.to_sym
          end
          modules = given.map { |argument| written(argument) } - [:unread]
          mixed(modules) if %i[include prepend extend].include?(name)
          return unless CHANGES.include?(name)
          # `names.prepend("x")` is a String's or an Array's.
          return if %i[include prepend].include?(name) && modules.empty?

          given.each { |argument| Classes.literal(argument)&.then { |each| @classes.unsure << each } } if modules.empty?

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
