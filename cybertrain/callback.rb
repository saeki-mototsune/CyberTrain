module Cybertrain
  # One callback of a before_action, after_action or around_action line (a
  # line naming two methods makes two). `kind` is :before, :after or :around.
  # Symbol callbacks (name) are dispatched through the controller's generated
  # run_callback(name) case table, or run_around(name) for an around one;
  # block callbacks receive the controller as their argument, because
  # Spinel cannot instance_exec a stored block. A rate_limit declaration is a
  # before callback with neither: limit_id is its index in RateLimit.all
  # (-1 for every other callback), and Controller#run_one calls the
  # controller's own method for it rather than a stored block (a call from a
  # stored block does not type its callee, NOTES rule 30).
  #
  # A skip line's entries are Callbacks too: `kind` and `name` say which
  # callback, the rest when it is left out.
  class Callback
    # The names gen gives the method of a closure
    # (Gen::CallbackScan::RESERVED, which no application's may have): one per closure, however often its
    # line runs.
    CLOSURE_NAME = /\A(?:prepend_|append_)?(?:before|after|around)_action_l\d+(?:_\d+)?__/

    # Rails' name of the forgery check, which every chain starts with
    # (Controller.chain_for): declared again and skipped as any other, and run
    # by Controller#run_one itself, not through the generated table.
    FORGERY_CHECK = :verify_authenticity_token
    # An action no controller has: what an empty `only:` of a skip lists.
    NO_ACTION = :"no action"

    attr_reader :kind, :name, :block, :limit_id, :basic_id, :browser_id

    # What a failed forgery check does: `:exception`, `:null_session` or
    # `:reset_session` (Controller.protect_from_forgery's `with:`), `:none` on
    # a line without one, which keeps its parent's, and on every other
    # callback.
    # @return [Symbol]
    attr_reader :forgery_with

    # The `if:` and `unless:` methods, dispatched through the controller's
    # generated callback_condition?(name).
    # @return [Array<Symbol>]
    attr_reader :if_names, :unless_names

    # The skips that leave this callback out in some cases only
    # (Controller.chain_for).
    # @return [Array<Callback>]
    attr_reader :narrowed_by

    # basic_id: an http_basic_authenticate_with declaration's index in
    # HttpBasic::ALL (D149), and browser_id an allow_browser line's in
    # AllowBrowser::ALL (D256); -1 for every other callback.
    def initialize(kind, name, block, only, except, limit_id = -1, basic_id = -1,
                   browser_id = -1)
      @kind = kind
      @name = name
      @block = block
      @only = only
      @except = except
      @limit_id = limit_id
      @basic_id = basic_id
      @browser_id = browser_id
      @if_names = Array.new(0) { :x }
      @unless_names = Array.new(0) { :x }
      @conditional = false
      @narrowed_by = Array.new(0) { self }
      @replaces = false
      @forgery_with = :none
    end

    # Notes a declaration's name: one by a method's name takes the place of
    # an earlier one, a closure's does not, as in Rails.
    # @return [nil]
    def note_name
      @replaces = !@name.to_s.match?(CLOSURE_NAME)
      nil
    end

    # @return [nil]
    def note_forgery_with(strategy)
      @forgery_with = strategy
      nil
    end

    # Whether it is the forgery check, or a skip of it.
    def forgery_check?
      @kind == :before && @name == FORGERY_CHECK
    end

    # Whether an `if:` or an `unless:` names a method to ask (`if: nil`
    # names none).
    def asks_condition?
      !@if_names.empty? || !@unless_names.empty?
    end

    # Whether declaring it takes an earlier callback of its name out.
    def replaces_earlier?
      @replaces
    end

    # Sets the conditions; `given` is whether the line wrote an `if:` or an
    # `unless:` at all, even an empty one (see {#skips_always?}).
    # @return [nil]
    def add_conditions(if_names, unless_names, given)
      @if_names = if_names
      @unless_names = unless_names
      @conditional = given
      nil
    end

    # Whether `only:` and `except:` let it run for this action.
    def applies?(action)
      return false if !@only.empty? && !@only.include?(action)

      !@except.include?(action)
    end

    # Whether the line has an `only:` or an `except:`.
    def lists_actions?
      !@only.empty? || !@except.empty?
    end

    # For a skip: whether it leaves the callback out of every action. As in
    # Rails, an `if: nil` makes a skip that never applies, not one that
    # always does.
    def skips_always?
      !lists_actions? && !@conditional
    end

    # A copy of this callback which `skip` leaves out in some cases.
    # @param skip [Callback]
    # @return [Callback]
    def narrowed(skip)
      copy = Callback.new(@kind, @name, @block, @only, @except, @limit_id, @basic_id, @browser_id)
      copy.add_conditions(@if_names, @unless_names, @conditional)
      copy.note_forgery_with(@forgery_with)
      @narrowed_by.each { |s| copy.narrowed_by << s }
      copy.narrowed_by << skip
      copy
    end
  end

  # One line of a controller's class body that changes its callbacks:
  # `before_action :a, :b` is one line with two callbacks. `line_op` is
  # :append, :prepend or :skip. Controller.chain_for plays the lines of a
  # class and its parents back in order, so a line is never removed from the
  # list and the positions of {Controller.concern_insert_at}, which count
  # lines, hold whatever a later line does to the chain.
  class CallbackLine
    attr_reader :line_op, :line_callbacks

    # `required`: a skip's `raise:`.
    def initialize(line_op, line_callbacks, required)
      @line_op = line_op
      @line_callbacks = line_callbacks
      @required = required
    end

    # Whether a skip of a callback that nothing declared raises.
    def line_required?
      @required
    end
  end

  # How far one request has come through its callbacks: the chain, the
  # action, whether a before callback halted, and what became of the action
  # (:waiting, :started or :finished).
  class CallbackRun
    attr_reader :run_chain, :run_action_name, :run_stage

    def initialize(run_chain, run_action_name)
      @run_chain = run_chain
      @run_action_name = run_action_name
      @halted = false
      @run_stage = :waiting
    end

    def run_halted?
      @halted
    end

    # @return [nil]
    def run_halt!
      @halted = true
      nil
    end

    # @return [nil]
    def run_stage!(stage)
      @run_stage = stage
      nil
    end
  end

  # One rescue_from line. The exception classes are kept by name and
  # compared with the names of the raised class and its ancestors
  # (Controller.rescue_index); `exact` limits it to the raised class's own
  # name. `scoped_names`: those a String gave, which may be a class inside
  # the running controller or one of its parents.
  class RescueHandler
    attr_reader :class_names, :scoped_names, :with, :block, :exact

    def initialize(class_names, scoped_names, with, block, exact)
      @class_names = class_names
      @scoped_names = scoped_names
      @with = with
      @block = block
      @exact = exact
    end

    # Whether it names the exception class `name`; `owners` are the running
    # controller and its parents.
    def takes__callbacks?(name, owners)
      return true if @class_names.include?(name)

      i = 0
      while i < @scoped_names.size
        j = 0
        while j < owners.size
          return true if "#{owners[j]}::#{@scoped_names[i]}" == name

          j += 1
        end
        i += 1
      end
      false
    end
  end
end
