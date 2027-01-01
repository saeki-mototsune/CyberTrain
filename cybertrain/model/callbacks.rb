require "cybertrain/model/callback_chain"

# Reopens Cybertrain::Model for its callbacks: the macros of what only a model
# does, the writes inside the chains and the call of a callback's block
# (docs/design.md D264). The registry, the chains and the validation's macros
# are cybertrain/validated/callbacks.rb's. Required by cybertrain/model.rb.
module Cybertrain
  class Model
    # Callbacks take method names, a block, or both (the block runs first):
    #
    #     before_save :normalize_title, :set_slug
    #     after_create { |post| Audit.record(post.id) }
    #
    # A method is called on the record and may be private; a block gets the
    # record as its argument, since Spinel cannot instance_exec a stored
    # one. They run in the order they were declared. Options, on every
    # callback macro:
    #
    # - `if:` / `unless:`: a method name, or an Array of them, which must
    #   all hold.
    # - `prepend: true`: a before_ or around_ callback goes first instead
    #   of last. An after_ callback keeps its place, as in Rails.
    #
    # The same name declared again for the same callback takes the later
    # place, in a subclass too; {.skip_callback} takes one out.
    #
    # `throw :abort` in a before_ callback stops there: nothing later runs,
    # nothing is written, {#save} and {#destroy} answer false, {#save!} and
    # {#destroy!} raise. A return value stops nothing.
    #
    # A model with callbacks saves, touches and destroys in a transaction,
    # opened unless one is open, so an exception out of any of them undoes
    # the write and what the callbacks wrote. A model without callbacks
    # opens none for a save. {#update_columns} and
    # {Relation#delete_all} run no callbacks.

    # Runs in {#save} after validation passes, before the INSERT or UPDATE.
    # @param names [Array<Symbol>] methods of the model
    # @yieldparam record [Model]
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.before_save(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:save, :before, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs in {#save} after the row is written and after `after_create` /
    # `after_update`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_save(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:save, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs a method around the rest of {#save}: its `yield` runs the later
    # callbacks and the write. What follows the `yield` runs also when a
    # later callback halted. A method that does not yield stops the save,
    # which answers false. A block gets the record and the rest of the
    # save, to be called.
    # @example
    #   around_save :log_time
    #
    #   def log_time
    #     started = Cybertrain::Clock.now
    #     yield
    #     Cybertrain.logger.info("saved in #{Cybertrain::Clock.now - started}s")
    #   end
    # @yieldparam record [Model]
    # @yieldparam save [Proc]
    # @return [nil]
    # @api public
    def self.around_save(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:save, :around, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs in {#save} of a new record, after `before_save`, before the INSERT.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_create(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:create, :before, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs in {#save} of a new record, after the INSERT (the record has its id).
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_create(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:create, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # {.around_save} for the INSERT of a new record, `before_create` and
    # `after_create`. As in Rails, one that does not yield leaves the
    # record unsaved while {#save} still answers true: `throw :abort` in a
    # before_create is the way to stop it.
    # @yieldparam record [Model]
    # @yieldparam create [Proc]
    # @return [nil]
    # @api public
    def self.around_create(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:create, :around, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs in {#save} of a persisted record, after `before_save`, before the
    # UPDATE.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_update(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:update, :before, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs in {#save} of a persisted record, after the UPDATE.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_update(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:update, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # {.around_create} for the UPDATE of a persisted record.
    # @yieldparam record [Model]
    # @yieldparam update [Proc]
    # @return [nil]
    # @api public
    def self.around_update(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:update, :around, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs in {#destroy} before the DELETE. The `dependent:` of a
    # {.has_many} or {.has_one} is such a callback too, at the place of its
    # line: one declared above that line still finds the children, one
    # below it does not.
    # @example
    #   before_destroy :keep_the_last_admin
    #
    #   def keep_the_last_admin
    #     throw :abort if User.where(role: "admin").count == 1
    #   end
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_destroy(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:destroy, :before, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs in {#destroy} after the DELETE.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_destroy(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:destroy, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # {.around_save} for {#destroy}, the `dependent:` children included.
    # @yieldparam record [Model]
    # @yieldparam destroy [Proc]
    # @return [nil]
    # @api public
    def self.around_destroy(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:destroy, :around, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs after {#touch} (and {#increment!} with `touch:`) has written the
    # row; `belongs_to ..., touch: true` touches the parent from here too.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_touch(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:touch, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs on a record read from the database (`find`, `where`, an
    # association, `includes`, {#reload}), before `after_initialize`. Not
    # for `pluck`, which makes no record. gen writes the call into a model
    # that declares one, so every other model loads its rows as before.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_find(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:find, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs on every record made: by `new` once its attributes are assigned,
    # and by a read, after `after_find`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_initialize(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:initialize, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(nil), prepend)
    end

    # Runs after the COMMIT of the transaction that wrote this record, as
    # Rails' `after_commit` (docs/design.md D139): `on:` is `:create`,
    # `:update`, `:destroy` or an Array of them, all three when left out.
    # Inside {.transaction} the callbacks of every record it wrote run after
    # its outermost COMMIT, in the order the records were first written; a
    # record created and then updated in it counts as created, one
    # destroyed as destroyed, and a row saved through two instances runs
    # them once, on the last one saved. An exception raised here
    # propagates from the save, or the transaction block, after the COMMIT.
    # @example
    #   after_commit :broadcast_later, on: :create
    # @param names [Array<Symbol>] methods of the model
    # @param on [Symbol, Array<Symbol>, nil]
    # @yieldparam record [Model]
    # @return [nil]
    # @raise [ArgumentError] for another `on:`
    # @api public
    def self.after_commit(*names, if: nil, unless: nil, on: nil, prepend: false, &block)
      declare__callbacks(:commit, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.commit_actions__callbacks(on), prepend)
    end

    # `after_commit(on: :create)`. As in Rails, the four macros share
    # after_commit's names: one name given to two of them runs for the
    # later one only.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_create_commit(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:commit, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), [:create], prepend)
    end

    # `after_commit(on: :update)`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_update_commit(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:commit, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), [:update], prepend)
    end

    # `after_commit(on: :destroy)`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_destroy_commit(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:commit, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), [:destroy], prepend)
    end

    # `after_commit(on: [:create, :update])`.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_save_commit(*names, if: nil, unless: nil, prepend: false, &block)
      declare__callbacks(:commit, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), [:create, :update], prepend)
    end

    # Runs after the ROLLBACK of the transaction that wrote this record, as
    # Rails' `after_rollback`; `on:` as in {.after_commit}. Afterwards the
    # record is as before the transaction: a create is a new record again
    # (no id, its changes pending), an update has its changes pending
    # again, a destroy is persisted again.
    # @param on [Symbol, Array<Symbol>, nil]
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_rollback(*names, if: nil, unless: nil, on: nil, prepend: false, &block)
      declare__callbacks(:rollback, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.commit_actions__callbacks(on), prepend)
    end

    # Runs before the COMMIT of the transaction that wrote this record,
    # inside it, once per row; an exception rolls the transaction back.
    # `throw :abort` ends the record's own before_commit callbacks only.
    # @param on [Symbol, Array<Symbol>, nil] as {.after_commit}'s
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.before_commit(*names, if: nil, unless: nil, on: nil, prepend: false, &block)
      declare__callbacks(:before_commit, :before, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.commit_actions__callbacks(on), prepend)
    end

    # A block the framework itself runs where the line of another macro
    # stands ({.has_secure_token}, an association's `dependent:`). quiet:
    # it needs no transaction of its own.
    # @api private
    def self.framework_line__callbacks(event, kind, block, quiet)
      list = ModelCallback.none
      none = Model.no_names__callbacks
      list << ModelCallback.new(kind, ModelCallback::BLOCK_NAME, block, none, none, none)
      add_line__callbacks(ModelCallbackLine.new(:append, event, list, true,
                                                Validated::CONCERN_CALLBACKS_AT.key?(self.name), quiet))
    end

    # The model's callbacks that may change the record before an event's write,
    # an around_ one included. `kind` is before_validation, before_save or
    # before_create: what an agent's tool asks (the package cybertrain-agent,
    # whose released version calls this name).
    # @api private
    def self.callbacks_for(model_name, kind)
      out = Model.no_names__callbacks
      table = Validated::CALLBACK_TABLES[model_name]
      return out if table.nil?

      event = kind.to_s.delete_prefix("before_").to_sym
      table.callback_chain(event).each { |cb| out << cb.callback_name unless cb.callback_kind == :after }
      out
    end

    # The contexts of a transaction callback's `on:`.
    # @api private
    def self.commit_actions__callbacks(on)
      actions = Model.contexts__callbacks(on)
      actions.each do |action|
        next if action == :create || action == :update || action == :destroy

        raise ArgumentError, "on: takes :create, :update, :destroy or an Array of them, not #{action.inspect}"
      end
      actions
    end

    # Calls the around_ method `name`, whose `yield` is the block.
    # @param name [Symbol]
    # @yield the rest of the chain and the write
    # @return [nil]
    # @api private
    def run_around(name, &block)
      raise ArgumentError, "unknown around callback :#{name} in #{self.class.name} (run `spin run gen`)"
    end

    # What a read calls once the record is loaded: gen overrides it in a
    # model with after_find or after_initialize (run_loaded__callbacks).
    # @api private
    def loaded__callbacks = nil

    # @api private
    def run_loaded__callbacks
      run_event__callbacks(callbacks_of_record, :find)
      run_event__callbacks(callbacks_of_record, :initialize)
      nil
    end

    # What `dup` calls: gen overrides it in a model with after_initialize
    # (run_initialized__callbacks).
    # @api private
    def copied__callbacks = nil

    # What a generated `initialize` of such a model calls for `new`.
    # @api private
    def run_initialized__callbacks
      run_event__callbacks(callbacks_of_record, :initialize)
      nil
    end

    # Its before_commit callbacks, inside the transaction.
    # @api private
    def run_before_commit__transaction
      table = callbacks_of_record
      return nil unless table.callbacks_for?(:before_commit)

      run_event_in__callbacks(table, :before_commit, @action__transaction.to_sym)
      nil
    end

    # @api private
    def run_callbacks__transaction(committed, action)
      return nil if action == Model::ROW_GONE

      run_event_in__callbacks(callbacks_of_record, committed ? :commit : :rollback, action.to_sym)
      nil
    end

    private

    # Runs an event's callbacks around its write (event_body__callbacks),
    # and answers :done, :refused when a callback or the write itself
    # halted it, or :none when an around callback did not yield.
    def run_event__callbacks(table, event) = run_event_in__callbacks(table, event, :"")

    def run_around__callbacks(table, cb, run, from)
      block = cb.callback_block
      if block.nil?
        run_around(cb.callback_name) { run_chain__callbacks(table, run, from) }
      else
        block.call(self, proc { run_chain__callbacks(table, run, from) })
      end
      nil
    end

    def call_one__callbacks(cb)
      block = cb.callback_block
      if block.nil?
        run_callback(cb.callback_name)
      else
        block.call(self)
      end
      nil
    end
  end
end
