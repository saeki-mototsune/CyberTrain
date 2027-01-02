require "cybertrain/generator/source_text"
require "cybertrain/schema"
require "cybertrain/generator/inflector"
require "cybertrain/ident"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/attributes_scan"
require "cybertrain/generator/model_naming"
require "cybertrain/generator/key_emitter"
require "cybertrain/generator/validated_read"

module Cybertrain
  module Gen
    # One association of a generated model, resolved against the schema
    # (ModelValidation.association_plans): `kind` (:has_many, :has_one,
    # :belongs_to), the reader `name`, the target `model` and its
    # `target_table`, the `foreign_key` column (on the children's table for
    # has_many / has_one, on this table for belongs_to) with whether it is
    # nullable and an integer, `dependent` (:none, :destroy, :delete_all,
    # :nullify), belongs_to's `optional` and `counter_cache` (with the
    # parent's `counter_column`), whether app/models `declared` it, and the
    # comment lines written above the reader.
    #
    # The polymorphic fields (docs/design.md D94), set by `polymorphic!`:
    # `type_column` is the `<name>_type` column ("" for an ordinary
    # association) and `type_null` whether it is nullable. A polymorphic
    # belongs_to (`polymorphic?`) has `model` and `target_table` "" and
    # reads one of `targets` (the models declaring `has_many/has_one ...,
    # as: :<name>` towards it, with their `target_tables`); a has_many or
    # has_one with `as:` matches its children by `type_value`, this model's
    # class name, as well as by the key.
    #
    # `primary_key` is the column the foreign key holds the value of ("id",
    # the key whatever its column is called, but for `primary_key:`): this
    # table's for a has_many or has_one, the parent's for a belongs_to. So is
    # `foreign_key` "id" when it is the key itself of the table that has it.
    # `own_key` and `target_key` are the names of the keys' columns in the
    # two tables, `own_text` and `target_text` whether they are Strings
    # (docs/design.md D277).
    class AssociationPlan
      attr_reader :kind, :name, :model, :target_table, :foreign_key, :fk_null, :fk_integer, :dependent, :optional,
                  :counter_cache, :counter_column, :declared, :notes, :type_column, :type_null, :type_value, :targets,
                  :target_tables, :touch

      def initialize(kind, name, model, target_table, foreign_key, fk_null, fk_integer, dependent, optional,
                     counter_cache, counter_column, declared, notes)
        @kind = kind
        @name = name
        @model = model
        @target_table = target_table
        @foreign_key = foreign_key
        @fk_null = fk_null
        @fk_integer = fk_integer
        @fk_text = false
        @dependent = dependent
        @optional = optional
        @counter_cache = counter_cache
        @counter_column = counter_column
        @declared = declared
        @notes = notes
        @type_column = ""
        @type_null = false
        @type_value = ""
        @targets = Array.new(0) { "" }
        @target_tables = Array.new(0) { "" }
        @through_path = ThroughPath.none
        @touch = ""
        @singular = false
        @delegated = false
        @inverse = ""
        @primary_key = "id"
        @pk_null = false
        @pk_integer = true
        @declaration = AssociationInfo.new("", kind, name, "", "", :none, false, false, 0)
        @inverse_belongs_to = ""
        @inverse_read = false
        @inverse_early = false
        @inverse_ones = Array.new(0) { ["", ""] }
        @inverse_manys = Array.new(0) { ["", ""] }
        @scope_method = ""
        @default_targets = Array.new(0) { "" }
        @nested = false
        @own_counter = ""
        @target_counter = ""
        @own_key = "id"
        @own_text = false
        @target_key = "id"
        @target_text = false
      end

      attr_reader :own_key, :own_text, :target_key, :target_text

      # The keys of the table that has the association and of its target, nil
      # for a polymorphic one's.
      def set_keys(own, target)
        @own_key = own.key_name
        @own_text = own.text_key?
        unless target.nil?
          @target_key = target.key_name
          @target_text = target.text_key?
        end
        parent = @kind == :belongs_to ? target : own
        @pk_integer = !parent.text_key? if @primary_key == "id" && !parent.nil?
        nil
      end

      # Whether the keys of a polymorphic belongs_to are matched as text: its
      # column is one of Strings.
      def poly_text? = polymorphic? && @kind == :belongs_to && !@fk_integer

      # The variable of the record's own key, and of the foreign key it has.
      def own_ivar = KeyEmitter.ivar(@own_text)
      def key_ivar = @foreign_key == "id" ? own_ivar : ModelNaming.ivar_name(@foreign_key)

      # The names in SQL of the two columns a join compares.
      def primary_column
        return @primary_key unless @primary_key == "id"

        @kind == :belongs_to ? @target_key : @own_key
      end

      def foreign_column
        return @foreign_key unless @foreign_key == "id"

        @kind == :belongs_to ? @own_key : @target_key
      end

      # Whether accepts_nested_attributes_for names it, which makes it save
      # the changed records too, as `autosave: true` does.
      def nested!
        @nested = true
        nil
      end

      # What a save of this record saves of the others (AssociationLink#
      # link_autosave).
      def saves
        return :all if @nested || @declaration.autosave == "true"

        @declaration.autosave == "false" ? :none : :new
      end

      def saves_changed? = saves == :all

      # Whether they are validated with this record: Rails' defaults.
      def validates?
        return @declaration.validate == "true" unless @declaration.validate == ""

        @kind == :has_many || saves_changed?
      end

      # Of a has_many: this table's counter_cache column of the children, or
      # of the rows between of a through, whose target has its own
      # (ModelValidation.link_counters).
      attr_reader :own_counter, :target_counter

      def set_counters(own, target)
        @own_counter = own
        @target_counter = target
        nil
      end

      # For a has_many or has_one: the children's belongs_to that leads
      # back, "" when they have none (ModelValidation.assign_inverses).
      attr_reader :inverse

      # The line it was read from; one without options for an association
      # that the schema's foreign keys give.
      attr_reader :declaration

      def set_declaration(info)
        @declaration = info
        nil
      end

      # Whether the line has a scope, and whether that takes this record.
      def scoped__assoc? = @declaration.scoped__assoc?

      def owner_scoped__assoc? = @declaration.owner_scoped__assoc?

      # Whether what it reads takes this record: its scope, or one that a
      # through meets.
      def needs_owner__assoc? = through? ? @through_path.owner_scoped? : owner_scoped__assoc?

      # Whether the scope takes conditions off, the owner's key perhaps.
      def scope_unscopes?
        @declaration.own_scope__assoc? && @declaration.association_scopes[0].body.match?(/\b(?:unscope|rewhere)\b/)
      end

      def source_type? = @declaration.source_type != ""

      # The method of the target's Relation that is the scope
      # (ModelValidation.give_association_scopes), "" without one.
      attr_reader :scope_method

      def set_scope_method(name)
        @scope_method = name
        nil
      end

      attr_reader :primary_key, :pk_null, :pk_integer

      def set_primary_key(column, null, integer)
        @primary_key = column
        @pk_null = null
        @pk_integer = integer
        nil
      end

      # Whether the keys are matched as text: one of the two columns of a
      # `primary_key:` holds no integers, or the key itself is a String. A
      # String column with the ids of an Integer key is matched by what it
      # casts to.
      def text_key? = @primary_key == "id" ? !@pk_integer : !(@pk_integer && @fk_integer)

      # Rails' inverses (ModelValidation.link_inverses). Of a has_many or
      # has_one: the children's belongs_to that is given this record, "" for
      # none; of a has_one also whether the child gets it before its
      # after_find and after_initialize callbacks run. Of a belongs_to:
      # whether a Relation gives it its record as it loads or builds the
      # child, and for each parent model whose has_one gets this record the
      # model and that has_one's name; and the same of the has_manys that
      # its `inverse_of:` names, which hold it for the parent's save.
      attr_reader :inverse_belongs_to, :inverse_ones, :inverse_manys

      def inverse_read? = @inverse_read

      def inverse_early? = @inverse_early

      def inverse_early!
        @inverse_early = true
        nil
      end

      def set_inverse_belongs_to(name)
        @inverse_belongs_to = name
        nil
      end

      def inverse_read!
        @inverse_read = true
        nil
      end

      def set_inverse(name)
        @inverse = name
        nil
      end

      # A `has_one ..., through:` (D152): a through plan whose reader
      # answers the first record.
      def singular? = @singular

      def singular!
        @singular = true
        nil
      end

      # Whether a belongs_to's key is a string or text column.
      def fk_text? = @fk_text

      def set_fk_text(text)
        @fk_text = text
        nil
      end

      def set_fk_integer(integer)
        @fk_integer = integer
        nil
      end

      # A belongs_to's `touch:` ("true" or the parent's column; "" without).
      def set_touch(touch)
        @touch = touch
        nil
      end

      # Makes this a polymorphic association (D94): a belongs_to with its
      # `targets`, or a has_many / has_one with `as:` (`type_value` set).
      def polymorphic!(type_column, type_null, type_value, targets, target_tables)
        @type_column = type_column
        @type_null = type_null
        @type_value = type_value
        @targets = targets
        @target_tables = target_tables
        nil
      end

      # The targets of a polymorphic belongs_to that have a default_scope.
      def set_default_targets(names)
        @default_targets = names
        nil
      end

      def default_target?(name) = @default_targets.include?(name)

      # A delegated_type's belongs_to (D164): the reader gets a predicate
      # and a reader per target (`message?`, `message`, `message_id`).
      def delegated!
        @delegated = true
        nil
      end

      def delegated? = @delegated

      # A `belongs_to ..., polymorphic: true`.
      def polymorphic?
        @kind == :belongs_to && @type_column != ""
      end

      # The path of a `has_many ..., through:` (docs/design.md D93); its
      # `active` is false for every other association.
      def through_path = @through_path

      def through? = @through_path.active

      def set_through_path(path)
        @through_path = path
        nil
      end
    end

    # A table on the way of a through (ThroughPath): its rows whose
    # `step_key` is the `step_from` of the table before it, the owner's for
    # the first. `step_name` is the association that leads here,
    # `step_model` its class ("" for the join table of a
    # has_and_belongs_to_many). `joined_as` is the table's name, or an alias
    # when the way comes through one table twice. Each column comes with
    # whether it is an integer, and the owner's with whether it is nullable,
    # for the casts of a preload.
    class ThroughStep
      attr_reader :step_name, :step_model, :step_table, :joined_as, :step_key, :key_integer, :step_from,
                  :from_null, :from_integer, :key_types, :from_types, :step_scopes

      def initialize(name, model, table)
        @step_name = name
        @step_model = model
        @step_table = table
        @joined_as = table
        @step_key = "id"
        @key_integer = true
        @step_from = "id"
        @from_null = false
        @from_integer = true
        @parent = false
        @key_types = Array.new(0) { ["", ""] }
        @from_types = Array.new(0) { ["", ""] }
        @step_scopes = Array.new(0) { ThroughScope.new("", "", "", false) }
        @own_key = "id"
        @before_key = "id"
      end

      # Gives it the table and the one before, whose keys an "id" means.
      def set_step_keys(own, before)
        @own_key = own.key_name
        @before_key = before.key_name
        @key_integer = !own.text_key? if @step_key == "id"
        @from_integer = !before.text_key? if @step_from == "id"
        nil
      end

      # The name of the key's column in this table, and of the two columns
      # that a join compares.
      attr_reader :own_key

      def key_column = @step_key == "id" ? @own_key : @step_key
      def from_column = @step_from == "id" ? @before_key : @step_from

      def set_step_key(column, integer)
        @step_key = column
        @key_integer = integer
        nil
      end

      def set_step_from(column, null, integer)
        @step_from = column
        @from_null = null
        @from_integer = integer
        nil
      end

      # Whether this table is the parent: the table before holds the key.
      def step_parent? = @parent

      def step_parent!
        @parent = true
        nil
      end

      # Whether its keys are matched as text: one of the two columns of a
      # `primary_key:` holds no integers, or the key is a String.
      def step_text?
        return !(@key_integer && @from_integer) unless (@parent ? @step_key : @step_from) == "id"

        @parent ? !@key_integer : !@from_integer
      end

      def step_scope?(owner) = @step_scopes.any? { |scope| scope.with_owner == owner }

      # The same step in another way.
      def step_copy
        step = ThroughStep.new(@step_name, @step_model, @step_table)
        step.set_step_key(@step_key, @key_integer)
        step.set_step_from(@step_from, @from_null, @from_integer)
        step.step_parent! if @parent
        @key_types.each { |type| step.key_types << type }
        @from_types.each { |type| step.from_types << type }
        @step_scopes.each { |scope| step.step_scopes << scope }
        step
      end

      def join_as(name)
        @joined_as = name
        nil
      end
    end

    # The scope of an association on the way, a method of the Relation of
    # `scope_model`; `with_owner` when it takes the record that has the
    # through.
    class ThroughScope
      attr_reader :scope_model, :scope_table, :scope_method, :with_owner

      def initialize(model, table, method, with_owner)
        @scope_model = model
        @scope_table = table
        @scope_method = method
        @with_owner = with_owner
      end
    end

    # How a `has_many :x, through: :via` reaches its records (docs/design.md
    # D93): `via_plans` are the association `via` of the model and the one of
    # the middle model that it reads (`source_assoc`); `steps` every table on
    # the way, the last the target's own. One of the two that is a through
    # itself brings all its steps. `path_owner` is the model that has it.
    #
    # A has_and_belongs_to_many (`habtm?`) has no `via_plans`: its first step
    # is the join table, whose `stamps` are its created_at and updated_at.
    class ThroughPath
      attr_reader :via_plans, :steps, :path_owner, :stamps

      def initialize(owner, via_plans, steps)
        @path_owner = owner
        @via_plans = via_plans
        @steps = steps
        @stamps = Array.new(0) { "" }
      end

      def self.none
        plans = Array.new(0) do
          AssociationPlan.new(:has_many, "", "", "", "", false, false, :none, false, false, "", false,
                              Array.new(0) { "" })
        end
        ThroughPath.new("", plans, Array.new(0) { ThroughStep.new("", "", "") })
      end

      def active = !@steps.empty?

      def habtm? = active && @via_plans.empty?

      def via = @via_plans[0].name

      def source_assoc = @via_plans[1].name

      # The owner's column that the first step is found by, "" for its id.
      def owner_key = @steps[0].step_from == "id" ? "" : @steps[0].step_from

      # Whether the owner's key is matched as text.
      def text? = @steps[0].step_text?

      # Of a way of two steps, by which rows of the middle are written: the
      # model and the table, its column for the owner and the one for the
      # target.
      def middle_model = @steps[0].step_model

      def middle_table = @steps[0].step_table

      def middle_key = @steps[0].step_key

      def middle_link = @steps[1].step_from

      def scoped_steps? = @steps.any? { |step| !step.step_scopes.empty? }

      # Whether a scope on the way takes the owner.
      def owner_scoped? = @steps.any? { |step| step.step_scope?(true) }

      # Gives each step its table's key and that of the one before, the first
      # the owner's.
      def give_keys(owner, definition)
        before = owner
        @steps.each do |step|
          table = definition.table(step.step_table)
          next if table.nil?

          step.set_step_keys(table, before)
          before = table
        end
        nil
      end

      # Gives each table a name of its own, the target's first, as Rails.
      def name_tables(name)
        used = [@steps.last.step_table]
        i = @steps.size - 2
        while i >= 0
          step = @steps[i]
          as = step.step_table
          as = "#{step.step_name}_#{name}" if used.include?(as)
          n = 2
          while used.include?(as)
            as = "#{step.step_name}_#{name}_#{n}"
            n += 1
          end
          used << as
          step.join_as(as)
          i -= 1
        end
        nil
      end
    end

    # Where db/schema.rb spells a table or a column, for the diagnostics
    # about the schema: Cybertrain::Schema is built by running the file, so
    # its tables carry no line, and this finds one in the file's text. A
    # table's line is its `create_table` line; a column's is the first line
    # of that block which names it as a String or a Symbol, else the
    # table's (`t.references :post` spells no `post_id`). Without the text
    # (SchemaPlaces.absent: a schema defined in a test) or when the table is
    # not found, `at` is "" and the message stands as it was.
    class SchemaPlaces
      def initialize(file, source)
        @file = file
        @lines = source.split("\n")
      end

      # No source text: every `at` is "".
      def self.absent
        SchemaPlaces.new("", "")
      end

      # The places of root/db/schema.rb (none when the file is missing).
      def self.in_app(root)
        path = "#{root}/db/schema.rb"
        return SchemaPlaces.absent unless File.exist?(path)

        SchemaPlaces.new("db/schema.rb", File.read(path))
      end

      # "db/schema.rb:12: " for `column` of `table` ("" for the table
      # itself), or "" when the place is unknown.
      def at(table, column)
        line = line_of(table, column)
        line == 0 ? "" : "#{@file}:#{line}: "
      end

      # The 1-based line, 0 when unknown.
      def line_of(table, column)
        found = 0
        i = 0
        while i < @lines.size
          text = @lines[i].strip
          if text.start_with?("#")
            # a comment names nothing
          elsif text.include?("create_table")
            return found if found > 0

            found = i + 1 if SchemaPlaces.names?(text, table)
          elsif found > 0 && column != "" && SchemaPlaces.names?(text, column)
            return i + 1
          end
          i += 1
        end
        found
      end

      # Whether `text` holds "name", 'name' or the Symbol :name.
      def self.names?(text, name)
        return true if text.include?("\"" + name + "\"") || text.include?("'" + name + "'")

        at = text.index(":" + name)
        return false if at.nil?

        after = at + name.size + 1
        after >= text.size || !SourceText.word_char?(text[after, 1])
      end
    end

    # A single table inheritance subclass of a table's model (D164):
    # `class Admin < User` in app/models/admin.rb. `chain` is every class
    # from the table's model down to this one ("User", "Admin"),
    # `type_names` the `type` values its queries match (its own name and
    # its descendants'), `scopes` the scopes its Relation answers (the
    # ancestors' and its own, an own one replacing an inherited one of the
    # same name) and `view_methods` the argless methods its own file adds,
    # which call_view_method answers on its records.
    class StiSubclass
      attr_reader :name, :parent, :chain, :type_names, :scopes, :view_methods, :own_scopes, :sti_writers,
                  :sti_callbacks, :sti_callbacks_above, :sti_conditions, :sti_validations, :sti_rule_calls,
                  :sti_validated_reads, :sti_shown,
                  :sti_lines, :sti_lines_above

      def initialize(name, parent, chain, scopes, own_scopes, view_methods)
        @name = name
        @parent = parent
        @chain = chain
        @type_names = [name]
        @scopes = scopes
        @own_scopes = own_scopes
        @view_methods = view_methods
        @sti_writers = Array.new(0) { "" }
        @sti_callbacks = ModelCallbackSource.new
        @sti_callbacks_above = Array.new(0) { ModelCallbackSource.new }
        @loads = false
        @initializes = false
        @sti_conditions = Array.new(0) { "" }
        @sti_validations = ModelValidation.no_validations
        @sti_rule_calls = RuleCall.none
        @sti_validated_reads = Array.new(0) { "" }
        @sti_shown = ""
        @sti_lines = AttributesScan::AttributeLines.new
        @sti_lines_above = AttributesScan::AttributeLines.new
      end

      # The attributes API lines of the subclass's file, and those of the
      # classes above it.
      def assign_sti_lines(lines, above)
        @sti_lines = lines
        @sti_lines_above = above
        lines.attribute_names__lines.each { |name| @view_methods << name unless @view_methods.include?(name) }
        nil
      end

      # What the rules of the subclass's file call: the if: and unless:
      # methods, its validate lines and what RuleScan reads.
      def assign_sti_rules(conditions, validations, calls)
        @sti_conditions = conditions
        @sti_validations = validations
        @sti_rule_calls = calls
        nil
      end

      # ValidatedModel#assign_validated_reads of the subclass.
      def assign_sti_validated_reads(names)
        @sti_validated_reads = names
        nil
      end

      # Its ValidatedRead.shown_method.
      def assign_sti_shown(source)
        @sti_shown = source
        nil
      end

      # The callback lines of the subclass's file (ModelInfo#callback_source).
      # loads: it is the first class of its chain with after_find or
      # after_initialize; initializes: it or a parent has after_initialize.
      # above: its parents' lines, the table's model first.
      def assign_sti_callbacks(source, above, loads, initializes)
        @sti_callbacks = source
        @sti_callbacks_above = above
        @loads = loads
        @initializes = initializes
        nil
      end

      def sti_loads? = @loads
      def sti_initializes? = @initializes

      # Whether it is the first class of its chain with after_initialize.
      def sti_dups?
        @sti_callbacks.declares_event?(:initialize) && @sti_callbacks_above.none? { |s| s.declares_event?(:initialize) }
      end

      # The writers of the subclass's file (ModelValidation.own_writers).
      def assign_sti_writers(names)
        @sti_writers = names
        nil
      end

      # A descendant's name, which its queries match too.
      def add_type_name(name)
        @type_names << name unless @type_names.include?(name)
        nil
      end

      def self.none
        Array.new(0) do
          StiSubclass.new("", "", Array.new(0) { "" }, ModelValidation.no_scopes, ModelValidation.no_scopes,
                          Array.new(0) { "" })
        end
      end
    end

    # One model, validated: what ModelsEmitter emits gen/models/<model>.rb
    # from, with nothing left to check. `source_table` is its table and
    # `model` its class name; `plans` the associations, resolved against
    # the schema (AssociationPlan); `encrypted_columns` the columns its file encrypts;
    # `scopes` its scopes; `view_methods` the instance methods a template
    # may call (those no column or association reader already answers);
    # `condition_methods` the if: / unless: names of its `validates` lines
    # and `custom_validations` its `validate` lines, every name of both a
    # method the model has; `counter_columns` the columns of the table that
    # another model's counter_cache counts in.
    class ValidatedModel
      attr_reader :source_table, :model, :plans, :encrypted_columns, :scopes, :view_methods, :condition_methods,
                  :custom_validations, :counter_columns, :secure_tokens, :enums, :virtual_attributes,
                  :virtual_readers, :locking_column, :nested, :attribute_lines,
                  :sti_subclasses, :attachments, :rich_texts, :secure_passwords, :secure_defined, :attr_writers,
                  :callback_source, :predicates, :record_names, :model_base, :rule_calls, :validated_reads

      def initialize(table, model, plans, encrypted, scopes, view_methods, condition_methods, custom_validations,
                     counter_columns)
        @source_table = table
        @model = model
        @plans = plans
        @encrypted_columns = encrypted
        @scopes = scopes
        @view_methods = view_methods
        @condition_methods = condition_methods
        @custom_validations = custom_validations
        @counter_columns = counter_columns
        @secure_tokens = Array.new(0) { "" }
        @enums = ModelInfo.no_enums
        @virtual_attributes = Array.new(0) { "" }
        @virtual_readers = Array.new(0) { "" }
        @attribute_lines = AttributesScan::AttributeLines.new
        @locking_column = ""
        @nested = Array.new(0) { NestedInfo.new("", false, false, false, 0) }
        @sti_subclasses = StiSubclass.none
        @attachments = AttachmentInfo.none
        @rich_texts = AttachmentInfo.none
        @secure_passwords = SecurePasswordInfo.none
        @secure_defined = Array.new(0) { "" }
        @attr_writers = Array.new(0) { "" }
        @callback_source = ModelCallbackSource.new
        @predicates = Array.new(0) { Cybertrain::Schema::Column.new("", :integer, false, nil, nil) }
        @record_names = Array.new(0) { "" }
        @model_base = ""
        @inherits_rules = false
        @rule_calls = RuleCall.none
        @validated_reads = Array.new(0) { "" }
        @association_scopes = ModelValidation.no_scopes
        @listed = false
        @reads_selects = false
        @handled_names = Array.new(0) { "" }
        @hidden_models = Array.new(0) { "" }
      end

      # Whether a has_many leads to this model or to an STI subclass of it:
      # its Relation then takes records given to the owner.
      # The names of other models (Export) that are, in the body of this one,
      # classes of its own (Account::Export).
      def hidden_models = @hidden_models

      def assign_hidden_models(names)
        @hidden_models = names
        nil
      end

      # The names by which the application asks for an association with
      # `association(:name)` (AssociationHandleEmitter.names_in).
      attr_reader :handled_names

      def assign_handled_names(names)
        @handled_names = names
        nil
      end

      # Whether a record may hold what a SELECT of the application's own
      # names, which read_attribute then answers.
      def reads_selects? = @reads_selects

      def reads_selects!
        @reads_selects = true
        nil
      end

      def listed? = @listed

      def listed!
        @listed = true
        nil
      end

      def sti_subclass?(name) = @sti_subclasses.any? { |sub| sub.name == name }

      # The scopes of the associations of all models that lead to this one,
      # methods of its Relation alone.
      attr_reader :association_scopes

      # The names its rules validate that read_attribute does not answer
      # (ValidatedRead.names).
      def assign_validated_reads(names)
        @validated_reads = names
        nil
      end

      # Its methods that a message shows (ValidatedRead.shown_method), as
      # source text.
      def assign_shown(source)
        @shown_source = source
        nil
      end

      def shown_source = @shown_source.to_s

      # The attributes a numericality rule of the model or of an STI
      # subclass asks about.
      def number_attributes
        out = Array.new(0) { "" }
        @rule_calls.each { |c| out << c.rule_method if c.rule_use == :number }
        @sti_subclasses.each do |sub|
          sub.sti_rule_calls.each { |c| out << c.rule_method if c.rule_use == :number }
        end
        out.uniq
      end

      # What the rules call through a table gen writes (RuleEmitter).
      def assign_rule_calls(calls)
        @rule_calls = calls
        nil
      end

      # The class the model inherits from ("" for Cybertrain::Model), and
      # whether a class above it declares rules or callbacks (ModelBases).
      def assign_model_base(name, rules)
        @model_base = name
        @inherits_rules = rules
        nil
      end

      def inherits_rules? = @inherits_rules

      # The columns with a `published?` (ModelValidation.predicate_columns).
      def assign_predicates(columns)
        @predicates = columns
        nil
      end

      # The names ModelValidation.record_names read, kept for the next one.
      def assign_record_names(names)
        @record_names = names
        nil
      end

      # The callback lines of the model file and its concerns, their names
      # checked (ModelValidation.check_callbacks).
      def assign_callback_source(source)
        @callback_source = source
        nil
      end

      # The model's has_secure_password lines (D256), checked
      # (ModelValidation.secure_passwords_of), and the instance methods its
      # file defines, which replace the ones gen would write.
      def assign_secure_passwords(list, defined)
        @secure_passwords = list
        @secure_defined = defined
        nil
      end

      # The writers of the model file for names gen writes nothing for
      # (ModelValidation.own_writers).
      def assign_attr_writers(names)
        @attr_writers = names
        nil
      end

      # The model's has_rich_text lines (D168), checked
      # (ModelValidation.rich_texts_of).
      def assign_rich_texts(list)
        @rich_texts = list
        nil
      end

      # The model's has_one_attached / has_many_attached lines (D166),
      # checked (ModelValidation.attachments_of).
      def assign_attachments(list)
        @attachments = list
        nil
      end

      # The table's STI subclasses, each after its parent
      # (ModelValidation.sti_subclasses_of).
      def assign_sti_subclasses(list)
        @sti_subclasses = list
        nil
      end

      # The `accepts_nested_attributes_for` associations
      # (ModelValidation.nested_of).
      def assign_nested(list)
        @nested = list
        nil
      end

      # The plan of a nested association's name.
      def nested_plan(name)
        @plans.each { |p| return p if p.name == name }
        raise ArgumentError, "no association #{name}"
      end

      # The attributes API lines, checked (ModelValidation.attributes_api_of).
      def assign_attribute_lines(lines)
        @attribute_lines = lines
        nil
      end

      def normalizes = @attribute_lines.normalizes
      def attribute_decls = @attribute_lines.attribute_decls
      def store_accessors = @attribute_lines.store_accessors
      def attribute_aliases = @attribute_lines.attribute_aliases

      # The optimistic locking column (ModelValidation.locking_column_of),
      # "" for none.
      def assign_locking_column(name)
        @locking_column = name
        nil
      end

      # The attributes `confirmation:` / `acceptance:` rules read that are
      # no column (ModelValidation.virtual_attributes): own ones get an
      # attr_accessor; readers are those the model file defines itself,
      # which read_attribute calls.
      def assign_virtual_attributes(own, readers)
        @virtual_attributes = own
        @virtual_readers = readers
        nil
      end

      # The model's `enum` lines, checked (ModelValidation.enums_of).
      def assign_enums(enums)
        @enums = enums
        nil
      end

      # The EnumInfo of column `name`, nil when it is no enum.
      def enum_of(name)
        @enums.each { |e| return e if e.enum_attr == name }
        nil
      end

      # The columns of the model's `has_secure_token` lines, checked.
      def assign_secure_tokens(names)
        @secure_tokens = names
        nil
      end

      # The element a typed empty Array of these is declared with.
      def self.placeholder
        none = Array.new(0) { "" }
        ValidatedModel.new(Cybertrain::Schema::Table.new(""), "", ModelValidation.no_plans, none,
                           ModelValidation.no_scopes,
                           none, none, ModelValidation.no_validations, none)
      end
    end

    # The semantic validation of the model generator (docs/design.md D69):
    # the stage between ModelScan, which reads app/models/*.rb as text and
    # refuses a declaration it cannot read, and ModelsEmitter, which writes
    # Ruby. It checks what a scan of one file cannot know -- the
    # declarations against db/schema.rb and against each other -- and
    # resolves them (the association plans, the encrypted columns, the
    # names the generated dispatch tables call) into one ValidatedModel per
    # table. Every refusal of a model is raised here or in the scan, with
    # the place of what it refuses: ModelScan::Error with the app/models
    # file and line for a declaration, ArgumentError for the schema, with
    # the db/schema.rb line when `places` has the file's text. Nothing here
    # writes source, so a test can ask for a diagnostic without emitting.
    module ModelValidation
      # A ValidatedModel per modelled table of `definition`, in the
      # schema's table order; `infos` are the scanned app/models files. The
      # first declaration or table that cannot be generated raises.
      def self.validate_all(definition, infos, places)
        out = Array.new(0) { ValidatedModel.placeholder }
        ModelNaming.modelled_tables(definition).each do |table|
          model = ModelNaming.class_of(table)
          validated = validate_table(table, definition, view_methods_for(model, infos),
                                     scopes_for(model, infos), infos, places)
          validated.assign_sti_subclasses(sti_subclasses_of(validated, definition, infos, places))
          out << validated
        end
        out.each do |validated|
          assign_inverses(validated, out) unless validated.nested.empty?
          link_inverses(validated, out)
          link_counters(validated, out)
          give_association_scopes(validated, out, infos)
        end
        hide_models(out)
        out
      end

      # Gives each model the hidden_models of it.
      def self.hide_models(all)
        names = Array.new(0) { "" }
        all.each do |validated|
          names << validated.model
          validated.sti_subclasses.each { |sub| names << sub.name }
        end
        tops = names.map { |name| name.split("::").first.to_s }
        all.each do |validated|
          head = "#{validated.model}::"
          inner = names.select { |name| name.start_with?(head) }.map { |name| name.delete_prefix(head) }
          own = inner.map { |name| name.split("::").first.to_s }
          validated.assign_hidden_models(own.select { |name| tops.include?(name) }.uniq)
        end
        nil
      end

      # Finds the counter_cache columns that a DELETE or UPDATE of a
      # has_many's rows, whose callbacks do not run, has to move, and marks
      # the models that a has_many leads to.
      def self.link_counters(validated, all)
        validated.plans.each do |plan|
          check_read_only_saves(plan) if plan.through? && plan.saves_changed?
          next if plan.kind != :has_many || plan.singular?

          all.each { |other| other.listed! if other.model == plan.model || other.sti_subclass?(plan.model) }
          if plan.through?
            path = plan.through_path
            next unless CollectionEmitter.writable_through?(plan)

            plan.set_counters(counter_over(path.middle_model, path.middle_key, all),
                              counter_over(path.middle_model, path.middle_link, all))
          else
            plan.set_counters(counter_over(plan.model, plan.foreign_key, all), "")
          end
        end
        nil
      end

      def self.check_read_only_saves(plan)
        return if CollectionEmitter.writable_through?(plan)

        info = plan.declaration
        raise ModelScan::Error, "#{info.file}:#{info.line}: #{info.kind} :#{plan.name}: autosave: true of a through " \
                                "that is only read; save the records themselves"
      end

      # The counter_cache column of the belongs_to of `model` over the key.
      def self.counter_over(model, key, all)
        all.each do |validated|
          next unless validated.model == model

          validated.plans.each do |plan|
            return plan.counter_column if plan.kind == :belongs_to && plan.foreign_key == key && plan.counter_cache
          end
        end
        ""
      end

      # Gives the scope of each association to the model it leads to, whose
      # Relation runs it.
      def self.give_association_scopes(validated, all, infos)
        validated.plans.each do |plan|
          next if plan.scope_method == "" || plan.scope_method == DEFAULT_SCOPE

          found = infos.find { |info| info.class_name == plan.model }
          found = ModelInfo.empty("", plan.model, Array.new(0) { "" }) if found.nil?
          scope = association_scope_of(found, plan.declaration.association_scopes[0],
                                       plan.scope_method.delete_prefix("#{DEFAULT_SCOPE}."))
          all.each { |target| target.association_scopes << scope if target.model == plan.model }
        end
        nil
      end

      def self.association_scope_of(info, scope, name)
        ScopeScan.association_scope_of(info, scope, name)
      rescue ArgumentError => e
        raise ModelScan::Error, e.message
      end

      # The model of one table, with these view methods and scopes, its
      # associations linked to those of the others.
      def self.validate_one(table, definition, view_methods, scopes, infos)
        one = validate_table(table, definition, view_methods, scopes, infos, SchemaPlaces.absent)
        all = [one]
        ModelNaming.modelled_tables(definition).each do |other|
          next if other.name == table.name

          begin
            all << validate_table(other, definition, Array.new(0) { "" }, no_scopes, infos, SchemaPlaces.absent)
          rescue ModelScan::Error, ArgumentError
            # What it refuses is that table's.
          end
        end
        all.each do |validated|
          link_inverses(validated, all)
          link_counters(validated, all)
          give_association_scopes(validated, all, infos)
        end
        one
      end

      # Finds the inverse of each association, as Rails: the one that
      # `inverse_of:` names, else the one of the other model that is named
      # after this one (or the `as:`) and has the same key, when neither
      # line gives a scope, a foreign_key: or `inverse_of: false` and neither
      # goes through another. Only a belongs_to and a has_one can be given a
      # record as it is read; a has_many holds the new ones of a belongs_to
      # whose `inverse_of:` names it, as Rails' has_many_inversing.
      def self.link_inverses(validated, all)
        validated.plans.each do |plan|
          info = plan.declaration
          case info.inverse_use
          when :named
            models = plan.polymorphic? ? plan.targets : [plan.model]
            models.each do |model|
              back = named_inverse(validated, plan, model, all)
              link_inverse(plan, back, model, all) unless back.nil?
            end
          when :automatic
            next if plan.polymorphic? || !invertible?(plan)

            name = info.as_name
            name = Inflector.underscore(validated.model.split("::").last.to_s) if name == ""
            back = plan_named(plan.model, name, all)
            next if back.nil? || !invertible?(back, true) || back.declaration.inverse_use == :never

            link_inverse(plan, back, plan.model, all) if inverse_pair?(validated, plan, back)
          end
        end
        nil
      end

      def self.link_inverse(plan, back, model, all)
        return nil if plan.through?

        if plan.kind == :belongs_to
          # A text key finds its parent by the id it casts to ("1x"), whose
          # has_one does not read it.
          return nil if plan.primary_key == "id" && !plan.fk_integer && !plan.text_key?

          plan.inverse_ones << [model, back.name] if back.kind == :has_one
          plan.inverse_manys << [model, back.name] if back.kind == :has_many && !back.through?
        else
          plan.set_inverse_belongs_to(back.name)
          plan.inverse_early! if plan.kind == :has_one && seen_loading?(model, all)
          back.inverse_read! if plan.kind == :has_many || plan.inverse_early?
        end
        nil
      end

      # Whether a callback runs as a record of `model` is loaded.
      def self.seen_loading?(model, all)
        all.any? { |validated| validated.model == model && loads_callbacks?(validated.callback_source) }
      end

      # Whether Rails looks for an inverse of the association by its name, or
      # takes it as one (`back`), whose scope may leave the record out.
      def self.invertible?(plan, back = false)
        !plan.through? && plan.declaration.foreign_key == "" && !(back && plan.declaration.own_scope__assoc?)
      end

      # The association of `model` that `inverse_of:` names; raises
      # ModelScan::Error when there is none, or it does not lead back. nil
      # for a belongs_to whose other side does not: Rails compares no keys
      # there and puts the record in that association; here the line has no
      # effect.
      def self.named_inverse(validated, plan, model, all)
        info = plan.declaration
        at = "#{info.file}:#{info.line}: #{info.kind} :#{plan.name}: "
        back = plan_named(model, info.inverse_of, all)
        raise ModelScan::Error, at + "inverse_of: #{model} has no association #{info.inverse_of}" if back.nil?
        return back if plan.through? || inverse_pair?(validated, plan, back)
        return nil if plan.kind == :belongs_to

        raise ModelScan::Error, at + "inverse_of: #{model}##{back.name} does not lead back to #{validated.model} by " \
                                     "the same key; name the association that does, or write inverse_of: false"
      end

      def self.plan_named(model, name, all)
        all.each do |validated|
          next unless validated.model == model

          validated.plans.each { |plan| return plan if plan.name == name }
        end
        nil
      end

      # Whether back, an association of plan's model, reads plan's keys the
      # other way.
      def self.inverse_pair?(validated, plan, back)
        return false if back.through? || (plan.kind == :belongs_to) == (back.kind == :belongs_to)
        return false unless back.foreign_key == plan.foreign_key && back.type_column == plan.type_column
        return false unless back.primary_key == plan.primary_key

        back.polymorphic? ? back.targets.include?(validated.model) : back.model == validated.model
      end

      # Finds the belongs_to by which nested records reach the parent that
      # builds them (NestedEmitter): the one of the same key and model.
      def self.assign_inverses(validated, all)
        validated.nested.each do |n|
          validated.plans.each do |plan|
            next unless plan.declared && plan.name == n.name

            all.each do |child|
              next unless child.source_table.name == plan.target_table

              found = child.plans.find { |back| inverse?(back, plan, validated.model) }
              plan.set_inverse(found.name) unless found.nil?
            end
          end
        end
        nil
      end

      def self.inverse?(back, plan, model)
        return false unless back.kind == :belongs_to && back.declared && back.foreign_key == plan.foreign_key
        return back.targets.include?(model) && back.type_column == plan.type_column if back.polymorphic?

        plan.type_column == "" && back.model == model
      end

      # A delegated_type's name for type `t` (D164): "Message" ->
      # "message", "AccessToken" -> "access_token".
      def self.delegated_singular(t)
        Inflector.underscore(t).gsub("/", "_")
      end

      # The scopes a delegated_type adds (D164): `messages` for type
      # Message, `where(entryable_type: "Message")`; refused when the
      # model already has a scope of that name.
      def self.delegated_scopes(plans, scopes)
        out = no_scopes
        plans.each do |plan|
          next unless plan.delegated?

          plan.targets.each do |t|
            name = Inflector.pluralize(delegated_singular(t))
            scopes.each do |sc|
              next unless sc.name == name

              raise ModelScan::Error, "#{sc.file}:#{sc.line}: scope :#{name}: delegated_type :#{plan.name} " \
                                      "defines this scope for #{t}"
            end
            out << ScopeInfo.new("", name, "", "where(#{plan.type_column}: \"#{t}\")", 0)
          end
        end
        out
      end

      # The STI subclasses of `validated`'s model (D164): every scanned
      # class whose superclass is the model or one of its subclasses,
      # parents before children. A class whose superclass is no model is
      # left alone (it is no model either). Raises ModelScan::Error, with
      # the subclass's file and class line, when the table has no `type`
      # column, when the subclass has a table of its own, and for a
      # declaration a subclass cannot make yet: it may add scopes,
      # callbacks, `validates` rules without if: / unless: and methods;
      # associations and every other declaration belong in the table's
      # model.
      def self.sti_subclasses_of(validated, definition, infos, places)
        out = StiSubclass.none
        table = validated.source_table
        tables = Array.new(0) { "" }
        ModelNaming.modelled_tables(definition).each { |t| tables << ModelNaming.class_of(t) }
        parents = [validated.model]
        while !parents.empty?
          parent = parents.shift
          chain = sti_chain_of(parent, validated.model, out)
          infos.each do |info|
            next unless info.superclass == parent

            at = "#{info.file}:#{info.class_line}: class #{info.class_name} < #{parent}"
            if tables.include?(info.class_name)
              raise ModelScan::Error, "#{at}: #{info.class_name} is the model of a table of its own; " \
                                      "a single table inheritance subclass keeps its rows in #{table.name}"
            end
            type = sti_type_column(table)
            if type.nil?
              raise ModelScan::Error, "#{at}: single table inheritance keeps the class name in a `type` " \
                                      "column, and #{table.name} has none (add t.string \"type\")"
            end
            check_sti_declarations(info, at)
            check_scope_names(table, info.scopes)
            own_default = info.scopes.find { |sc| sc.name == DEFAULT_SCOPE }
            unless own_default.nil?
              raise ModelScan::Error, "#{own_default.file}:#{own_default.line}: #{info.class_name}: a single table " \
                                      "inheritance subclass takes the default_scope of #{validated.model} and has none " \
                                      "of its own; write it as a scope"
            end
            scopes = no_scopes
            sti_scopes_of(chain, validated, out).each { |sc| scopes << sc }
            own_scopes = sti_scopes(info, chain, infos, validated.enums)
            own_scopes.each do |sc|
              scopes.delete_if { |old| old.name == sc.name }
              scopes << sc
            end
            names = chain.dup
            names << info.class_name
            inherited = Array.new(0) { "" }
            validated.view_methods.each { |m| inherited << m }
            out.each { |sub| sub.view_methods.each { |m| inherited << m } if chain.include?(sub.name) }
            own = Array.new(0) { "" }
            dispatched_view_methods(table, validated.plans, info.view_methods).each do |m|
              own << m unless inherited.include?(m)
            end
            sub = StiSubclass.new(info.class_name, parent, names, scopes, own_scopes, own)
            assign_sti_lines(sub, info, validated, out)
            writers = own_writers(info.class_name, table, infos, validated.plans, validated)
            made = info.attribute_lines.attribute_names__lines + sub.sti_lines_above.attribute_names__lines
            sub.assign_sti_writers(writers.reject { |name| made.include?(name) })
            assign_sti_callbacks(sub, info, validated, infos)
            assign_sti_rules(sub, info, validated, infos)
            out.each { |earlier| earlier.add_type_name(info.class_name) if chain.include?(earlier.name) }
            out << sub
            parents << info.class_name
          end
        end
        out
      end

      # The scopes of the subclass info, whose lambdas see the constants and
      # the class methods of the classes above it.
      def self.sti_scopes(info, chain, infos, enums)
        methods = info.class_methods.dup
        chain.reverse.each do |name|
          infos.each do |other|
            next unless other.class_name == name

            ModelScan.name_scope_constants(info, other.constant_owners)
            other.scopes.each { |sc| methods.delete(sc.name) }
            other.class_methods.each { |m| methods << m if other.scopes.none? { |sc| sc.name == m } }
          end
        end
        scopes_of(info, methods, enums)
      end

      # The attributes API lines of the subclass info, checked against what
      # the classes above it have.
      def self.assign_sti_lines(sub, info, validated, subs)
        above = AttributesScan::AttributeLines.new
        lines = [validated.attribute_lines]
        subs.each { |other| lines << other.sti_lines if sub.chain.include?(other.name) }
        lines.each do |other|
          above.add_lines(other)
          other.attribute_decls.each { |a| above.attribute_decls << a }
          other.column_defaults.each { |a| above.column_defaults << a }
        end
        table = validated.source_table
        unless info.attribute_lines.declares_nothing?
          taken = owned_names(table)
          validated.plans.each { |p| taken << p.name }
          validated.enums.each { |e| taken << e.enum_attr }
          validated.virtual_attributes.each { |v| taken << v }
          above.attribute_names__lines.each { |name| taken << name }
          check_attribute_lines(info, table, taken, validated.encrypted_columns, above)
          check_sti_normalizes(info, table)
        end
        sub.assign_sti_lines(info.attribute_lines.for_table(table), above)
        nil
      end

      def self.check_sti_normalizes(info, table)
        info.normalizes.each do |n|
          n.names.each do |name|
            next unless table.columns.any? { |c| c.name == name && [:date, :datetime].include?(c.type) }

            raise ModelScan::Error, "#{info.place(n.line, name)}: normalizes :#{name}: a single table inheritance " \
                                    "subclass cannot normalize a date or datetime column; declare it in " \
                                    "#{info.superclass}'s table model"
          end
        end
        nil
      end

      # The rules of the subclass info, whose names its own file, those of
      # the classes above it or the table give.
      def self.assign_sti_rules(sub, info, validated, infos)
        known = known_methods(info, validated)
        hidden = hidden_methods?(info)
        infos.each do |other|
          next if other.class_name == info.class_name || !sub.chain.include?(other.class_name)

          known.concat(known_methods(other, validated))
          hidden = true if hidden_methods?(other)
          info.custom_validations.each do |v|
            next unless v.kind == :method && other.custom_validations.any? { |o| o.kind == :method && o.name == v.name }

            raise ModelScan::Error, "#{info.place(v.line, v.name)}: validate :#{v.name} is #{other.class_name}'s too, " \
                                    "and would run twice; keep one of them"
          end
        end
        asked = Array.new(0) { ["", "", ""] }
        info.condition_methods.each_with_index do |name, k|
          asked << [name, info.place(info.condition_lines[k], name), "if: / unless: :#{name}"]
        end
        info.custom_validations.each do |v|
          at = info.place(v.line, v.name)
          (v.condition_if.split(" ") + v.condition_unless.split(" ")).each do |n|
            asked << [n, at, "if: / unless: :#{n}"]
          end
          asked << [v.name, at, "validate :#{v.name}"] if v.kind == :method
          next unless v.kind == :associated && validated.plans.none? { |plan| plan.name == v.name }

          raise ModelScan::Error, "#{info.place(v.line, v.name)}: validates_associated :#{v.name} names no " \
                                  "association of #{info.class_name}"
        end
        calls = called_rules(info, validated)
        calls.each do |c|
          next if c.rule_use == :number || ValidatedRead::USES.include?(c.rule_use)

          asked << [c.rule_method, info.place(c.rule_line, c.rule_method), "the option :#{c.rule_method}"]
        end
        asked.each do |name, at, what|
          next if hidden || known.include?(name) || generated_method?(name, validated)

          raise ModelScan::Error, "#{at}: #{what} names no method of #{info.class_name}: define it in #{info.file}"
        end
        chain = infos.select { |other| sub.chain.include?(other.class_name) && other.class_name != info.class_name }
        chain << info
        sub.assign_sti_validated_reads(validated_reads(info, chain, validated, infos))
        shown = ValidatedRead.shown_names(info, chain, validated, sub.view_methods)
        sub.assign_sti_shown(ValidatedRead.shown_method(shown, unnamed_methods?(info), true))
        sub.assign_sti_rules(info.condition_methods, last_of_each(info.custom_validations), calls)
        nil
      end

      # ValidatedRead.names of info, each a method the record has: Rails
      # raises NoMethodError when it validates another, so one that nothing
      # can answer is a ModelScan::Error with the file and line. A name that
      # each STI subclass defines is left to them.
      def self.validated_reads(info, chain, validated, infos)
        known = known_methods(info, validated)
        validated.attachments.each { |a| known << a.name }
        validated.rich_texts.each { |a| known << a.name }
        ValidatedRead.names(info, chain, validated).reject do |name|
          next false if known.include?(name)

          without = method_missing_from(name, info, chain, validated, infos)
          next true if without == EVERY_SUBCLASS
          next false if without == ""

          call = info.rule_calls.find { |c| c.rule_method == name && c.rule_use == :attribute }
          next true if call.nil?

          where = without == info.class_name ? "" : " or in every subclass (#{without} has none)"
          raise ModelScan::Error, "#{info.place(call.rule_line, name)}: validates :#{name}: #{info.class_name} has no " \
                                  "attribute, association or method of this name: add the column with a migration, " \
                                  "declare it with attribute :#{name}, :string, or define it in #{info.file}#{where}"
        end
      end

      # The names of the methods the file of info, the table and the
      # associations give a record.
      def self.known_methods(info, validated)
        known = info.defined_methods.dup
        validated.source_table.columns.each { |c| known << ModelNaming.reader_name(c.name) }
        validated.plans.each { |plan| known << plan.name }
        info.callback_source.source_methods.each { |m| known << m }
        info.attribute_lines.attribute_names__lines.each { |m| known << m }
        known
      end

      # The RuleCalls of info that need a method: an attribute without one of
      # its own is read as the validated one is (Model#validation_value__rule).
      def self.called_rules(info, validated)
        attributes = validated.source_table.columns.map { |c| c.name }
        validated.virtual_attributes.each { |name| attributes << name }
        validated.attribute_lines.attribute_names__lines.each { |name| attributes << name }
        info.attribute_lines.attribute_names__lines.each { |name| attributes << name }
        own = info.callback_source.source_methods
        info.rule_calls.reject do |c|
          c.rule_use == :value && attributes.include?(c.rule_method) && !own.include?(c.rule_method)
        end
      end

      def self.assign_sti_callbacks(sub, info, validated, infos)
        parents = infos.select { |other| sub.chain.include?(other.class_name) && other.class_name != info.class_name }
        check_callbacks(info, parents, validated, infos)
        source = info.callback_source
        started = parents.any? { |other| loads_callbacks?(other.callback_source) }
        initializes = source.declares_event?(:initialize) ||
                      parents.any? { |other| other.callback_source.declares_event?(:initialize) }
        above = Array.new(0) { ModelCallbackSource.new }
        parents.each { |other| above << other.callback_source }
        sub.assign_sti_callbacks(source, above, !started && loads_callbacks?(source), initializes)
        nil
      end

      # Whether reading a record runs callbacks.
      def self.loads_callbacks?(source) = source.declares_event?(:find) || source.declares_event?(:initialize)

      # Each name a callback line gives must be a method of the model, or
      # of one of the classes above it (parents), and a skip_callback must
      # take out a callback one of them declares: ModelScan::Error with the
      # file and line otherwise, rather than a program that does not
      # compile. A name is refused only when nothing can answer it
      # (method_missing_from).
      def self.check_callbacks(info, parents, validated, infos)
        source = info.callback_source
        return nil unless source.names_methods?

        chain = parents.dup
        chain << info
        check_callback_skips(source, chain) if chain.none? { |other| hidden_methods?(other) }
        source.source_decls.each do |d|
          next if d.decl_skip

          (d.decl_names + d.decl_conditions).each do |name|
            next if source.source_deferred.include?(name)

            what = d.decl_names.include?(name) ? "" : "if: / unless: "
            at = "#{d.decl_file}:#{d.decl_line_number}: #{d.decl_macro}: #{what}:#{name}"
            refuse_withheld_predicate(at, name, chain, validated)
            without = method_missing_from(name, info, chain, validated, infos)
            next if without == ""

            if without == EVERY_SUBCLASS
              source.source_deferred << name
              next
            end

            where = without == info.class_name ? "" : " or in every subclass (#{without} has none)"
            raise ModelScan::Error, "#{at} names no " \
                                    "method of #{info.class_name}: define it in #{written_in(at, info, infos)}#{where} (the generated " \
                                    "#{what == "" ? "run_callback" : "callback_condition?"} calls it)" \
                                    "#{predicate_hint(name, validated)}"
          end
        end
        nil
      end

      # The file to define a missing method in: that of the abstract class
      # whose line, at the place `at`, names it, else the model's.
      def self.written_in(at, info, infos)
        base = infos.find { |other| other.abstract? && at.start_with?("#{other.file}:") }
        base.nil? ? info.file : base.file
      end

      # What method_missing_from answers for a method that an STI parent
      # leaves to its subclasses, each of which has it.
      EVERY_SUBCLASS = "*"

      # "" when info's class (chain: it and its parents) has the method name
      # or may have it: a line like `delegate_missing_to` or a module of the
      # application's own may give any. EVERY_SUBCLASS when only the
      # subclasses have it, else the class that lacks it.
      def self.method_missing_from(name, info, chain, validated, infos)
        return "" if chain.any? { |other| other.callback_source.source_methods.include?(name) }
        return "" if generated_method?(name, validated) || chain.any? { |other| hidden_methods?(other) }

        without = subclass_without(info, name, infos)
        return without unless without == ""

        # One whose method gen does not see gets its own table's line too.
        infos.each do |other|
          methods = other.callback_source.source_methods
          methods << name if other.superclass == info.class_name && !methods.include?(name)
        end
        EVERY_SUBCLASS
      end

      # Refuses `published?` where a module that gen does not read may
      # define it: gen then writes none (predicate_columns), as the one it
      # wrote would hide the module's, and nothing says there is one.
      def self.refuse_withheld_predicate(at, name, chain, validated)
        return nil if chain.any? { |other| other.callback_source.source_methods.include?(name) }

        own = chain.find { |other| other.class_name == validated.model }
        return nil if own.nil?

        unread = unread_module(own)
        return nil if unread == "" || no_predicate?(name)

        candidates = predicate_candidates(validated.source_table, own)
        column = candidates.find { |c| "#{ModelNaming.reader_name(c.name)}?" == name }
        return nil if column.nil?

        bare = name.delete_suffix("?")
        value = column.type == :boolean ? "#{bare} == true" : "#{bare}.present?"
        raise ModelScan::Error, "#{at} may be a method of #{unread}, which gen does not read, so gen writes none: " \
                                "define it in #{own.file}, `def #{name} = #{value}` or, for the module's, " \
                                "`def #{name} = super`"
      end

      # The class that keeps an STI parent from leaving the method to its
      # subclasses: the first one right below it that does not define it (the
      # ones below that inherit it), the parent itself when it has none; ""
      # when each has it.
      def self.subclass_without(info, name, infos)
        below = infos.select { |other| other.superclass == info.class_name }
        return info.class_name if below.empty?

        below.each do |other|
          next if hidden_methods?(other) || other.callback_source.source_methods.include?(name)

          return other.class_name
        end
        ""
      end

      # Whether the class may have methods the scan does not see.
      def self.hidden_methods?(info)
        source = info.callback_source
        source.open_source? || unread_module(info) != ""
      end

      # Whether it may have a method that a message asks for by a name gen does
      # not know: an accessor that a line makes of a list, too.
      def self.unnamed_methods?(info) = hidden_methods?(info) || info.names_open?

      # The first module the class includes that is no concern, so that gen
      # has not read its methods; "" for none.
      def self.unread_module(info)
        concerns = (info.concern_names + info.inherited_concerns).map { |name| name.split("::").last.to_s }
        info.callback_source.source_includes.each do |name|
          return name unless concerns.include?(name) || name == "Comparable" || name == "Enumerable"
        end
        ""
      end

      # Whether gen or the framework defines name as a method of the record.
      def self.generated_method?(name, validated)
        return true if MODEL_METHODS.include?(name) || Ident.reserved_column?(name) || Ident.shadowing_column?(name)

        validated.assign_record_names(record_names(validated)) if validated.record_names.empty?
        validated.record_names.include?(name)
      end

      # The methods of the class gen writes, read from its source.
      def self.record_names(validated)
        names = ["id"]
        source = ModelsEmitter.emit_validated(validated)
        inside = false
        source.each_line do |line|
          inside = line.start_with?("class #{validated.model} <") if line.start_with?("class ")
          next unless inside

          found = line.match(/\A  def ([A-Za-z_0-9]+[?!]?)/)
          names << found[1].to_s if found
          next unless line.start_with?("  attr_")

          line.scan(/:([A-Za-z_0-9]+)/) { |name| names << name[0].to_s }
        end
        names
      end

      # The validations as Rails keeps them: a method that a later line names
      # again (the model's, below ApplicationRecord's or a concern's) runs
      # where, and when, the last line says.
      def self.last_of_each(validations)
        out = no_validations
        validations.each_with_index do |v, n|
          below = validations[n + 1, validations.size].to_a.select { |o| o.kind == :method && o.name == v.name }
          out << v unless v.kind == :method && !below.empty?
        end
        out
      end

      # Raises ModelScan::Error for a method of an abstract class above the
      # model (ModelBases) that the class gen writes for the model has too:
      # that one would hide it, where Rails calls the application's.
      def self.check_hidden_methods(info, validated, infos)
        base = ModelBases.find(infos, info.model_base)
        return nil if base.nil?

        defs = ModelBases.defs_of(base)
        above = base
        until above.nil?
          above = ModelBases.find(infos, above.model_base)
          ModelBases.defs_of(above).each { |d| defs << d } unless above.nil?
        end
        return nil if defs.empty?

        validated.assign_record_names(record_names(validated)) if validated.record_names.empty?
        singletons = generated_class_methods(validated)
        defs.each do |d|
          taken = d.def_of_class ? singletons.include?(d.def_name) : validated.record_names.include?(d.def_name)
          next unless taken

          raise ModelScan::Error, "#{d.def_place}: #{d.def_text}: gen writes a method of this name into #{validated.model} " \
                                  "(#{info.file}), which hides this one; rename it, or define it in the models"
        end
        nil
      end

      # The class methods of the class gen writes, with those its query
      # methods are extended with.
      def self.generated_class_methods(validated)
        names = ModelsEmitter::DELEGATED.dup
        inside = false
        ModelsEmitter.emit_validated(validated).each_line do |line|
          inside = line.start_with?("class #{validated.model} <") if line.start_with?("class ")
          found = line.match(/\A  def self\.([A-Za-z_0-9]+[?!=]?)/)
          names << found[1].to_s if inside && found
        end
        names
      end

      # The columns and attributes gen writes a `published?` for: every
      # boolean, and any other whose `title?` a callback or a validation of
      # the model or of a subclass names, or a closure of theirs calls; none
      # that a line of the model or of a concern defines, nor any beside a
      # module gen does not read, whose method the generated one would hide. A line of the class body that
      # defines methods in a way gen cannot read needs no such care: it runs
      # after the generated class, and its method replaces this one.
      def self.predicate_columns(model, table, infos)
        out = no_columns
        own = infos.find { |info| info.class_name == model }
        return table.columns.select { |c| c.type == :boolean } if own.nil?
        return out if unread_module(own) != ""

        named = predicate_names(model, infos)
        predicate_candidates(table, own).each do |c|
          name = "#{ModelNaming.reader_name(c.name)}?"
          next if no_predicate?(name) || own.callback_source.source_methods.include?(name)

          out << c if c.type == :boolean || named.include?(name)
        end
        out
      end

      def self.no_columns = Array.new(0) { Cybertrain::Schema::Column.new("", :integer, false, nil, nil) }

      # The columns and the declared attributes (as columns) that have a
      # predicate when asked for one.
      def self.predicate_candidates(table, info)
        out = no_columns
        table.columns.each { |c| out << c unless c.type == :json || c.type == :binary }
        info.attribute_decls.each do |a|
          next if table.columns.any? { |c| c.name == a.name }

          out << Cybertrain::Schema::Column.new(a.name, a.type.to_sym, true, nil, 0)
        end
        out
      end

      # The names ending in `?` that the lines of the model and of the
      # classes under it give.
      def self.predicate_names(model, infos)
        classes = [model]
        # A file's superclass may be read after it.
        infos.each do |_|
          infos.each do |info|
            classes << info.class_name if classes.include?(info.superclass) && !classes.include?(info.class_name)
          end
        end
        names = Array.new(0) { "" }
        infos.each do |info|
          next unless classes.include?(info.class_name)

          info.callback_source.source_decls.each { |d| (d.decl_names + d.decl_conditions).each { |n| names << n } }
          info.callback_source.source_queries.each { |n| names << n }
          info.condition_methods.each { |n| names << n }
          info.custom_validations.each do |v|
            v.condition_if.split(" ").each { |n| names << n }
            v.condition_unless.split(" ").each { |n| names << n }
          end
        end
        names.select { |n| n.end_with?("?") }
      end

      # What to write for `data?` of a column gen writes no predicate for.
      def self.predicate_hint(name, validated)
        return "" unless name.end_with?("?")

        bare = name.delete_suffix("?")
        return "" if validated.source_table.columns.none? { |c| ModelNaming.reader_name(c.name) == bare }

        "; for a #{bare} that is not blank: def #{name} = #{bare}.present?"
      end

      # The public methods of Cybertrain::Model that a callback or a
      # condition may name and that Ident does not hold (a column cannot end
      # in ? or !).
      MODEL_METHODS = %w[new_record? persisted? destroyed? marked_for_destruction? changed_for_autosave? valid?
                         invalid? changed? has_changes_to_save? saved_changes? save!
                         destroy! reload lock! validate! touch frozen? nil?].freeze

      # Whether gen writes no predicate of this name, since the model has the
      # method. A column `destroyed` has one: the framework asks
      # destroyed__record?.
      def self.no_predicate?(name) = name != "destroyed?" && MODEL_METHODS.include?(name)

      # Refuses a skip_callback of a callback that no line of chain
      # declares, unless it has `raise:`.
      def self.check_callback_skips(source, chain)
        source.source_decls.each do |d|
          next unless d.decl_skip && d.decl_required

          d.decl_names.each do |name|
            found = chain.any? do |info|
              info.callback_source.source_decls.any? do |other|
                !other.decl_skip && other.decl_event == d.decl_event && other.decl_kind == d.decl_kind &&
                  other.decl_names.include?(name)
              end
            end
            next if found

            raise ModelScan::Error, "#{d.decl_file}:#{d.decl_line_number}: skip_callback: #{chain.last.class_name} has " \
                                    "no #{d.decl_kind} #{d.decl_event} callback :#{name} (a block has no name to skip " \
                                    "it by; `raise: false` lets a missing one pass)"
          end
        end
        nil
      end

      # The classes from the table's model down to `parent`.
      def self.sti_chain_of(parent, model, subs)
        return [model] if parent == model

        subs.each { |sub| return sub.chain.dup if sub.name == parent }
        [model]
      end

      # The scopes the class at the end of `chain` answers.
      def self.sti_scopes_of(chain, validated, subs)
        return validated.scopes if chain.size == 1

        subs.each { |sub| return sub.scopes if sub.name == chain.last }
        validated.scopes
      end

      # The table's `type` column, nil when it has none (or one that is
      # not a string).
      def self.sti_type_column(table)
        table.columns.each { |c| return c if c.name == "type" && (c.type == :string || c.type == :text) }
        nil
      end

      # Refuses what an STI subclass's file may not declare (D164).
      def self.check_sti_declarations(info, at)
        what = ""
        what = "associations" unless info.associations.empty?
        what = "uniqueness validations" if what == "" && !info.unique_columns.empty?
        what = "confirmation: or acceptance:" if what == "" && !info.virtual_attributes.empty?
        what = "encrypts" if what == "" && !info.encrypted.empty?
        what = "has_secure_token" if what == "" && !info.secure_tokens.empty?
        what = "has_secure_password" if what == "" && !info.secure_passwords.empty?
        what = "enum" if what == "" && !info.enums.empty?
        what = "accepts_nested_attributes_for" if what == "" && !info.nested.empty?
        what = "self.locking_column" if what == "" && info.locking_column != ""
        what = "has_one_attached or has_many_attached" if what == "" && !info.attachments.empty?
        what = "has_rich_text" if what == "" && !info.rich_texts.empty?
        return nil if what == ""

        raise ModelScan::Error, "#{at}: a single table inheritance subclass cannot declare #{what} yet; " \
                                "declare it in #{info.superclass}'s table model (D164)"
      end

      # The ValidatedModel of `table`. `view_methods` and `scopes` are its
      # model file's (given apart from `infos` so a caller without a file
      # can name them); `infos` every scanned model file: this model's
      # declarations, and the parent's has_many name a counter_cache column
      # is named after, come from them.
      def self.validate_table(table, definition, view_methods, scopes, infos, places)
        raise ArgumentError, "#{places.at(table.name, "")}table #{table.name} has no columns" if table.columns.empty?
        if KeyEmitter.renamed?(table) && !table.column("id").nil?
          raise ArgumentError, "#{places.at(table.name, "id")}table #{table.name}: `id` is the key #{table.key_name} in the " \
                               "model, so no other column can have the name; rename the column"
        end

        check_column_names(table, places)
        check_binary_defaults(table, places)
        check_scope_names(table, scopes)
        plans = association_plans(table, definition, infos, places)
        check_association_ivars(table, plans, places)
        model = ModelNaming.class_of(table)
        own_scopes = scopes
        scopes = no_scopes
        own_scopes.each { |sc| scopes << sc }
        delegated_scopes(plans, own_scopes).each { |sc| scopes << sc }
        encrypted = encrypted_columns(model, table, infos)
        names = Array.new(0) { "" }
        validations = no_validations
        infos.each do |info|
          next unless info.class_name == model

          names = info.condition_methods
          validations = last_of_each(info.custom_validations)
        end
        validated = ValidatedModel.new(table, model, plans, encrypted, scopes,
                                       dispatched_view_methods(table, plans, view_methods),
                                       names, validations, counter_columns_on(table, definition, infos))
        validated.assign_secure_tokens(secure_token_columns(model, table, infos))
        validated.assign_locking_column(locking_column_of(model, table, infos))
        validated.assign_nested(nested_of(model, plans, infos))
        validated.nested.each { |n| plans.each { |plan| plan.nested! if plan.declared && plan.name == n.name } }
        validated.assign_virtual_attributes(virtual_attributes(model, table, infos, plans, false),
                                            virtual_attributes(model, table, infos, plans, true))
        validated.assign_enums(enums_of(model, table, infos, plans, scopes, encrypted, validated.secure_tokens))
        attributes_api_of(model, table, infos, plans, validated)
        validated.assign_attachments(attachments_of(model, table, infos, plans, validated))
        validated.assign_rich_texts(rich_texts_of(model, table, infos, plans, validated))
        check_framework_keys(validated, table, definition, places)
        validated.assign_secure_passwords(secure_passwords_of(model, table, infos, plans),
                                          defined_methods_of(model, infos))
        validated.assign_attr_writers(own_writers(model, table, infos, plans, validated))
        validated.assign_predicates(predicate_columns(model, table, infos))
        infos.each do |info|
          next unless info.class_name == model

          check_validation_methods(model, info, plans, validated, infos)
          check_callbacks(info, infos[0, 0], validated, infos)
          validated.assign_callback_source(info.callback_source)
          validated.assign_model_base(info.model_base, info.inherits_rules?)
          check_hidden_methods(info, validated, infos)
        end
        validated
      end

      # The tables of Active Storage and Action Text a model with a String
      # key uses: their own rows are numbered, and record_id holds the key.
      def self.check_framework_keys(validated, table, definition, places)
        names = Array.new(0) { "" }
        unless validated.attachments.empty?
          names << "active_storage_attachments" << "active_storage_blobs" << "active_storage_variant_records"
        end
        names << "action_text_rich_texts" unless validated.rich_texts.empty?
        names.each do |name|
          own = definition.table(name)
          next if own.nil?

          if own.text_key?
            raise ArgumentError, "#{places.at(table.name, "")}the key of #{name} is a String, and CyberTrain numbers the rows of " \
                                 "that table; create it with integer ids (only its record_id takes type: :uuid)"
          end
          column = own.column("record_id")
          refuse_integer_key(places.at(name, "record_id"), own, column, table) unless column.nil?
        end
        nil
      end

      # The attachment lines of `class_name`'s model file (D166): each name
      # must be free (no column, association, enum or attribute of that
      # name, and not the name of a method the file defines), and on a
      # table with an `id` (the attachment row keeps the record's id).
      def self.attachments_of(class_name, table, infos, plans, validated)
        list = AttachmentInfo.none
        infos.each do |info|
          next unless info.class_name == class_name

          taken = owned_names(table)
          plans.each { |p| taken << p.name }
          validated.enums.each { |e| taken << e.enum_attr }
          validated.virtual_attributes.each { |v| taken << v }
          validated.attribute_decls.each { |a| taken << a.name }
          validated.attribute_aliases.each { |a| taken << a.alias_name }
          info.attachments.each do |a|
            macro = a.many ? "has_many_attached" : "has_one_attached"
            at = "#{info.place(a.line, a.name)}: #{macro} :#{a.name}"
            if taken.include?(a.name) || table.columns.any? { |c| c.name == a.name }
              raise ModelScan::Error, "#{at}: #{a.name} is already a column, association or attribute of #{class_name}"
            end
            if info.defined_methods.include?(a.name) || info.defined_methods.include?("#{a.name}=")
              raise ModelScan::Error, "#{at}: the model file defines #{a.name} itself; gen writes the reader and writer"
            end
            unless Ident.column?(a.name)
              raise ModelScan::Error, "#{at}: #{a.name} is not a name gen can write a method for"
            end
            list << a
          end
        end
        list
      end

      # The has_rich_text lines of `class_name`'s model file (D168), each
      # name free as an attachment's is (attachments_of), and not an
      # attachment's either.
      def self.rich_texts_of(class_name, table, infos, plans, validated)
        list = AttachmentInfo.none
        infos.each do |info|
          next unless info.class_name == class_name

          taken = owned_names(table)
          plans.each { |p| taken << p.name }
          validated.enums.each { |e| taken << e.enum_attr }
          validated.virtual_attributes.each { |v| taken << v }
          validated.attribute_decls.each { |a| taken << a.name }
          validated.attachments.each { |a| taken << a.name }
          info.rich_texts.each do |a|
            at = "#{info.place(a.line, a.name)}: has_rich_text :#{a.name}"
            if taken.include?(a.name) || table.columns.any? { |c| c.name == a.name }
              raise ModelScan::Error, "#{at}: #{a.name} is already a column, association, attachment or attribute " \
                                      "of #{class_name}"
            end
            if info.defined_methods.include?(a.name) || info.defined_methods.include?("#{a.name}=")
              raise ModelScan::Error, "#{at}: the model file defines #{a.name} itself; gen writes the reader and writer"
            end
            unless Ident.column?(a.name)
              raise ModelScan::Error, "#{at}: #{a.name} is not a name gen can write a method for"
            end
            list << a
          end
        end
        list
      end

      # The attributes API lines of `class_name`'s model file (D154), checked:
      # an `attribute` that is no column, a store key or an alias is a name no
      # column, association, enum, other attribute or framework method has; a
      # store is a json column; a normalized name is a column (not encrypted,
      # json or binary) or an attribute; an alias and an attr_readonly name one.
      # Each refusal is ModelScan::Error with the file and line.
      def self.attributes_api_of(class_name, table, infos, plans, validated)
        infos.each do |info|
          next unless info.class_name == class_name

          taken = owned_names(table)
          plans.each { |p| taken << p.name }
          validated.enums.each { |e| taken << e.enum_attr }
          validated.virtual_attributes.each { |v| taken << v }
          check_attribute_lines(info, table, taken, validated.encrypted_columns, AttributesScan::AttributeLines.new)
          validated.assign_attribute_lines(info.attribute_lines.for_table(table))
        end
        nil
      end

      # Checks those of one class. taken: the names it may not use; above:
      # what the classes above it declare (a subclass's file, D164).
      def self.check_attribute_lines(info, table, taken, encrypted, above)
        attributes = above.attribute_decls.map { |a| a.name }
        info.attribute_decls.each do |a|
          at = "#{info.place(a.line, a.name)}: attribute :#{a.name}"
          column = table.columns.find { |c| c.name == a.name }
          if column.nil?
            check_attribute_name(at, a.name, taken)
            taken << a.name
            attributes << a.name
          else
            check_column_attribute(at, a, column)
          end
        end
        info.store_accessors.each do |st|
          at = "#{info.place(st.line, st.store)}: store_accessor :#{st.store}"
          column = table.columns.find { |c| c.name == st.store }
          if column.nil? || column.type != :json
            raise ModelScan::Error, "#{at}: #{st.store} is not a json column of #{table.name}"
          end

          st.store_methods.each do |k|
            check_attribute_name("#{at}: :#{k}", k, taken)
            taken << k
          end
        end
        info.attribute_aliases.each do |a|
          at = "#{info.place(a.alias_line, a.alias_name)}: alias_attribute :#{a.alias_name}, :#{a.alias_target}"
          unless a.alias_target == "id" || a.alias_target == table.key_name || attributes.include?(a.alias_target) ||
                 table.columns.any? { |c| c.name == a.alias_target }
            raise ModelScan::Error, "#{at}: #{a.alias_target} is no attribute of #{info.class_name} (Rails refuses it too); " \
                                    "for a method write alias_method :#{a.alias_name}, :#{a.alias_target}"
          end

          check_attribute_name(at, a.alias_name, taken)
          taken << a.alias_name
        end
        check_normalizes(info, table, attributes, encrypted, above)
        info.attribute_lines.readonly_names.each_with_index do |name, k|
          next if attributes.include?(name) || table.columns.any? { |c| c.name == name }

          raise ModelScan::Error, "#{info.place(info.attribute_lines.readonly_lines[k], name)}: attr_readonly :#{name}: " \
                                  "#{name} is neither a column nor an attribute of #{info.class_name}"
        end
        nil
      end

      def self.check_normalizes(info, table, attributes, encrypted, above)
        info.normalizes.each do |n|
          n.names.each do |given|
            at = "#{info.place(n.line, given)}: normalizes :#{given}"
            name = info.attribute_lines.unaliased(given)
            same = (info.normalizes + above.normalizes).select do |o|
              o.names.any? { |other| info.attribute_lines.unaliased(other) == name }
            end
            if same.size > 1
              raise ModelScan::Error, "#{at}: #{name} is normalized twice"
            end
            next if attributes.include?(name)

            column = table.columns.find { |c| c.name == name }
            raise ModelScan::Error, "#{at}: #{name} is neither a column nor an attribute" if column.nil?
            if [:json, :binary].include?(column.type) || encrypted.include?(name)
              raise ModelScan::Error, "#{at}: a json, binary or encrypted column cannot be normalized"
            end
          end
        end
        nil
      end

      # The types of a column that an `attribute` line may name for it.
      COLUMN_TYPES = {
        string: %w[string text immutable_string], text: %w[string text immutable_string],
        integer: %w[integer big_integer], float: %w[float], decimal: %w[decimal], exact_decimal: %w[decimal],
        boolean: %w[boolean], date: %w[date], datetime: %w[datetime], json: %w[json], binary: %w[binary]
      }.freeze

      # An `attribute` line of a column: a default, with the column's type or
      # none.
      def self.check_column_attribute(at, attribute, column)
        given = attribute.given_type
        unless given == "" || COLUMN_TYPES.fetch(column.type, Array.new(0) { "" }).include?(given)
          raise ModelScan::Error, "#{at}: #{attribute.name} is a #{column.type} column, which gen reads as no other type " \
                                  "(#{given}): change it in db/schema.rb, or leave the type out"
        end
        if column.type == :json && attribute.default_text.match?(/\A(?:\[(?!\s*\]\.)|%[wi])/)
          raise ModelScan::Error, "#{at}: a json column holds a Hash here, and this default is a list; keep it under a " \
                                  "key: default: -> { { \"items\" => [] } }"
        end
        nil
      end

      def self.check_attribute_name(at, name, taken)
        if taken.include?(name) || Ident.reserved_column?(name) || !Ident.column?(name)
          raise ModelScan::Error, "#{at}: #{name} is taken (a column, an association, an enum, another attribute, " \
                                  "a Ruby keyword or a Cybertrain::Model method)"
        end
        nil
      end

      # The `enum` lines of `class_name`'s model file (docs/design.md D136),
      # checked against `table` and the model's other names: the column
      # exists, is integer for integer values and string or text for String
      # values, is neither encrypted nor a secure token; labels and values
      # are each unique; and no method an enum generates (EnumNames.of) is
      # a column, an association, a scope, a method the file defines,
      # another enum's method, a Ruby keyword or a framework name. Each
      # refusal is ModelScan::Error with the file and line.
      def self.enums_of(class_name, table, infos, plans, scopes, encrypted, tokens)
        out = ModelInfo.no_enums
        infos.each do |info|
          next unless info.class_name == class_name

          taken = owned_names(table)
          plans.each { |plan| taken << plan.name }
          scopes.each { |sc| taken << sc.name }
          info.enums.each do |e|
            check_enum_column(e, table, encrypted, tokens)
            check_enum_labels(e)
            own = Array.new(0) { "" }
            EnumNames.enum_names_of(e).each do |name|
              clash = ""
              clash = "another method this enum defines (two labels make it)" if own.include?(name)
              clash = "a column, an association or a scope" if taken.include?(name)
              clash = "a method #{info.file} defines" if info.defined_methods.include?(name)
              clash = "a Ruby keyword" if Ident.keyword?(name)
              clash = "a method of Cybertrain::Model" if Ident.reserved_column?(name) || Ident.shadowing_column?(name)
              clash = "a method of Cybertrain::Relation" if relation_name?(name)
              own << name
              next if clash == ""

              raise ModelScan::Error, "#{e.enum_at} would define #{name}, which is #{clash}; give the enum a prefix: " \
                                      "or a suffix:, or rename the other"
            end
            EnumNames.enum_names_of(e).each { |name| taken << name }
            out << e
          end
        end
        out
      end

      # Whether a relation has the scope `name` of an enum already. The
      # records' own `member?` and `one?` are free, as in Rails, and so is
      # `presence`: the label's scope then takes the place of the relation's.
      def self.relation_name?(name)
        return false if %w[one? presence].include?(name)
        return true if ModelScan::RESERVED_SCOPE_NAMES.include?(name)

        ModelScan::LIST_NAMES.include?(name) && !name.end_with?("?")
      end

      def self.check_enum_column(e, table, encrypted, tokens)
        type = :none
        table.columns.each { |c| type = c.type if c.name == e.enum_attr }
        raise ModelScan::Error, "#{e.enum_at} names no column of #{table.name}" if type == :none
        if e.enum_kind == :integer && type != :integer
          raise ModelScan::Error, "#{e.enum_at}: integer values go in an integer column (#{e.enum_attr} is #{type}); " \
                                  "for a #{type} column give each label its String: { draft: \"draft\" }"
        end
        if e.enum_kind == :string && type != :string && type != :text
          raise ModelScan::Error, "#{e.enum_at}: String values go in a string or text column (#{e.enum_attr} is #{type})"
        end
        if encrypted.include?(e.enum_attr)
          raise ModelScan::Error, "#{e.enum_at}: #{e.enum_attr} is encrypted (encrypts :#{e.enum_attr}); an enum cannot be"
        end
        if tokens.include?(e.enum_attr)
          raise ModelScan::Error, "#{e.enum_at}: #{e.enum_attr} is a has_secure_token column"
        end
        kept = ""
        table.columns.each { |c| kept = c.name if c.name.start_with?("#{e.enum_attr}__") }
        unless kept == ""
          raise ModelScan::Error, "#{e.enum_at}: #{table.name} has a column #{kept}; a name that starts " \
                                  "#{e.enum_attr}__ is kept for the enum's own state (#{e.enum_attr}__invalid)"
        end

        nil
      end

      def self.check_enum_labels(e)
        seen = Array.new(0) { "" }
        values = Array.new(0) { "" }
        e.enum_labels.each_with_index do |label, k|
          friendly = EnumInfo.enum_friendly(label)
          raise ModelScan::Error, "#{e.enum_at}: the label #{label.inspect} is given twice" if seen.include?(friendly)
          if friendly.delete("_") == ""
            raise ModelScan::Error, "#{e.enum_at}: the label #{label.inspect} makes no method name"
          end
          base = e.enum_method_base(label)
          first = base[0, 1]
          if first >= "0" && first <= "9"
            raise ModelScan::Error, "#{e.enum_at}: the label #{label.inspect} makes #{base}?, which starts with a " \
                                    "digit; give the enum a prefix:"
          end
          if base.include?("__")
            raise ModelScan::Error, "#{e.enum_at}: the label #{label.inspect} makes #{base}, and a name with __ is " \
                                    "kept for the enum's own helpers (#{e.enum_attr}__enum_value)"
          end
          if values.include?(e.enum_values[k])
            raise ModelScan::Error, "#{e.enum_at}: the value #{e.enum_values[k]} is given to two labels"
          end

          seen << friendly
          values << e.enum_values[k]
        end
        nil
      end

      # The `accepts_nested_attributes_for` associations of `class_name`
      # (D151), checked: each names a has_many or has_one of the model that
      # is neither through: nor polymorphic, else ModelScan::Error.
      def self.nested_of(class_name, plans, infos)
        out = Array.new(0) { NestedInfo.new("", false, false, false, 0) }
        infos.each do |info|
          next unless info.class_name == class_name

          info.nested.each do |n|
            at = "#{info.place(n.line, n.name)}: accepts_nested_attributes_for :#{n.name}"
            found = -1
            plans.each_with_index { |p, k| found = k if p.declared && p.name == n.name }
            raise ModelScan::Error, "#{at}: #{class_name} has no association #{n.name}" if found < 0

            plan = plans[found]
            if plan.kind == :belongs_to
              raise ModelScan::Error, "#{at}: nested attributes are supported for has_many and has_one only"
            end
            raise ModelScan::Error, "#{at}: a through: association cannot take nested attributes" if plan.through?
            if n.update_only && plan.kind == :has_many
              raise ModelScan::Error, "#{at}: update_only: is for a has_one"
            end

            out << n
          end
        end
        out
      end

      # The optimistic locking column of `class_name` (D147): the model
      # file's `self.locking_column = :name`, else `lock_version` when the
      # table has it, else "". The column must exist (when named) and be an
      # integer, else ModelScan::Error.
      def self.locking_column_of(class_name, table, infos)
        name = "lock_version"
        at = ""
        infos.each do |info|
          next unless info.class_name == class_name
          next if info.locking_column == ""

          name = info.locking_column
          return "" if name == ModelScan::NO_LOCKING

          at = "#{info.place(info.locking_line, name)}: self.locking_column = :#{name}"
        end
        type = :none
        table.columns.each { |c| type = c.type if c.name == name }
        if type == :none
          raise ModelScan::Error, "#{at} names no column of #{table.name}" unless at == ""

          return ""
        end
        unless type == :integer
          where = at == "" ? "#{table.name}.#{name}" : at
          raise ModelScan::Error, "#{where}: the optimistic locking column must be an integer column (#{name} is #{type})"
        end

        name
      end

      # The has_secure_password lines of `class_name`'s model file: each
      # needs its `<name>_digest` column, a string or a text, and the names
      # it makes must be free.
      def self.secure_passwords_of(class_name, table, infos, plans)
        out = SecurePasswordInfo.none
        infos.each do |info|
          next unless info.class_name == class_name

          info.secure_passwords.each do |s|
            at = "#{s.secure_file}:#{s.secure_line}: has_secure_password"
            digest = "#{s.secure_name}_digest"
            type = :none
            table.columns.each { |c| type = c.type if c.name == digest }
            unless type == :string || type == :text
              found = type == :none ? "#{table.name} has none" : "it is #{type}"
              raise ModelScan::Error, "#{at} needs a string column #{digest} (#{found})"
            end
            SecurePasswordEmitter.names(s).each do |name|
              if table.columns.any? { |c| c.name == name } || plans.any? { |plan| plan.name == name }
                raise ModelScan::Error, "#{at}: #{name} is already a column or an association of #{class_name}"
              end
            end
            out << s
          end
        end
        out
      end

      # The instance methods `class_name`'s model file defines, a writer as
      # `name=`.
      def self.defined_methods_of(class_name, infos)
        out = Array.new(0) { "" }
        infos.each do |info|
          next unless info.class_name == class_name

          # The scan lists a writer by its name alone, as it does a reader.
          info.defined_methods.each do |n|
            out << n unless info.attr_writers.include?(n) && !info.view_methods.include?(n)
          end
          info.attr_writers.each { |n| out << "#{n}=" }
        end
        out
      end

      # The writers `class_name`'s model file has for names that are no
      # column, association or other attribute gen writes: `update(nick:
      # "x")` calls them (assign_attributes).
      def self.own_writers(class_name, table, infos, plans, validated)
        taken = ["id"]
        table.columns.each do |c|
          taken << c.name
          taken << ModelNaming.reader_name(c.name)
        end
        plans.each { |plan| taken << plan.name }
        validated.virtual_attributes.each { |n| taken << n }
        validated.nested.each { |n| taken << "#{n.name}_attributes" }
        validated.attribute_decls.each { |a| taken << a.name }
        validated.store_accessors.each { |st| st.store_methods.each { |k| taken << k } }
        validated.attribute_aliases.each { |a| taken << a.alias_name }
        validated.attachments.each { |a| taken << a.name }
        validated.rich_texts.each { |a| taken << a.name }
        SecurePasswordEmitter.all_names(validated.secure_passwords).each { |n| taken << n }
        out = Array.new(0) { "" }
        infos.each do |info|
          next unless info.class_name == class_name

          info.attr_writers.each { |n| out << n unless taken.include?(n) }
        end
        out
      end

      # The columns `class_name`'s model file declares `has_secure_token`
      # on, checked against `table`: each must be one of its string or text
      # columns, else ModelScan::Error with the file and line.
      def self.secure_token_columns(class_name, table, infos)
        out = Array.new(0) { "" }
        infos.each do |info|
          next unless info.class_name == class_name

          info.secure_tokens.each_with_index do |name, i|
            at = "#{info.place(info.secure_token_lines[i], name)}: has_secure_token :#{name}"
            type = :none
            table.columns.each { |c| type = c.type if c.name == name }
            raise ModelScan::Error, "#{at} names no column of #{table.name}" if type == :none
            unless type == :string || type == :text
              raise ModelScan::Error, "#{at}: the token goes in a string or text column (#{name} is #{type})"
            end

            out << name
          end
        end
        out
      end

      # The virtual attributes of class_name's `confirmation:` /
      # `acceptance:` rules (ModelInfo#virtual_attributes) that are neither
      # a column nor an association: with defined false those gen writes an
      # attr_accessor for, with defined true those the model file defines a
      # reader for (`def password_confirmation`), read through it. A name
      # the generated class cannot host raises ModelScan::Error.
      def self.virtual_attributes(class_name, table, infos, plans, defined)
        out = Array.new(0) { "" }
        infos.each do |info|
          next unless info.class_name == class_name

          info.virtual_attributes.each_with_index do |name, i|
            next if name == "id" || SecurePasswordEmitter.all_names(info.secure_passwords).include?(name)
            next if table.columns.any? { |c| c.name == name || ModelNaming.reader_name(c.name) == name }
            next if plans.any? { |plan| plan.name == name }

            reason = Ident.unusable_reason(name)
            unless reason == ""
              raise ModelScan::Error, "#{info.place(info.virtual_lines[i], name)}: validates reads the attribute #{name}, " \
                                      "a name the framework uses (#{reason}): rename the attribute"
            end
            # A model method of that name must be its public reader without
            # parameters (view_methods): read_attribute calls it so.
            if info.defined_methods.include?(name) && !info.view_methods.include?(name)
              raise ModelScan::Error, "#{info.place(info.virtual_lines[i], name)}: validates reads the attribute #{name}, " \
                                      "and the model's `def #{name}` is private or takes parameters: make it a " \
                                      "public reader without parameters, or remove it"
            end
            out << name if info.defined_methods.include?(name) == defined
          end
        end
        out
      end

      # Raises ModelScan::Error for a `validates_with` class or a
      # `validates` key's validator (`email:` -> EmailValidator) that is
      # none of `known` (the classes of app/validators and app/models): the
      # generated call would not compile.
      def self.check_validator_classes(infos, known)
        infos.each do |info|
          info.custom_validations.each do |v|
            next unless v.kind == :with || v.kind == :rule
            next if known.include?(v.name)

            what = v.kind == :with ? "validates_with #{v.name}" : "validates: the rule needs #{v.name}"
            raise ModelScan::Error, "#{info.place(v.line, v.name)}: #{what}, which no file of app/validators or " \
                                    "app/models defines: define class #{v.name} < ActiveModel::" \
                                    "#{v.kind == :with ? "Validator" : "EachValidator"} in app/validators"
          end
        end
        nil
      end

      def self.no_plans
        Array.new(0) { AssociationPlan.new(:has_many, "", "", "", "", false, true, :none, true, false, "", false, []) }
      end

      def self.no_scopes
        Array.new(0) { ScopeInfo.new("", "", "", "", 0) }
      end

      def self.no_validations
        Array.new(0) { CustomValidationInfo.new("", "", "", "", "", 0) }
      end

      # The view methods ModelScan found for `class_name` (empty when its
      # app/models file is missing or defines none).
      def self.view_methods_for(class_name, infos)
        infos.each { |info| return info.view_methods if info.class_name == class_name }
        Array.new(0) { "" }
      end

      # info's scopes as its Relation runs them (ScopeScan.scopes_of).
      def self.scopes_of(info, class_methods, enums)
        out = no_scopes
        ScopeScan.scopes_of(info, class_methods, enums).each { |scope| out << scope }
        out
      rescue ArgumentError => e
        raise ModelScan::Error, e.message
      end

      # The scopes ModelScan found for `class_name` (empty when its
      # app/models file is missing or declares none).
      def self.scopes_for(class_name, infos)
        infos.each { |info| return scopes_of(info, info.class_methods, info.enums) if info.class_name == class_name }
        no_scopes
      end

      # The view methods call_view_method dispatches to: each once, without
      # those a column (either spelling) or an association reader answers.
      def self.dispatched_view_methods(table, plans, view_methods)
        taken = owned_names(table)
        plans.each { |plan| taken << plan.name }
        methods = Array.new(0) { "" }
        view_methods.each do |m|
          next if taken.include?(m) || methods.include?(m)

          methods << m
        end
        methods
      end

      # The columns `class_name`'s model file encrypts (`encrypts`), checked
      # against `table`: each must be one of its string or text columns,
      # else ModelScan::Error with the file and line. Empty when the file is
      # missing or declares none.
      def self.encrypted_columns(class_name, table, infos)
        out = Array.new(0) { "" }
        infos.each do |info|
          next unless info.class_name == class_name

          i = 0
          while i < info.encrypted.size
            name = info.encrypted[i]
            at = "#{info.place(info.encrypted_lines[i], name)}: encrypts :#{name}"
            type = :none
            table.columns.each { |c| type = c.type if c.name == name }
            raise ModelScan::Error, "#{at} names no column of #{table.name}" if type == :none
            unless type == :string || type == :text
              raise ModelScan::Error, "#{at}: only a string or text column can be encrypted (#{name} is #{type})"
            end

            out << name
            i += 1
          end
          j = 0
          while j < info.unique_columns.size
            name = info.unique_columns[j]
            if info.encrypted.include?(info.attribute_lines.unaliased(name))
              raise ModelScan::Error, "#{info.place(info.unique_lines[j], name)}: validates :#{name}, uniqueness: " \
                                      "#{name} is encrypted (encrypts :#{name}), and its stored payloads never " \
                                      "compare equal: uniqueness on an encrypted column is not supported"
            end
            j += 1
          end
        end
        out
      end

      # Each if: / unless: name of the `validates` lines and each name of a
      # `validate` line must be a method the model has -- a `def` in its
      # file, or one gen or the framework writes -- or this raises
      # ModelScan::Error with the file and line, rather than the generated
      # validation_condition? / run_own_rule__rule failing to compile.
      def self.check_validation_methods(model, info, plans, validated, infos)
        known = known_methods(info, validated)
        hidden = hidden_methods?(info)
        validated.assign_rule_calls(called_rules(info, validated))
        validated.rule_calls.each do |c|
          name = c.rule_method
          next if c.rule_use == :scopes || c.rule_use == :number || ValidatedRead::USES.include?(c.rule_use)
          next if known.include?(name) || hidden || generated_method?(name, validated)

          raise ModelScan::Error, "#{info.place(c.rule_line, name)}: the option :#{name} of a rule names no method of " \
                                  "#{model}: define it in " \
                                  "#{written_in(info.place(c.rule_line, name), info, infos)} (the rule asks it of each record)"
        end
        chain = [info]
        validated.assign_validated_reads(validated_reads(info, chain, validated, infos))
        shown = ValidatedRead.shown_names(info, chain, validated, validated.view_methods)
        validated.assign_shown(ValidatedRead.shown_method(shown, unnamed_methods?(info), false))
        i = 0
        while i < info.condition_methods.size
          name = info.condition_methods[i]
          at = "#{info.place(info.condition_lines[i], name)}: if: / unless: :#{name}"
          i += 1
          deferred = info.callback_source.source_deferred_conditions
          next if known.include?(name) || deferred.include?(name)

          refuse_withheld_predicate(at, name, chain, validated)
          without = method_missing_from(name, info, chain, validated, infos)
          next if without == ""

          if without == EVERY_SUBCLASS
            deferred << name
            next
          end

          below = without == model ? "" : " or in every subclass (#{without} has none)"
          raise ModelScan::Error, "#{at} names no method " \
                                  "of #{model}: define it in #{written_in(at, info, infos)}#{below} (the generated validation_condition? " \
                                  "calls it)#{predicate_hint(name, validated)}"
        end
        info.custom_validations.each do |v|
          if v.kind == :associated && plans.none? { |plan| plan.name == v.name }
            raise ModelScan::Error, "#{info.place(v.line, v.name)}: validates_associated :#{v.name} names no " \
                                    "association of #{model}: declare it with has_many, has_one or belongs_to"
          end
          ([v.name] + v.condition_if.split(" ") + v.condition_unless.split(" ")).each do |name|
            next if name == "" || known.include?(name)
            next if name == v.name && v.kind != :method

            what = name == v.name ? "validate :#{name}" : "validate :#{v.name}: if: / unless: :#{name}"
            refuse_withheld_predicate("#{info.place(v.line, v.name)}: #{what}", name, chain, validated)
            next if hidden || generated_method?(name, validated)

            raise ModelScan::Error, "#{info.place(v.line, v.name)}: #{what} names no method of #{model}: " \
                                    "define it in #{written_in(info.place(v.line, v.name), info, infos)} (the generated run_own_rule__rule calls it)"
          end
        end
        nil
      end

      # Raises ArgumentError (the generator exits non-zero) for a column the
      # generated class cannot host: not an ASCII Ruby method name
      # (Ident.column?: `[A-Za-z_][A-Za-z0-9_]*`), or one whose fallback
      # `<column>_column` another column already owns. A reserved name or a
      # keyword alone is not an error (reader_name renames it), and a column
      # named like another Object method (Ident::SHADOWING_COLUMN_NAMES,
      # `display`, `tap`) is accepted with a note in the generated file: an
      # existing schema must keep generating. `cybertrain generate scaffold`
      # is stricter (and wants snake_case): it refuses keywords, reserved and
      # shadowing names before it writes any file, since it invents them.
      def self.check_column_names(table, places)
        names = table.columns.map { |c| c.name }
        table.columns.each do |c|
          name = c.name
          unless Ident.column?(name)
            raise ArgumentError, "#{places.at(table.name, name)}table #{table.name}: column #{name.inspect} is not " \
                                 "a valid attribute name (a column name is an ASCII identifier: ASCII letters, digits and _, " \
                                 "not starting with a digit)"
          end
          check_framework_type(table, c, places)
          check_json_text_ivar(table, c, places)
          next unless ModelNaming.renamed?(name)

          fallback = ModelNaming.reader_name(name)
          # The fallback is `<column>_column`, which no RESERVED_COLUMN_NAMES
          # entry or keyword ends in, so the only way it is taken is by
          # another column of the table.
          if names.include?(fallback) && Ident.untyped_framework_name?(name)
            raise ArgumentError, "#{places.at(table.name, name)}table #{table.name}: column #{name.inspect} can be " \
                                 "neither #{name.inspect} nor #{fallback.inspect} (framework methods that answer " \
                                 "different types own the first: #{Ident.untyped_framework_methods(name)}; another " \
                                 "column of the table owns the second); rename a column"
          end
          if names.include?(fallback)
            raise ArgumentError, "#{places.at(table.name, name)}table #{table.name}: column #{name.inspect} can be " \
                                 "neither #{name.inspect} nor #{fallback.inspect} (a Ruby keyword or a Cybertrain::Model " \
                                 "or Object method owns the first, another column of the table owns the " \
                                 "second); rename a column"
          end
        end
        nil
      end

      # A json column keeps its unparsed text in `@<column>__json`
      # (ModelsEmitter.json_text_ivar, issue #358): a column whose ivar is
      # that one would overwrite it, so the schema is refused.
      def self.check_json_text_ivar(table, column, places)
        return nil unless column.type == :json

        iv = ModelNaming.ivar_name(column.name) + "__json"
        table.columns.each do |other|
          next unless ModelNaming.ivar_name(other.name) == iv

          raise ArgumentError, "#{places.at(table.name, other.name)}table #{table.name}: column " \
                               "#{other.name.inspect} is the ivar #{iv} the json column #{column.name.inspect} " \
                               "keeps its text in; rename the column"
        end
        nil
      end

      # Raises ArgumentError for a column named like a framework method with
      # one fixed return type (Ident::FRAMEWORK_METHOD_TYPES:
      # `request_id`, `release`) whose reader would answer another type: the
      # reader is a second method of that name, and one name answers one type
      # across the program (spikes/NOTES.md rules 10, 34), so the build would
      # stop in Spinel's output, far from the schema. A nullable String column
      # beside a String method is accepted (FRAMEWORK_METHOD_TYPES says why).
      # Refused rather than renamed: the reader keeps the column's name in
      # the application's code, and a rename would change what it calls.
      def self.check_framework_type(table, column, places)
        want = ModelNaming.framework_type(column.name)
        return nil if want == ""

        got = ModelNaming.reader_type(column)
        return nil if Ident.type_fits?(want, got)

        model = ModelNaming.class_of(table)
        method = Ident.framework_method(column.name)
        raise ArgumentError, "#{places.at(table.name, column.name)}table #{table.name}: column #{column.name.inspect} is " \
                             "#{column.type}, so model #{model}'s reader #{column.name} would answer #{got}, but the " \
                             "framework's #{method} answers #{want}, and a method name answers one type across the " \
                             "program (spikes/NOTES.md rules 10, 34); #{framework_type_advice(table, column.name)}"
      end

      # What check_framework_type's refusal tells to do: "rename the column",
      # or, when the column is the foreign key of a belongs_to that
      # association_plans derives from the schema (`t.references :request`
      # gives request_id with a foreign key to requests), how to rename the
      # reference: the column only exists for the association, whose name
      # follows the column's.
      def self.framework_type_advice(table, name)
        return "rename the column" unless name.end_with?("_id")

        table.foreign_keys.each do |fk|
          next unless fk.column == name

          stem = name[0, name.size - 3]
          to = fk.to_table.to_s
          return "it is the foreign key of the belongs_to #{stem} that gen derives from the foreign key to table " \
                 "#{to}, so rename the reference: in place of t.references :#{stem}, write t.integer " \
                 "\"source_#{name}\" and s.add_foreign_key \"#{table.name}\", \"#{to}\", column: \"source_#{name}\" " \
                 "(the belongs_to then reads as source_#{stem})"
        end
        "rename the column"
      end

      # A binary column's default would have to be bytes the model writes
      # into the ivar; initial_value has no literal for it and would fall
      # back to "", silently replacing the declared default (INSERT writes
      # every column, so the database's DEFAULT never applies).
      def self.check_binary_defaults(table, places)
        table.columns.each do |c|
          next unless c.type == :binary

          raw = c.default
          next if raw.nil? || raw.strip.upcase == "NULL"

          raise ArgumentError, "#{places.at(table.name, c.name)}table #{table.name}: column #{c.name.inspect} is a " \
                               "binary column with a default (#{raw}); a BLOB column takes no default, set the bytes in " \
                               "the model instead"
        end
        nil
      end

      # A scope named like a column (either spelling: reader_name) or `id`
      # raises ModelScan::Error, like the scan's own scope checks; Relation
      # method names were refused by ModelScan.scope_on already.
      def self.check_scope_names(table, scopes)
        scopes.each do |scope|
          name = scope.name
          clash = name == "id" || name == table.key_name ? name : ""
          table.columns.each { |c| clash = c.name if c.name == name || ModelNaming.reader_name(c.name) == name }
          next if clash == ""

          raise ModelScan::Error, "#{scope.file}:#{scope.line}: scope :#{name} clashes with the column #{clash} " \
                                  "of table #{table.name}; rename the scope"
        end
        nil
      end

      # The name of a foreign-key-derived association reader: `plain`, or
      # `fallback` when a column, another association or a reserved name
      # owns it (association_plans says why); only both names being owned is
      # an error.
      def self.association_name(table, plain, fallback, kind, taken, assoc_names, places)
        return plain unless owned?(plain, taken, assoc_names)

        if owned?(fallback, taken, assoc_names)
          raise ArgumentError, "#{places.at(table.name, "")}table #{table.name}: the #{kind} association can be " \
                               "neither #{plain.inspect} nor #{fallback.inspect} (a column, another association, a " \
                               "Cybertrain::Model method or a Ruby keyword owns each); rename a column"
        end
        fallback
      end

      def self.owned?(name, taken, assoc_names)
        taken.include?(name) || assoc_names.include?(name) || Ident.keyword?(name) || Ident.reserved_column?(name)
      end

      # A keyword is not a method of anything: say so instead of the
      # Model-method wording (the other cases keep their exact text).
      def self.association_note(kind, plain, name)
        if Ident.keyword?(plain)
          return "# #{kind} reads as #{name}: #{plain.inspect} is a Ruby keyword"
        end

        "# #{kind} reads as #{name}: #{plain.inspect} is a column, another association or a Cybertrain::Model method"
      end

      # Both spellings of every column, and `id`: names an association
      # reader cannot take (a reserved column's SQL name and its reader
      # differ, so an association cannot land on a renamed reader).
      def self.owned_names(table)
        taken = table.columns.map { |c| c.name }
        table.columns.each { |c| taken << ModelNaming.reader_name(c.name) }
        taken << "id"
        taken << table.key_name << ModelNaming.reader_name(table.key_name) if KeyEmitter.renamed?(table)
        taken
      end

      # The associations of `table`'s model, in reader order: the ones its
      # app/models file declares, in source order, then the ones
      # the schema's foreign keys give (D10) -- a belongs_to per foreign key
      # of this table, a has_many per foreign key pointing here -- except
      # those a declaration covers (same foreign key column: the declared
      # options and name win; a declared has_one suppresses the has_many).
      #
      # A derived reader's name must be free: not a column, not another
      # association, not a Ruby keyword, not a method of Cybertrain::Model
      # or Object that the framework calls (`errors`, `attributes`, `raise`,
      # ... -- Ident). When the plain name is owned, the reader takes the
      # fallback instead of being dropped or aborting the generator (which
      # would break an existing schema on upgrade): `<table>_as_<stem>` for a
      # has_many, `<stem>_as_<column>` for a belongs_to, and the generated
      # file carries a note. A declared name is the developer's choice, so an
      # owned one is an error (declared_plan).
      def self.association_plans(table, definition, infos, places)
        plans_of(table, definition, infos, places, true)
      end

      # association_plans, with the `through:` declarations resolved last
      # (they read the plans of this model and of the middle one) when
      # `resolve_through`; without it (the middle model's plans, read for
      # a source) they are left out, their names still reserved so the
      # other names come out the same.
      def self.plans_of(table, definition, infos, places, resolve_through)
        taken = owned_names(table)
        assoc_names = Array.new(0) { "" }
        plans = no_plans
        throughs = Array.new(0) { AssociationInfo.new("", :has_many, "", "", "", :none, false, false, 0) }
        associations_for(ModelNaming.class_of(table), infos).each do |a|
          if a.through_name != ""
            if owned?(a.name, taken, assoc_names)
              raise ModelScan::Error, "#{a.file}:#{a.line}: #{a.kind} :#{a.name}: the reader #{a.name} is taken (a " \
                                      "column, another association, a Cybertrain::Model method or a Ruby keyword); " \
                                      "rename the association and set source:"
            end
            assoc_names << a.name
            throughs << a
            next
          end
          plan = if a.kind == :has_and_belongs_to_many
                   habtm_plan(table, definition, infos, a, taken, assoc_names)
                 else
                   declared_plan(table, definition, infos, a, taken, assoc_names)
                 end
          assoc_names << plan.name
          plans << plan
        end

        # belongs_to: comments.post_id -> def post (posts.author_id next to an
        # `author` column -> def author_as_author_id)
        table.foreign_keys.each do |fk|
          col = fk.column
          column = table.column_or_key(col)
          next unless col.end_with?("_id") && !column.nil?
          next if declared_key?(plans, :belongs_to, table.name, column.name)

          plain = col[0, col.size - 3]
          name = association_name(table, plain, plain + "_as_" + col, "belongs_to (from #{col})", taken,
                                  assoc_names, places)
          assoc_names << name
          notes = Array.new(0) { "" }
          notes << association_note("belongs_to " + col, plain, name) if name != plain
          notes << ModelNaming.shadow_note("belongs_to reader", name) if Ident.shadowing_column?(name)
          plan = AssociationPlan.new(:belongs_to, name, ModelNaming.class_of_name(definition, fk.to_table), fk.to_table,
                                     column.name, column.null,
                                     column.type == :integer, :none, true, false, "", false, notes)
          plan.set_fk_text(column.type == :string || column.type == :text)
          key_schema_plan(plan, table, definition.table(fk.to_table), fk, places)
          take_schema_scope(plan, infos)
          plans << plan
        end

        # has_many: another table's foreign key pointing here -> def comments.
        # When that table points here through more than one column
        # (messages.sender_id and messages.recipient_id both -> users), each
        # gets its own name, `<table>_as_<column stem>` (def messages_as_sender,
        # def messages_as_recipient), so no key is dropped and the names do
        # not depend on declaration order; the same name is the fallback when
        # a column, a belongs_to reader or a Model method owns the plain one
        # (articles.comments TEXT next to comments.article_id -> def
        # comments_as_article).
        definition.tables.each do |other|
          next if other.name == table.name
          next if other.without_id? # no model to read (ModelNaming.modelled_tables)

          pointing = other.foreign_keys.select { |fk| fk.to_table == table.name }
          pointing.each do |fk|
            child = other.column_or_key(fk.column)
            next if declared_key?(plans, :has_many, other.name, child.nil? ? fk.column : child.name)

            as_stem = other.name + "_as_" + ModelNaming.column_stem(fk.column)
            # Two FKs: the plain name is already the `_as_<stem>` form, so the
            # fallback uses the whole column (messages_as_sender_id).
            plain = pointing.size > 1 ? as_stem : other.name
            fallback = pointing.size > 1 ? other.name + "_as_" + fk.column : as_stem
            name = association_name(table, plain, fallback, "has_many (#{other.name}.#{fk.column})", taken, assoc_names,
                                    places)
            assoc_names << name
            notes = Array.new(0) { "" }
            notes << association_note("has_many #{other.name}", plain, name) if name != plain
            notes << ModelNaming.shadow_note("has_many reader", name) if Ident.shadowing_column?(name)
            plan = AssociationPlan.new(:has_many, name, ModelNaming.class_of(other), other.name,
                                       child.nil? ? fk.column : child.name, false,
                                       true, :none, true, false, "", false, notes)
            key_schema_plan(plan, table, other, fk, places)
            take_schema_scope(plan, infos)
            plans << plan
          end
        end
        return plans unless resolve_through

        direct = no_plans
        plans.each { |plan| direct << plan }
        throughs.each { |a| plans << through_plan(definition, infos, places, table, a, direct, Array.new(0) { "" }) }
        plans
      end

      # The keys of an association that a foreign key of the schema gives:
      # the one it refers to, and each table's own.
      def self.key_schema_plan(plan, table, target, fk, places)
        parent = plan.kind == :belongs_to ? target : table
        child = plan.kind == :belongs_to ? table : target
        return nil if parent.nil? || child.nil?

        column = child.column_or_key(fk.column)
        to = parent.column_or_key(fk.to_key)
        unless to.nil? || to.name == "id"
          plan.set_primary_key(to.name, to.null, to.type == :integer)
          plan.set_fk_integer(column.type == :integer) unless column.nil?
        end
        plan.set_keys(table, target)
        return nil if column.nil? || to.nil? || to.name != "id"

        refuse_integer_key(places.at(child.name, column.name), child, column, parent)
        plan.set_fk_integer(false) if parent.text_key?
        nil
      end

      # A foreign key of Integers holds no String key.
      def self.refuse_integer_key(at, child, column, parent)
        return nil unless parent.text_key? && column.type == :integer

        raise ArgumentError, "#{at}#{child.name}.#{column.name} is an integer, and the key of #{parent.name} is a " \
                             "String; make it a column of the same type (t.references ..., type: " \
                             "#{parent.uuid_key? ? ":uuid" : ":string"})"
      end

      # A `has_many :x, through: :via, source: :y` (docs/design.md D93),
      # resolved against this model's associations (`via`) and the middle
      # model's (the source: `source:`, else the singular or the plural of
      # `x`), either of which may be a through itself. `direct` are this
      # model's plans without the throughs, `seen` the throughs that led
      # here. The plan is a has_many over the source's model, with no
      # foreign key of its own (declared_key? never matches it); its path
      # says how to read it.
      def self.through_plan(definition, infos, places, table, a, direct, seen)
        at = "#{a.file}:#{a.line}: #{a.kind} :#{a.name}: "
        model = ModelNaming.class_of(table)
        way = seen + ["#{model}##{a.name}"]
        if seen.include?(way.last)
          raise ModelScan::Error, at + "it goes through itself (#{way.join(", ")}); name another association in " \
                                       "through: or source:"
        end
        found = association_named(definition, infos, places, table, [a.through_name], direct, way)
        raise ModelScan::Error, at + "through: :#{a.through_name} is not an association of this model" if found.empty?

        via = found[0]
        if via.polymorphic?
          raise ModelScan::Error, at + "through: :#{a.through_name} is a polymorphic belongs_to, whose records are of " \
                                       "several models; go through an association of each"
        end
        middle = table_for_model(definition, via.model)
        if middle.nil?
          raise ModelScan::Error, at + "through: :#{a.through_name} reads #{via.model}, which is not a model"
        end

        candidates = Array.new(0) { "" }
        if a.source_name != ""
          candidates << a.source_name
        else
          candidates << Inflector.singularize(a.name)
          candidates << a.name unless candidates.include?(a.name)
        end
        found = association_named(definition, infos, places, middle, candidates,
                                  plans_of(middle, definition, infos, places, false), way)
        if found.empty?
          raise ModelScan::Error, at + "#{via.model} has no association #{candidates.join(" or ")} to read; set source:"
        end

        source = found[0]
        target_model = source.model
        target_table = source.target_table
        if source.polymorphic?
          if a.source_type == ""
            raise ModelScan::Error, at + "the source #{via.model}##{source.name} is a polymorphic association; name the " \
                                         "model to read with source_type:"
          end
          target = table_for_model(definition, a.source_type.delete_prefix("::"))
          raise ModelScan::Error, at + "source_type: #{a.source_type} is not a model" if target.nil?

          target_model = ModelNaming.class_of(target)
          target_table = target.name
        elsif a.source_type != ""
          raise ModelScan::Error, at + "source_type: the source #{via.model}##{source.name} is not polymorphic; remove it"
        end
        if a.class_name != "" && declared_class(a, model, definition) != target_model
          raise ModelScan::Error, at + "class_name: the source #{via.model}##{source.name} is a #{target_model}; " \
                                       "remove class_name: or set source:"
        end
        # The default_scope of the target comes with the source's step.
        steps = steps_of(via)
        steps_of(source).each do |step|
          if step.step_scope?(true)
            raise ModelScan::Error, at + "the scope of the source #{via.model}##{source.name} takes the #{via.model} it " \
                                         "is read from, and a through has only the #{model}; name a source without one"
          end
          steps << step
        end
        if a.source_type != ""
          steps.pop
          steps << source_type_step(source, target_model, target_table)
        end
        steps.last.step_scopes << through_scope(a, target_model, target_table, table) if a.scoped__assoc?
        path = ThroughPath.new(model, [via, source], steps)
        path.give_keys(table, definition)
        path.name_tables(a.name)
        notes = Array.new(0) { "" }
        notes << "# has_many :#{a.name}, through: :#{via.name}, source: :#{source.name} (#{via.model}##{source.name})"
        notes << ModelNaming.shadow_note("has_many reader", a.name) if Ident.shadowing_column?(a.name)
        plan = AssociationPlan.new(:has_many, a.name, target_model, target_table, "", false, true, a.dependent,
                                   true, false, "", true, notes)
        plan.set_through_path(path)
        plan.set_keys(table, definition.table(target_table))
        plan.singular! if a.kind == :has_one
        plan.set_declaration(a)
        plan.set_scope_method(scope_method_of(a, table))
        plan
      end

      # The join tables that a has_and_belongs_to_many writes.
      def self.habtm_tables(validated)
        out = Array.new(0) { "" }
        validated.each do |model|
          model.plans.each { |plan| out << plan.through_path.steps[0].step_table if plan.through_path.habtm? }
        end
        out
      end

      # A has_and_belongs_to_many: a has_many through the join table, which
      # needs no model; its rows are written without one.
      def self.habtm_plan(table, definition, infos, a, taken, assoc_names)
        at = "#{a.file}:#{a.line}: has_and_belongs_to_many :#{a.name}: "
        model = ModelNaming.class_of(table)
        if owned?(a.name, taken, assoc_names)
          raise ModelScan::Error, at + "the reader #{a.name} is taken (a column, another association, a " \
                                       "Cybertrain::Model method or a Ruby keyword); rename the association and set " \
                                       "class_name:"
        end
        target_model = declared_class(a, model, definition)
        target = table_for_model(definition, target_model)
        if target.nil?
          hint = a.class_name == "" ? "; set class_name:" : ""
          raise ModelScan::Error, at + "no table for the model #{target_model}#{hint}"
        end
        name = a.join_table == "" ? join_table_name(table.name, target.name) : a.join_table
        join = definition.tables.find { |t| t.name == name }
        if join.nil?
          raise ModelScan::Error, at + "no table #{name} in db/schema.rb: create it with t.references and id: false, or " \
                                       "set join_table:"
        end
        key = a.foreign_key == "" ? Inflector.singularize(table.name) + "_id" : a.foreign_key
        other = a.association_foreign_key
        if other == ""
          of_class = Inflector.underscore(target_model.split("::").last.to_s)
          other = (a.class_name == "" ? Inflector.singularize(a.name) : of_class) + "_id"
        end
        own_column = join_column(at, join, key, "foreign_key:")
        other_column = join_column(at, join, other, "association_foreign_key:")
        if key == other
          raise ModelScan::Error, at + "both keys are #{name}.#{key}; set association_foreign_key: to the column of the " \
                                       "other #{target_model}"
        end

        take_default_scope(a, target_model, infos)
        first = ThroughStep.new(name, "", name)
        first.set_step_key(key, own_column.type == :integer)
        last = ThroughStep.new(a.name, target_model, target.name)
        last.step_parent!
        last.set_step_from(other, other_column.null, other_column.type == :integer)
        last.step_scopes << through_scope(a, target_model, target.name, table) if a.scoped__assoc?
        path = ThroughPath.new(model, no_plans, [first, last])
        path.give_keys(table, definition)
        path.name_tables(a.name)
        ["created_at", "updated_at"].each { |column| path.stamps << column unless join.column(column).nil? }
        notes = Array.new(0) { "" }
        notes << "# has_and_belongs_to_many :#{a.name} (#{name}.#{key} and #{name}.#{other})"
        shadows = Ident.shadowing_column?(a.name)
        notes << ModelNaming.shadow_note("has_and_belongs_to_many reader", a.name) if shadows
        plan = AssociationPlan.new(:has_many, a.name, target_model, target.name, "", false, true, :none, true, false,
                                   "", true, notes)
        plan.set_through_path(path)
        plan.set_keys(table, target)
        plan.set_declaration(a)
        plan.set_scope_method(scope_method_of(a, table))
        plan
      end

      def self.join_column(at, join, name, option)
        column = join.column(name)
        return column unless column.nil?

        raise ModelScan::Error, at + "table #{join.name} has no column #{name}; set #{option}"
      end

      # Rails' name of the join table of two: both in order, a common
      # beginning (`music_artists` and `music_records`) once.
      def self.join_table_name(one, other)
        first, second = [one, other].sort
        at = first.rindex("_")
        head = at.nil? ? "" : first[0, at + 1].to_s
        while head != ""
          return "#{first}_#{second[head.size, second.size]}" if second.start_with?(head) && second.size > head.size

          at = head.size < 2 ? nil : head[0, head.size - 1].to_s.rindex("_")
          head = at.nil? ? "" : head[0, at + 1].to_s
        end
        "#{first}_#{second}"
      end

      # The plan of the first of `names` that is an association of the table's
      # model, in an Array, empty for none: one of `direct`, its plans
      # without the throughs, or a through.
      def self.association_named(definition, infos, places, table, names, direct, way)
        names.each do |name|
          direct.each { |plan| return [plan] if plan.name == name }
          associations_for(ModelNaming.class_of(table), infos).each do |a|
            next unless a.through_name != "" && a.name == name

            return [through_plan(definition, infos, places, table, a, direct, way)]
          end
        end
        no_plans
      end

      # The steps of a through that go by this association.
      def self.steps_of(plan)
        return plan.through_path.steps.map { |step| step.step_copy } if plan.through?

        step = ThroughStep.new(plan.name, plan.model, plan.target_table)
        if plan.kind == :belongs_to
          step.step_parent!
          step.set_step_key(plan.primary_key, plan.pk_integer)
          step.set_step_from(plan.foreign_key, plan.fk_null, plan.fk_integer)
        else
          step.set_step_key(plan.foreign_key, plan.fk_integer)
          step.set_step_from(plan.primary_key, plan.pk_null, plan.pk_integer)
          step.key_types << [plan.type_column, plan.type_value] if plan.type_value != ""
        end
        if plan.scoped__assoc?
          step.step_scopes << ThroughScope.new(plan.model, plan.target_table, plan.scope_method,
                                               plan.owner_scoped__assoc?)
        end
        [step]
      end

      # The step from a polymorphic belongs_to to the model of `source_type:`.
      def self.source_type_step(source, model, table)
        step = ThroughStep.new(source.name, model, table)
        step.step_parent!
        step.set_step_from(source.foreign_key, source.fk_null, source.fk_integer)
        step.from_types << [source.type_column, model]
        step
      end

      def self.through_scope(a, model, table, owner)
        ThroughScope.new(model, table, scope_method_of(a, owner), a.owner_scoped__assoc?)
      end

      # Whether a declared association already covers the foreign key `col`:
      # a belongs_to on this table's column, or (kind :has_many) a has_many
      # or has_one whose children live in `table_name`.
      def self.declared_key?(plans, kind, table_name, col)
        plans.each do |plan|
          next unless plan.declared && plan.foreign_key == col

          if kind == :belongs_to
            return true if plan.kind == :belongs_to
          elsif plan.kind != :belongs_to && plan.target_table == table_name
            return true
          end
        end
        false
      end

      # The AssociationInfos ModelScan found for `class_name` (empty when its
      # app/models file is missing or declares none).
      def self.associations_for(class_name, infos)
        infos.each { |info| return info.associations if info.class_name == class_name }
        Array.new(0) { AssociationInfo.new("", :has_many, "", "", "", :none, false, false, 0) }
      end

      # The table whose generated model is `class_name`, or nil.
      def self.table_for_model(definition, class_name)
        definition.tables.each { |t| return t if !t.without_id? && ModelNaming.class_of(t) == class_name }
        nil
      end

      # The model a declaration of `owner` names: its class_name, else has_many
      # `comments` -> Comment, has_one / belongs_to `author` -> Author; looked
      # up as Rails' compute_type does, in the owner, then in the modules and
      # classes around it: Account's `has_many :imports` is Account::Import
      # when there is one, else Import.
      def self.declared_class(a, owner, definition)
        name = a.class_name
        if name == ""
          many = a.kind == :has_many || a.kind == :has_and_belongs_to_many
          name = many ? ModelNaming.model_class_name(a.name) : Inflector.camelize(a.name)
        end
        ModelNaming.class_seen_from(definition, owner, name)
      end

      # The foreign key column a declaration uses: its foreign_key, else
      # belongs_to `author` -> author_id (on this table), has_many / has_one
      # -> that of the association `inverse_of:` names, or `<singular of
      # this table>_id` (on the children's table).
      def self.declared_key(a, table, infos, definition)
        return a.foreign_key if a.foreign_key != ""
        return a.as_name + "_id" if a.as_name != ""
        if a.kind != :belongs_to && a.inverse_use == :named
          associations_for(declared_class(a, ModelNaming.class_of(table), definition), infos).each do |back|
            return back.foreign_key if back.name == a.inverse_of && back.foreign_key != ""
          end
          return a.inverse_of + "_id"
        end

        a.kind == :belongs_to ? a.name + "_id" : Inflector.singularize(table.name) + "_id"
      end

      # The counter column of `belongs_to :post, counter_cache: true` on
      # `child`: `<has_many name>_count` on the parent, from the parent's
      # declared has_many over the same foreign key, else `<child table>_count`
      # (posts.comments_count).
      def self.counter_column(child, fk, parent, infos, definition)
        owner = ModelNaming.class_of(parent)
        associations_for(owner, infos).each do |h|
          next unless h.kind == :has_many && h.through_name == "" && !h.own_scope__assoc? &&
            declared_class(h, owner, definition) == ModelNaming.class_of(child)
          return h.name + "_count" if declared_key(h, parent, infos, definition) == fk
        end
        child.name + "_count"
      end

      # A declared association, resolved against the schema; raises
      # ModelScan::Error with the declaration's file and line when its model
      # or foreign key column does not exist, its reader name is owned
      # (owned?), `dependent: :nullify` names a NOT NULL key, or
      # `counter_cache` names a missing counter column.
      def self.declared_plan(table, definition, infos, a, taken, assoc_names)
        return polymorphic_plan(table, definition, infos, a, taken, assoc_names) if a.polymorphic

        at = "#{a.file}:#{a.line}: #{a.kind} :#{a.name}: "
        cls = declared_class(a, ModelNaming.class_of(table), definition)
        target = table_for_model(definition, cls)
        if target.nil?
          raise ModelScan::Error, at + "#{cls} is not a model (no table of db/schema.rb generates it); set class_name:"
        end

        fk = declared_key(a, table, infos, definition)
        owner = a.kind == :belongs_to ? table : target
        column = owner.column_or_key(fk)
        if column.nil?
          if a.inverse_use == :named && a.foreign_key == ""
            raise ModelScan::Error, at + "inverse_of: #{cls} has no association #{a.inverse_of} with a column " \
                                         "#{owner.name}.#{fk}; set foreign_key:"
          end
          fix = a.as_name == "" ? "set foreign_key:" : "t.references :#{a.as_name}, polymorphic: true creates it"
          raise ModelScan::Error, at + "no column #{owner.name}.#{fk} for its foreign key; #{fix}"
        end

        if owned?(a.name, taken, assoc_names)
          raise ModelScan::Error, at + "the reader #{a.name} is taken (a column, another association, a " \
                                       "Cybertrain::Model method or a Ruby keyword); rename the association and set " \
                                       "class_name: and foreign_key:"
        end
        if a.dependent == :nullify && !column.null
          raise ModelScan::Error, at + "dependent: :nullify needs #{owner.name}.#{fk} to be nullable"
        end

        counter = ""
        if a.counter_cache
          counter = counter_column(table, fk, target, infos, definition)
          counted = target.column(counter)
          if counted.nil? || counted.type != :integer
            raise ModelScan::Error, at + "counter_cache: needs the integer column #{target.name}.#{counter}"
          end
        end
        take_default_scope(a, cls, infos)
        notes = Array.new(0) { "" }
        notes << ModelNaming.shadow_note("#{a.kind} reader", a.name) if Ident.shadowing_column?(a.name)
        parent = a.kind == :belongs_to ? target : table
        refuse_integer_key(at, owner, column, parent) if a.primary_key == "" || a.primary_key == parent.key_name
        plan = AssociationPlan.new(a.kind, a.name, cls, target.name, column.name, column.null,
                                   column.type == :integer, a.dependent,
                                   a.optional, a.counter_cache, counter, true, notes)
        if a.touch != "" && a.touch != "true" && target.column(a.touch).nil?
          raise ModelScan::Error, at + "touch: :#{a.touch} names no column of #{target.name}"
        end
        plan.set_touch(a.touch)
        plan.set_fk_text(column.type == :string || column.type == :text)
        plan.set_declaration(a)
        plan.set_scope_method(scope_method_of(a, table))
        assign_primary_key(plan, a, at, parent)
        plan.set_keys(table, target)
        return plan if a.as_name == ""

        # `as: :commentable`: the children's commentable_type holds this
        # model's class name (D94).
        type_column = polymorphic_type_column(at, target, a.as_name, a.foreign_type)
        if a.dependent == :nullify && type_column.null == false
          raise ModelScan::Error, at + "dependent: :nullify needs #{target.name}.#{type_column.name} to be nullable"
        end
        plan.polymorphic!(type_column.name, type_column.null, ModelNaming.class_of(table),
                          Array.new(0) { "" }, Array.new(0) { "" })
        plan
      end

      # `latest_of_post__assoc`, of the has_many :latest of `table`'s model.
      # It is called on what the default_scope of the other model answers,
      # where that has one; an association without a scope of its own takes
      # that alone.
      def self.scope_method_of(a, table)
        return "" unless a.scoped__assoc?
        return DEFAULT_SCOPE if a.default_scoped__assoc? && !a.own_scope__assoc?

        name = "#{a.name}_of_#{Inflector.singularize(table.name)}__assoc"
        a.default_scoped__assoc? ? "#{DEFAULT_SCOPE}.#{name}" : name
      end

      DEFAULT_SCOPE = ScopeScan::DEFAULT_SCOPE

      # The default_scope of the model that an association without a line of
      # its own leads to.
      def self.take_schema_scope(plan, infos)
        return nil unless default_scope?(plan.model, infos)

        plan.declaration.default_scope__assoc!
        plan.set_scope_method(DEFAULT_SCOPE)
        nil
      end

      # Marks the association of a model with a default_scope.
      def self.take_default_scope(a, model, infos)
        a.default_scope__assoc! if default_scope?(model, infos)
        nil
      end

      # Whether the model has one, or the model an STI subclass inherits from.
      def self.default_scope?(model, infos)
        info = infos.find { |each| each.class_name == model }
        return false if info.nil?
        return true if info.scopes.any? { |scope| scope.name == DEFAULT_SCOPE }

        info.superclass != model && default_scope?(info.superclass, infos)
      end

      # The `primary_key:` of a line, a column of `table`.
      def self.assign_primary_key(plan, a, at, table)
        return nil if a.primary_key == "" || a.primary_key == "id" || a.primary_key == table.key_name

        column = table.column(a.primary_key)
        raise ModelScan::Error, at + "primary_key: no column #{table.name}.#{a.primary_key}" if column.nil?
        unless [:integer, :string, :text].include?(column.type)
          raise ModelScan::Error, at + "primary_key: #{table.name}.#{a.primary_key} is a #{column.type}; it takes an " \
                                       "integer, string or text column"
        end
        if a.counter_cache
          raise ModelScan::Error, at + "counter_cache: is not supported with primary_key:; count in an after_create " \
                                       "and an after_destroy"
        end
        plan.set_primary_key(column.name, column.null, column.type == :integer)
        nil
      end

      # `table`'s type column, `<name>_type` or the one `foreign_type:`
      # gives, a string or text; raises ModelScan::Error (prefixed with
      # `at`) otherwise.
      def self.polymorphic_type_column(at, table, name, given = "")
        wanted = given == "" ? name + "_type" : given
        column = table.column(wanted)
        if column.nil? || (column.type != :string && column.type != :text)
          raise ModelScan::Error, at + "no string column #{table.name}.#{wanted} for the class name " \
                                       "(t.references :#{name}, polymorphic: true creates it)"
        end
        column
      end

      # A declared `belongs_to :x, polymorphic: true` (D94): the columns
      # x_type and x_id on `table` (or foreign_type: and foreign_key:), and the parent models every scanned
      # model file names with `has_many` / `has_one ..., as: :x` towards
      # this model, in scan order. The reader can answer only those (its
      # `case` over the type column is what Spinel types it by), so a
      # declaration that no model answers stops the generator.
      def self.polymorphic_plan(table, definition, infos, a, taken, assoc_names)
        at = "#{a.file}:#{a.line}: belongs_to :#{a.name}: "
        key = declared_key(a, table, infos, definition)
        id_column = table.column_or_key(key)
        raise ModelScan::Error, at + "no column #{table.name}.#{key} for its key " \
                                     "(t.references :#{a.name}, polymorphic: true creates it)" if id_column.nil?

        type_column = polymorphic_type_column(at, table, a.name, a.foreign_type)
        if owned?(a.name, taken, assoc_names)
          raise ModelScan::Error, at + "the reader #{a.name} is taken (a column, another association, a " \
                                       "Cybertrain::Model method or a Ruby keyword); rename the association"
        end
        model = ModelNaming.class_of(table)
        targets = Array.new(0) { "" }
        target_tables = Array.new(0) { "" }
        # delegated_type (D164): the models its types: lists.
        a.delegated_types.each do |t|
          parent = table_for_model(definition, t)
          if parent.nil?
            raise ModelScan::Error, "#{a.file}:#{a.line}: delegated_type :#{a.name}: types: #{t} is no model " \
                                    "of a table in db/schema.rb"
          end
          targets << t unless targets.include?(t)
          target_tables << parent.name if targets.size > target_tables.size
        end
        infos.each do |info|
          next unless a.delegated_types.empty?

          parent = table_for_model(definition, info.class_name)
          next if parent.nil?

          info.associations.each do |h|
            next unless h.kind != :belongs_to && h.as_name == a.name &&
              declared_class(h, info.class_name, definition) == model
            next if targets.include?(info.class_name)

            targets << info.class_name
            target_tables << parent.name
          end
        end
        if targets.empty?
          raise ModelScan::Error, at + "no model declares has_many or has_one ..., as: :#{a.name} for #{model}; " \
                                       "the reader answers the models that do"
        end
        target_tables.each do |name|
          parent = definition.table(name)
          refuse_integer_key(at, table, id_column, parent) unless parent.nil?
        end
        notes = Array.new(0) { "" }
        notes << ModelNaming.shadow_note("belongs_to reader", a.name) if Ident.shadowing_column?(a.name)
        plan = AssociationPlan.new(:belongs_to, a.name, "", "", id_column.name, id_column.null,
                                   id_column.type == :integer, a.dependent, a.optional, false, "", true, notes)
        plan.polymorphic!(type_column.name, type_column.null, "", targets, target_tables)
        plan.set_default_targets(targets.select { |t| default_scope?(t, infos) })
        plan.set_keys(table, nil)
        plan.set_declaration(a)
        unless a.delegated_types.empty?
          plan.delegated!
          a.delegated_types.each do |t|
            one = delegated_singular(t)
            [one, one + "?", one + "_id", a.name + "_name"].each do |m|
              next unless owned?(m, taken, assoc_names)

              raise ModelScan::Error, at.sub("belongs_to", "delegated_type") + "the method #{m} it defines is " \
                                      "taken (a column, an association or a Cybertrain::Model method)"
            end
          end
        end
        plan
      end

      # The ivars an association keeps its cache in (`includes` fills
      # them; docs/design.md D47): has_many `@<name>_preloaded` (nil or an Array),
      # belongs_to `@<name>_loaded` / `_loaded_key` / `_record` (plus
      # `@<foreign key>_was` under counter_cache), has_one `@<name>_loaded` /
      # `_record`.
      def self.cache_ivars(plan)
        n = "@" + plan.name
        return [n + "_preloaded"] if plan.kind == :has_many
        return [n + "_loaded", n + "_record"] if plan.kind == :has_one

        list = [n + "_loaded", n + "_loaded_key", n + "_record"]
        list << n + "_loaded_type" if plan.polymorphic?
        if plan.counter_cache
          list << plan.key_ivar + "_was"
          list << "@counter_cache_found"
        end
        list
      end

      # A column whose ivar is one an association caches in would be
      # overwritten by it: ArgumentError.
      def self.check_association_ivars(table, plans, places)
        plans.each do |plan|
          cache_ivars(plan).each do |iv|
            table.columns.each do |c|
              next unless ModelNaming.ivar_name(c.name) == iv

              raise ArgumentError, "#{places.at(table.name, c.name)}table #{table.name}: column #{c.name.inspect} " \
                                   "is the ivar #{iv} the #{plan.name} association caches in; rename the column"
            end
          end
        end
        nil
      end

      # The columns of `table` that another model's `belongs_to ...,
      # counter_cache: true` counts in (posts.comments_count), from every
      # scanned declaration; errors in those declarations are left to that
      # model's own file.
      def self.counter_columns_on(table, definition, infos)
        out = Array.new(0) { "" }
        model = ModelNaming.class_of(table)
        infos.each do |info|
          info.associations.each do |a|
            next unless a.kind == :belongs_to && a.counter_cache &&
              declared_class(a, info.class_name, definition) == model

            # Looked up last: it reads every table's name.
            child = table_for_model(definition, info.class_name)
            next if child.nil?

            name = counter_column(child, declared_key(a, child, infos, definition), table, infos, definition)
            out << name unless table.column(name).nil? || out.include?(name)
          end
        end
        out
      end
    end
  end
end
