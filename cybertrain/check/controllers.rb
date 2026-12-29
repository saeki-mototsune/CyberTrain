require "cybertrain/check/classes"

module Cybertrain
  module Check
    # The controllers that requests reach: a Controller per class a route of
    # config/routes.rb names and the application defines. A class only others
    # inherit from has none, so what it leaves to its subclasses (a method,
    # a template) is looked for in them.
    class Controllers
      # name: the class's. path: where its templates are ("admin/posts").
      # info: gen's reading of it (Gen::ControllerInfo), nil when gen read
      # another class of the file. chain: Classes::Chain. routes: the
      # RouteSpecs that lead to it.
      Controller = Struct.new(:name, :path, :info, :owner, :chain, :routes) do
        def unread = chain.unread

        # The actions routed to it, as the route names them ("new").
        def actions = routes.map(&:action).uniq

        # The name of the method a route runs: the `new` action is `def new`
        # or `def new_action`, whichever class is nearest.
        def method_name(spec)
          return spec.method_name if spec.action == spec.method_name

          names = [spec.action, spec.method_name]
          chain.owners.each { |owner| names.each { |name| return name if owner.methods.key?(name) } }
          spec.action
        end

        # The method a route runs, nil for none.
        def action_method(spec) = chain.method(method_name(spec))
      end

      # A method that a callback line, a skip or a rescue_from names. kind:
      # :before, :after, :around or :rescue, or :condition for one of an `if:`
      # or `unless:`. target: the name's node. only, except: the actions, nil
      # when they are not literal.
      Callback = Struct.new(:kind, :name, :target, :only, :except, :declaration) do
        # Whether it runs for the action: nil when that cannot be read.
        def applies?(action)
          return nil if only.nil? || except.nil?

          (only.empty? || only.include?(action)) && !except.include?(action)
        end
      end

      KINDS = %i[before after around].freeze
      # The declarations of callbacks and of skips, with their kinds.
      CALLBACKS = KINDS.flat_map do |kind|
        [:"#{kind}_action", :"prepend_#{kind}_action", :"append_#{kind}_action"].map { |name| [name, kind] }
      end.to_h.freeze
      SKIPS = KINDS.to_h { |kind| [:"skip_#{kind}_action", kind] }.freeze
      # The declarations that skip a before callback without naming it.
      SKIPPING = { allow_unauthenticated_access: "require_authentication",
                   skip_forgery_protection: "verify_authenticity_token" }.freeze
      # Those whose `if:` and `unless:` name methods.
      ASKING = [*CALLBACKS.keys, *SKIPS.keys, *SKIPPING.keys, :allow_browser, :protect_from_forgery].freeze
      CONDITIONS = %w[if unless].freeze

      # @return [Array<Controller>]
      attr_reader :all
      attr_reader :classes

      # @param app [App]
      def initialize(app)
        @classes = app.classes
        infos = app.controllers.to_h { |info| [info.class_name, info] }
        routes = app.routes.specs.select { |spec| spec.redirect_location.empty? }
        @all = routes.group_by(&:controller_class).filter_map do |name, specs|
          owner = @classes.find(name)
          next if owner.nil? || owner.kind == :module

          Controller.new(name, self.class.path(name), infos[name], owner, @classes.chain(owner), specs)
        end
        @helper_methods = {}
        @declarations = {}
        @by_class = {}
        @callbacks = {}
        @infos = app.controllers
        @concerns = app.controller_concerns
        @helpers = app.helpers
      end

      # The directory of a controller's templates, as Controller#controller_path.
      def self.path(name) = Inflector.underscore(name).delete_suffix("_controller")

      # The routed controllers that run code of owner.
      def running(owner) = @all.select { |controller| controller.chain.include?(owner) }

      # Whether a method the controller calls on itself is there. Route
      # helpers and what every object has count.
      def method?(controller, name)
        !controller.chain.method(name).nil? || Classes::OBJECT_METHODS.include?(name) ||
          @classes.object_methods.include?(name) || name.end_with?("_path", "_url")
      end

      # The callbacks of a controller that name a method, in the order
      # declared, its parents' first. One declared again takes the earlier
      # one's place, as when the program runs.
      # @return [Array<Callback>]
      def callbacks(controller)
        @callbacks[controller.name] ||= declarations(controller).each_with_object([]) do |declaration, found|
          names(declaration).each do |kind, target|
            only, except = kind == :rescue ? [[], []] : actions_of(declaration)
            only, except = except, only if kind == :condition && SKIPS.key?(declaration.name)
            name = target.unescaped
            if KINDS.include?(kind) && !declaration.maybe
              found.reject! { |other| other.kind == kind && other.name == name }
            end
            found << Callback.new(kind, name, target, only, except, declaration)
          end
        end
      end

      # The names of methods a declaration gives as Symbols.
      # @return [Array<Array(Symbol, Prism::SymbolNode)>] each with its kind,
      #   as Callback's
      def names(declaration)
        given = keywords(declaration)
        given = {} if given == :unread
        return [[:rescue, given["with"]]].select { |_, node| symbol?(node) } if declaration.name == :rescue_from

        kind = CALLBACKS[declaration.name]
        found = kind ? declaration.arguments.grep(Prism::SymbolNode).map { |node| [kind, node] } : []
        return found unless ASKING.include?(declaration.name)

        asked = given.values_at(*CONDITIONS).compact.flat_map do |node|
          node.is_a?(Prism::ArrayNode) ? node.elements : [node]
        end
        found + asked.grep(Prism::SymbolNode).map { |node| [:condition, node] }
      end

      # Whether a skip keeps the callback from the action; true too when one
      # may. Only a skip declared after it counts.
      def skipped?(controller, callback, action)
        declared = declarations(controller)
        return true if skipped_elsewhere?(callback.name, declared)

        at = declared.index { |declaration| declaration.equal?(callback.declaration) } || -1
        declared.drop(at + 1).any? do |declaration|
          skips?(declaration, callback.kind, callback.name) && may_skip?(declaration, action)
        end
      end

      # Whether a declaration is a skip of the callback, or may be: its names
      # are not all literal.
      def skips?(declaration, kind, name)
        return kind == :before && name == SKIPPING[declaration.name] if SKIPPING.key?(declaration.name)
        return false unless SKIPS[declaration.name] == kind

        names = declaration.arguments.map { |argument| Classes.literal(argument) }
        names.include?(name) || names.include?(nil)
      end

      # Whether a skip leaves its callback out of the action, or may.
      def may_skip?(declaration, action)
        given = keywords(declaration)
        return true if given == :unread
        return true if given.values_at(*CONDITIONS).any? { |node| node && !node.is_a?(Prism::NilNode) }
        # `only: []` skips nothing, nor does `if: nil` without a list.
        return false if given["only"].is_a?(Prism::ArrayNode) && given["only"].elements.empty?
        return false if CONDITIONS.any? { |name| given.key?(name) } &&
                        given.values_at("only", "except").all? { |node| node.nil? || node.is_a?(Prism::NilNode) }

        only, except = actions_of(declaration)
        Callback.new(nil, nil, nil, only, except, nil).applies?(action) != false
      end

      # Whether an `add_flash_types` line of a controller may name it: a view
      # reads such a message by its name. true too when a line is not literal.
      def flash_type?(name)
        @flash_types ||= @all.flat_map { |controller| declarations(controller) }.uniq
                             .select { |declared| declared.name == :add_flash_types }
                             .flat_map { |declared| declared.arguments.map { |node| Classes.literal(node) } }.uniq
        @flash_types.include?(name) || @flash_types.include?(nil)
      end

      # The helper methods (`helper_method :x`) a controller answers its
      # templates, by name, each with the signature gen checks a call by:
      # Hash{String => Gen::HelperDef}. nil for one gen did not read.
      def helper_methods(class_name)
        return @helper_methods[class_name] if @helper_methods.key?(class_name)

        info = Gen::ConcernScan.controller_named(@infos, class_name)
        # `class ArticlesController < ArticlesController` in a module: gen
        # takes it for its own parent.
        return @helper_methods[class_name] = nil if info && info.superclass_name == class_name

        own = info && Gen::ControllerValidation.helper_defs_of(info, @infos, @concerns, @helpers)
        above = info && (helper_methods(info.superclass_name) || {})
        @helper_methods[class_name] = own && above.merge(own.to_h { |found| [found.name, found] })
      end

      # The calls of the class bodies a controller is made of, as they run:
      # its furthest parent's first, a concern's where it is included. After a
      # call of a class method of the application's come the framework's
      # declarations that the method makes.
      # @return [Array<Classes::Declaration>]
      def declarations(controller) = @declarations[controller.name] ||= by_class(controller).flatten(1)

      # The same in one list per class that the lines are of, a concern's
      # with those of the class that includes it.
      # @return [Array<Array<Classes::Declaration>>]
      def by_class(controller)
        @by_class[controller.name] ||= begin
          owners = controller.chain.owners
          classes, modules = owners.partition { |owner| owner.kind == :class }
          # What is included otherwise than in a class body comes first.
          written = owners.flat_map(&:declarations).select { |declared| declared.name == :include }
          named = written.flat_map { |declared| included(declared, owners) }
          seen = Set.new.compare_by_identity
          (modules.reject { |owner| named.any? { |other| other.equal?(owner) } } + classes.reverse)
            .map { |owner| ordered(owner, controller, seen) }
        end
      end

      # The literal `only:` and `except:` of a declaration, [] for none, nil
      # for what is not literal.
      def actions_of(declaration)
        given = keywords(declaration)
        return [nil, nil] if given == :unread

        %w[only except].map do |name|
          given[name].nil? || given[name].is_a?(Prism::NilNode) ? [] : Classes.literals(given[name])
        end
      end

      # The keywords of a declaration, those of the `with_options` around it
      # included: Classes.pairs, {} when unread.
      def keywords(declaration)
        found = [*declaration.around, declaration.node].map { |node| Controllers.options(node) }
        return found.include?(:unread) ? :unread : found.reduce(:merge) unless declaration.name == :rescue_from

        found.reject { |each| each == :unread }.reduce({}, :merge)
      end

      # The keywords a call is given itself.
      def self.options(node)
        Classes.pairs(node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first)
      end

      private

      def symbol?(node) = node.is_a?(Prism::SymbolNode)

      # The modules an `include` line names, as Ruby takes them: the last
      # first.
      def included(declared, owners)
        declared.arguments.reverse.filter_map do |argument|
          written = argument.is_a?(Prism::ConstantReadNode) || argument.is_a?(Prism::ConstantPathNode)
          found = @classes.find(argument.slice, declared.owner.nesting) if written
          found if owners.any? { |owner| owner.equal?(found) }
        end
      end

      def ordered(owner, controller, seen)
        return [] unless seen.add?(owner)

        owner.declarations.flat_map do |declared|
          if declared.name == :include
            next [declared] + included(declared, controller.chain.owners)
                              .flat_map { |other| ordered(other, controller, seen) }
          end
          [declared] + made(declared, controller, [])
        end
      end

      # What a class method called in a class body declares.
      def made(declared, controller, within)
        name = declared.name.to_s
        return [] if @classes.controller_macro?(name) || within.include?(name)

        method = controller.chain.owners.filter_map { |owner| owner.class_methods[name] }.first
        return [] unless method&.body

        calls_of(method.body).flat_map do |node|
          inner = Classes::Declaration.new(node, method.source, declared.owner, declared.around, true)
          @classes.controller_macro?(node.name) ? [inner] : made(inner, controller, [*within, name])
        end
      end

      def calls_of(node)
        own = node.is_a?(Prism::CallNode) && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
        (own ? [node] : []) + node.compact_child_nodes.flat_map { |child| calls_of(child) }
      end

      # A skip outside the class bodies (in a macro of the application's)
      # may be any controller's.
      def skipped_elsewhere?(name, declared)
        @loose_skips ||= begin
          known = @classes.owners.each_value.flat_map(&:declarations).to_set(&:node).compare_by_identity
          @classes.calls.select { |call| SKIPS.key?(call.name) && !known.include?(call.node) }
        end
        @loose_skips.any? do |call|
          names = call.arguments.map { |argument| Classes.literal(argument) }
          names.include?(name) || names.include?(nil)
        end
      end
    end
  end
end
