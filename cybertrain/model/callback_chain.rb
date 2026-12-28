# What a model's callback lines come to: one callback, one macro call, a
# class's chains and one run of a chain. Cybertrain::Model fills and runs
# them (cybertrain/model/callbacks.rb). Its own file so that these readers
# are not taken for a record's (script/check-reserved-names).
module Cybertrain
  # One callback of a model: a method's name or a block, and when it runs.
  # A name is called through the model's generated run_callback, run_around
  # and callback_condition?, since Spinel has no computed `send`; a block
  # gets the record, because Spinel cannot instance_exec a stored one.
  # @api private
  class ModelCallback
    # The name of one declared with a block.
    BLOCK_NAME = :__block

    # The names gen gives the method of a closure (`before_save_l12__post`:
    # the macro, the line, then the model). Each is a callback of its own,
    # as a block is: declaring it again adds one.
    CLOSURE_NAME = /\A(?:before|after|around)_[a-z_]+_l\d+(?:_\d+)?__/

    # callback_kind is :before, :after or :around; callback_contexts the
    # `on:` names, empty for all.
    attr_reader :callback_kind, :callback_name, :callback_block, :callback_contexts, :callback_ifs, :callback_unlesses

    def initialize(kind, name, block, contexts, ifs, unlesses)
      @callback_kind = kind
      @callback_name = name
      @callback_block = block
      @callback_contexts = contexts
      @callback_ifs = ifs
      @callback_unlesses = unlesses
    end

    # Whether declaring it takes out an earlier one of its name.
    def replaces_callback?
      @callback_name != BLOCK_NAME && !@callback_name.to_s.match?(CLOSURE_NAME)
    end

    def callback_on?(context) = @callback_contexts.empty? || @callback_contexts.include?(context)

    # A copy that a skip with conditions leaves in place: it runs when the
    # skip's `if:` names are all false and its `unless:` names all true, as
    # Rails merges them.
    def narrowed_callback(skip_ifs, skip_unlesses)
      ModelCallback.new(@callback_kind, @callback_name, @callback_block, @callback_contexts,
                        @callback_ifs + skip_unlesses, @callback_unlesses + skip_ifs)
    end

    # A typed empty Array.
    def self.none
      Array.new(0) { ModelCallback.new(:before, BLOCK_NAME, nil, [:create], [:x], [:x]) }
    end
  end

  # One macro call of a class body: `before_save :a, :b`, or a
  # skip_callback.
  # @api private
  class ModelCallbackLine
    # line_op is :append, :prepend or :skip. line_spliced says that a
    # concern declared it, line_quiet that it needs no transaction.
    attr_reader :line_op, :line_event, :line_callbacks, :line_required, :line_spliced, :line_quiet

    def initialize(op, event, callbacks, required, spliced, quiet)
      @line_op = op
      @line_event = event
      @line_callbacks = callbacks
      @line_required = required
      @line_spliced = spliced
      @line_quiet = quiet
    end

    def self.none
      Array.new(0) { ModelCallbackLine.new(:append, :save, ModelCallback.none, true, false, false) }
    end
  end

  # The callbacks of one class, its parents' included: a chain per event, in
  # Rails' order. An `after_` callback goes to the front of its chain and
  # the after callbacks run from its end, so they run as declared, outside
  # the around callbacks declared before them.
  # @api private
  class ModelCallbacks
    EVENTS = [:validation, :save, :create, :update, :destroy, :touch, :before_commit, :commit, :rollback, :find,
              :initialize].freeze

    # skip_error is the message of a skip_callback that named a callback
    # nothing declares; "" for none. It is raised at the first use of the
    # model, not while it loads: a concern's callbacks come last.
    attr_reader :skip_error

    def initialize
      @chains = { save: ModelCallback.none }
      EVENTS.each { |event| @chains[event] = ModelCallback.none }
      @skip_error = ""
      @transactional = false
    end

    def callback_chain(event) = @chains[event]

    # Whether a save, a touch or a destroy runs in a transaction for them.
    def transactional_callbacks? = @transactional

    def callbacks_for?(event) = !@chains[event].empty?

    def apply_line(line)
      event = line.line_event
      chain = @chains[event]
      line.line_callbacks.each do |cb|
        if line.line_op == :skip
          skip_one(chain, event, cb, line.line_required)
        else
          at = cb.replaces_callback? ? ModelCallbacks.index_in(chain, cb) : -1
          chain.delete_at(at) if at >= 0
          if line.line_op == :prepend || cb.callback_kind == :after
            chain.insert(0, cb)
          else
            chain << cb
          end
        end
      end
      @transactional = true unless line.line_quiet || event == :find || event == :initialize
      nil
    end

    def skip_one(chain, event, cb, required)
      at = ModelCallbacks.index_in(chain, cb)
      if at < 0
        if required && @skip_error == ""
          @skip_error = "#{cb.callback_kind.to_s.capitalize} #{event} callback :#{cb.callback_name} has not been defined"
        end
        return nil
      end
      if cb.callback_ifs.empty? && cb.callback_unlesses.empty?
        chain.delete_at(at)
      else
        chain[at] = chain[at].narrowed_callback(cb.callback_ifs, cb.callback_unlesses)
      end
      nil
    end

    # Where the chain has the callback of cb's kind and name, -1 for nowhere.
    def self.index_in(chain, cb)
      i = 0
      while i < chain.size
        return i if chain[i].callback_kind == cb.callback_kind && chain[i].callback_name == cb.callback_name

        i += 1
      end
      -1
    end
  end

  # One run of an event's chain on a record.
  # @api private
  class ModelCallbackRun
    # run_outcome is what the write answered: :done, :refused (its own
    # callbacks halted, or the record is invalid) or :none (an around
    # callback did not yield).
    attr_reader :run_event, :run_context, :run_outcome

    def initialize(event, context)
      @run_event = event
      @run_context = context
      @run_outcome = :none
      @halted = false
    end

    def run_halted? = @halted

    def halt_run!
      @halted = true
      nil
    end

    def finish_run!(outcome)
      @run_outcome = outcome
      nil
    end

    # As in Rails, nothing runs after a halt, and after_save not after a
    # create or update that was halted; after_validation runs for an
    # invalid record too.
    def after_callbacks?
      !@halted && (@run_event == :validation || @run_outcome != :refused)
    end
  end
end
