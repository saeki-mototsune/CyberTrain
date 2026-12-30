require "cybertrain/model/callback_chain"

# Reopens Cybertrain::Validated for its callbacks: the lines that the macros
# record, the chain of each event and the run of one (docs/design.md D264).
# The macros of what only a model does (save, commit, ...) and the writes
# inside the chains are cybertrain/model/callbacks.rb's. Required by
# cybertrain/validated.rb.
module Cybertrain
  class Validated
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

    # Runs at the start of every {#valid?} (so of every {Model#save}), after the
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
                         binding.local_variable_get(:unless), Validated.contexts__callbacks(on), prepend)
    end

    # Runs at the end of {#valid?}, for an invalid record too; errors added
    # here make it invalid. Takes {.before_validation}'s parameters.
    # @yieldparam record [Model]
    # @return [nil]
    # @api public
    def self.after_validation(*names, if: nil, unless: nil, on: nil, prepend: false, &block)
      declare__callbacks(:validation, :after, names, block, binding.local_variable_get(:if),
                         binding.local_variable_get(:unless), Validated.contexts__callbacks(on), prepend)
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
      Validated.check_event__callbacks(event)
      kind = :before
      symbols = Validated.names__callbacks(names)
      first = symbols.empty? ? :before : symbols[0]
      if first == :before || first == :after || first == :around
        kind = first
        symbols = symbols[1, symbols.size - 1] unless symbols.empty?
      end
      none = if_given == NO_CONDITION__CALLBACKS && unless_given == NO_CONDITION__CALLBACKS
      ifs = Validated.conditions__callbacks(if_given)
      unlesses = Validated.conditions__callbacks(unless_given)
      # `if: nil` alone narrows by nothing: the callback stays, as in Rails.
      return nil if !none && ifs.empty? && unlesses.empty?

      list = ModelCallback.none
      symbols.each { |name| list << ModelCallback.new(kind, name, nil, Validated.no_names__callbacks, ifs, unlesses) }
      add_line__callbacks(ModelCallbackLine.new(:skip, event, list, required, CONCERN_CALLBACKS_AT.key?(self.name),
                                                true))
    end

    # Records one macro call.
    # @api private
    def self.declare__callbacks(event, kind, names, block, if_value, unless_value, contexts, prepend)
      ifs = Validated.conditions__callbacks(if_value)
      unlesses = Validated.conditions__callbacks(unless_value)
      list = ModelCallback.none
      # As Rails, the block comes before the names of its line.
      list << ModelCallback.new(kind, ModelCallback::BLOCK_NAME, block, contexts, ifs, unlesses) unless block.nil?
      Validated.names__callbacks(names).each do |name|
        list << ModelCallback.new(kind, name, nil, contexts, ifs, unlesses)
      end
      add_line__callbacks(ModelCallbackLine.new(prepend ? :prepend : :append, event, list, true,
                                                CONCERN_CALLBACKS_AT.key?(self.name), false))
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
      Validated.note_lineage__callbacks(self)
      Validated.build_tables__callbacks(self.name)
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
        break if k == Model || k == Validated || k.name == "Cybertrain::FormObject"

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
      Validated.note_lineage__callbacks(self)
      above = CALLBACK_LINEAGES[self.name].dup
      above.pop
      INHERITED_RULES[self.name] = above
      Validated.build_tables__callbacks(self.name)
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

    # @api private
    def self.no_names__callbacks = Array.new(0) { :x }

    # A macro's names as Symbols.
    # @api private
    def self.names__callbacks(names)
      out = Validated.no_names__callbacks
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
      out = Validated.no_names__callbacks
      case value
      when nil then nil
      when Symbol then out << value unless value == NO_CONDITION__CALLBACKS
      when Array then value.each { |name| out << Validated.condition_name__callbacks(name) }
      else out << Validated.condition_name__callbacks(value)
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
      when nil then Validated.no_names__callbacks
      when Array then on.map { |context| context.to_s.to_sym }
      else [on.to_s.to_sym]
      end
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

    # Whether the `if:` / `unless:` method `name` answers true.
    # @param name [Symbol]
    # @return [Boolean]
    # @api private
    def callback_condition?(name)
      raise ArgumentError, "unknown callback condition :#{name} in #{self.class.name} (run `spin run gen`)"
    end

    private

    def callbacks_of_record = Validated.table__callbacks(model_names__sti)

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

    # An around_ callback: only a model has one.
    def run_around__callbacks(table, cb, run, from) = nil

    # By name: gen makes a method of every block. A model also calls blocks.
    def call_one__callbacks(cb)
      run_callback(cb.callback_name)
      nil
    end

    # What an event does inside its callbacks: :done, or :refused when it
    # answers no.
    def event_body__callbacks(table, event, context)
      validate_rules__callbacks(context) ? :done : :refused
    end
  end
end
