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
      end

      # A before_action, after_action or rescue_from that names a method, on
      # a controller. target: the name's node. only, except: the actions, nil
      # when they are not literal.
      Callback = Struct.new(:kind, :name, :target, :only, :except, :declaration) do
        # Whether it runs for the action: nil when that cannot be read.
        def applies?(action)
          return nil if only.nil? || except.nil?

          (only.empty? || only.include?(action)) && !except.include?(action)
        end
      end

      CALLBACKS = { before_action: :before, after_action: :after }.freeze
      SKIPS = { skip_before_action: :before, skip_after_action: :after }.freeze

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

      # The callbacks of a controller that name a method, its parents' first.
      # @return [Array<Callback>]
      def callbacks(controller)
        declarations(controller).filter_map do |declaration|
          kind = CALLBACKS[declaration.name]
          target = declaration.arguments.first
          if declaration.name == :rescue_from
            kind = :rescue
            target = keywords(declaration)["with"]
          end
          next unless kind && target.is_a?(Prism::SymbolNode)

          only, except = kind == :rescue ? [[], []] : actions_of(declaration)
          Callback.new(kind, target.unescaped, target, only, except, declaration)
        end
      end

      # Whether a skip_before_action or skip_after_action keeps the callback
      # from the action; true too when one may.
      def skipped?(controller, callback, action)
        declared = declarations(controller)
        return true if skipped_elsewhere?(callback.name, declared)

        declared.any? do |declaration|
          kind = SKIPS[declaration.name]
          names = declaration.arguments.map { |argument| Classes.literal(argument) }
          if declaration.name == :allow_unauthenticated_access
            kind = :before
            names = ["require_authentication"]
          end
          next false unless kind == callback.kind && (names.include?(callback.name) || names.include?(nil))

          only, except = actions_of(declaration)
          Callback.new(kind, callback.name, nil, only, except, nil).applies?(action) != false
        end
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
      # its furthest parent's first.
      # @return [Array<Classes::Declaration>]
      def declarations(controller)
        controller.chain.owners.reverse.flat_map(&:declarations)
      end

      # The literal `only:` and `except:` of a declaration, [] for none, nil
      # for what is not literal.
      def actions_of(declaration)
        given = keywords(declaration)
        return [nil, nil] if given == :unread

        %w[only except].map { |name| given.key?(name) ? Classes.literals(given[name]) : [] }
      end

      # The keywords of a declaration: Classes.pairs, {} when unread.
      def keywords(declaration)
        found = Classes.pairs(declaration.node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first)
        found == :unread && declaration.name == :rescue_from ? {} : found
      end

      private

      # A skip outside the class bodies (in a macro of the application's)
      # may be any controller's.
      def skipped_elsewhere?(name, declared)
        @loose_skips ||= begin
          known = @classes.owners.each_value.flat_map(&:declarations).to_set(&:node)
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
