require "cybertrain/check/controllers"

module Cybertrain
  module Check
    # Which requests run a method of a controller, of its parents or of a
    # concern: the actions routed to it, those before, after or around whose
    # errors it is a callback, and those of the methods that call it, for each
    # controller that a route leads to. An inherited action is the child's.
    #
    # The answer may hold an action too many (one that calls the method only
    # sometimes), never one too few: where the method may be reached in a way
    # that is not read (`send`, an alias, a view), it is nil.
    class ActionRuns
      # Calls that take a method's name and do not call it.
      NAMING = %i[render private protected public private_class_method [] []=].freeze
      # Those whose methods are found by name here.
      CALLBACKS = (Controllers::ASKING + %i[rescue_from helper_method]).freeze

      # @param app [App]
      def initialize(app)
        @classes = app.classes
        @routed = app.routed_controllers
        @elsewhere = app.elsewhere
        @declared = @classes.owners.each_value.flat_map(&:declarations)
                             .each_with_object({}.compare_by_identity) { |found, all| all[found.node] = found }
        @prepended = @classes.calls.any? { |call| call.name == :prepend }
        @by_name = @classes.calls.group_by(&:name)
        @named = Hash.new { |all, name| all[name] = [] }
        @classes.calls.each { |call| symbols(call).each { |name| @named[name] << call } }
      end

      # @param call [Classes::Call] one inside a method
      # @return [Array<Array(String, String)>, nil] the pairs of a
      #   controller's path and an action, as the routes name them; nil when
      #   they are not all known, or none runs it
      def of(call)
        found = by_controller(call)
        found && found.values.flatten(1).uniq
      end

      # Whether nothing takes what the method of the call gives: requests run
      # it as an action or a callback, and no code calls it.
      def dropped?(call)
        name = call.method.name
        return false if of(call).nil? || @by_name.key?(name.to_sym) || @named[name].any? { |each| asks?(each, name) }

        # `super` in a child's method of the name.
        @classes.owners.each_value.none? { |owner| (body = owner.methods[name]&.body) && supers?(body) }
      end

      # The names of the controllers whose requests run the call, in a method
      # or in the block of a callback; nil as of's.
      # @return [Array<String>, nil]
      def controllers(call)
        return by_controller(call)&.keys unless call.method.nil?

        declared = call.owner&.declarations.to_a.find { |found| found.node.equal?(call.blocks.first) }
        return nil unless declared && (declared.name == :rescue_from || Controllers::CALLBACKS.key?(declared.name))

        only, except = declared.name == :rescue_from ? [[], []] : @routed.actions_of(declared)
        callback = Controllers::Callback.new(nil, nil, nil, only, except, declared)
        found = @routed.running(call.owner).select do |controller|
          controller.actions.any? { |action| callback.applies?(action) }
        end
        found.empty? ? nil : found.map(&:name)
      end

      private

      # The pairs of `of` by the controller's name, those without left out.
      def by_controller(call)
        return nil if !call.in_instance? || @classes.unsure.include?(call.method.name)

        key = [call.owner.name, call.method.name]
        @found ||= {}
        return @found[key] if @found.key?(key)

        @found[key] = find_pairs(call.owner, call.method)
      end

      def find_pairs(owner, method)
        found = @routed.running(owner).to_h do |controller|
          runs = runs?(controller, method)
          return nil if runs.nil?

          pairs = runs ? pairs(controller, method.name) : []
          return nil if pairs.nil?

          [controller.name, pairs]
        end
        found.reject! { |_, pairs| pairs.empty? }
        found.empty? ? nil : found
      end

      # Whether the controller's method of that name is this one: nil when it
      # may be, through `super`.
      def runs?(controller, method)
        above = controller.chain.owners.filter_map { |owner| owner.methods[method.name] }
                          .take_while { |other| !other.node.equal?(method.node) }
        return true if above.empty?

        @prepended || above.any? { |other| !other.body || supers?(other.body) } ? nil : false
      end

      def supers?(node)
        node.is_a?(Prism::SuperNode) || node.is_a?(Prism::ForwardingSuperNode) ||
          node.compact_child_nodes.any? { |child| supers?(child) }
      end

      # The requests of the controller that run its method: those of the
      # method's own name, and of each method that calls it.
      def pairs(controller, name)
        return nil if controller.unread

        found = []
        names = [name]
        # names grows while it is read.
        names.each do |each|
          return nil if hidden_use?(controller, each)

          actions = actions(controller, each)
          return nil if actions.nil?

          found.concat(actions)
          names.concat(callers(controller, each) - names)
        end
        found.uniq
      end

      # Those that name the method: as an action, a callback, a helper_method.
      def actions(controller, name)
        routes = controller.routes.select { |spec| controller.method_name(spec) == name }
        @routed.callbacks(controller).each do |callback|
          next unless callback.name == name

          applied = controller.routes.group_by { |spec| callback.applies?(spec.action) }
          return nil if applied.key?(nil)

          runs = applied[true].to_a
          skipped = runs.select do |spec|
            Controllers::KINDS.include?(callback.kind) && @routed.skipped?(controller, callback, spec.action)
          end
          # One that may be skipped may run too.
          return nil if skipped.any? && loose_skip?(name)

          routes += runs - skipped
        end
        helper = @named[name].any? { |call| call.name == :helper_method && ours?(controller, call) }
        routes += controller.routes if helper
        routes.map { |spec| [spec.controller, spec.action] }.uniq
      end

      # Whether some skip of the callback is one Controllers#skipped? only
      # takes for possible: outside the class bodies, with computed names, or
      # with an `if:`.
      def loose_skip?(name)
        @classes.calls.any? do |call|
          next false unless Controllers::SKIPS.key?(call.name)

          names = call.arguments.map { |argument| Classes.literal(argument) }
          next false unless names.include?(name) || names.include?(nil)

          declared = @declared[call.node]
          given = declared && @routed.keywords(declared)
          declared.nil? || declared.maybe || names.include?(nil) || given == :unread ||
            Controllers::CONDITIONS.any? { |option| given.key?(option) } || @routed.actions_of(declared).include?(nil)
        end
      end

      # The names of the methods of the controller that call name on self.
      def callers(controller, name)
        @by_name[name.to_sym].to_a.select { |call| call.own? && call.method && ours?(controller, call) }
                             .map { |call| call.method.name }.uniq
      end

      def ours?(controller, call) = !call.owner.nil? && controller.chain.include?(call.owner)

      # Whether a declaration that names the method takes what it gives.
      def asks?(call, name)
        return true if call.name == :helper_method

        declared = @declared[call.node]
        !declared.nil? &&
          @routed.names(declared).any? { |kind, target| kind == :condition && target.unescaped == name }
      end

      # Whether the method may be called in a way that names no action: by the
      # framework, under another name, by its Symbol, from a class body's
      # block, from another object, or from a file that is not read.
      def hidden_use?(controller, name)
        return true if @classes.owners[Classes::CONTROLLER].methods.key?(name) || aliased?(controller, name)
        return true if @named[name].any? { |call| unknown_naming?(controller, call, name) }

        calls = @by_name[name.to_sym].to_a
        return true if calls.any? { |call| call.method.nil? && ours?(controller, call) }
        return false if controller.routes.any? { |spec| controller.method_name(spec) == name }

        calls.any? { |call| !call.own? } || @elsewhere.mention?(name)
      end

      def aliased?(controller, name)
        controller.chain.owners.any? do |owner|
          owner.methods.each_value.any? do |method|
            method.node.is_a?(Prism::AliasMethodNode) && Classes.literal(method.node.old_name) == name
          end
        end
      end

      def unknown_naming?(controller, call, name)
        return false if NAMING.include?(call.name)

        ours = ours?(controller, call)
        return false unless ours || call.source.file.start_with?("app/controllers/")
        return true unless CALLBACKS.include?(call.name) && @declared.key?(call.node)
        return false if !ours || call.name == :helper_method

        # What Controllers#names reads is known; a name anywhere else is not.
        declared = @declared[call.node]
        return false if @routed.names(declared).any? { |_, target| target.unescaped == name }

        !(Controllers::SKIPS.key?(call.name) && call.arguments.any? { |argument| Classes.literal(argument) == name })
      end

      # The names a call is given, but for its `only:` and `except:`.
      def symbols(call)
        call.node.arguments&.arguments.to_a.flat_map do |argument|
          next [Classes.literal(argument)].compact unless argument.is_a?(Prism::KeywordHashNode)

          argument.elements.grep(Prism::AssocNode).flat_map do |pair|
            %w[only except].include?(Classes.literal(pair.key)) ? [] : below(pair.value)
          end
        end.uniq
      end

      # The Symbols anywhere in node.
      def below(node)
        own = node.is_a?(Prism::SymbolNode) ? [node.unescaped] : []
        own + node.compact_child_nodes.flat_map { |child| below(child) }
      end
    end
  end
end
