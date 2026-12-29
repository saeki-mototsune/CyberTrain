require "cybertrain/generator/inflector"
require "cybertrain/route_pattern"

module Cybertrain
  module Gen
    # One route as config/routes.rb declared it; RoutesEmitter turns the
    # list into gen/routes.rb.
    class RouteSpec
      # The generated routes call the `new` action `new_action`: a
      # controller may define it by that name, or as Rails does, `def new`;
      # gen/controllers.rb then gives the class a `new_action` that calls it
      # (ControllersEmitter.new_action_source). So a class of either spelling
      # may inherit from one of the other.
      ACTION_METHODS = { "new" => "new_action" }

      # helper_args: the *_path helper's parameter names, one per dynamic
      # segment in order (`["indicator"]` for `/indicators/:key`); empty
      # when the pattern has none.
      attr_reader :verb, :pattern, :controller, :action, :name, :helper_args
      # Whether the route matches an optional `.:format` suffix (true unless
      # the route says otherwise).
      attr_accessor :takes_format
      # A redirect route's target (`"/posts/%{id}"`, "" for a route to a
      # controller) and status.
      attr_accessor :redirect_location, :redirect_code
      # What answers the request when that is neither a controller nor a
      # target as written: a Ruby expression over `ctx` ("" for none).
      # redirect_location is not empty then, so that no one looks for a
      # controller.
      attr_accessor :own_handler
      # The `route.constrain(...)` calls of the route's segment constraints
      # ("" for none) and the Ruby condition over `ctx` its request
      # constraints make ("" for none), D155.
      attr_accessor :constraint_source, :request_check_source
      # The extensions the route takes when not any (`format: "html"`): a
      # Regexp literal, "" for any. And the parameters its `defaults:` give
      # it, as the calls that set them ("" for none), D272.
      attr_accessor :format_source, :defaults_source
      # The segments among its optional ones that the options of a scope name,
      # as DrawnPath's calls ("" for none).
      attr_accessor :carried_source
      # The tool a program calls the route as (`"articles_list"`), "" for a
      # route `agent:` does not open.
      attr_accessor :agent_tool

      # method_override: the controller method when it is not the action's
      # own name ("" for that), as for the jobs page, whose `retry` action
      # (a Ruby keyword) is `retry_action`. helper_args: the helper's
      # parameter names joined with "," ("" for none): a String, so the
      # default needs no typed empty Array.
      def initialize(verb, pattern, controller, action, name, method_override = "", helper_args = "")
        @verb = verb
        @pattern = pattern
        @controller = controller
        @action = action
        @name = name
        @method_override = method_override
        @helper_args = helper_args.split(",")
        @takes_format = true
        @redirect_location = ""
        @redirect_code = 0
        @own_handler = ""
        @constraint_source = ""
        @request_check_source = ""
        @format_source = ""
        @defaults_source = ""
        @carried_source = ""
        @agent_tool = ""
        @second_name = ""
        @wished_name = ""
        @name_yields = false
        @taken_name = ""
      end

      # Whether its helpers are written by a DrawnPath: a path that is more
      # than text and whole segments, or a segment with a default.
      def drawn_path?
        drawn = RoutePattern.new(@pattern)
        return false if drawn.segment_names.size != @helper_args.size

        !drawn.by_parts? || drawn.segment_names.any? { |name| @defaults_source.include?("_param(#{name.inspect}") }
      end

      # The arguments its helpers cannot do without.
      def needed_args
        return @helper_args unless drawn_path?

        drawn = RoutePattern.new(@pattern)
        names = drawn.segment_names
        needed = drawn.required_names.reject { |name| @defaults_source.include?("_param(#{name.inspect}") }
        needed.map { |name| @helper_args[names.index(name).to_i].to_s }
      end

      # The DrawnPath, as gen/routes.rb makes it.
      def drawn_path_source
        "Cybertrain::Gen::DrawnPath.new(#{@pattern.inspect}, #{"#{@controller}##{@action}".inspect})" \
          "#{@constraint_source}#{@defaults_source}#{@carried_source}#{@takes_format ? "" : ".without_format"}"
      end

      # Whether its helpers may take a segment from the request's own path.
      def recalls?
        return false unless drawn_path?

        drawn = RoutePattern.new(@pattern)
        drawn.segment_names.size > drawn.required_names.size
      end

      # The controller method that implements the action.
      def method_name
        return @method_override unless @method_override.empty?

        ACTION_METHODS.fetch(@action, @action)
      end

      def controller_class
        Inflector.camelize(@controller) + "Controller"
      end

      # 'PostsController.new(ctx).process(:edit) { |c| c.edit }'
      def handler_source
        "#{controller_class}.new(ctx).process(:#{@action}) { |c| c.#{method_name} }"
      end

      # The *_path/*_url helper prefix ("" when the route is unnamed).
      def helper_name
        @name
      end

      # A second name of the route's helper, "" for none: the one Rails
      # derives where CyberTrain's differs (`resource :profile do get :card
      # end` has profile_card_path and card_profile_path), D272.
      def second_name
        @second_name
      end

      def drop_second_name
        @second_name = ""
        nil
      end

      # The names a route has: none, one or two.
      def helper_names
        [@name, @second_name].reject { |given| given.empty? }
      end

      # The name the route takes once all are drawn, if no other has it.
      def wish_name(name)
        @wished_name = name
        nil
      end

      def wished_name
        @wished_name
      end

      def take_wished_name
        @taken_name = @wished_name
        if @name.empty?
          @name = @wished_name
        else
          @second_name = @wished_name
        end
        nil
      end

      # Whether the route gives this name of its own to another that asks for
      # it: one Rails would not give it, or one added because Rails does.
      def yields_name?(given)
        given == @taken_name || (@name_yields && given == @name)
      end

      def give_up_name(given)
        if given == @second_name
          @second_name = ""
        elsif given == @name
          @name = ""
        end
        nil
      end

      def yield_name
        @name_yields = true
        nil
      end

      def rename(name)
        @name = name
        nil
      end
    end

    # What {Mapper#redirect} returns, for `to:`: the target (`"/posts/%{id}"`)
    # and the status. The accessors have distinctive names (NOTES rule 10).
    # @api public
    class RedirectSpec
      # @return [String]
      # @api public
      attr_reader :redirect_target
      # @return [Integer]
      # @api public
      attr_reader :redirect_status
      # The handler of a redirect that is no target alone, "" for one.
      # @api private
      attr_reader :redirect_source

      def initialize(redirect_target, redirect_status, redirect_source = "")
        @redirect_target = redirect_target
        @redirect_source = redirect_source
        @redirect_status = redirect_status
      end
    end

    # A `direct` or `resolve` block as a method of Gen::Routes: its
    # parameters, the last of them for the options, and its body.
    class HelperBlock
      attr_reader :block_params, :block_options, :block_source, :block_place

      def initialize(block_params, block_options, block_source, block_place)
        @block_params = block_params
        @block_options = block_options
        @block_source = block_source
        @block_place = block_place
      end
    end

    # The jobs page config/routes.rb asked for with {Mapper#jobs_page}: its
    # path ("" when none was drawn) and the before_action method guarding
    # it ("" for none). The accessors have distinctive names (NOTES rule 10).
    class JobsPageSpec
      attr_reader :jobs_path, :jobs_before_action, :jobs_skip_before_action

      # jobs_skip_before_action: the inherited callback jobs_page's
      # `skip_before_action:` names ("" for none).
      def initialize(jobs_path, jobs_before_action, jobs_skip_before_action = "")
        @jobs_path = jobs_path
        @jobs_before_action = jobs_before_action
        @jobs_skip_before_action = jobs_skip_before_action
      end
    end
  end
end
