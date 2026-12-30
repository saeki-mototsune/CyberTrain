require "cybertrain/model/callback_chain"

# Reopens Cybertrain::Model for its callbacks: the macros, the lines they
# record, the chain of each event and the run of one (docs/design.md D264).
# Required by cybertrain/model.rb.
module Cybertrain
  class Model
    # class name => the callback lines of its own body and its concerns, in
    # the order they apply. Filled while the model files load.
    CALLBACK_LINES = {}
    # class name => what CALLBACK_LINES come to, with the parents' lines.
    # Built again at each declaration, and only read once the application
    # has loaded: threads share it without a lock.
    CALLBACK_TABLES = {}
    # class name => its ancestors' names up to Model, itself last.
    CALLBACK_LINEAGES = {}
    # While gen/concerns.rb splices a model concern's `included` body: class
    # name => where its next callback line goes.
    CONCERN_CALLBACKS_AT = {}
    # "Post:Visible" => how many lines Post had when it included Visible.
    CONCERN_PLACES = {}
    # The classes that declare a before_commit callback.
    BEFORE_COMMIT_MODELS = {}
    # The table of a model without callbacks.
    NO_CALLBACKS = ModelCallbacks.new
    # What skip_callback's if: and unless: are when the line has none.
    NO_CONDITION__CALLBACKS = :__none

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

    # Runs at the start of every {#valid?} (so of every {#save}), after the
    # errors are cleared and before the declared validations. Errors added
    # here make the record invalid; `throw :abort` makes {#valid?} answer
    # false without validating.
    # @example
    #   before_validation :strip_title, on: :create
    # @param names [Array<Symbol>] methods of the model
    # @param on [Symbol, Array<Symbol>, nil] the contexts it runs in, as a
    #   validation's `on:`
    # @yieldparam record [Model]
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.before_validation(*names, if: nil, unless: nil, on: nil, prepend: false, &block)
      declare__callbacks(:validation, :before, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(on), prepend)
    end

    # Runs at the end of {#valid?}, for an invalid record too; errors added
    # here make it invalid. Takes {.before_validation}'s parameters.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_validation(*names, if: nil, unless: nil, on: nil, prepend: false, &block)
      declare__callbacks(:validation, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Model.contexts__callbacks(on), prepend)
    end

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

    # Takes callbacks declared by name out of this class (a parent's, for
    # it and its subclasses only): the event (`:save`, `:create`,
    # `:update`, `:destroy`, `:validation`, `:touch`, `:commit`,
    # `:rollback`, `:before_commit`, `:find`, `:initialize`), the kind
    # (`:before` when left out), then the names. With `if:` or `unless:`
    # the callback stays, and is left out of the runs where they hold.
    # @example
    #   skip_callback :save, :before, :notify_owner
    # @param raise [Boolean] whether a name nothing declared is an
    #   ArgumentError (at the model's first use)
    # @return [nil]
    # @raise [ArgumentError] for an event Model does not have
    # @api public
    def self.skip_callback(event, *names, if: NO_CONDITION__CALLBACKS, unless: NO_CONDITION__CALLBACKS, raise: true)
      if_given = binding.local_variable_get(:if)
      unless_given = binding.local_variable_get(:unless)
      required = binding.local_variable_get(:raise)
      Model.check_event__callbacks(event)
      kind = :before
      symbols = Model.names__callbacks(names)
      first = symbols.empty? ? :before : symbols[0]
      if first == :before || first == :after || first == :around
        kind = first
        symbols = symbols[1, symbols.size - 1] unless symbols.empty?
      end
      none = if_given == NO_CONDITION__CALLBACKS && unless_given == NO_CONDITION__CALLBACKS
      ifs = Model.conditions__callbacks(if_given)
      unlesses = Model.conditions__callbacks(unless_given)
      # `if: nil` alone narrows by nothing: the callback stays, as in Rails.
      return nil if !none && ifs.empty? && unlesses.empty?

      list = ModelCallback.none
      symbols.each { |name| list << ModelCallback.new(kind, name, nil, Model.no_names__callbacks, ifs, unlesses) }
      add_line__callbacks(ModelCallbackLine.new(:skip, event, list, required, CONCERN_CALLBACKS_AT.key?(self.name),
                                                true))
    end

    # Records one macro call.
    # @api private
    def self.declare__callbacks(event, kind, names, block, if_value, unless_value, contexts, prepend)
      ifs = Model.conditions__callbacks(if_value)
      unlesses = Model.conditions__callbacks(unless_value)
      list = ModelCallback.none
      # As Rails, the block comes before the names of its line.
      list << ModelCallback.new(kind, ModelCallback::BLOCK_NAME, block, contexts, ifs, unlesses) unless block.nil?
      Model.names__callbacks(names).each do |name|
        list << ModelCallback.new(kind, name, nil, contexts, ifs, unlesses)
      end
      add_line__callbacks(ModelCallbackLine.new(prepend ? :prepend : :append, event, list, true,
                                                CONCERN_CALLBACKS_AT.key?(self.name), false))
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
                                                CONCERN_CALLBACKS_AT.key?(self.name), quiet))
    end

    # @api private
    def self.add_line__callbacks(line)
      lines = (CALLBACK_LINES[self.name] ||= ModelCallbackLine.none)
      if CONCERN_CALLBACKS_AT.key?(self.name)
        at = CONCERN_CALLBACKS_AT[self.name]
        lines.insert(at, line)
        CONCERN_CALLBACKS_AT[self.name] = at + 1
      else
        lines << line
      end
      BEFORE_COMMIT_MODELS[self.name] = true if line.line_event == :before_commit
      Cybertrain::DB.callbacks_write! unless line.line_quiet
      Model.note_lineage__callbacks(self)
      Model.build_tables__callbacks(self.name)
      nil
    end

    # The class is passed in, as to Controller.lineage: `self` in a class
    # method Spinel inlines is not the caller's.
    # @api private
    def self.note_lineage__callbacks(klass)
      return nil if CALLBACK_LINEAGES.key?(klass.name)

      names = Array.new(0) { "" }
      k = klass
      while k
        break if k == Model

        names << k.name
        k = k.superclass
      end
      CALLBACK_LINEAGES[klass.name] = names.reverse
      nil
    end

    # Written by gen into a model below an abstract class that declares
    # callbacks or rules (ApplicationRecord): those of the classes above
    # this one, which their files have declared by now or, for a concern's,
    # will, are this one's too.
    # @api private
    def self.inherit_declarations__callbacks
      Model.note_lineage__callbacks(self)
      above = CALLBACK_LINEAGES[self.name].dup
      above.pop
      INHERITED_RULES[self.name] = above
      Model.build_tables__callbacks(self.name)
      nil
    end

    # Builds the table of model_name and of the classes under it.
    # @api private
    def self.build_tables__callbacks(model_name)
      CALLBACK_LINEAGES.each do |name, lineage|
        next unless lineage.include?(model_name)

        table = ModelCallbacks.new
        lineage.each do |parent|
          lines = CALLBACK_LINES[parent]
          lines.each { |line| table.apply_line(line) } unless lines.nil?
        end
        CALLBACK_TABLES[name] = table
      end
      nil
    end

    # What the `included` hook of a concern with callbacks calls (gen writes
    # it): how many callback lines base has when it includes the concern,
    # those that its class methods declared too.
    # @return [nil]
    # @api private
    def self.note_include__callbacks(base, concern)
      key = "#{base.name}:#{concern}"
      return nil if CONCERN_PLACES.key?(key)

      lines = CALLBACK_LINES[base.name]
      CONCERN_PLACES[key] = lines.nil? ? 0 : lines.count { |line| !line.line_spliced }
      nil
    end

    # Where the callbacks of the concern this class includes go; at the end
    # for one it does not.
    # @api private
    def self.concern_place__callbacks(concern)
      lines = CALLBACK_LINES[self.name]
      return 0 if lines.nil?

      count = CONCERN_PLACES["#{self.name}:#{concern}"]
      return lines.size if count.nil?

      own = 0
      i = 0
      while i < lines.size
        unless lines[i].line_spliced
          return i if own == count

          own += 1
        end
        i += 1
      end
      lines.size
    end

    # The callbacks of a record whose classes are `names`, the table's model
    # first: those of the last one that declares any.
    # @api private
    def self.table__callbacks(names)
      i = names.size - 1
      while i >= 0
        table = CALLBACK_TABLES[names[i]]
        unless table.nil?
          raise ArgumentError, table.skip_error unless table.skip_error == ""

          return table
        end
        i -= 1
      end
      NO_CALLBACKS
    end

    # The model's callbacks that may change the record before an event's write,
    # an around_ one included. `kind` is before_validation, before_save or
    # before_create: what an agent's tool asks (the package cybertrain-agent,
    # whose released version calls this name).
    # @api private
    def self.callbacks_for(model_name, kind)
      out = Model.no_names__callbacks
      table = CALLBACK_TABLES[model_name]
      return out if table.nil?

      event = kind.to_s.delete_prefix("before_").to_sym
      table.callback_chain(event).each { |cb| out << cb.callback_name unless cb.callback_kind == :after }
      out
    end

    # @api private
    def self.no_names__callbacks = Array.new(0) { :x }

    # A macro's names as Symbols.
    # @api private
    def self.names__callbacks(names)
      out = Model.no_names__callbacks
      names.each do |name|
        case name
        when Symbol then out << name
        when String then out << name.to_sym
        else
          raise ArgumentError, "a callback is a method name or a block, not #{name.class}; for a lambda run " \
                               "`spin run gen`, or name a method of the model"
        end
      end
      out
    end

    # The names of an `if:` / `unless:` value.
    # @api private
    def self.conditions__callbacks(value)
      out = Model.no_names__callbacks
      case value
      when nil then nil
      when Symbol then out << value unless value == NO_CONDITION__CALLBACKS
      when Array then value.each { |name| out << Model.condition_name__callbacks(name) }
      else out << Model.condition_name__callbacks(value)
      end
      out
    end

    # @api private
    def self.condition_name__callbacks(value)
      case value
      when Symbol then value
      else
        raise ArgumentError, "a callback's if: and unless: take a method name (a Symbol) or an Array of them, not " \
                             "#{value.class}; for a lambda run `spin run gen`, or name a method of the model"
      end
    end

    # The contexts of a validation callback's `on:`.
    # @api private
    def self.contexts__callbacks(on)
      case on
      when nil then Model.no_names__callbacks
      when Array then on.map { |context| context.to_s.to_sym }
      else [on.to_s.to_sym]
      end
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

    # @api private
    def self.check_event__callbacks(event)
      return nil if ModelCallbacks::EVENTS.include?(event)

      raise ArgumentError, "skip_callback: a model has no #{event.inspect} callbacks; the events are " \
                           "#{ModelCallbacks::EVENTS.map(&:inspect).join(", ")}"
    end

    # The three hooks gen writes for a model that names methods in its
    # callbacks: `case` tables over those names, since Spinel has no
    # computed `send`. A name they do not have is a stale gen/.
    # @param name [Symbol]
    # @return [nil]
    # @api private
    def run_callback(name)
      raise ArgumentError, "unknown callback :#{name} in #{self.class.name} (run `spin run gen`)"
    end

    # Calls the around_ method `name`, whose `yield` is the block.
    # @param name [Symbol]
    # @yield the rest of the chain and the write
    # @return [nil]
    # @api private
    def run_around(name, &block)
      raise ArgumentError, "unknown around callback :#{name} in #{self.class.name} (run `spin run gen`)"
    end

    # Whether the `if:` / `unless:` method `name` answers true.
    # @param name [Symbol]
    # @return [Boolean]
    # @api private
    def callback_condition?(name)
      raise ArgumentError, "unknown callback condition :#{name} in #{self.class.name} (run `spin run gen`)"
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

    def callbacks_of_record = Model.table__callbacks(model_names__sti)

    # Runs an event's callbacks around its write (event_body__callbacks),
    # and answers :done, :refused when a callback or the write itself
    # halted it, or :none when an around callback did not yield.
    def run_event__callbacks(table, event) = run_event_in__callbacks(table, event, :"")

    def run_event_in__callbacks(table, event, context)
      return event_body__callbacks(table, event, context) unless table.callbacks_for?(event)

      run = ModelCallbackRun.new(event, context)
      run_chain__callbacks(table, run, 0)
      run.run_halted? ? :refused : run.run_outcome
    end

    # Runs the chain from index `from` on, and inside it the write: the
    # before callbacks on the way in, the after callbacks on the way out,
    # an around callback with the rest of the chain as its block. Only a
    # before callback halts; past an around callback that did not yield,
    # the after callbacks outside it still run, as in Rails.
    def run_chain__callbacks(table, run, from)
      chain = table.callback_chain(run.run_event)
      nested = false
      i = from
      while i < chain.size && !nested && !run.run_halted?
        cb = chain[i]
        if cb.callback_kind == :before
          run_before__callbacks(cb, run) if applies__callbacks?(cb, run)
        elsif cb.callback_kind == :around && applies__callbacks?(cb, run)
          run_around__callbacks(table, cb, run, i + 1)
          nested = true
        end
        i += 1
      end
      run.finish_run!(event_body__callbacks(table, run.run_event, run.run_context)) unless nested || run.run_halted?
      while i > from && run.after_callbacks?
        i -= 1
        cb = chain[i]
        call_one__callbacks(cb) if cb.callback_kind == :after && applies__callbacks?(cb, run)
      end
      nil
    end

    # Halted unless the call comes back: `throw :abort` leaves it.
    def run_before__callbacks(cb, run)
      passed = false
      catch(:abort) do
        call_one__callbacks(cb)
        passed = true
      end
      run.halt_run! unless passed
      nil
    end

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

    def applies__callbacks?(cb, run)
      return false unless cb.callback_on?(run.run_context)

      ifs = cb.callback_ifs
      i = 0
      while i < ifs.size
        return false unless callback_condition?(ifs[i])

        i += 1
      end
      unlesses = cb.callback_unlesses
      i = 0
      while i < unlesses.size
        return false if callback_condition?(unlesses[i])

        i += 1
      end
      true
    end
  end
end
