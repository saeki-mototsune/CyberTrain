require "cybertrain/schema"
require "cybertrain/generator/inflector"
require "cybertrain/ident"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_naming"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/model_callback_emitter"
require "cybertrain/generator/association_emitter"
require "cybertrain/generator/association_handle_emitter"
require "cybertrain/generator/dialect"
require "cybertrain/generator/enum_emitter"
require "cybertrain/generator/attachment_emitter"
require "cybertrain/generator/rich_text_emitter"
require "cybertrain/generator/dirty_emitter"
require "cybertrain/generator/key_emitter"
require "cybertrain/generator/nested_emitter"
require "cybertrain/generator/collection_emitter"
require "cybertrain/generator/attributes_emitter"
require "cybertrain/generator/validated_read"
require "cybertrain/generator/super_emitter"

module Cybertrain
  module Gen
    # Emits gen/models/<model>.rb for each table of db/schema.rb: a typed
    # `<Model>Relation` and a `<Model> < Cybertrain::Model` whose ivars,
    # casts, finders and associations are spelled out as plain Ruby, because
    # Spinel cannot define methods at runtime. test/model.rb hand-writes
    # this exact shape and is its executable specification.
    #
    # It emits from a ValidatedModel (emit_validated) and refuses nothing:
    # every check of the declarations and of the schema is
    # ModelValidation's, the stage before this one (docs/design.md D69).
    # The entry points that take a schema and scanned files (outputs,
    # emit_model, emit) validate first, without the schema's text, so their
    # diagnostics about a table carry no db/schema.rb line; Gen::Runner
    # runs the two stages itself and has it.
    module ModelsEmitter
      # The names a generated model spells: ModelNaming's.
      def self.model_class_name(table) = ModelNaming.model_class_name(table)
      def self.class_of(table) = ModelNaming.class_of(table)
      def self.file_name(table) = ModelNaming.file_name(table)
      def self.modelled_tables(definition) = ModelNaming.modelled_tables(definition)
      def self.reader_name(column_name) = ModelNaming.reader_name(column_name)
      def self.renamed?(column_name) = ModelNaming.renamed?(column_name)
      def self.ivar_name(column_name) = ModelNaming.ivar_name(column_name)
      def self.shadow_note(what, name) = ModelNaming.shadow_note(what, name)

      # { "gen/models/post.rb" => source, ... } for every modelled table, by
      # table name. `dialect` is the adapter's spelling (Dialect.for; SQLite's
      # when left out), used for the SQL the models carry.
      def self.outputs(definition, infos, dialect = Dialect.for("sqlite"))
        outputs_for(ModelValidation.validate_all(definition, infos, SchemaPlaces.absent), dialect)
      end

      # The same, from the models ModelValidation.validate_all answered.
      def self.outputs_for(validated, dialect = Dialect.for("sqlite"))
        out = { "" => "" }
        out.delete("")
        validated.each { |v| out["gen/models/" + file_name(v.source_table)] = emit_validated(v, dialect) }
        out
      end

      # emit_model without any app/models declarations: the associations
      # come from the schema's foreign keys alone.
      def self.emit(table, definition, view_methods, scopes)
        emit_model(table, definition, view_methods, scopes,
                   Array.new(0) { ModelInfo.empty("", "", Array.new(0) { "" }) })
      end

      # The gen/models file of `table`. `infos` are every scanned model file:
      # this model's declared associations, and the parent's has_many name a
      # counter_cache column is named after, come from them.
      def self.emit_model(table, definition, view_methods, scopes, infos)
        emit_validated(ModelValidation.validate_one(table, definition, view_methods, scopes, infos))
      end

      # The gen/models file of a validated model.
      def self.emit_validated(validated, dialect = Dialect.for("sqlite"))
        table = validated.source_table
        model = validated.model
        scopes = validated.scopes
        plans = validated.plans
        encrypted = validated.encrypted_columns
        enums = validated.enums
        methods = validated.view_methods.dup
        EnumEmitter.enum_view_methods(enums).each { |m| methods << m unless methods.include?(m) }
        validated.virtual_attributes.each { |m| methods << m unless methods.include?(m) }
        validated.attribute_lines.attribute_names__lines.each do |m|
          methods << m unless methods.include?(m)
        end
        AttachmentEmitter.view_names(validated.attachments).each { |m| methods << m unless methods.include?(m) }
        RichTextEmitter.view_names(validated.rich_texts).each { |m| methods << m unless methods.include?(m) }
        SecurePasswordEmitter.all_names(validated.secure_passwords).each { |m| methods << m unless methods.include?(m) }
        # Each part builds and returns its own String: a String argument
        # appended to inside the callee does not reliably update the
        # caller's copy under Spinel (`<<` may reallocate the buffer).
        src = +"# Generated by `spin run gen` from db/schema.rb. Do not edit.\n"
        src << AttachmentEmitter.require_line(validated.attachments)
        src << RichTextEmitter.require_line(validated.rich_texts)
        src << "require \"cybertrain/exact_decimal\"\n" unless exact_columns(table).empty?
        src << emit_relation(model, table, scopes + validated.association_scopes, plans, encrypted, enums,
                             validated.locking_column, validated.normalizes, validated.attachments, Array.new(0) { "" },
                             validated.attribute_aliases, validated.callback_source.declares_event?(:initialize),
                             validated.listed?)
        src << "\n"
        # Without what the model's file wrote: a name there is Ruby's to read.
        hidden = validated.hidden_models
        own = +""
        own << emit_model_head(model, table, plans, encrypted, enums, validated.virtual_attributes,
                               validated.virtual_readers, validated.nested, validated)
        own << emit_persistence(model, table, scopes, encrypted, enums, !validated.normalizes.empty?)
        own << emit_dispatch(table, plans, methods, validated.counter_columns, dialect,
                             AttachmentEmitter.many_names(validated.attachments),
                             AttachmentEmitter.reset_lines(validated.attachments))
        # Those only the STI subclasses define are in their tables.
        conditions = validated.condition_methods - validated.callback_source.source_deferred_conditions
        rules = emit_validations(model, table, conditions, validated.custom_validations, encrypted,
                                 enums, plans, validated.secure_passwords)
        unless validated.attribute_aliases.empty?
          head = "    rel = #{model}Relation.new(\"#{table.name}\")\n"
          rules = rules.sub(head, "#{head}    attr = rel.column_name__alias(attr.to_s).to_sym\n")
        end
        own << rules
        src << ModelNaming.from_top(own, hidden)
        src << RuleEmitter.methods(validated.rule_calls)
        src << ValidatedRead.methods(validated.validated_reads, validated, validated.callback_source.source_methods)
        src << validated.shown_source
        src << ModelNaming.from_top(emit_unique_in_scopes(model, table, encrypted, validated.rule_calls, plans), hidden)
        src << emit_secure_tokens(validated.secure_tokens)
        src << SecurePasswordEmitter.methods(model, validated.secure_passwords, validated.secure_defined,
                                             nullable_digests(table, validated.secure_passwords))
        src << AttachmentEmitter.methods(validated.attachments)
        src << RichTextEmitter.methods(validated.rich_texts)
        src << emit_locking(validated.locking_column)
        src << ModelNaming.from_top(NestedEmitter.methods(model, validated.nested, plans), hidden)
        src << ModelNaming.from_top(CollectionEmitter.methods(table, plans), hidden)
        handles = AssociationHandleEmitter.methods(plans, validated.handled_names)
        handles += AssociationHandleEmitter.list_writers(plans, validated.handled_names)
        src << ModelNaming.from_top(handles, hidden)
        src << AttributesEmitter.methods(model, table, validated.attribute_lines)
        src << AttributesEmitter.alias_methods(model, table, enums, validated.attribute_lines,
                                               AttributesScan::AttributeLines.new, dirty_taken_names(table, plans),
                                               validated.number_attributes)
        callbacks = validated.callback_source
        src << ModelCallbackEmitter.methods(table, callbacks, Array.new(0) { ModelCallbackSource.new })
        src << ModelCallbackEmitter.loaded_hook if ModelValidation.loads_callbacks?(callbacks)
        src << ModelCallbackEmitter.dup_hook if callbacks.declares_event?(:initialize)
        src << emit_predicates(validated, src)
        keys = emit_custom_validation_keys(validated.custom_validations)
        src << "\n" << keys unless keys == ""
        src << "end\n"
        src = SuperEmitter.apply(src, validated)
        validated.sti_subclasses.each { |sub| src << emit_sti_subclass(validated, sub) }
        src
      end

      # `published?` of a boolean column, and `title?` of one the model file
      # names (ModelValidation.predicate_columns), as Rails' attribute
      # queries. A name the class has already (made: its source so far) is
      # that method's.
      def self.emit_predicates(validated, made)
        src = +""
        validated.predicates.each do |c|
          reader = ModelNaming.reader_name(c.name)
          next if made.include?("  def #{reader}? ") || made.include?("  def #{reader}?\n")

          src << "\n" if src.empty?
          src << "  def #{reader}? = #{predicate_of(c, reader, !enum_named(validated.enums, c.name).nil?)}\n"
        end
        src
      end

      # Rails' query_attribute: a number that is not zero, a text that is not
      # blank, anything else that is there.
      def self.predicate_of(column, reader, enum)
        return "!#{reader}.to_s.strip.empty?" if enum

        case column.type
        when :boolean then "#{reader} == true"
        when :string, :text then "!#{reader}.to_s.strip.empty?"
        when :integer, :float, :decimal, :exact_decimal
          column.null ? "!#{reader}.nil? && #{reader} != 0" : "#{reader} != 0"
        else "!#{reader}.nil?"
        end
      end

      # Whether each secure password's digest column takes NULL.
      def self.nullable_digests(table, passwords)
        passwords.map { |s| table.columns.any? { |c| c.name == "#{s.secure_name}_digest" && c.null } }
      end

      # The table's exact_decimal columns (docs/design.md D187).
      def self.exact_columns(table) = table.columns.select { |c| c.type == :exact_decimal }

      # What such a column adds to the Relation: BigDecimal readers, and its
      # scale in the registry the conditions read.
      def self.emit_exact_relation(table)
        exact = exact_columns(table)
        return "" if exact.empty?

        src = +"  include Cybertrain::ExactDecimal::Readers\n"
        exact.each do |c|
          src << "  Cybertrain::Relation.exact_decimal_column(\"#{table.name}\", \"#{c.name}\", #{c.scale})\n"
        end
        src << "\n"
        src
      end

      # The `case` from_row opens with when the model has STI subclasses
      # (D164): a row whose `type` names one is read as that class.
      def self.emit_sti_dispatch(subs)
        return "" if subs.empty?

        src = +"    case row[\"type\"]\n"
        subs.each { |sub| src << "    when \"#{sub.name}\" then return #{sub.name}.from_row(row)\n" }
        src << "    end\n"
        src
      end

      # The from_row of a table model with STI subclasses, in place of
      # Cybertrain::TypedRecord's: it opens with their dispatch (D222). ""
      # without subclasses.
      def self.emit_sti_from_row(model, subs)
        return "" if subs.empty?

        src = +"  def self.from_row(row)\n"
        src << emit_sti_dispatch(subs)
        src << "    rec = #{model}.new(Cybertrain::Model::NO_ATTRIBUTES)\n"
        src << "    rec.load_row(row)\n"
        src << "    rec\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # An STI subclass (D164), after its parent in the table model's file:
      # its Relation (the table's, answering its records, with its scopes),
      # then the class, with create, create! and from_row written out
      # (Cybertrain::TypedRecord::ClassMethods says why). Its queries match
      # its own `type` and its descendants'; a new record starts with its
      # `type`; callbacks run for every class in `chain`
      # (Model#model_names__sti).
      def self.emit_sti_subclass(validated, sub)
        table = validated.source_table
        name = sub.name
        src = +"\n"
        normalizes = sub.sti_lines_above.normalizes + sub.sti_lines.normalizes
        src << emit_relation(name, table, sub.scopes, validated.plans, validated.encrypted_columns, validated.enums,
                             validated.locking_column, normalizes,
                             validated.attachments, sub.chain,
                             sub.sti_lines_above.attribute_aliases + sub.sti_lines.attribute_aliases,
                             sub.sti_initializes?, validated.listed?)
        src << "\n"
        src << "class #{name} < #{sub.parent}\n"
        src << "  extend Cybertrain::RelationDelegation\n"
        src << "  extend Cybertrain::ExactDecimal::Delegation\n" unless exact_columns(table).empty?
        src << "\n"
        src << "  def model_name = \"#{name}\"\n"
        src << "  def model_names__sti = [#{sub.chain.map { |n| "\"#{n}\"" }.join(", ")}]\n"
        src << "\n"
        src << "  def initialize(attrs = {})\n"
        src << "    super(Cybertrain::Model::NO_ATTRIBUTES)\n"
        src << "    @type = \"#{name}\"\n"
        src << AttributesEmitter.ivars(name, sub.sti_lines.attribute_decls, sub.sti_lines.normalizes)
        unless sub.sti_lines.column_defaults.empty? && sub.sti_lines_above.column_defaults.empty?
          src << AttributesEmitter::DEFAULTS_LINE
        end
        src << default_scope_line(name, table, sub.scopes)
        src << "    assign_attributes(attrs) unless attrs.empty?\n"
        src << ModelCallbackEmitter.initialize_line if sub.sti_initializes?
        src << "  end\n"
        src << "\n"
        src << "  def self.from_row(row)\n"
        below = StiSubclass.none
        validated.sti_subclasses.each { |other| below << other if other.chain.include?(name) && other.name != name }
        src << emit_sti_dispatch(below)
        src << "    rec = #{name}.new(Cybertrain::Model::NO_ATTRIBUTES)\n"
        src << "    rec.load_row(row)\n"
        src << "    rec\n"
        src << "  end\n"
        src << "\n"
        types = sub.type_names.map { |n| "\"#{n}\"" }.join(", ")
        whole = "#{name}Relation.new(\"#{table.name}\").where(type: [#{types}])"
        src << "  def self.all = #{whole}#{default_scope_call(sub.scopes)}\n"
        src << "  def self.unscoped__sti = #{whole}\n" if default_scoped?(sub.scopes)
        sub.scopes.each { |scope| src << scope_class_method(scope) }
        src << EnumEmitter.enum_class_methods(name, validated.enums)
        src << "\n"
        src << "  def self.create(attrs = {})\n"
        src << "    rec = #{name}.new(attrs)\n"
        src << "    rec.save\n"
        src << "    rec\n"
        src << "  end\n"
        src << "\n"
        src << "  def self.create!(attrs = {})\n"
        src << "    rec = #{name}.new(attrs)\n"
        src << "    rec.save!\n"
        src << "    rec\n"
        src << "  end\n"
        src << "\n"
        src << emit_sti_bulk_writes(sub.chain[0], name, table, validated.enums, !normalizes.empty?).chomp
        unless sub.view_methods.empty?
          src << "\n"
          src << "  def call_view_method(name)\n"
          src << "    case name\n"
          sub.view_methods.each { |m| src << "    when :#{m} then self.#{m}\n" }
          src << "    else super(name)\n"
          src << "    end\n"
          src << "  end\n"
          src << "\n"
          src << "  def attribute_or_method?(name)\n"
          src << "    case name\n"
          src << "    when #{sub.view_methods.map { |m| ":" + m }.join(", ")} then true\n"
          src << "    else super(name)\n"
          src << "    end\n"
          src << "  end\n"
        end
        src << AttributesEmitter.sti_read(sub.sti_lines)
        arms = AttributesEmitter.sti_write_arms(name, table, sub.sti_lines, validated.number_attributes)
        unless sub.sti_writers.empty? && arms == ""
          src << "\n"
          src << "  def write_attribute(name, value)\n"
          src << "    case name\n"
          sub.sti_writers.each { |n| src << "    when :#{n} then self.#{n} = value\n" }
          src << arms
          src << "    else super(name, value)\n"
          src << "    end\n"
          src << "    nil\n"
          src << "  end\n"
        end
        src << AttributesEmitter.sti_writers(table, validated.enums, sub.sti_lines)
        src << AttributesEmitter.sti_start_copy(sub.sti_lines.attribute_decls)
        src << AttributesEmitter.methods(name, table, sub.sti_lines, sub.sti_lines_above, sub.parent)
        src << AttributesEmitter.alias_methods(name, table, validated.enums, sub.sti_lines, sub.sti_lines_above,
                                               dirty_taken_names(table, validated.plans), validated.number_attributes)
        src << emit_sti_conditions(sub)
        src << emit_own_rules(sub.sti_validations, Array.new(0) { "" }, validated.plans, SecurePasswordInfo.none, name)
        src << RuleEmitter.methods(sub.sti_rule_calls)
        src << ValidatedRead.methods(sub.sti_validated_reads, validated, sub.sti_callbacks.source_methods)
        src << sub.sti_shown
        keys = emit_custom_validation_keys(sub.sti_validations)
        src << "\n#{keys}" unless keys == ""
        src << ModelCallbackEmitter.methods(table, sub.sti_callbacks, sub.sti_callbacks_above)
        src << ModelCallbackEmitter.loaded_hook if sub.sti_loads?
        src << ModelCallbackEmitter.dup_hook if sub.sti_dups?
        src << "end\n"
        src
      end

      # A subclass's part of validation_condition?: the if: and unless:
      # methods of its own `validates` lines, and those that its parent's
      # name and leave to the subclasses.
      def self.emit_sti_conditions(sub)
        names = sub.sti_conditions.dup
        sub.sti_callbacks_above.each do |above|
          above.source_deferred_conditions.each do |n|
            names << n if sub.sti_callbacks.source_methods.include?(n) && !names.include?(n)
          end
        end
        return "" if names.empty?

        src = +"\n"
        src << "  def validation_condition?(name)\n"
        src << "    case name\n"
        names.each { |n| src << "    when :#{n} then self.#{n} ? true : false\n" }
        src << "    else super\n"
        src << "    end\n"
        src << "  end\n"
        src
      end

      # The optimistic locking column (D147): the class answers it and
      # locking_enabled?, the record's saves and destroys check it. ""
      # without one.
      def self.emit_locking(name)
        return "" if name == ""

        "\n  def self.locking_column = \"#{name}\"\n  def self.locking_enabled? = true\n" \
          "  def locking_column__lock = \"#{name}\"\n"
      end

      # `regenerate_<column>` for each `has_secure_token` column (Rails'
      # name), through Model#regenerate_secure_token. "" without any.
      def self.emit_secure_tokens(names)
        return "" if names.empty?

        src = +"\n"
        names.each { |name| src << "  def regenerate_#{name} = regenerate_secure_token(:#{name})\n" }
        src
      end

      # The validation hooks Cybertrain::Model stubs (docs/design.md D48):
      # unique_value_taken? for every model, then validation_condition? (a
      # `case` over the if: / unless: names of the model file's `validates`
      # lines) and run_own_rule__rule (its `validate` lines) when the
      # file has any. Each name is a method the model has
      # (ModelValidation.check_validation_methods).
      def self.emit_validations(model, table, names, validations, encrypted, enums = ModelInfo.no_enums,
                                plans = ModelValidation.no_plans, passwords = SecurePasswordInfo.none)
        src = +"\n"
        src << emit_unique_value_taken(model, table, encrypted)
        src << emit_validation_condition(names, "app/models/#{file_name(table)}")
        validated = Array.new(0) { "" }
        enums.each { |e| validated << e.enum_attr if e.enum_validate }
        src << emit_own_rules(validations, validated, plans, passwords)
        enums.each { |e| src << EnumEmitter.enum_validation_method(e) if e.enum_validate }
        src
      end

      # `unique_in_scopes__rule?`, the same for a `scope:` of several columns:
      # written only for a model that has one.
      def self.emit_unique_in_scopes(model, table, encrypted, calls, plans)
        return "" if calls.none? { |c| c.rule_use == :scopes }

        src = emit_unique_value_taken(model, table, encrypted)
        src = src.sub("unique_value_taken?(attr, value, scope_attr, scope_value, ",
                      "unique_in_scopes__rule?(attr, value, scopes, ")
        # An association's record, which where takes for its key.
        joined = calls.any? { |c| c.rule_use == :within && plans.any? { |plan| plan.name == c.rule_method } }
        read = joined ? "scope_value__rule(name)" : "read_attribute(name)"
        "\n#{src.sub("rel = rel.where({ scope_attr => scope_value }) unless scope_attr.nil?",
                     "scopes.each { |name| rel = rel.where({ name => #{read} }) }")}"
      end

      # `unique_value_taken?(attr, value, scope_attr, scope_value,
      # exclude_id, case_sensitive)`, what a `uniqueness:` rule asks: whether
      # another row holds `value` in `attr` (in the same `scope_attr` value
      # when one is given). Built through the Relation (`where`, `where_sql`
      # with the value bound, `where.not`, `exists?`); `case_sensitive:
      # false` compares LOWER() of both sides, the column quoted by
      # Relation.checked_column; a nil value is `IS NULL` either way, as in
      # Rails. exclude_id is the record's own id (0 for a
      # new record, which no row has).
      def self.emit_unique_value_taken(model, table, encrypted)
        src = +""
        src << "  def unique_value_taken?(attr, value, scope_attr, scope_value, exclude_id, case_sensitive)\n"
        src << "    rel = #{model}Relation.new(\"#{table.name}\")\n"
        # The generator refuses `uniqueness` on an encrypted column; this
        # covers a validation it cannot see (and the LOWER() branch, which
        # does not go through where's check).
        unless encrypted.empty?
          src << "    if rel.encrypted_column?(attr.to_s)\n"
          src << "      raise ArgumentError, \"uniqueness on an encrypted column (\#{attr}) is not supported\"\n"
          src << "    end\n"
        end
        # An exact_decimal has no letter case, and its cells are counts.
        exact = exact_columns(table).empty? ? "" : " || rel.exact_scale(attr.to_s) >= 0"
        src << "    if case_sensitive || value.nil?#{exact}\n"
        src << "      rel = rel.where({ attr => value })\n"
        src << "    else\n"
        src << "      column = Cybertrain::Relation.checked_column(\"uniqueness\", attr)\n"
        src << "      rel = rel.where_sql(\"LOWER(\#{column}) = LOWER(?)\", [value])\n"
        src << "    end\n"
        src << "    rel = rel.where({ scope_attr => scope_value }) unless scope_attr.nil?\n"
        src << "    rel = rel.where.not(id: exclude_id) unless exclude_id == #{table.text_key? ? "\"\"" : "0"}\n"
        src << "    rel.exists?\n"
        src << "  end\n"
        src
      end

      # `validation_condition?(name)`: the truthiness of the named method as
      # a Boolean, for every model. A name the scan did not collect (an
      # if: / unless: spelling it cannot read) raises ArgumentError at the
      # first validation instead of letting the rule run or skip silently;
      # a model whose file names none raises for any name. The raise keeps
      # the one Boolean return type (NOTES rule 34).
      def self.emit_validation_condition(names, file)
        message = "validation_condition?: \#{name} is not an if:/unless: name #{file} declares " \
                  "(write if: :\#{name} on the validates line)"
        src = +"\n"
        src << "  def validation_condition?(name)\n"
        if names.empty?
          src << "    raise ArgumentError, \"#{message}\" unless name.nil?\n"
          src << "    false\n"
        else
          src << "    case name\n"
          names.each { |n| src << "    when :#{n} then self.#{n} ? true : false\n" }
          src << "    else raise ArgumentError, \"#{message}\"\n"
          src << "    end\n"
        end
        src << "  end\n"
        src
      end

      # `run_own_rule__rule(owner, key, context)`: a `when` for each rule of
      # the application's, by the key its line has at run time
      # (Validated.validate and the others), with the calls behind their on:,
      # if: and unless:. "" without any: the stub stays. `enums` are the
      # attributes of the enums with `validate:`, `passwords` the
      # has_secure_password calls by their names. `owner`: the class, for one
      # whose superclass has rules of its own (an STI subclass, a form object
      # under another).
      def self.emit_own_rules(validations, enums = Array.new(0) { "" }, plans = ModelValidation.no_plans,
                              passwords = SecurePasswordInfo.none, owner = "")
        keys = Array.new(0) { "" }
        bodies = Array.new(0) { "" }
        enums.each do |name|
          keys << "enum #{name}"
          bodies << "      #{name}__enum_validate\n"
        end
        passwords.each do |info|
          next unless info.secure_validations

          keys << "password #{info.secure_name}"
          bodies << "      #{SecurePasswordEmitter.validation_line(info)}\n"
        end
        validations.each do |v|
          key = own_rule_key(v)
          at = keys.index(key)
          if at.nil?
            keys << key
            bodies << own_rule_call(v, plans)
          else
            bodies[at] = bodies[at] + own_rule_call(v, plans)
          end
        end
        return "" if keys.empty?

        src = +"\n"
        src << "  def run_own_rule__rule(owner, key, context)\n"
        src << "    return super unless owner == \"#{owner}\"\n\n" unless owner == ""
        src << "    case key\n"
        keys.each_with_index { |key, k| src << "    when \"#{key}\"\n" << bodies[k] }
        src << "    else super\n"
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n"
        src
      end

      # What the line of v puts among the rules at run time.
      def self.own_rule_key(v)
        case v.kind
        when :with then "with #{v.name.split("::").last}"
        when :associated then "associated #{v.name}"
        when :rule
          attrs = v.options[/\Aattributes: \[([^\]]*)\]/, 1].to_s.split(",").map { |a| a.strip.delete_prefix(":") }
          "rule #{rule_option(v.name)} #{attrs.join(",")}"
        else v.name
        end
      end

      # The statement of a rule, with the conditions of its line.
      def self.own_rule_call(v, plans)
        checks = Array.new(0) { "" }
        if v.on != ""
          only = v.on.split(" ").reject { |name| name.start_with?("!") }
          contexts = only.map { |name| "context == :#{name}" }
          checks << (contexts.size == 1 ? contexts[0] : "(#{contexts.join(" || ")})") unless contexts.empty?
          (v.on.split(" ") - only).each { |name| checks << "context != :#{name.delete_prefix("!")}" }
        end
        v.condition_if.split(" ").each { |name| checks << "self.#{name}" }
        v.condition_unless.split(" ").each { |name| checks << "!self.#{name}" }
        call = own_rule_statement(v, plans)
        return "      #{call}\n" if checks.empty?
        return "      #{call} if #{checks.join(" && ")}\n" unless v.kind == :associated

        "      if #{checks.join(" && ")}\n        #{call}\n      end\n"
      end

      # The statement of one entry: the
      # `validate` method; a validator class built with the line's options
      # (D145: Spinel cannot look a class up by name, so gen names it);
      # for validates_associated, the association's records' valid?.
      def self.own_rule_statement(v, plans)
        case v.kind
        when :with, :rule then "#{v.name}.new({#{v.options == "" ? "" : " #{v.options} "}}).validate(self)"
        when :associated
          many = false
          plans.each { |plan| many = plan.kind == :has_many && !plan.singular? if plan.name == v.name }
          if many
            "add_associated_error(:#{v.name}) if self.#{v.name}.to_a" \
              ".map { |r| r.valid?(associated_context__rule(context)) }.include?(false)"
          else
            "add_associated_error(:#{v.name}) if !self.#{v.name}.nil? && " \
              "!self.#{v.name}.valid?(associated_context__rule(context))"
          end
        else "self.#{v.name}"
        end
      end

      # `custom_validation_keys :email`: the `validates` keys of the model
      # file that name its validators, so Model.validates takes them. ""
      # without any.
      def self.emit_custom_validation_keys(validations)
        keys = Array.new(0) { "" }
        validations.each do |v|
          next unless v.kind == :rule

          key = rule_option(v.name)
          keys << key unless keys.include?(key)
        end
        return "" if keys.empty?

        "  custom_validation_keys #{keys.map { |k| ":#{k}" }.join(", ")}\n"
      end

      # `email` of EmailValidator.
      def self.rule_option(name)
        base = name.delete_suffix("Validator")
        key = +""
        i = 0
        while i < base.size
          ch = base[i, 1]
          key << "_" if i > 0 && ch >= "A" && ch <= "Z"
          key << ch.downcase
          i += 1
        end
        key
      end

      # The `when` keys of read_attribute / write_attribute for a column: its
      # SQL name, plus the reader's name when reader_name renamed it (the
      # query API takes the SQL name only: see reader_name). The
      # interpreter resolves `post.hash_column` through read_attribute and
      # knows no other way to the column, so without the second key a renamed
      # column would be unreachable from a template under its Ruby name. A
      # multi-value `when` is plain Ruby the interpreter already uses
      # (`when :size, :length`). A column that is not renamed keeps its single
      # key, so the committed models do not change.
      def self.attribute_keys(column_name)
        key = ":" + column_name
        reader_name(column_name) == column_name ? key : key + ", :" + reader_name(column_name)
      end

      # `def recent = (order(created_at: :desc))`: the scope's parameters and
      # body; the body runs with the relation as receiver. The parentheses
      # keep a body holding `;`, `and` or `or` inside the endless method. A
      # body that may answer nil gives the relation's copy, which `page` may
      # change, and one with a `return` is a method of its own for that.
      def self.scope_relation_method(scope)
        params = scope.params == "" ? "" : "(#{scope.params})"
        body = scope.body == "self" ? "dup" : scope.body
        return "  def #{scope.name}#{params} = (#{body})\n" unless scope.scope_optional?
        return "  def #{scope.name}#{params} = ((#{scope.body}) || dup)\n" unless scope.scope_returns?

        inner = "#{scope.name.delete_suffix("?").delete_suffix("!")}__scope"
        args = scope.scope_args == "" ? "" : "(#{scope.scope_args})"
        "  def #{inner}#{params} = (#{scope.body})\n" \
          "  def #{scope.name}#{params} = #{inner}#{args} || dup\n"
      end

      # `def self.min_views(n) = all.min_views(n)`: the parameters, and what
      # passes them on.
      def self.scope_class_method(scope)
        return "  def self.default_scoped__sql? = true\n" if scope.name == ScopeScan::DEFAULT_SCOPE
        return "  def self.#{scope.name} = all.#{scope.name}\n" if scope.params == ""

        "  def self.#{scope.name}(#{scope.params}) = all.#{scope.name}(#{scope.scope_args})\n"
      end

      def self.default_scoped?(scopes) = scopes.any? { |scope| scope.name == ScopeScan::DEFAULT_SCOPE }

      # `.default__scope`, which `all` ends with in a model that has one.
      def self.default_scope_call(scopes) = default_scoped?(scopes) ? ".#{ScopeScan::DEFAULT_SCOPE}" : ""

      # The line of `initialize` that gives a new record what the
      # default_scope's conditions say, as in Rails.
      def self.default_scope_line(model, table, scopes)
        return "" unless default_scoped?(scopes)

        "    assign_attributes(#{model}Relation.new(\"#{table.name}\")#{default_scope_call(scopes)}.equalities__rewrite) " \
          "unless attrs.equal?(Cybertrain::Model::NO_ATTRIBUTES)\n"
      end

      def self.emit_relation(model, table, scopes, plans, encrypted, enums = ModelInfo.no_enums, locking = "",
                             normalizes = AttributesScan.no_normalizes, attachments = AttachmentInfo.none,
                             chain = Array.new(0) { "" }, aliases = AttributesScan.no_aliases, initializes = false,
                             listed = false)
        src = +""
        src << "class #{model}Relation < Cybertrain::Relation\n"
        src << emit_typed_relation_hooks(model, chain, initializes && plans.any? { |plan| plan.inverse_read? },
                                         listed, KeyEmitter.relation_include(table),
                                         default_scoped?(scopes))
        src << emit_exact_relation(table)
        # The records `preloaded` keeps (includes, docs/design.md D47), seeded
        # with the model's type (NOTES rule 9).
        src << "  def initialize(table)\n"
        src << "    super(table)\n"
        src << "    @preloaded = Array.new(0) { #{model}.new }\n"
        src << "  end\n"
        src << KeyEmitter.relation_hooks(table)
        src << AttributesEmitter.relation_hook(model, normalizes, aliases, table.key_name)
        src << "\n"
        src << emit_column_types(table)
        # The counters move the optimistic locking column on (D147).
        src << "  def locking_column__lock = \"#{locking}\"\n" unless locking == ""
        src << emit_encrypted_column(encrypted)
        src << emit_includes(model, plans)
        src << emit_join_path(model, table, plans)
        src << emit_throughs(plans) if chain.empty?
        src << emit_where_hooks(plans)
        src << emit_inverse_hook(plans)
        src << emit_preload_association(model, table, plans,
                                        AttachmentEmitter.preload_branches(attachments, table.text_key?))
        src << AttachmentEmitter.relation_methods(attachments)
        # The scopes, after a blank line (none: the file is unchanged).
        src << "\n" unless scopes.empty?
        scopes.each { |scope| src << scope_relation_method(scope) }
        src << EnumEmitter.enum_relation_methods(model, enums)
        src << "end\n"
        # A condition on the table, joined, asks this one for its columns.
        # An STI subclass's Relation is not its table's.
        return src unless chain.empty?

        name = "\"#{table.name}\""
        src << "Cybertrain::Relation.model_table__where(#{name}, #{model}Relation.new(#{name}))\n"
        src
      end

      # The include of Cybertrain::TypedRelation (cybertrain/relation/typed.rb,
      # docs/design.md D137), which holds the chain, finder and record
      # methods every Relation shares, and the hooks through which they name
      # this model. The module's methods are compiled per including class,
      # so `first` stays typed by the model and `where` answers this class
      # (D72; a base-class method returning self is typed as the base:
      # NOTES rule 5).
      # `chain`: an STI subclass's class names, its table's model first
      # (D164); empty for a table's model. `owned`: whether what build makes
      # has after_initialize callbacks and may have an owner for them to see.
      # `listed`: whether a has_many leads to the model.
      def self.emit_typed_relation_hooks(model, chain = Array.new(0) { "" }, owned = false, listed = false,
                                         key = "", default_scoped = false)
        src = +"  include Cybertrain::TypedRelation\n"
        src << "  include Cybertrain::TypedAssociation\n" if listed
        src << key
        src << "\n"
        src << "  def record_from_row(row) = #{model}.from_row(row)\n"
        src << "  def empty_records = Array.new(0) { #{model}.new }\n"
        src << "  def record_column_names = #{model}.column_names\n"
        src << "  def same_relation = #{model}Relation.new(@table)\n"
        made = "#{model}.new(attrs)"
        made = "build_owned__assoc(#{model}.new(Cybertrain::Model::NO_ATTRIBUTES), attrs)" if owned
        src << "  def build_record(attrs) = #{made}\n"
        src << "  def record_class_name = \"#{model}\"\n"
        src << "  def typed_record__assoc(record) = record.is_a?(#{model}) ? record : nil\n" if listed
        unless chain.empty?
          src << "  def record_class_names__where = [#{chain.map { |n| "\"#{n}\"" }.join(", ")}]\n"
          src << "  def whole_table__rewrite = #{model}.#{default_scoped ? "unscoped__sti" : "all"}\n"
        end
        src << "  def check_include(path) = #{model}Relation.check_include_path(path)\n"
        src << "  def join_through(path, kind) = #{model}Relation.join_path(path, kind, join_fragments, join_table_names)\n"
        src << "\n"
        src
      end

      # The column types `column_type` answers, in the order its `when`
      # lines are written. A column of any other type answers :unknown.
      COLUMN_TYPES = [:integer, :float, :decimal, :exact_decimal, :boolean, :datetime, :date, :json, :binary, :string,
                      :text]

      # The schema, per column, on the Relation: `column_type(name)`, a
      # `case` over the SQL column names (`id` included, an :integer) with
      # one `when` per type that has columns, else :unknown;
      # `decimal_scale(name)` for a table with a decimal column that
      # declares a scale (else the base method's -1); `binary_column?`
      # for a table with BLOB columns, so `where(data: bytes)` binds a Blob
      # (Relation#bind_for; a table without them keeps the base method's
      # false). Every override returns the base method's type (Symbol,
      # Integer, Boolean: NOTES rules 10/34).
      def self.emit_column_types(table)
        src = +""
        src << "  def column_type(name)\n"
        src << "    case name\n"
        COLUMN_TYPES.each do |type|
          names = Array.new(0) { "" }
          names << "\"#{table.key_name}\"" if type == KeyEmitter.column_type(table)
          table.columns.each { |c| names << "\"#{c.name}\"" if c.type == type }
          next if names.empty?

          src << "    when #{names.join(", ")} then :#{type}\n"
        end
        src << "    else :unknown\n"
        src << "    end\n"
        src << "  end\n"
        src << "\n"
        src << emit_decimal_scale(table)
        return src if table.columns.select { |c| c.type == :binary }.empty?

        src << "  def binary_column?(name) = column_type(name) == :binary\n"
        src << "\n"
        src
      end

      # `encrypted_column?(name)` for a model that declares `encrypts`: a
      # chain of == over the columns (NOTES rules 14 and 29), which where /
      # where_like / where_between / update_all check
      # (Relation#check_not_encrypted), and how pluck reads a cell of one.
      # "" without encrypted columns: the base method answers false.
      def self.emit_encrypted_column(encrypted)
        return "" if encrypted.empty?

        tests = encrypted.map { |name| "name == \"#{name}\"" }.join(" || ")
        "  def encrypted_column?(name) = #{tests}\n" \
          "  def decrypted_cell__calc(_name, cell) = Cybertrain::Crypto.decrypt_or_nil(Cybertrain::Cast.str_or_nil(cell))\n\n"
      end

      # `validates :seen_on, presence: true` for every NOT NULL date column,
      # with a default or without. write_attribute keeps invalid or blank
      # input nil (writer_cast_for), and an INSERT would then fail on the
      # NOT NULL constraint with a DB::Error (every column is inserted, so
      # SQLite never applies a default to the explicit NULL); the validation
      # makes it an error on the record instead, so `save` returns false. A
      # defaulted column starts at its default (initial_value), so a fresh
      # record passes. Keyed by the SQL name, as validates is. "" when there
      # is no such column.
      def self.emit_date_presence(table)
        src = +""
        table.columns.each do |c|
          next unless c.type == :date && !c.null

          src << "  validates :#{c.name}, presence: true\n"
        end
        src << "\n" unless src == ""
        src
      end

      # `validates :price, numericality: { greater_than: -100000000,
      # less_than: 100000000 }` for every decimal column that declares a
      # precision: DECIMAL(10,2) holds less than 10**(10-2) either side of
      # zero, and SQLite does not enforce it. The comparisons also refuse
      # Infinity and NaN (`"1e999"` from a form), which would otherwise be
      # stored as Inf and NULL. `allow_nil: true` on a nullable column. A
      # bound past the Integer range (precision - scale > 18) is a Float
      # literal. docs/design.md D73. "" when there is no such column.
      def self.emit_decimal_range(table, numbers = Array.new(0) { "" })
        src = +""
        table.columns.each do |c|
          next unless (c.type == :decimal || c.type == :exact_decimal) && c.precision > 0

          whole = c.precision - (c.scale < 0 ? 0 : c.scale)
          next if whole < 0

          bound = whole > 18 ? "1.0e+#{whole}" : "1#{"0" * whole}"
          src << "  validates :#{c.name}, numericality: { greater_than: -#{bound}, less_than: #{bound}"
          # The rules of the model ask about what was assigned.
          src << ", of_column__cast: true" if numbers.include?(c.name) && c.type == :decimal
          src << " }"
          src << ", allow_nil: true" if c.null
          src << "\n"
        end
        return src if src == ""

        # Declared inside a splice (Model.model_concern_insert_at): the
        # rules are appended without counting as `validates` calls of the
        # model, so gen/concerns.rb's positions, which count the calls in
        # app/models, still point where the `include` was written.
        "  model_concern_insert_at(0)\n#{src}  model_concern_insert_done\n\n"
      end

      def self.scaled?(c) = (c.type == :decimal || c.type == :exact_decimal) && c.scale >= 0

      # `decimal_scale(name)`: one `when` per decimal column with a scale.
      def self.emit_decimal_scale(table)
        scaled = table.columns.select { |c| scaled?(c) }
        return "" if scaled.empty?

        src = +""
        src << "  def decimal_scale(name)\n"
        src << "    case name\n"
        scaled.each { |c| src << "    when \"#{c.name}\" then #{c.scale}\n" }
        src << "    else -1\n"
        src << "    end\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # What `initialize` gives a column's ivar.
      def self.first_value(column, enums)
        e = enum_named(enums, column.name)
        e.nil? ? initial_value(column) : EnumEmitter.enum_initial(e, initial_value(column))
      end

      # The ivars of what the record is associated with or has waiting for
      # its save: `initialize` sets them, and `dup` sets them again.
      def self.related_ivars(plans, validated)
        src = +""
        plans.each { |plan| src << association_ivars(plan) }
        unless validated.nil?
          src << AttachmentEmitter.ivars(validated.attachments)
          src << RichTextEmitter.ivars(validated.rich_texts)
        end
        src << "    @counter_cache_found = false\n" unless plans.select { |plan| plan.counter_cache }.empty?
        src
      end

      # The column types whose values are Strings.
      STRING_TYPES = [:string, :text, :binary].freeze

      # Gives a copy its own String in `ivar`.
      def self.own_string(ivar, null) = "    #{ivar} = #{ivar}.dup#{null ? " unless #{ivar}.nil?" : ""}\n"

      # Model#initialize_dup's hook: a String and a json column's Hash are
      # the original's, and can be changed in place, so the copy takes its
      # own (the Hash read again from the text).
      def self.emit_start_copy(table, enums, related, attributes)
        src = +"  def start_copy__record\n"
        table.columns.each do |c|
          src << own_string(ivar_name(c.name), c.null) if STRING_TYPES.include?(c.type)
        end
        src << AttributesEmitter.own_strings(attributes)
        table.columns.each do |c|
          next unless lazy_json?(c)

          text = json_text_ivar(c.name)
          src << "    #{text} = #{DirtyEmitter.current_snapshot(c)}\n"
          src << "    #{ivar_name(c.name)} = Cybertrain::Cast.#{c.null ? "lazy_json_hash_or_nil" : "lazy_json_hash"}(#{text})\n"
        end
        src << DirtyEmitter.copy_source(table, enums) << related
        src << "    nil\n  end\n\n"
        src
      end

      # virtuals: the attributes `confirmation:` / `acceptance:` rules read
      # that gen hosts (an attr_accessor, String or nil, reached through
      # read_attribute / write_attribute); readers: those the model file
      # defines, which read_attribute calls.
      def self.emit_model_head(model, table, plans, encrypted, enums = ModelInfo.no_enums,
                               virtuals = Array.new(0) { "" }, readers = Array.new(0) { "" },
                               nested = Array.new(0) { NestedInfo.new("", false, false, false, 0) },
                               validated = nil)
        lines = validated.nil? ? AttributesScan::AttributeLines.new : validated.attribute_lines
        normalizes = lines.normalizes
        src = +""
        names = table.columns.map { |c| c.name }
        quoted = names.map { |n| "\"#{n}\"" }.join(", ")
        enum_names = enums.map { |e| e.enum_attr }
        # An enum attribute's writer is a `def` (EnumEmitter): it maps a
        # label to its value (D136).
        def_writers = AttributesEmitter.def_writer_columns(table, lines)
        numbers = validated.nil? ? Array.new(0) { "" } : validated.number_attributes
        table.columns.each do |c|
          next unless AttributesEmitter.number_kept?(c, numbers)

          def_writers << c.name unless def_writers.include?(c.name) || enum_names.include?(c.name)
        end
        plain = names.reject { |n| enum_names.include?(n) || def_writers.include?(n) }
        symbols = plain.map { |n| ":#{reader_name(n)}" }.join(", ")
        base = validated.nil? || validated.model_base == "" ? "Cybertrain::Model" : validated.model_base
        src << "class #{model} < #{base}\n"
        # The class's query methods, `Article.where(...)` as
        # `Article.all.where(...)` (DELEGATED, D43, D137).
        src << "  extend Cybertrain::RelationDelegation\n"
        # assign_attributes, then create, create! and from_row (D222).
        src << "  include Cybertrain::TypedRecord\n"
        src << "  extend Cybertrain::TypedRecord::ClassMethods\n"
        src << KeyEmitter.model_include(table)
        src << "  extend Cybertrain::ExactDecimal::Delegation\n" unless exact_columns(table).empty?
        src << "  inherit_declarations__callbacks\n" if !validated.nil? && validated.inherits_rules?
        src << "\n"
        src << "  def self.table_name = \"#{table.name}\"\n"
        src << "  def self.column_names = [\"#{table.key_name}\", #{quoted}]\n"
        src << "  def model_name = \"#{model}\"\n"
        # Rails' Post.human_attribute_name(:title), through the model's
        # dictionary key.
        src << "  def self.human_attribute_name(attr, options = {}) = I18n.human_attribute_name(\"#{Inflector.underscore(model)}\", attr)\n"
        src << "\n"
        src << KeyEmitter.model_methods(table)
        # Plain attr_writer, on purpose, but for the normalized, date and
        # datetime columns, whose `def x=(value)` casts (AttributesEmitter.
        # column_writers). On older builds of Spinel a `def x=` on one class
        # broke the run-time dispatch of an `attr_accessor :x` on another: a
        # column named body or status would have taken Response#body= down
        # with it. That no longer reproduces (NOTES rule 43), and those
        # writers rely on it; the other columns need no cast here.
        #
        # A column named like a method the framework calls on the record
        # (Ident::RESERVED_COLUMN_NAMES) or like a Ruby keyword reads as
        # `<column>_column` (reader, writer and ivar: reader_name); the
        # read_attribute / write_attribute keys below take either spelling
        # (attribute_keys).
        names.each do |n|
          src << "  " << rename_note(n, model) << "\n" if renamed?(n)
          next unless Ident.shadowing_column?(n)

          src << "  " << shadow_note("column", n) << "\n"
        end
        #
        # The readers are `def`s (issue #358): each raises
        # MissingAttributeError when a `select(...)` left its column out of
        # the record's row (column_reader), and a json column's parses its
        # text on the first call (lazy_json_reader).
        src << "  attr_writer #{symbols}\n" unless symbols.empty?
        # Rails defines these at run time (`validates :password,
        # confirmation: true`); Spinel cannot (docs/design.md D145).
        src << "  attr_accessor #{virtuals.map { |n| ":#{n}" }.join(", ")}\n" unless virtuals.empty?
        src << "\n" unless symbols.empty? && virtuals.empty?
        src << AttributesEmitter.column_writers(def_writers.reject { |n| enum_names.include?(n) })
        table.columns.each do |c|
          next if enum_names.include?(c.name)

          src << (lazy_json?(c) ? lazy_json_reader(c) : column_reader(c))
        end
        # A json column's text reader, unless a column reader or an
        # association already has the name.
        taken = dirty_taken_names(table, plans)
        table.columns.each do |c|
          next unless lazy_json?(c) && !taken.include?(before_type_cast_name(c))

          src << before_type_cast_reader(c)
        end
        enums.each do |e|
          source = EnumEmitter.enum_instance_source(model, e)
          if lines.readonly_names.include?(e.enum_attr)
            head = "  def #{e.enum_attr}__enum_assign(value)\n"
            source = source.sub(head, "#{head}#{AttributesEmitter.readonly_check(e.enum_attr).delete_prefix("  ")}")
          end
          src << source
        end
        src << emit_date_presence(table)
        src << emit_decimal_range(table, numbers)
        src << emit_association_rules(plans)
        src << "  def initialize(attrs = {})\n"
        src << "    super()\n"
        src << KeyEmitter.ivars(table)
        table.columns.each do |c|
          e = enum_named(enums, c.name)
          src << "    #{ivar_name(c.name)} = #{first_value(c, enums)}\n"
          src << "    #{EnumEmitter.enum_invalid_ivar(e)} = nil\n" unless e.nil?
          src << "    #{json_text_ivar(c.name)} = nil\n" if lazy_json?(c)
        end
        virtuals.each { |n| src << "    @#{n} = nil\n" }
        src << DirtyEmitter.initialize_source(table)
        related = related_ivars(plans, validated)
        src << related
        src << AttributesEmitter.ivars(model, lines.attribute_decls, normalizes)
        src << SecurePasswordEmitter.ivars(validated.secure_passwords) unless validated.nil?
        src << AttributesEmitter::DEFAULTS_LINE unless lines.column_defaults.empty?
        src << default_scope_line(model, table, validated.scopes) unless validated.nil?
        # A record loaded from a row (from_row) passes no attributes: skip
        # the each, and the Proc it allocates, for every row of every query.
        src << "    assign_attributes(attrs) unless attrs.empty?\n"
        initializes = !validated.nil? && validated.callback_source.declares_event?(:initialize)
        src << ModelCallbackEmitter.initialize_line if initializes
        src << "  end\n"
        src << "\n"
        src << emit_sti_from_row(model, validated.sti_subclasses) unless validated.nil?
        src << emit_start_copy(table, enums, related, lines.attribute_decls)
        src << "  def load_row(row)\n"
        src << "    #{KeyEmitter.assign(table, "row[\"#{table.key_name}\"]")}\n"
        table.columns.each do |c|
          if lazy_json?(c)
            src << "    #{json_text_ivar(c.name)} = Cybertrain::Cast.str_or_nil(row[\"#{c.name}\"])\n"
            src << "    #{ivar_name(c.name)} = Cybertrain::Cast::JSON_PENDING\n"
          elsif c.type == :date || c.type == :datetime
            src << temporal_load(c)
          elsif enum_names.include?(c.name)
            e = enum_named(enums, c.name)
            unless e.nil?
              src << "    #{ivar_name(c.name)} = Cybertrain::Cast.#{EnumEmitter.enum_cast(e)}(row[\"#{c.name}\"])\n"
              src << "    #{EnumEmitter.enum_invalid_ivar(e)} = nil\n"
            end
          else
            src << "    #{ivar_name(c.name)} = #{load_expression(c, encrypted)}\n"
          end
        end
        src << DirtyEmitter.load_source(table)
        src << "    mark_persisted!\n"
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << "  def read_attribute(name)\n"
        src << "    require_attribute_key!(name)\n"
        src << "    case name\n"
        src << "    when #{KeyEmitter.keys(table)} then #{KeyEmitter.key_ivar(table)}\n"
        table.columns.each do |c|
          # `self.`: a column named `name` would otherwise read the parameter.
          value = lazy_json?(c) || enum_names.include?(c.name) ? "self.#{reader_name(c.name)}" : ivar_name(c.name)
          src << "    when #{attribute_keys(c.name)} then #{value}\n"
        end
        virtuals.each { |n| src << "    when :#{n} then @#{n}\n" }
        readers.each { |n| src << "    when :#{n} then self.#{n}\n" }
        src << AttributesEmitter.read_arms(lines)
        src << SecurePasswordEmitter.read_arms(validated.secure_passwords) unless validated.nil?
        src << "    else #{!validated.nil? && validated.reads_selects? ? "selected_value__sql(name)" : "nil"}\n"
        src << "    end\n"
        src << "  end\n"
        src << "\n"
        src << "  def write_attribute(name, value)\n"
        src << "    attribute_written!(name)\n"
        src << "    case name\n"
        # The id, as set_id sets it (issue #368).
        src << "    when #{KeyEmitter.keys(table)} then #{KeyEmitter.assign(table, "value")}\n"
        table.columns.each do |c|
          if enum_names.include?(c.name)
            src << "    when #{attribute_keys(c.name)} then #{c.name}__enum_assign(value)\n"
          else
            cast_expr = writer_expression(c, "value")
            cast = AttributesEmitter.assigned(model, c.name, cast_expr, normalizes)
            check = malformed_check(c)
            readonly = lines.readonly_names.include?(c.name) ? AttributesEmitter.readonly_check(c.name) : ""
            number = AttributesEmitter.number_kept?(c, numbers)
            if check == "" && readonly == "" && !number
              src << "    when #{attribute_keys(c.name)} then #{ivar_name(c.name)} = #{cast}\n"
            else
              src << "    when #{attribute_keys(c.name)}\n"
              src << readonly
              src << "      #{ivar_name(c.name)} = #{cast}\n"
              src << "      malformed_input__cast(\"#{c.name}\", #{check})\n" unless check == ""
              scale = c.type == :decimal ? c.scale : -1
              src << AttributesEmitter.number_input(c.name, ivar_name(c.name), scale) if number
            end
          end
        end
        # `Comment.new(article: article)`: a belongs_to's writer
        # (docs/design.md D94, D230), which raises for what is no record.
        plans.each do |plan|
          src << "    when :#{plan.name} then self.#{plan.name} = value\n" if plan.kind == :belongs_to
        end
        virtuals.each { |n| src << "    when :#{n} then @#{n} = Cybertrain::Cast.str_or_nil(value)\n" }
        src << NestedEmitter.write_arms(nested)
        own = validated.nil? ? Array.new(0) { "" } : SuperEmitter.source_writers(validated)
        src << AssociationWriteEmitter.write_arms(plans, own)
        src << CollectionEmitter.write_arms(table, plans)
        src << AttributesEmitter.write_arms(model, lines, numbers)
        src << RichTextEmitter.write_arms(validated.rich_texts) unless validated.nil?
        src << AttachmentEmitter.write_arms(validated.attachments) unless validated.nil?
        unless validated.nil?
          src << SecurePasswordEmitter.write_arms(validated.secure_passwords)
          # The model file's own writers, as Rails calls them.
          validated.attr_writers.each { |n| src << "    when :#{n} then self.#{n} = value\n" }
        end
        src << "    else unknown_attribute__write!(name)\n"
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << DirtyEmitter.methods_source(model, table, enums, dirty_taken_names(table, plans), numbers)
        src << emit_non_finite_columns(table)
        src << "  def to_row\n"
        src << "    {\n"
        pairs = table.columns.map { |c| "      \"#{c.name}\" => #{row_expression(c, encrypted)}" }.join(",\n")
        src << "#{pairs}\n"
        src << "    }\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # The names a dirty tracking method may not take: the column readers
      # and the associations of the model (DirtyEmitter).
      def self.dirty_taken_names(table, plans)
        taken = Array.new(0) { "" }
        table.columns.each { |c| taken << reader_name(c.name) }
        plans.each { |plan| taken << plan.name }
        taken
      end

      # The query methods the model class answers by delegating to `all`:
      # each is `def x(...) = all.x(...)` in Cybertrain::RelationDelegation
      # (cybertrain/relation/typed.rb, docs/design.md D137), which every
      # model class extends, so `Article.x` reads as in Rails. This list is
      # that module's methods (script/check-reserved-names compares them).
      # Every chain, finder, reader and aggregate of the Relation is here;
      # left out are `or` and `not` (they take or follow a relation), `page`
      # (a Relation's pager), `to_sql`, and what reads a relation as a list
      # (`to_a`, `each`, `size`, `empty?`, relation/records.rb but for
      # `sum`), which Rails' model class does not answer either.
      DELEGATED = %w[where where_like where_between order order_sql reorder in_order_of
                     rewhere invert_where excluding without unscope unscoped merge eager_load references
                     limit offset distinct none select ids find find_by find_by! delete_by find_or_create_by find_or_initialize_by first last count exists? any? none? many? update_all delete_all
                     destroy_all find_each pluck pick minimum maximum calculate group having minimum_int minimum_float minimum_time maximum_int
                     maximum_float maximum_time average minimum_int_by minimum_float_by minimum_time_by
                     maximum_int_by maximum_float_by maximum_time_by average_by sum_int_by sum_float_by
                     sum_float_sql minimum_float_sql maximum_float_sql average_sql having_sql includes preload
                     where_sql pluck_str pluck_int pluck_float count_by count_by_sql find_by_sql sum_int sum_float increment lock joins
                     left_outer_joins left_joins
                     destroy_by find_sole_by find_or_create_by! create_or_find_by create_or_find_by! first_or_create
                     first_or_create! first_or_initialize first! last! second third take take! sole touch_all
                     find_in_batches in_batches second! third! fourth fourth! fifth fifth! forty_two forty_two!
                     second_to_last second_to_last! third_to_last third_to_last! one? sum
                     from with with_recursive create_with reselect except only group_rows__sql async_count async_sum
                     async_minimum async_maximum async_average async_pluck async_pick async_ids]

      def self.emit_persistence(model, table, scopes, encrypted, enums = ModelInfo.no_enums, normalizes = false)
        src = +""
        src << "  def self.all = #{model}Relation.new(\"#{table.name}\")#{default_scope_call(scopes)}\n"
        scopes.each { |scope| src << scope_class_method(scope) }
        src << EnumEmitter.enum_class_methods(model, enums)
        src << "\n"
        src << emit_bulk_writes(model, table, encrypted, enums, normalizes)
        src
      end

      # The EnumInfo of column `name`, nil when it is no enum.
      def self.enum_named(enums, name)
        enums.each { |e| return e if e.enum_attr == name }
        nil
      end

      # The schema constants the bulk writes read -- COLUMN_TYPES (every
      # column, `id` included, with column_type's type), DECIMAL_SCALES (the
      # decimal columns that declare a scale) and ENCRYPTED_COLUMNS (the
      # model's `encrypts` columns, refused by the bulk writes) -- and insert_all, insert_all! and
      # upsert_all, each one call of Cybertrain::Model.insert_all_into, and
      # upsert, one call of Cybertrain::Model.upsert_row__bulk with the same
      # constants (so it casts by type and refuses an encrypted column)
      # (docs/design.md D46). The empty containers come from typed helpers
      # (NOTES rule 9).
      def self.emit_bulk_writes(model, table, encrypted, enums = ModelInfo.no_enums, normalizes = false)
        src = +""
        src << "  COLUMN_TYPES = {\n"
        pairs = ["    \"#{table.key_name}\" => :#{KeyEmitter.column_type(table)}"]
        table.columns.each do |c|
          type = COLUMN_TYPES.include?(c.type) ? c.type : :unknown
          pairs << "    \"#{c.name}\" => :#{type}"
        end
        src << pairs.join(",\n") << "\n"
        src << "  }\n"
        scaled = table.columns.select { |c| scaled?(c) }
        if scaled.empty?
          src << "  DECIMAL_SCALES = Cybertrain::Model.no_decimal_scales\n"
        else
          scales = scaled.map { |c| "\"#{c.name}\" => #{c.scale}" }.join(", ")
          src << "  DECIMAL_SCALES = { #{scales} }\n"
        end
        if encrypted.empty?
          src << "  ENCRYPTED_COLUMNS = Cybertrain::Model.no_encrypted_columns\n"
        else
          listed = encrypted.map { |name| "\"#{name}\"" }.join(", ")
          src << "  ENCRYPTED_COLUMNS = [#{listed}]\n"
        end
        src << "\n"
        # An enum attribute's labels become their values first (D136).
        rows = normal_bulk("rows", model, table, normalizes)
        attrs = normal_bulk("attrs", model, table, normalizes)
        rows = "#{model}.enum_rows(#{rows})" unless enums.empty?
        attrs = "#{model}.enum_row(#{attrs})" unless enums.empty?
        src << EnumEmitter.enum_bulk_methods(model, enums)
        src << emit_bulk_methods(table, rows, attrs, "COLUMN_TYPES, DECIMAL_SCALES, ENCRYPTED_COLUMNS")
        src
      end

      # A bulk write's `rows` or `attrs`, with the values as the model's
      # `normalizes` has them.
      def self.normal_bulk(given, model, table, normalizes)
        rel = "#{model}Relation.new(\"#{table.name}\")"
        row = given == "rows" ? "rows" : "row"
        # The key's name, and a new UUID.
        keyed = table.uuid_key? || KeyEmitter.renamed?(table)
        given = "Cybertrain::Model.keyed_#{row}__bulk(#{given}, #{rel})" if keyed
        return given unless normalizes

        "Cybertrain::Model.normal_#{row}__bulk(#{given}, #{rel})"
      end

      # The bulk writes of an STI subclass: the table's model's, whose rows
      # get the class's name as their `type` unless they have one, as in
      # Rails (InsertAll#resolve_sti).
      def self.emit_sti_bulk_writes(model, name, table, enums, normalizes)
        rows = "Cybertrain::Model.sti_rows__bulk(#{normal_bulk("rows", name, table, normalizes)}, \"#{name}\")"
        attrs = "Cybertrain::Model.sti_row__bulk(#{normal_bulk("attrs", name, table, normalizes)}, \"#{name}\")"
        rows = "#{model}.enum_rows(#{rows})" unless enums.empty?
        attrs = "#{model}.enum_row(#{attrs})" unless enums.empty?
        emit_bulk_methods(table, rows, attrs, "#{model}::COLUMN_TYPES, #{model}::DECIMAL_SCALES, #{model}::ENCRYPTED_COLUMNS")
      end

      # insert_all, insert_all!, upsert_all and upsert, given the source of
      # their rows and of the table's three constants.
      def self.emit_bulk_methods(table, rows, attrs, constants)
        head = "    Cybertrain::Model.insert_all_into(\"#{table.name}\", #{rows}, #{constants},\n"
        pad = "                                      "
        src = +""
        src << "  def self.insert_all(rows, returning: [:id], record_timestamps: true)\n"
        src << head << pad << "returning, record_timestamps, :nothing, nil, nil)\n"
        src << "  end\n"
        src << "\n"
        src << "  def self.insert_all!(rows, returning: [:id], record_timestamps: true)\n"
        src << head << pad << "returning, record_timestamps, :raise, nil, nil)\n"
        src << "  end\n"
        src << "\n"
        src << "  def self.upsert_all(rows, unique_by: [:id], update_only: nil, returning: [:id], record_timestamps: true)\n"
        src << head << pad << "returning, record_timestamps, :update, unique_by, update_only)\n"
        src << "  end\n"
        src << "\n"
        src << "  def self.upsert(attrs, conflict: nil, update: {}, unique_by: nil, update_only: nil, record_timestamps: true,\n"
        src << "                  on_duplicate: nil, returning: nil)\n"
        src << "    Cybertrain::Model.upsert_row__bulk(\"#{table.name}\", #{attrs}, conflict, update, unique_by, update_only,\n"
        src << "                                       record_timestamps, #{constants},\n"
        src << "                                       on_duplicate, returning)\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # The note beside the attr_accessor of a column reader_name renamed.
      # Every note ends by telling that queries take the SQL name (the reader
      # name is not a column to Relation). A keyword is told so, not that it
      # is a method. The interpreter
      # resolves `errors` and `to_param` as model methods before it asks
      # read_attribute (Interpreter#model_method), so for those two the plain
      # name never reaches the column from a template and the note says so;
      # every other renamed name falls through to read_attribute and works
      # under either spelling. A name framework methods of different types
      # share (Ident::UNTYPED_FRAMEWORK_NAMES: `handle`) is no Model method:
      # its note names those methods and says that the application's calls
      # of the plain name on the record (`user.handle`, a common column) must
      # become the renamed reader, since the model has no method of that
      # name. `model` is the class name, its underscored form the record in
      # that example.
      def self.rename_note(name, model)
        if Ident.keyword?(name)
          kw = "# column #{name.inspect} reads as #{reader_name(name)}: #{name.inspect} is a Ruby keyword"
          return kw + query_note(name)
        end
        if Ident.untyped_framework_name?(name)
          record = Inflector.underscore(model)
          untyped = "# column #{name.inspect} reads as #{reader_name(name)}: #{name.inspect} names framework methods " \
                    "that answer different types (#{Ident.untyped_framework_methods(name)}), and a method name answers " \
                    "one type across the program (spikes/NOTES.md rules 10, 34), so this model has no #{name} method: " \
                    "the application calls #{record}.#{reader_name(name)} where it called #{record}.#{name} " \
                    "(Ident::UNTYPED_FRAMEWORK_NAMES)"
          return untyped + query_note(name)
        end

        note = "# column #{name.inspect} reads as #{reader_name(name)}: #{name.inspect} is a method of " \
          "Cybertrain::Model or Object that the framework calls (Ident::RESERVED_COLUMN_NAMES)"
        if name == "errors" || name == "to_param"
          note += "; templates resolve #{name} as that method, so a template reads the column as #{reader_name(name)}"
        end
        note + query_note(name)
      end

      # The clause every rename note ends with: where / order / find_by quote
      # the name as an SQL identifier, so only the SQL name is a column there.
      def self.query_note(name)
        "; queries (where, order, find_by) take the SQL name #{name.inspect}"
      end

      # The association readers and the methods behind them, then the
      # read_association / call_view_method case tables the template
      # interpreter dispatches through by name. `methods` are the view
      # methods left to call_view_method, `counter_columns` the columns
      # another model's counter_cache counts in (both from ModelValidation).
      def self.emit_dispatch(table, plans, methods, counter_columns, dialect, many = Array.new(0) { "" },
                             attachment_resets = "")
        src = +""
        # Each reader, with the method includes fills its cache through,
        # then a blank line.
        plans.each do |plan|
          plan.notes.each { |note| src << "  #{note}\n" }
          src << association_reader(plan)
          src << AssociationWriteEmitter.one_methods(plan)
          src << "\n"
          src << association_preload_setter(plan)
          src << "\n"
        end
        src << AssociationWriteEmitter.one_hooks(plans)
        src << AssociationWriteEmitter.count_hook(plans)
        src << emit_destroy_dependents(plans)
        src << emit_parents(plans)
        src << emit_hidden_parents(plans)
        src << emit_reset_association_caches(plans, attachment_resets)
        src << emit_counter_cache(table, plans, dialect)
        src << emit_touch(plans)
        src << emit_counter_cache_columns(counter_columns)
        src << emit_read_association(plans)
        src << "\n" unless plans.empty? && methods.empty?
        src << emit_case("call_view_method", methods, many)
        src << "\n"
        assoc_names = Array.new(0) { "" }
        plans.each { |plan| assoc_names << plan.name }
        src << emit_attribute_or_method(table, assoc_names, methods)
        src
      end

      # attribute_or_method?: the names read_attribute, read_association and
      # call_view_method above answer, one `when` per group, so that the
      # template layer can tell a nil value from a name the model does not
      # have (Cybertrain::Model, "what a template may read"). The keys are
      # the same ones those three use: a renamed column under both its
      # names (attribute_keys).
      def self.emit_attribute_or_method(table, assoc_names, methods)
        columns = [KeyEmitter.keys(table)]
        table.columns.each { |c| columns << attribute_keys(c.name) }
        src = +"  def attribute_or_method?(name)\n"
        src << "    case name\n"
        src << "    when #{columns.join(", ")} then true\n"
        src << "    when #{assoc_names.map { |n| ":" + n }.join(", ")} then true\n" unless assoc_names.empty?
        src << "    when #{methods.map { |n| ":" + n }.join(", ")} then true\n" unless methods.empty?
        src << "    else false\n"
        src << "    end\n"
        src << "  end\n"
        src
      end

      # A `case name` over `names`; a one-line `nil` stub when there are
      # none, since a `case` without any `when` does not parse.
      def self.emit_case(method, names, many = Array.new(0) { "" })
        src = +""
        if names.empty?
          src << "  def #{method}(name) = nil\n"
          return src
        end
        src << "  def #{method}(name)\n"
        src << "    case name\n"
        # `self.` because a reader may be capitalised (Ident.column? admits
        # `Author_id` -> def Author): bare, Ruby would read `Author` as a
        # constant.
        # A has_many_attached answers its attachments as an Array (D166).
        names.each { |n| src << "    when :#{n} then self.#{n}#{many.include?(n) ? ".to_a" : ""}\n" }
        src << "    else nil\n"
        src << "    end\n"
        src << "  end\n"
        src
      end

      # The Cast helper that reads and writes this column (spikes/NOTES.md
      # rule 7: Time ivars always go through time_or_nil, nullable ones
      # through a helper that can return nil). A decimal is a Float; a json
      # column a Hash (json_hash parses the stored text; hash_or_nil too,
      # and keeps NULL nil); a date a Date. Relation.typed_bind
      # (cybertrain/relation.rb) is the same casts at run time, for
      # update_all and the bulk writes: keep the two in step.
      def self.cast_for(column)
        null = column.null
        case column.type
        when :integer then null ? "int_or_nil" : "int"
        when :float, :decimal then null ? "float_or_nil" : "float"
        when :boolean then null ? "bool_or_nil" : "bool"
        when :datetime then "time_or_nil"
        when :date then null ? "date_or_nil" : "date"
        when :json then null ? "hash_or_nil" : "json_hash"
        # A String of raw bytes; binary_or_nil keeps a nullable one's nil
        # (Cast.binary reads nil as ""), and both unwrap an assigned DB::Blob.
        when :binary then null ? "binary_or_nil" : "binary"
        else null ? "str_or_nil" : "str"
        end
      end

      # The cast write_attribute applies: cast_for's, except that every date
      # column, NOT NULL included, takes date_or_nil. An assigned "" or
      # "2026-13-01" then stays nil, so the NOT NULL constraint (or a
      # presence validation) refuses the save instead of Cast.date's
      # 1970-01-01 fallback being stored. load_row keeps Cast.date for a
      # NOT NULL date: a corrupt stored cell reads as the epoch.
      def self.writer_cast_for(column)
        column.type == :date ? "date_or_nil" : cast_for(column)
      end

      # The expression write_attribute assigns: writer_cast_for's helper, or
      # an exact_decimal's cast, which takes the scale.
      def self.writer_expression(column, value)
        return "Cybertrain::ExactDecimal.cast(#{value}, #{column.scale})" if column.type == :exact_decimal

        "Cybertrain::Cast.#{writer_cast_for(column)}(#{value})"
      end

      # The test write_attribute hands Model#malformed_input__cast after it
      # wrote a date, datetime, json or exact_decimal column: whether the value was given
      # but is no value of the type (D188). Behind the cheap test of the
      # result, so a value that was read is not parsed twice. "" for the
      # other types.
      def self.malformed_check(column)
        ivar = ivar_name(column.name)
        case column.type
        when :date then "#{ivar}.nil? && Cybertrain::Cast.malformed_date?(value)"
        when :datetime then "#{ivar}.nil? && Cybertrain::Cast.malformed_time?(value)"
        when :json
          empty = column.null ? "(#{ivar}.nil? || #{ivar}.empty?)" : "#{ivar}.empty?"
          "#{empty} && Cybertrain::Cast.malformed_json?(value)"
        # ExactDecimal.cast answers nil only for a blank and for no number.
        when :exact_decimal then "#{ivar}.nil? && !Cybertrain::Cast.absent?(value)"
        else ""
        end
      end

      # load_row's lines for a date or datetime column: a cell that is there
      # but was not read is noted (Model#unreadable_cell__cast), then a NOT
      # NULL date takes Cast.date's 1970-01-01, as before D188.
      def self.temporal_load(column)
        ivar = ivar_name(column.name)
        cell = "row[\"#{column.name}\"]"
        src = +"    #{ivar} = Cybertrain::Cast.#{writer_cast_for(column)}(#{cell})\n"
        note = "unreadable_cell__cast(\"#{column.name}\", #{cell})"
        if column.type == :date && !column.null
          src << "    if #{ivar}.nil?\n"
          src << "      #{note}\n"
          src << "      #{ivar} = Cybertrain::Cast.date(nil)\n"
          src << "    end\n"
        else
          src << "    #{note} if #{ivar}.nil?\n"
        end
        src
      end

      # `non_finite_columns__cast`: the decimal columns no range validation
      # covers (emit_decimal_range), whose changed value is Infinity or NaN.
      # A stored Infinity an unrelated save leaves alone is no change. ""
      # when there is no such column.
      def self.emit_non_finite_columns(table)
        columns = table.columns.select { |c| c.type == :decimal && c.precision <= 0 }
        return "" if columns.empty?

        src = +"  def non_finite_columns__cast\n"
        src << "    names = Cybertrain::Dirty.no_names\n"
        columns.each do |c|
          given = c.null ? "!#{ivar_name(c.name)}.nil? && " : ""
          src << "    names << \"#{c.name}\" if #{given}!#{ivar_name(c.name)}.finite? && "
          src << "#{DirtyEmitter.changed_expression(c)}\n"
        end
        src << "    names\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # What load_row assigns a column from `row`: its cast (cast_for), and
      # for an encrypted column the text Crypto.decrypt reads out of the
      # stored payload (decrypt_or_nil for a nullable one: NULL stays nil).
      def self.load_expression(column, encrypted)
        if column.type == :exact_decimal
          return "Cybertrain::ExactDecimal.load_cell(row[\"#{column.name}\"], #{column.scale})"
        end

        read = "Cybertrain::Cast.#{cast_for(column)}(row[\"#{column.name}\"])"
        return read unless encrypted.include?(column.name)

        column.null ? "Cybertrain::Crypto.decrypt_or_nil(#{read})" : "Cybertrain::Crypto.decrypt(#{read})"
      end

      # A json column is read lazily (issue #358): load_row keeps the
      # stored text in json_text_ivar and puts Cast::JSON_PENDING in the
      # attribute's ivar; the reader parses the text the first time it is
      # called (hash_or_nil for a nullable column, json_hash for a NOT NULL
      # one, as load_row used to) and drops it. A list that never reads a
      # json column of the rows it loads, through includes too, never
      # parses it, as Rails' lazy deserialization. Assigning through the
      # attr_writer or write_attribute replaces the placeholder, so the
      # reader then answers that value; to_row writes an unread column's
      # stored text back as it is (Cast.pending_json_text). A json column
      # cannot be encrypted (model_validation), so the text is the cell's.
      def self.lazy_json?(column) = column.type == :json

      # The ivar that holds a json column's unparsed text: `@meta__json`.
      def self.json_text_ivar(column_name) = ivar_name(column_name) + "__json"

      # A column's reader: its ivar, after Model#require_attribute!, which
      # raises when `select(...)` left the column out of the record's row.
      def self.column_reader(column)
        src = +"  def #{reader_name(column.name)}\n"
        src << "    require_attribute!(\"#{column.name}\")\n"
        src << "    #{ivar_name(column.name)}\n"
        src << "  end\n\n"
        src
      end

      # The reader of a json column (lazy_json?). Stored text whose root is
      # not an object (`[1]`, `"x"`, text that is not JSON) is left unread
      # (D160): Cast.lazy_json_hash answers JSON_PENDING for it, and the
      # reader answers a fresh `{}` (Cast.empty_hash) without keeping it,
      # so `save` writes the text back and before_type_cast_reader answers
      # it. Such a column is parsed on every call of the reader.
      def self.lazy_json_reader(column)
        ivar = ivar_name(column.name)
        text = json_text_ivar(column.name)
        helper = column.null ? "lazy_json_hash_or_nil" : "lazy_json_hash"
        src = +"  def #{reader_name(column.name)}\n"
        src << "    require_attribute!(\"#{column.name}\")\n"
        src << "    if #{ivar}.equal?(Cybertrain::Cast::JSON_PENDING)\n"
        src << "      value = Cybertrain::Cast.#{helper}(#{text})\n"
        src << "      if value.equal?(Cybertrain::Cast::JSON_PENDING)\n"
        src << "        unreadable_json__cast(\"#{column.name}\", #{text})\n"
        src << "        return Cybertrain::Cast.empty_hash\n"
        src << "      end\n"
        src << "\n"
        src << "      #{ivar} = value\n"
        src << "      #{text} = nil\n"
        src << "    end\n"
        src << "    #{ivar}\n"
        src << "  end\n\n"
        src
      end

      # `meta_before_type_cast`, a json column's JSON text (D160), as Rails'
      # `<attribute>_before_type_cast` answers it for a loaded record: the
      # stored text while the column is unread (whatever its root:
      # Cast.json_value parses it), else the JSON of the value read or
      # assigned (Cast.pending_json_text, what save writes); nil for NULL.
      def self.before_type_cast_name(column) = reader_name(column.name) + "_before_type_cast"

      def self.before_type_cast_reader(column)
        src = +"  def #{before_type_cast_name(column)}\n"
        src << "    require_attribute!(\"#{column.name}\")\n"
        src << "    Cybertrain::Cast.pending_json_text(#{ivar_name(column.name)}, #{json_text_ivar(column.name)})\n"
        src << "  end\n\n"
        src
      end

      # What to_row binds for a column: bind_expression's, and for an
      # encrypted column the payload of its text (a fresh nonce on every
      # save; encrypt_or_nil keeps a nullable one's nil, stored as NULL).
      def self.row_expression(column, encrypted)
        return bind_expression(column) unless encrypted.include?(column.name)

        ivar = ivar_name(column.name)
        column.null ? "Cybertrain::Crypto.encrypt_or_nil(#{ivar})" : "Cybertrain::Crypto.encrypt(#{ivar})"
      end

      # What to_row binds for a column: a binary column's bytes wrapped in a
      # DB::Blob (nil stays nil), so Connection#bind sends them with
      # sqlite3_bind_blob and their length; a decimal with a scale rounded
      # to it (round_scale_or_nil keeps a nullable one's nil, so it is
      # stored as NULL, not 0.0); a json column its JSON text (nil for
      # nil); every other column (a date included) its Cast.to_sql value.
      # Relation.typed_bind binds the same at run time: keep them in step.
      def self.bind_expression(column)
        ivar = ivar_name(column.name)
        case column.type
        when :binary then "Cybertrain::DB::Blob.wrap(#{ivar})"
        when :json then "Cybertrain::Cast.pending_json_text(#{ivar}, #{json_text_ivar(column.name)})"
        when :decimal
          return "Cybertrain::Cast.to_sql(#{ivar})" if column.scale < 0

          helper = column.null ? "round_scale_or_nil" : "round_scale"
          "Cybertrain::Cast.#{helper}(#{ivar}, #{column.scale})"
        when :exact_decimal then "Cybertrain::DecimalUnits.stored(#{ivar}, #{column.scale})"
        else "Cybertrain::Cast.to_sql(#{ivar})"
        end
      end

      # The ivar's value in `initialize`: the column's SQL default when it
      # has a simple one (INSERT writes every column, so the database's own
      # DEFAULT never applies), else "" / 0 / 0.0 / false / an empty Hash
      # (json) for NOT NULL columns and nil for nullable ones. A decimal is
      # a float here too. Nullable columns with a default still go through
      # their Cast helper to keep the ivar's nullable type. A datetime, and
      # a date without a `YYYY-MM-DD` default, starts as nil even when NOT
      # NULL (no zero value stands for "no date"; saving one unset fails on
      # the presence validation or the constraint, as in Rails); a NOT NULL
      # date with such a default starts at it (date_default); a json
      # column's default text is not read (it starts empty or nil).
      def self.initial_value(column)
        return date_default(column) if column.type == :date && !column.null
        return "nil" if column.type == :datetime || column.type == :date
        return exact_default(column) if column.type == :exact_decimal

        literal = default_literal(column)
        if column.null
          literal == "" ? "nil" : "Cybertrain::Cast.#{cast_for(column)}(#{literal})"
        elsif literal != ""
          literal
        else
          case column.type
          when :integer then "0"
          when :float, :decimal then "0.0"
          when :boolean then "false"
          when :json then "Cybertrain::Cast.empty_hash"
          else "\"\""
          end
        end
      end

      # An exact_decimal column's initial value: its default, 0 for a NOT
      # NULL one without, nil otherwise (the ivar is nullable either way:
      # an assigned text that is not a number is nil).
      def self.exact_default(column)
        raw = column.default
        text = raw.nil? || raw.strip.upcase == "NULL" ? "" : raw.strip
        return "nil" if text == "" && column.null

        "Cybertrain::ExactDecimal.cast(\"#{text == "" ? "0" : text}\", #{column.scale})"
      end

      # A NOT NULL date column's initial value: its SQL default
      # (`'2026-01-01'`, quoted or not) through Cast.date_or_nil, since the
      # INSERT names every column and SQLite never applies the default; nil
      # when it has none. A default that is not `YYYY-MM-DD` text
      # (CURRENT_DATE) would read as nil, so it is emitted as nil and the
      # presence validation asks for a value.
      def self.date_default(column)
        raw = column.default
        return "nil" if raw.nil?

        text = raw.strip
        return "nil" if text.upcase == "NULL"

        text = text[1, text.size - 2].gsub("''", "'") if quoted_sql?(text)
        return "nil" unless date_shaped?(text)

        "Cybertrain::Cast.date_or_nil(#{ruby_string(text)})"
      end

      # Whether `text` has the shape `YYYY-MM-DD` (digits, dashes at 4 and
      # 7); Cast.date_or_nil checks the month and day when the model loads.
      def self.date_shaped?(text)
        s = text.to_s
        return false unless s.bytesize == 10

        i = 0
        while i < 10
          b = s.getbyte(i)
          if i == 4 || i == 7
            return false unless b == 45
          else
            return false unless b >= 48 && b <= 57
          end
          i += 1
        end
        true
      end

      # The Ruby literal for a column's SQL default text ("0", "'x'",
      # "false"), or "" when there is none or it is not a plain literal.
      def self.default_literal(column)
        raw = column.default
        return "" if raw.nil?

        text = raw.strip
        return "" if text.upcase == "NULL"

        case column.type
        when :integer
          integer_text?(text) ? text : ""
        when :float, :decimal
          if integer_text?(text)
            text + ".0"
          elsif float_text?(text)
            text
          else
            ""
          end
        when :boolean
          if text == "true" || text == "TRUE" || text == "1" || text == "'t'"
            "true"
          elsif text == "false" || text == "FALSE" || text == "0" || text == "'f'"
            "false"
          else
            ""
          end
        when :string, :text
          quoted_sql?(text) ? ruby_string(text[1, text.size - 2].gsub("''", "'")) : ""
        else
          ""
        end
      end

      def self.integer_text?(text)
        digits = text.start_with?("-") ? text[1, text.size - 1] : text
        return false if digits == ""

        digits.each_char { |ch| return false unless ch >= "0" && ch <= "9" }
        true
      end

      def self.float_text?(text)
        dot = text.index(".")
        return false if dot.nil?

        integer_text?(text[0, dot]) && integer_text?("0" + text[dot + 1, text.size - dot - 1])
      end

      def self.quoted_sql?(text)
        text.size >= 2 && text.start_with?("'") && text.end_with?("'")
      end

      # A double-quoted Ruby literal for `str`, with `#{` / `#$` / `#@`
      # escaped so the generated file never interpolates.
      def self.ruby_string(str)
        out = +"\""
        chars = str.chars
        chars.each_with_index do |ch, i|
          nxt = i + 1 < chars.size ? chars[i + 1] : ""
          if ch == "\\"
            out << "\\\\"
          elsif ch == "\""
            out << "\\\""
          elsif ch == "\n"
            out << "\\n"
          elsif ch == "#" && (nxt == "{" || nxt == "$" || nxt == "@")
            out << "\\#"
          else
            out << ch
          end
        end
        out << "\""
        out
      end
    end
  end
end
