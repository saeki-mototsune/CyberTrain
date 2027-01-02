require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/ident"
require "cybertrain/generator/association_options"
require "cybertrain/generator/class_macros"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/model_bases"
require "cybertrain/generator/enum_scan"
require "cybertrain/generator/attributes_scan"
require "cybertrain/generator/current_scan"
require "cybertrain/generator/model_callback_scan"
require "cybertrain/generator/declaration_lines"
require "cybertrain/generator/form_scan"
require "cybertrain/generator/model_lift"
require "cybertrain/generator/model_places"
require "cybertrain/generator/rule_scan"
require "cybertrain/generator/scope_scan"
require "cybertrain/generator/secure_password_emitter"

module Cybertrain
  module Gen
    # What the model generator needs to know about one app/models/*.rb file.
    # custom_validations are the `validate :name, ...` lines (one
    # CustomValidationInfo per method name); condition_methods the if: /
    # unless: Symbols of the `validates` lines, in first-seen order, with
    # the line each was first seen on in condition_lines; defined_methods
    # every instance method the class body defines, private ones included
    # (the emitter checks the names above against them); encrypted the
    # columns of its `encrypts` lines, each once in first-seen order, with
    # the line each was first seen on in encrypted_lines; unique_columns
    # the attributes of its `validates ..., uniqueness:` calls, with their
    # lines in unique_lines (the emitter refuses an encrypted one);
    # virtual_attributes the attributes its `confirmation:` /
    # `acceptance:` rules read, with their lines in virtual_lines.
    #
    # A model concern counts as written at its `include`: the
    # declarations of its `included` body join the lists above in that
    # place, and its instance methods join defined_methods and
    # view_methods. includes / include_lines / include_validates: the
    # names of the class body's `include` lines, their line numbers, and
    # how many of the model's own `validates` calls come above each;
    # concern_names: the concerns those bring in, depth first, each once,
    # with concern_from the index (into includes) of the `include` that
    # brought each in (a concern an `included` body includes counts as
    # brought in by the `include` of the concern around it).
    # One association of an `accepts_nested_attributes_for` line (D151):
    # its name and the options gen supports.
    class NestedInfo
      attr_reader :name, :allow_destroy, :reject_all_blank, :update_only, :line

      def initialize(name, allow_destroy, reject_all_blank, update_only, line)
        @name = name
        @allow_destroy = allow_destroy
        @reject_all_blank = reject_all_blank
        @update_only = update_only
        @line = line
      end
    end

    # A `has_one_attached :avatar` or `has_many_attached :photos` line
    # (docs/design.md D166): the name, whether it is a has_many, whether a
    # destroy purges the files (`dependent: false` keeps them), the line.
    class AttachmentInfo
      attr_reader :name, :many, :purge, :line

      def initialize(name, many, purge, line)
        @name = name
        @many = many
        @purge = purge
        @line = line
      end

      # A typed empty Array of AttachmentInfo.
      def self.none
        Array.new(0) { AttachmentInfo.new("", false, false, 0) }
      end
    end

    class ModelInfo
      attr_reader :file, :class_name, :view_methods, :scopes, :associations, :custom_validations,
                  :condition_methods, :condition_lines, :defined_methods, :encrypted, :encrypted_lines,
                  :unique_columns, :unique_lines, :includes, :include_lines, :include_validates,
                  :concern_names, :concern_from, :secure_tokens, :secure_token_lines, :enums,
                  :virtual_attributes, :virtual_lines, :locking_column, :locking_line, :nested,
                  :attribute_lines, :superclass, :class_line, :attachments, :rich_texts,
                  :secure_passwords, :attr_writers, :callback_source, :lift, :model_base, :inherited_concerns,
                  :constant_owners, :class_methods, :rule_calls, :own_names, :given_plain,
                  :concern_views, :concern_writers, :concern_methods

      def initialize(file, class_name, view_methods, scopes, associations, custom_validations,
                     condition_methods, condition_lines, defined_methods, encrypted, encrypted_lines,
                     unique_columns, unique_lines)
        @file = file
        @class_name = class_name
        @view_methods = view_methods
        @scopes = scopes
        @associations = associations
        @custom_validations = custom_validations
        @condition_methods = condition_methods
        @condition_lines = condition_lines
        @defined_methods = defined_methods
        @encrypted = encrypted
        @encrypted_lines = encrypted_lines
        @unique_columns = unique_columns
        @unique_lines = unique_lines
        @includes = Array.new(0) { "" }
        @include_lines = Array.new(0) { 0 }
        @include_validates = Array.new(0) { 0 }
        @callback_source = ModelCallbackSource.new
        @concern_names = Array.new(0) { "" }
        @concern_from = Array.new(0) { 0 }
        @secure_tokens = Array.new(0) { "" }
        @secure_token_lines = Array.new(0) { 0 }
        @enums = ModelInfo.no_enums
        @virtual_attributes = Array.new(0) { "" }
        @virtual_lines = Array.new(0) { 0 }
        @locking_column = ""
        @locking_line = 0
        @nested = Array.new(0) { NestedInfo.new("", false, false, false, 0) }
        @attribute_lines = AttributesScan::AttributeLines.new
        @superclass = ""
        @class_line = 0
        @attachments = AttachmentInfo.none
        @rich_texts = AttachmentInfo.none
        @secure_passwords = SecurePasswordInfo.none
        @attr_writers = Array.new(0) { "" }
        @concern_views = Array.new(0) { "" }
        @concern_writers = Array.new(0) { "" }
        @concern_methods = Array.new(0) { "" }
        @lift = ClosureLift.unchanged("")
        @model_base = ""
        @inherited_concerns = Array.new(0) { "" }
        @abstract = false
        @declares_rules = false
        @inherits_rules = false
        @merged_places = { "" => "" }
        @constant_owners = { "" => "" }
        @constant_owners.delete("")
        @class_methods = Array.new(0) { "" }
        @rule_calls = RuleCall.none
        @own_names = FormNames.new(false)
        @given_plain = Array.new(0) { "" }
        @given_open = false
        @scope_keywords = Array.new(0) { "" }
      end

      attr_reader :scope_keywords

      # What a rule calls by its name (RuleScan), once each.
      def add_rule_call(call)
        return nil if @rule_calls.any? { |c| c.rule_method == call.rule_method && c.rule_use == call.rule_use }

        @rule_calls << call
        nil
      end

      # The constants a scope of the class can read, each with the class or
      # the module it is read from ("" for a private one), and the names of
      # the methods of the class.
      def assign_class_names(owners, methods)
        @constant_owners = owners
        @class_methods = methods
        nil
      end

      # The class above a model that is no model itself, as its file names
      # it: "ApplicationRecord", "ActiveRecord::Base", another abstract
      # class (ModelBases); "" for none and for Cybertrain::Model.
      def assign_model_base(name)
        @model_base = name
        nil
      end

      # That the class has no table: one of ModelBases.
      def abstract!
        @abstract = true
        nil
      end

      def abstract? = @abstract

      # That some line of the class, or of a concern it includes, adds a
      # rule or a callback as the file loads.
      def declares_rules!
        @declares_rules = true
        nil
      end

      def declares_rules? = @declares_rules || !@callback_source.source_decls.empty?

      # Whether a class of ModelBases above this one does.
      def inherits_rules? = @inherits_rules

      # Its scopes and those of its associations.
      def lambda_scopes = @scopes + @associations.flat_map { |a| a.association_scopes }

      def assign_scopes(list)
        @scopes = list
        nil
      end

      def assign_associations(list)
        @associations = list
        nil
      end

      def assign_custom_validations(list)
        @custom_validations = list
        nil
      end

      # The methods that the lines of the class define (FormScan.names_of).
      def assign_own_names(names)
        @own_names = names
        nil
      end

      # The methods without a parameter that the class, its concerns and the
      # abstract classes above it define, public or not; others: the names
      # that an alias may have been made of.
      def plain_methods(others)
        out = @own_names.plain_names(others + @given_plain)
        @given_plain.each { |n| out << n unless out.include?(n) || @own_names.form_methods.include?(n) }
        out
      end

      # Whether some line of those defines methods whose names gen cannot read.
      def names_open? = @given_open || @own_names.open_names?

      def take_plain(part)
        @given_open = true if part.names_open?
        part.plain_methods(Array.new(0) { "" }).each { |n| @given_plain << n unless @given_plain.include?(n) }
        nil
      end

      # "file:line" of a declaration on that line that names `name`: of this
      # file, or of the concern or the abstract class it came from.
      def place(line, name)
        file = @merged_places["#{line}:#{name}"]
        "#{file.nil? ? @file : file}:#{line}"
      end

      # What a concern of the file gives it, as view_methods, attr_writers and
      # all of its methods: concern_views, concern_writers, concern_methods.
      def note_concern(part)
        part.view_methods.each { |n| @concern_views << n unless @concern_views.include?(n) }
        part.attr_writers.each { |n| @concern_writers << n unless @concern_writers.include?(n) }
        part.callback_source.source_methods.each { |n| @concern_methods << n unless @concern_methods.include?(n) }
        nil
      end

      def note_place(part, line, name)
        place = part.place(line, name)
        @merged_places["#{line}:#{name}"] = place[0, place.size - line.to_s.size - 1].to_s
        nil
      end

      # What an abstract class above this one (ModelBases.merge) declares of
      # the kinds a concern's are added for as the file is read; a name this
      # class declares too stays its own.
      def take_base(part)
        @inherits_rules = part.inherits_rules? || part.declares_rules?
        part.concern_names.each { |name| @inherited_concerns << name }
        part.inherited_concerns.each { |name| @inherited_concerns << name }
        part.defined_methods.each { |n| @defined_methods << n unless @defined_methods.include?(n) }
        part.view_methods.each { |n| @view_methods << n unless @view_methods.include?(n) }
        part.condition_methods.each_with_index do |name, k|
          next if @condition_methods.include?(name)

          @condition_methods << name
          @condition_lines << part.condition_lines[k]
          note_place(part, part.condition_lines[k], name)
        end
        part.encrypted.each_with_index do |name, k|
          next if @encrypted.include?(name)

          @encrypted << name
          @encrypted_lines << part.encrypted_lines[k]
          note_place(part, part.encrypted_lines[k], name)
        end
        part.unique_columns.each_with_index do |name, k|
          @unique_columns << name
          @unique_lines << part.unique_lines[k]
          note_place(part, part.unique_lines[k], name)
        end
        part.virtual_attributes.each_with_index do |name, k|
          note_place(part, part.virtual_lines[k], name) unless @virtual_attributes.include?(name)
          add_virtual_attribute(name, part.virtual_lines[k])
        end
        part.enums.each { |e| @enums << e if @enums.none? { |own| own.enum_attr == e.enum_attr } }
        part.secure_passwords.each { |sp| add_secure_password(sp) }
        part.attr_writers.each { |w| add_attr_writer(w) }
        take_plain(part)
        ModelScan.name_scope_constants(self, part.constant_owners)
        part.constant_owners.each { |name, owner| @constant_owners[name] = owner unless @constant_owners.key?(name) }
        part.class_methods.each { |name| @class_methods << name unless @class_methods.include?(name) }
        nil
      end

      # What a concern or an abstract class declares of the other kinds.
      def take_declarations(part)
        part.custom_validations.each { |v| note_place(part, v.line, v.name) }
        part.condition_methods.each_with_index { |name, k| note_place(part, part.condition_lines[k], name) }
        part.rule_calls.each do |c|
          note_place(part, c.rule_line, c.rule_method)
          add_rule_call(c)
        end
        part.secure_tokens.each_with_index do |name, k|
          note_place(part, part.secure_token_lines[k], name) unless @secure_tokens.include?(name)
          add_secure_token(name, part.secure_token_lines[k])
        end
        part.attachments.each do |a|
          note_place(part, a.line, a.name)
          add_attachment(a)
        end
        part.rich_texts.each do |a|
          note_place(part, a.line, a.name)
          add_rich_text(a)
        end
        part.nested.each do |n|
          note_place(part, n.line, n.name)
          add_nested(n)
        end
        part.normalizes.each do |n|
          n.names.each { |name| note_place(part, n.line, name) }
          normalizes << n
        end
        part.attribute_decls.each do |a|
          next if attribute_decls.any? { |own| own.name == a.name }

          note_place(part, a.line, a.name)
          attribute_decls << a
        end
        part.store_accessors.each do |s|
          note_place(part, s.line, s.store)
          store_accessors << s
        end
        part.attribute_aliases.each do |a|
          next if attribute_aliases.any? { |own| own.alias_name == a.alias_name }

          note_place(part, a.alias_line, a.alias_name)
          attribute_aliases << a
        end
        part.attribute_lines.readonly_names.each_with_index do |name, k|
          line = part.attribute_lines.readonly_lines[k]
          note_place(part, line, name) unless @attribute_lines.readonly_names.include?(name)
          @attribute_lines.add_readonly(name, line)
        end
        if @locking_column == "" && part.locking_column != ""
          note_place(part, part.locking_line, part.locking_column)
          assign_locking_column(part.locking_column, part.locking_line)
        end
        nil
      end

      # The name with the modules around the class, which a form object's file
      # may have (FormScan), and the keyword each of them is opened with.
      def full_class_name(name, keywords)
        @class_name = name
        @scope_keywords = keywords
        nil
      end

      # What the scan read of the file: its closures as methods (ModelLift).
      def read_from(lift)
        @lift = lift
        nil
      end

      # A `has_secure_password` line (D256), once per attribute.
      def add_secure_password(info)
        @secure_passwords.each { |s| return nil if s.secure_name == info.secure_name }
        @secure_passwords << info
        nil
      end

      # A public writer the model file has (`def nick=(text)`, or
      # `attr_accessor :nick`), its name without the `=`: what
      # assign_attributes calls for a name that is no column.
      def add_attr_writer(name)
        @attr_writers << name unless @attr_writers.include?(name)
        nil
      end

      # A `has_rich_text` line (D168), once each; an AttachmentInfo whose
      # name and line are all that is read.
      def add_rich_text(info)
        @rich_texts.each { |a| return nil if a.name == info.name }
        @rich_texts << info
      end

      # A `has_one_attached` / `has_many_attached` line (D166), once each.
      def add_attachment(info)
        @attachments.each { |a| return nil if a.name == info.name }
        @attachments << info
        nil
      end

      # The superclass the `class` line names (`class Admin < User` ->
      # "User"), "" for none or the model base (ApplicationRecord,
      # Cybertrain::Model, ActiveRecord::Base); line is the class line's
      # number. A model class is an STI subclass of a model (D164).
      def assign_superclass(name, line)
        @superclass = name
        @class_line = line
        nil
      end

      # The attributes API lines (D154).
      def assign_attribute_lines(lines)
        @attribute_lines = lines
        nil
      end

      def normalizes = @attribute_lines.normalizes
      def attribute_decls = @attribute_lines.attribute_decls
      def store_accessors = @attribute_lines.store_accessors
      def attribute_aliases = @attribute_lines.attribute_aliases

      # An `accepts_nested_attributes_for` association (D151), once each.
      def add_nested(info)
        @nested.each { |n| return nil if n.name == info.name }
        @nested << info
        nil
      end

      # The column of a `self.locking_column = :name` line (D147).
      def assign_locking_column(name, line)
        @locking_column = name
        @locking_line = line
        nil
      end

      # An attribute a `confirmation:` / `acceptance:` rule reads
      # (ModelScan.virtual_attributes_of), once each.
      def add_virtual_attribute(name, line)
        return nil if @virtual_attributes.include?(name)

        @virtual_attributes << name
        @virtual_lines << line
        nil
      end

      # The element a typed empty Array of EnumInfo is declared with.
      def self.no_enums
        Array.new(0) { EnumInfo.new("", 0, "", Array.new(0) { "" }, Array.new(0) { "" }, :integer) }
      end

      # An `enum` line (docs/design.md D136).
      def add_enum(info)
        @enums << info
        nil
      end

      # A `has_secure_token` line's attribute, once each.
      def add_secure_token(name, line)
        return nil if @secure_tokens.include?(name)

        @secure_tokens << name
        @secure_token_lines << line
        nil
      end

      # validates: how many calls the class has above the `include`.
      def add_include(name, line, validates)
        @includes << name
        @include_lines << line
        @include_validates << validates
        nil
      end

      # What the file's callback lines, and its concerns', give
      # (ModelCallbackScan).
      def assign_callback_source(source)
        @callback_source = source
        nil
      end

      def add_concern(name, from)
        @concern_names << name
        @concern_from << from
        nil
      end

      # A ModelInfo with nothing declared, for callers that have no model file.
      def self.empty(file, class_name, view_methods)
        ModelInfo.new(file, class_name, view_methods, Array.new(0) { ScopeInfo.new("", "", "", "", 0) },
                      Array.new(0) { AssociationInfo.new("", :has_many, "", "", "", :none, false, false, 0) },
                      Array.new(0) { CustomValidationInfo.new("", "", "", "", "", 0) },
                      Array.new(0) { "" }, Array.new(0) { 0 }, Array.new(0) { "" }, Array.new(0) { "" },
                      Array.new(0) { 0 }, Array.new(0) { "" }, Array.new(0) { 0 })
      end
    end

    # One method of a `validate :a, :b, on: :update, if: :x, unless: :y`
    # line: `on` is the context names, space-separated ("create",
    # "create account_setup"), or "" (every context), `condition_if` / `condition_unless` a method name or "".
    #
    # kind is :method for a `validate` line; :with for each class of a
    # `validates_with` line and :rule for a `validates` key naming an app's
    # validator (`email: true`), name then the class ("EmailValidator") and
    # options the Hash's contents as written ("attributes: [:email]");
    # :associated for each name of a `validates_associated` line.
    class CustomValidationInfo
      attr_reader :file, :name, :on, :condition_if, :condition_unless, :line, :kind, :options

      def initialize(file, name, on, condition_if, condition_unless, line, kind = :method, options = "")
        @file = file
        @name = name
        @on = on
        @condition_if = condition_if
        @condition_unless = condition_unless
        @line = line
        @kind = kind
        @options = options
      end
    end

    # One `has_many` / `has_one` / `belongs_to` line of a model file (spec
    # section 7.1). `kind` is :has_many, :has_one or :belongs_to; `class_name`
    # and `foreign_key` are "" when the line does not give them (the emitter
    # infers them); `dependent` is :destroy, :delete_all (a has_one's
    # and belongs_to's `dependent: :delete` too), :nullify,
    # :restrict_with_error, :restrict_with_exception or :none;
    # `optional` and `counter_cache` are belongs_to's (false elsewhere);
    # `through_name` and `source_name` are a has_many's `through:` and
    # `source:` ("" without them; docs/design.md D93), set after `new` by
    # set_through, and `source_type` its `source_type:`. `polymorphic` is a
    # belongs_to's `polymorphic: true`, `as_name` a has_many's or has_one's
    # `as:` ("" without it): docs/design.md D94, set by `polymorphic!`
    # after construction. `primary_key` and `foreign_type` are the options'
    # columns, "" without them; `inverse_use` is :named with the name in
    # `inverse_of`, :never for `inverse_of: false`, :none for `inverse_of:
    # nil` and :automatic without the option; `default_method` is the method
    # ModelLift made of a belongs_to's `default:`; `association_scopes` holds
    # the lambda after the name, if the line has one. `kind` is
    # :has_and_belongs_to_many too, whose `join_table` and
    # `association_foreign_key` are the options' names.
    class AssociationInfo
      attr_reader :file, :kind, :name, :class_name, :foreign_key, :dependent, :optional, :counter_cache, :line,
                  :polymorphic, :as_name, :through_name, :source_name, :touch, :delegated_types,
                  :primary_key, :foreign_type, :inverse_of, :inverse_use, :default_method, :association_scopes,
                  :source_type, :join_table, :association_foreign_key, :autosave, :validate

      def initialize(file, kind, name, class_name, foreign_key, dependent, optional, counter_cache, line)
        @file = file
        @kind = kind
        @name = name
        @class_name = class_name
        @foreign_key = foreign_key
        @dependent = dependent
        @optional = optional
        @counter_cache = counter_cache
        @line = line
        @through_name = ""
        @source_name = ""
        @source_type = ""
        @join_table = ""
        @association_foreign_key = ""
        @polymorphic = false
        @as_name = ""
        @touch = ""
        @delegated_types = Array.new(0) { "" }
        @primary_key = ""
        @foreign_type = ""
        @inverse_of = ""
        @inverse_use = :automatic
        @default_method = ""
        @association_scopes = Array.new(0) { ScopeInfo.new("", "", "", "", 0) }
        @default_scoped = false
        @autosave = ""
        @validate = ""
      end

      # `autosave:` and `validate:` as the line has them, "" without.
      def set_saves(autosave, validate)
        @autosave = autosave
        @validate = validate
        nil
      end

      # Whether what it leads to is narrowed: by a scope on the line, or by
      # the other model's default_scope.
      def scoped__assoc? = !@association_scopes.empty? || @default_scoped

      def own_scope__assoc? = !@association_scopes.empty?

      def default_scoped__assoc? = @default_scoped

      def default_scope__assoc!
        @default_scoped = true
        nil
      end

      # Whether the scope takes the record that has the association.
      def owner_scoped__assoc? = own_scope__assoc? && @association_scopes[0].params != ""

      def set_association_scope(scope)
        @association_scopes << scope
        nil
      end

      def set_join_table(table, foreign_key)
        @join_table = table
        @association_foreign_key = foreign_key
        nil
      end

      def set_keys(primary_key, foreign_type)
        @primary_key = primary_key
        @foreign_type = foreign_type
        nil
      end

      def set_inverse_of(name, use)
        @inverse_of = name
        @inverse_use = use
        nil
      end

      def set_default_method(name)
        @default_method = name
        nil
      end

      # A `delegated_type` line (D164): the polymorphic belongs_to answers
      # these models, and `dependent: :destroy` destroys the record it
      # points to with this one.
      def delegated!(types, destroy)
        @delegated_types = types
        @dependent = :destroy if destroy
        nil
      end

      # A belongs_to's `touch:`: "true", or the parent's column to set as
      # well; "" without it (docs/design.md D146).
      def set_touch(touch)
        @touch = touch
        nil
      end

      def set_through(through_name, source_name, source_type = "")
        @through_name = through_name
        @source_name = source_name
        @source_type = source_type
        nil
      end

      # The polymorphic options of the line (D94).
      def polymorphic!(polymorphic, as_name)
        @polymorphic = polymorphic
        @as_name = as_name
        nil
      end
    end

    # Reads user model files as text (nothing is loaded) to find the
    # instance methods templates may call: `<%= post.summary %>` reaches
    # them through the generated `call_view_method` case table, since
    # Spinel cannot `send` a computed name (spikes/NOTES.md rule 1).
    module ModelScan
      class Error < StandardError
      end

      # Names a scope may not take: a scope is generated as a method of the
      # model's Relation and as a class method of the model, so it must not
      # replace a method either already has (NOTES rule 34: one return type
      # per name). Every method of Cybertrain::Relation (public and private),
      # of Cybertrain::TypedRelation, which every generated Relation
      # includes, and every method the generated Relation defines
      # (emit_relation, its hooks included), the class delegations
      # (ModelsEmitter::DELEGATED, Cybertrain::RelationDelegation), the generated class
      # methods (all, create, table_name, ...), the class methods of
      # Cybertrain::Model, and the Object methods both inherit that the
      # framework or Ruby calls (hash, inspect, to_s, then; raise and fail,
      # which find_by! and find call on the Relation itself). The other
      # Object methods (dup, tap, send, ...) and the Ruby keywords are
      # refused through Ident (reserved_scope_name?). script/check-reserved-names keeps it complete
      # against those files; a column name is checked by the emitter
      # (ModelValidation.check_scope_names), which knows the schema.
      RESERVED_SCOPE_NAMES = %w[
        add_row_groups__group row_group__group settle_having__group refuse_rows__group probe__group
        set_source__sql written_sql__sql add_with__sql query_text__sql set_created_with__sql refer_to__rewrite
        join_referenced__rewrite lift_referenced__rewrite give_queries__rewrite take_groups__rewrite
        take_queries__rewrite set_except__rewrite set_only__rewrite group_rows__sql from with with_recursive
        create_with reselect except only async_count async_sum async_minimum async_maximum async_average
        async_pluck async_pick async_ids
        default_scoped__sql? duplicate_sets__bulk groups_sql__order listed_columns__sql
        own_selected__sql owned_rows__bulk ranged_list__where sanitize_sql_for_assignment
        sanitize_sql_for_conditions sanitize_sql_for_order tables_sql__order uncached unscoped_block__sql
        upsert_returning__bulk whole__assoc?
        delegated_type association_name association_owner association_owner! association_through? build collection_ids
        attribute partial_updates create_with_attrs delete normalize_where_value__norm normalizes store_accessor
        normal_row__bulk normal_rows__bulk
        normalizes_values__norm? validates! collection_size__rule
        initialize binds add_where add_where_not check_not_json range_term add_where_between merge_or
        relation_shape condition_sql set_distinct set_none column_type decimal_scale binary_column? bind_for
        encrypted_column? check_not_encrypted add_where_sql set_order add_order_sql set_limit set_offset to_sql rows count exists?
        delete_all first_row last_row page add_where_like pluck_str pluck_int pluck_float count_by count_by_sql
        sum_int sum_float increment update_all update_all_sql ids batch_rows pluck_rows aggregate_cell
        order_or_id windowed? pick_row write_scope_sql select_sql json_names json_only__render own_json__render? own_to_json__render? to_json_of__render as_json_of__render json_unset__render?
        json_options__render json_both__render takes_no_hash__render?
        set_having_sql pluck pick minimum_int minimum_float minimum_time maximum_int maximum_float maximum_time
        average sum_float_sql minimum_float_sql maximum_float_sql average_sql sum_int_by sum_float_by
        minimum_int_by minimum_float_by minimum_time_by maximum_int_by maximum_float_by maximum_time_by average_by
        aggregate_expr aggregate_arg grouped_by grouped_cell int_totals float_totals int_cells float_cells
        time_cells refuse_having select_from_sql having_sql
        add_include includes_names records_preloaded? mark_records_preloaded drop_preloaded preload_association
        set_select select missing_columns record_columns_sql load_record
        load_one preload_included
        statement_name__sql
        add_nested_include nested_include_paths include_path preload_nested
        includes preload preloaded empty? any? none? many?
        where not where_sql where_like where_between or order order_sql limit offset distinct none to_a each
        first last find_by find_by! find find_or_create_by find_or_initialize_by destroy_all find_each size
        record_from_row empty_records record_column_names same_relation build_record record_class_name
        check_include dup
        all create create! from_row table_name column_names human_attribute_name new name class
        validates before_validation before_save after_save before_create after_create before_update
        after_update before_destroy after_destroy validators_for now_string
        after_commit after_create_commit after_update_commit after_destroy_commit after_save_commit after_rollback
        log__transaction log_made__transaction run_transaction_callbacks destroy_dependent__assoc
        after_validation around_save around_create around_update around_destroy before_commit after_find
        after_initialize skip_callback chosen_records__transaction note_include__callbacks unique_records__transaction
        run_before_commit_callbacks__transaction add_line__callbacks framework_line__callbacks build_owned__assoc loaded_before__assoc
        dependent_line__assoc dependent_parent_line__assoc default_line__assoc
        association_line__assoc association_link__assoc written_link__assoc held_target__assoc hold_built__assoc
        append clear concat push replace autosaved__assoc beside_rows__assoc create_owned__assoc
        delete_association__assoc delete_rows__write given__assoc keep_loaded__assoc loaded_rows__assoc made__assoc
        merge_held__assoc nested_row__assoc no_links__assoc part__assoc! push__assoc refuse_list__assoc
        refuse_type__assoc remove__assoc remove_found__assoc rowless__assoc? typed_record__assoc
        uncount_rows__assoc unkeyed__assoc held_unread__assoc? made_attributes__assoc merged_rows__assoc
        own_made__assoc plain_rows__assoc replace_rows__assoc typed_rows__assoc
        destroy_each__write end_records__transaction keep_read__assoc refuse_association__assoc rekey__assoc
        replace_ids__assoc undo_savepoint__transaction without__assoc
        build_tables__callbacks check_event__callbacks commit_actions__callbacks concern_place__callbacks
        condition_name__callbacks conditions__callbacks contexts__callbacks declare__callbacks
        inherit_declarations__callbacks primary_abstract_class abstract_class=
        names__callbacks no_names__callbacks note_lineage__callbacks callbacks_for table__callbacks
        transaction upsert upsert_into scope encrypts refuse_encrypted has_many has_one belongs_to validates_foreign_key validate
        has_and_belongs_to_many
        add_validators__rule add_own_rules__rule own_rule_below__rule? validates_absence_of validates_acceptance_of validates_comparison_of
        validates_confirmation_of validates_exclusion_of validates_format_of validates_inclusion_of
        validates_length_of validates_numericality_of validates_presence_of validates_size_of validates_uniqueness_of
        model_concern_insert_at model_concern_insert_done validates_with validates_associated validates_each
        custom_validation_keys after_touch update_counters increment_counter decrement_counter touch_names touch_all?
        set_lock locking_column__lock locking_column locking_column= locking_enabled? with_lock lock! lock
        joins left_outer_joins left_joins missing associated add_join_specs add_presence_joins join_through
        join_fragments join_table_names add_join join_on join_type own_column qualify join_path
        keyset_page keyset_cursor_text keyset_terms check_keyset_column check_keyset_values keyset_values
        keyset_ids_term keyset_rows keyset_beyond keyset_select
        insert_all insert_all! upsert_all insert_all_into no_decimal_scales no_column_types no_encrypted_columns bulk_method_name
        bulk_empty_row bulk_given bulk_column bulk_columns bulk_cells typed_bind bulk_conflict_sql bulk_returned_row
        bulk_updated_columns bulk_write_and_select bulk_key_rows bulk_key_index bulk_found_row bulk_index_rows bulk_row_key bulk_unique_key
        has_secure_token generate_unique_secure_token secure_token_length has_secure_password generates_token_for
        find_by_token_for find_by_token_for! row_found__sql?
        credential__secure finders__secure token_key__secure token_label__secure enum enum_stored enum_cell enum_column?
        accepts_nested_attributes_for nested_all_blank? nested_assignable nested_destroy? nested_entries nested_errors
        nested_id nested_index? nested_not_found! nested_single nested_string_keys
        enum_rows enum_row has_one_attached has_many_attached has_rich_text
        sum_decimal minimum_decimal maximum_decimal sum_decimal_by pluck_decimal exact_scale exact_scale!
        exact_scale_of exact_decimal_column exact_cell exact_keys grouped_exact check_not_exact check_exact_sql
        add_conditions__where add_conditions_not__where add_condition__where add_joined__where add_association__where
        add_polymorphic__where add_polymorphic_list__where add_term__where fold_terms__where clear_terms__where
        where_columns__where where_bind_counts__where value_term__where list_term__where
        range_end__where association_key__where association_type__where association_targets__where
        association_target__where association_table__where of_table__where model_table__where cut_terms__where
        typed_value__where record_class_names__where
        selected_nothing__where? subquery_column__where subquery_sql__where delete_by
        check_exact_order check_exact_update sql_names? word_char? plain_order_term? lower_bind upper_bind
        add_eager_joins__rewrite add_excluded__rewrite add_excluding__rewrite add_merge__rewrite add_order_hash__order
        add_order_terms__order add_order_words__order add_orders__order append_order__order cell_sql__pluck
        check_excluded__rewrite clear_order__order common_column__where condition_binds__where
        drop_joins__rewrite drop_terms__rewrite eager_load excluding give_merge__rewrite
        in_order_of invert_where joined_binds__order merge order_column__order order_joined__order
        order_primary__order order_term__order order_text__order references reorder reverse_order rewhere
        set_in_order_of__order set_inverted__rewrite set_reorder__order set_reversed__order set_rewhere__rewrite
        set_unscope__rewrite subquery_binds__where subquery_of__where take_merged_joins__rewrite
        take_merged_loads__rewrite take_merged_order__rewrite take_merged_rest__rewrite take_merged_terms__rewrite
        take_merged_window__rewrite unscope unscope_column__rewrite unscope_part__rewrite unscoped
        whole_table__rewrite without write_binds__order
        add_eager_join__rewrite association_joins__rewrite check_joined_as__rewrite
        check_named_joins__rewrite drop_eager__rewrite from_sql__order merge_eager__rewrite named_joins__rewrite
        ranked_sql__order record_cells__order? repeats_records__order? set_part__rewrite
        take_part__rewrite where_joins__where name_terms__where joined_names__where
        advance__batch any_row__find batch_cursor__batch batch_records__batch bare__batch? bound__batch
        build_given_id__write each_with_index find_beside__write first_or_create__write map most_ids__batch walk_batches__batch warn_order__batch
        condition__batch count_cells__sql create_or_find__write create_or_find_by
        create_or_find_by! destroy destroy_by direction__batch each_record equalities__rewrite find_all__write
        find_in_batches find_or_create_by! find_sole_by first! first_or_create first_or_create! first_or_initialize
        found__write! id__batch ids_in_window__find in_batches insert insert! keep_common__where last! locked_cells__sql
        literal__sanitize literal_sql__sanitize locked_rows__sql missing_ids__find narrow_to_batch__batch
        not_found__find nth__write nth_row__find ordered__find? sanitize_sql sanitize_sql_array sanitize_sql_like save_built__write second size__batch
        skip__batch sole take take! third touch_all unwindow__find update update_columns__sql
        update_text__sql upsert_row__bulk sti_row__bulk sti_rows__bulk
        add_dotted__where grouped_records__sql no_rows__sql? check_json_state
        column_name__alias own_column__alias alias_attribute attr_readonly
        add_eager_load__copy add_includes__copy add_preload__copy chained__copy initialize_copy joined_binds__copy no_owners__assoc
        add_keyed__where association_inverse! association_primary__where preloaded_inverse__assoc? set_inverse__assoc
        own_joins__copy own_terms__copy share_terms__copy append_terms__rewrite scoped__assoc
        add_owner__assoc association_readonly! check_writable__assoc eager_loaded__assoc? give_step_scope__assoc
        join_step__assoc middle_values__assoc new_records__assoc owned__assoc owner_rows__assoc
        scope_last_join__assoc take_step_scope__assoc add_lifted_keys__assoc check_names_table__assoc
        check_way__assoc keyed__assoc lifted__assoc? take_mark__assoc take_parts__assoc unscoped_parts__assoc
        check_preload__assoc check_way_scope__assoc give_scope__assoc joined_on__assoc joined__assoc?
        pushed_values__assoc take_scope__assoc
        second! third! fourth fourth! fifth fifth! forty_two forty_two! second_to_last second_to_last!
        third_to_last third_to_last! one? sum cut__find? nth_from_last__find first_records__find
        last_records__find in_order__find
        add_having__calc add_included__calc add_records__calc alias__calc attribute__calc? calculate calculated__calc
        check_includes__calc check_key_names__calc check_plucked__calc column__calc count_rows__sql counted_select__calc
        idless__sql? selected_rows__sql
        every_row__calc? counts_once__calc? keep_loads__rewrite decrypted_cell__calc empty_cells empty_groups__calc
        function__calc function_column__calc group having group_column__calc group_columns__calc group_records__calc
        grouped__calc grouped_binds__calc grouped_sql__calc joined_column__calc joined_with__calc knows_columns__calc?
        loaded_cells__calc maximum minimum named_column__calc names__calc no_rows__calc operation__calc plucked__calc
        read_cell__calc refuse_column__calc repeated_include__calc sql_column__calc typed_cell
        primary_key primary_key= implicit_order_column implicit_order_column= collection_text_ids nested_text_id
        asked_key__id cell_key__id collection_ids__id default_order__id given_id__write id_asked__find
        id_order__order? id_rows__id implicit_order__id key_name__id key_named__bulk keyed_row__bulk keyed_rows__bulk
        set_default_order__id text_key__id? uuid_key__id?
        add_literal__where add_selected__sql asked_sql__sql bound_sql__sql selects_sql__sql? take_merged_select__rewrite
        default_scope default__scope find_by_sql unscoped__sti written_binds__sanitize
        arel arel_table as exists connection lease_connection with_connection
        hash inspect to_s then raise fail
      ]

      # What reads a relation as a list of its records, the methods of
      # cybertrain/relation/records.rb that RESERVED_SCOPE_NAMES does not
      # have: a scope may not take these either, as in Rails. The model class
      # does not answer them, so a class method may (`def self.filter`).
      # script/check-reserved-names compares the list with that file.
      LIST_NAMES = %w[
        all? as_json blank? chunk_while collect collect_concat compact compact_blank cycle detect drop
        drop_while each_cons each_entry each_slice each_with_object entries exclude? filter filter_map
        find_all find_index flat_map group_by in_groups_of include? including index index_by index_with
        inject intersect? join length load load_async loaded? max max_by member? min min_by minmax minmax_by partition presence
        present? records reduce reject reload reset reverse reverse_each rindex rotate sample shuffle slice
        slice_when sort sort_by take_while tally to_ary to_h to_json uniq zip
      ].freeze

      # The macros of Cybertrain::Model gen reads; most do nothing at run
      # time, so one the scan passed over would be lost without a word.
      # script/check-reserved-names compares it with model.rb.
      MACROS = %w[accepts_nested_attributes_for alias_attribute attr_readonly attribute belongs_to default_scope
                  delegated_type encrypts enum generates_token_for has_and_belongs_to_many has_many
                  has_many_attached has_one has_one_attached has_rich_text has_secure_password has_secure_token
                  normalizes scope store_accessor validate validates validates_absence_of validates_acceptance_of
                  validates_associated validates_comparison_of validates_confirmation_of validates_each
                  validates_exclusion_of validates_format_of validates_inclusion_of validates_length_of
                  validates_numericality_of validates_presence_of validates_size_of validates_uniqueness_of
                  validates_with].freeze

      # An `include` line, on one line (settled).
      INCLUDE_LINE = /\A\s*include\s+((?:::)?[A-Z][\w:]*(?:\s*,\s*(?:::)?[A-Z][\w:]*)*)\s*(?:#.*)?\z/

      # How each is written, for the refusal of one gen cannot read.
      MACRO_USAGE = {
        "accepts_nested_attributes_for" => "accepts_nested_attributes_for :name, allow_destroy: true",
        "alias_attribute" => "alias_attribute :new_name, :name",
        "attr_readonly" => "attr_readonly :name",
        "attribute" => "attribute :name, :integer, default: 0",
        "belongs_to" => "belongs_to :name, option: value",
        "default_scope" => "default_scope { ... }",
        "delegated_type" => "delegated_type :name, types: %w[Model Other]",
        "encrypts" => "encrypts :name",
        "enum" => "enum :name, [:one, :other]",
        "generates_token_for" => "generates_token_for :purpose, expires_in: 1.hour do |record|",
        "has_and_belongs_to_many" => "has_and_belongs_to_many :name, option: value",
        "has_many" => "has_many :name, option: value",
        "has_many_attached" => "has_many_attached :name",
        "has_one" => "has_one :name, option: value",
        "has_one_attached" => "has_one_attached :name",
        "has_rich_text" => "has_rich_text :name",
        "has_secure_password" => "has_secure_password",
        "has_secure_token" => "has_secure_token :name",
        "normalizes" => "normalizes :name, with: -> value { value.strip }",
        "scope" => "scope :name, ->(args) { ... }",
        "store_accessor" => "store_accessor :column, :key",
        "validate" => "validate :method",
        "validates" => "validates :name, presence: true",
        "validates_absence_of" => "validates_absence_of :name",
        "validates_acceptance_of" => "validates_acceptance_of :name",
        "validates_associated" => "validates_associated :name",
        "validates_comparison_of" => "validates_comparison_of :name, greater_than: 0",
        "validates_confirmation_of" => "validates_confirmation_of :name",
        "validates_each" => "validates_each :name do |record, attr, value|",
        "validates_exclusion_of" => "validates_exclusion_of :name, in: [\"one\"]",
        "validates_format_of" => "validates_format_of :name, with: /x/",
        "validates_inclusion_of" => "validates_inclusion_of :name, in: [\"one\"]",
        "validates_length_of" => "validates_length_of :name, maximum: 9",
        "validates_numericality_of" => "validates_numericality_of :name",
        "validates_presence_of" => "validates_presence_of :name",
        "validates_size_of" => "validates_size_of :name, maximum: 9",
        "validates_uniqueness_of" => "validates_uniqueness_of :name",
        "validates_with" => "validates_with NameValidator"
      }.freeze

      # Whether a scope may not be called `name`: a name of class_and_relation?
      # or one a relation has as a list (LIST_NAMES).
      def self.reserved_scope_name?(name) = LIST_NAMES.include?(name) || class_and_relation?(name)

      # Whether the class and the relation of every model have `name`, or no
      # method may: RESERVED_SCOPE_NAMES, an Object method
      # (Ident::SHADOWING_COLUMN_NAMES) or a Ruby keyword.
      def self.class_and_relation?(name)
        RESERVED_SCOPE_NAMES.include?(name) || Ident.shadowing_column?(name) || Ident.keyword?(name)
      end

      # -> ModelInfo, or nil when the source has no `class X` line.
      # view_methods are the public `def name` methods without parameters,
      # in source order; class methods (`def self.x`) are ignored.
      #
      # The class is the one named after the file, else the first with a
      # model base for its superclass, else the first (class_line_of). The
      # lines are SourceView's: no comments, no heredoc bodies.
      #
      # The scan is line based and uses indentation to see block structure:
      # it stops at the `end` that closes the model class (so a second class
      # later in the file contributes nothing), and it skips everything
      # inside a nested `class << self`, `class X` or `module X` block, whose
      # `def`s are not instance methods of the model. A one-line
      # `class << self; ...; end` is skipped as a whole.
      #
      # scopes are the class-level `scope :name, ->(params) { body }` lines,
      # in source order (scope_on). A `scope` line of any other shape, or a
      # scope named like a Relation method (RESERVED_SCOPE_NAMES) or like an
      # earlier scope, raises Error with the file and line.
      #
      # associations are the class-level `has_many`, `has_one` and
      # `belongs_to` lines, in source order (association_on): one line each,
      # literal options only; any other shape raises Error with the file and
      # line.
      #
      # A macro (MACROS) the scan would pass over is an Error too (D190,
      # refuse_unread, refuse_outside).
      #
      # An `include` line brings in the concerns it names from `concerns`
      # (ConcernScan.expand: depth first, each once per model), each read by
      # scan_concern and added where the `include` stands (merge_concern);
      # a name that is not a concern (`include Comparable`) is left to Ruby.
      # `include A, B` brings in B, then A, as Module#include does. within
      # names the concerns whose `included` body is being read (an
      # `include` in one is expanded too; a cycle through them raises).
      #
      # bases: the abstract classes a model may inherit from
      # (ModelBases.scan_dir), whose declarations are added to its own.
      # above: the concerns the model's STI parents include, which an
      # `include` here brings in no second time, as in Ruby.
      # places: the classes of app/models (ModelPlaces.scan_dir), which say
      # what class a superclass names; none reads it as written.
      def self.scan_source(file, source, concerns = ConcernScan.no_concern_infos, within = Array.new(0) { "" },
                           bases = ModelBases.none, above = Array.new(0) { "" }, places = ModelPlace.none)
        # A concern's text is lifted already (scan_concern).
        lift = within.empty? ? model_lift(file, source) : ClosureLift.unchanged(source)
        source = settled(file, lift.lift_text)
        class_name = ""
        superclass = ""
        class_line = 0
        class_indent = -1
        skip_indent = -1
        # The indent of the instance method whose body the scan is in (-1:
        # none): a `scope` line in there is code (`scope = Post.all`), not
        # the macro.
        def_indent = -1
        methods = Array.new(0) { "" }
        scopes = Array.new(0) { ScopeInfo.new("", "", "", "", 0) }
        associations = Array.new(0) { AssociationInfo.new("", :has_many, "", "", "", :none, false, false, 0) }
        validations = Array.new(0) { CustomValidationInfo.new("", "", "", "", "", 0) }
        conditions = Array.new(0) { "" }
        condition_lines = Array.new(0) { 0 }
        defined = Array.new(0) { "" }
        encrypted = Array.new(0) { "" }
        encrypted_lines = Array.new(0) { 0 }
        secure_tokens = Array.new(0) { "" }
        secure_token_lines = Array.new(0) { 0 }
        attachments = AttachmentInfo.none
        rich_texts = AttachmentInfo.none
        secure_passwords = SecurePasswordInfo.none
        writers = Array.new(0) { "" }
        locking_column = ""
        locking_line = 0
        nested = Array.new(0) { NestedInfo.new("", false, false, false, 0) }
        attribute_lines = AttributesScan::AttributeLines.new
        enums = ModelInfo.no_enums
        unique = Array.new(0) { "" }
        unique_lines = Array.new(0) { 0 }
        virtuals = Array.new(0) { "" }
        virtual_lines = Array.new(0) { 0 }
        includes = Array.new(0) { "" }
        include_lines = Array.new(0) { 0 }
        include_validates = Array.new(0) { 0 }
        callback_source = ModelCallbackSource.new
        concern_names = Array.new(0) { "" }
        concern_from = Array.new(0) { 0 }
        validates_calls = 0
        model_base = ""
        base = nil
        parts = ModelBases.none
        rule_calls = RuleCall.none
        in_private = false
        lineno = 0
        view = model_view(file, source)
        first_line = class_line_of(file, view, within)
        view.lines.each do |raw|
          lineno += 1
          line = raw.strip
          code = view.codes[lineno - 1].to_s.strip
          next if line == ""

          indent = SourceText.indent_of(raw)
          # `private def x`: x is a method of the class, called by no template.
          hidden_def = false
          if line.match?(ControllerScan::VISIBILITY)
            hidden_def = !line.start_with?("public")
            line = line.sub(ControllerScan::VISIBILITY, "")
          end
          # `validates! :a, presence: true`, read as `validates`.
          if line.start_with?("validates! ") || line.start_with?("validates!(")
            line = "validates#{line[10, line.size - 10]}"
            code = "validates#{code[10, code.size - 10]}"
          end
          if class_name != "" && indent > class_indent
            refuse_unread(file, view, lineno, def_indent, skip_indent, def_indent >= 0 ? def_indent : class_indent)
          end
          if class_name == ""
            # A CurrentAttributes class has no table (CurrentScan, D157).
            return nil if CurrentScan.current_class_line?(line)

            next if lineno < first_line

            class_name = class_name_in(line)
            if class_name != ""
              class_indent = indent
              class_name = full_class_name(file, source, lineno, class_name) if within.empty?
              placed = ModelPlaces.class_named(places, class_name)
              written = placed.nil? ? written_superclass(line).delete_prefix("::") : placed.place_super.delete_suffix("?")
              superclass = MODEL_BASES.include?(written) ? "" : written
              model_base = written
              model_base = "" if model_base == "Cybertrain::Model" || !within.empty?
              base = ModelBases.find(bases, model_base)
              superclass = "" unless base.nil?
              model_base = "" unless superclass == ""
              class_line = lineno
            end
          elsif skip_indent >= 0
            skip_indent = -1 if indent == skip_indent && SourceText.closing_end?(line)
          elsif indent <= class_indent && SourceText.closing_end?(line)
            break
          elsif def_indent >= 0 && indent == def_indent && SourceText.closing_end?(line)
            def_indent = -1
          elsif SourceText.opens_block?(line)
            skip_indent = indent unless SourceText.one_line_block?(line)
          elsif def_indent < 0 && scope_line?(line)
            scopes << scope_on(file, line, lineno, scopes)
          elsif def_indent < 0 && association_kind(line) != ""
            associations << association_on(file, line, lineno, associations)
          elsif def_indent < 0 && macro_line?(line, "delegated_type")
            associations << delegated_type_on(file, line, lineno, associations)
          elsif def_indent < 0 && validates_line?(line)
            validates_calls += 1
            collect_validates(file, line, lineno, conditions, condition_lines, unique, unique_lines, virtuals,
                              virtual_lines, validations, code)
            RuleScan.calls_on(call_parts(line, "validates", code), lineno).each { |c| rule_calls << c }
          elsif def_indent < 0 && RuleScan.macro_of(line) != ""
            validates_calls += 1
            text = RuleScan.as_validates(line, code, line)
            code = RuleScan.as_validates(line, code, code)
            collect_validates(file, text, lineno, conditions, condition_lines, unique, unique_lines, virtuals,
                              virtual_lines, validations, code)
            RuleScan.calls_on(call_parts(text, "validates", code), lineno).each { |c| rule_calls << c }
          elsif def_indent < 0 && validate_line?(line)
            validates_calls += 1
            validate_on(file, line, lineno).each { |v| validations << v }
          elsif def_indent < 0 && macro_line?(line, "validates_with")
            validates_calls += 1
            validates_with_on(file, line, lineno).each { |v| validations << v }
            RuleScan.listed_attributes(call_parts(line, "validates_with"), lineno).each { |c| rule_calls << c }
          elsif def_indent < 0 && macro_line?(line, "validates_associated")
            validates_calls += 1
            validates_associated_on(file, line, lineno).each { |v| validations << v }
          elsif def_indent < 0 && macro_line?(line, "validates_each")
            validates_calls += 1
            head = line
            at = head.index(" do")
            at = head.index("{") if at.nil?
            head = head[0, at] unless at.nil?
            made = head.match(/\bwith: :(validates_each_l\w+)/)
            rule_calls << RuleCall.new(made[1].to_s, :each, lineno) unless made.nil?
            RuleScan.attributes_on(call_parts(head, "validates_each"), lineno).each { |c| rule_calls << c }
            collect_conditions(file, head, lineno, conditions, condition_lines, code[0, head.size].to_s)
          elsif def_indent < 0 && encrypts_line?(line)
            encrypts_on(file, line, lineno).each do |name|
              next if encrypted.include?(name)

              encrypted << name
              encrypted_lines << lineno
            end
          elsif def_indent < 0 && attachment_line?(line)
            attachments << attachment_on(file, line, lineno)
          elsif def_indent < 0 && rich_text_line?(line)
            rich_texts << rich_text_on(file, line, lineno)
          elsif def_indent < 0 && secure_token_line?(line)
            secure_tokens << secure_token_on(file, line, lineno)
            secure_token_lines << lineno
          elsif def_indent < 0 && SecurePasswordEmitter.line?(line)
            validates_calls += 1
            secure_passwords << secure_password_on(file, line, lineno)
          elsif def_indent < 0 && nested_line?(line)
            nested_on(file, line, lineno).each { |n| nested << n }
          elsif def_indent < 0 && AttributesScan.line?(line)
            AttributesScan.collect(file, line, lineno, attribute_lines,
                                   literals_of(file, source, concerns, concern_names, base))
          elsif def_indent < 0 && macro_line?(line, "default_scope")
            scopes << default_scope_on(file, line, lineno, scopes)
          elsif def_indent < 0 && macro_line?(line, "generates_token_for")
            made = line.match(/\bwith: :(generates_token_for_l\w+)/)
            rule_calls << RuleCall.new(made[1].to_s, :value, lineno) unless made.nil?
          elsif def_indent < 0 && locking_column_line?(line)
            locking_column = locking_column_on(file, line, lineno)
            locking_line = lineno
          elsif def_indent < 0 && EnumScan.enum_line?(line)
            validates_calls += 1
            enums << enum_on(file, line, lineno, enums, literals_of(file, source, concerns, concern_names, base))
          elsif def_indent < 0 && raw.match?(INCLUDE_LINE)
            names_text = ""
            im = raw.match(INCLUDE_LINE)
            names_text = im[1].to_s if im
            # Module#include takes its arguments last to first.
            # A concern written relative to its module (ConcernScan.resolve_include):
            # a model's nesting is the class; a concern read as a model
            # (scan_concern) has its own module and the ones around it.
            owner = within.empty? ? class_name : within.last.to_s
            nesting = ConcernScan.lookup_nesting(owner, within.empty? ? "" : ConcernScan.enclosing(owner))
            names_text.split(",").reverse.each do |part|
              name = ConcernScan.resolve_include(part.strip, nesting, concerns, "#{ControllerScan.app_path(file)}:#{lineno}: ")
              includes << name
              include_lines << lineno
              include_validates << validates_calls
              ConcernScan.expand([name], concerns).each do |c|
                next if concern_names.include?(c.concern_name)
                # As Module#include of a module that a class above has.
                next if above.include?(c.concern_name) || (!base.nil? && ModelBases.concern?(base, c.concern_name))

                scanned = scan_concern(c, concerns, within, above)
                parts << scanned
                concern_names << c.concern_name
                concern_from << includes.size - 1
                merge_concern(scanned, scopes, associations, validations, conditions, condition_lines, defined,
                              methods, encrypted, encrypted_lines, unique, unique_lines)
                scanned.virtual_attributes.each_with_index do |name, k|
                  next if virtuals.include?(name)

                  virtuals << name
                  virtual_lines << scanned.virtual_lines[k]
                end
                scanned.enums.each { |e| enums << checked_enum(e, enums) }
                scanned.secure_passwords.each { |sp| secure_passwords << sp }
                callback_source.merge_source(scanned.callback_source)
                scanned.attr_writers.each { |w| writers << w }
                # The concerns its `included` body includes, spliced after it.
                scanned.concern_names.each do |inner|
                  next if concern_names.include?(inner)

                  concern_names << inner
                  concern_from << includes.size - 1
                end
              end
            end
          elsif def_indent < 0 && ClassMacros.in?(line)
            ClassMacros.methods_at(view, lineno - 1, ControllerScan.app_path(file), source).each do |name|
              defined << name unless defined.include?(name)
              if name.end_with?("=")
                writers << name.delete_suffix("=")
              elsif !hidden_def && !methods.include?(name)
                methods << name
              end
            end
          elsif def_indent < 0 && ModelBases.database_call?(line)
            ModelBases.refuse_database(file, lineno, line)
          elsif line == "private" || line == "protected"
            in_private = true
          elsif line == "public"
            in_private = false
          else
            defined_name = def_name(line)
            defined << defined_name if def_indent < 0 && defined_name != "" && !defined.include?(defined_name)
            if Unread.include_line?(code)
              ConcernScan.refuse_unread_include("#{lineno} #{view.code_of(lineno - 1, view.statement_end(lineno - 1))}",
                                                concerns, ControllerScan.app_path(file))
            end
            unless in_private || hidden_def
              name = view_method_name(line)
              methods << name if name != "" && !methods.include?(name)
              if def_indent < 0
                # An attr_accessor's names may go on over the next lines.
                whole = line.start_with?("attr_") ? view.text_of(lineno - 1, view.statement_end(lineno - 1)) : line
                writers_on(whole.strip).each { |w| writers << w }
              end
            end
          end
          def_indent = indent if class_name != "" && def_indent < 0 && skip_indent < 0 && def_opens_body?(line)
        end
        return nil if class_name == ""

        refuse_outside(file, view, class_line, class_name)
        # A concern's come from its file as written (scan_concern).
        callback_source.merge_source(callbacks_in(file, view, class_line)) if within.empty?

        info = ModelInfo.new(file, class_name, methods, scopes, associations, validations, conditions, condition_lines,
                             defined, encrypted, encrypted_lines, unique, unique_lines)
        includes.each_with_index { |name, k| info.add_include(name, include_lines[k], include_validates[k]) }
        concern_names.each_with_index { |name, k| info.add_concern(name, concern_from[k]) }
        secure_tokens.each_with_index { |name, k| info.add_secure_token(name, secure_token_lines[k]) }
        attachments.each { |a| info.add_attachment(a) }
        rich_texts.each { |a| info.add_rich_text(a) }
        secure_passwords.each { |sp| info.add_secure_password(sp) }
        writers.each { |w| info.add_attr_writer(w) }
        info.assign_locking_column(locking_column, locking_line) unless locking_column == ""
        info.assign_superclass(superclass, class_line)
        info.read_from(lift)
        info.assign_callback_source(callback_source)
        nested.each { |n| info.add_nested(n) }
        info.assign_attribute_lines(attribute_lines)
        enums.each { |e| info.add_enum(e) }
        virtuals.each_with_index { |name, k| info.add_virtual_attribute(name, virtual_lines[k]) }
        rules = validates_calls > 0 || !secure_tokens.empty? || parts.any? { |x| x.declares_rules? }
        info.declares_rules! if rules
        rule_calls.each { |c| info.add_rule_call(c) }
        info.assign_own_names(FormScan.names_of(file, source, class_line, false))
        parts.each { |x| info.take_plain(x) }
        parts.each { |x| info.note_concern(x) }
        parts.each { |x| info.take_declarations(x) }
        note_class_names(info, file, source, class_line, within, concerns, places)
        above.each { |name| info.inherited_concerns << name }
        info.assign_model_base(model_base)
        ModelBases.merge(info, base) unless base.nil?
        info
      end

      # The callback lines of the class or module that opens on line first
      # (ModelCallbackScan), its refusals as Errors of this scan.
      def self.callbacks_in(file, view, first)
        ModelCallbackScan.scan_lines(file, view, first, ModelCallbackScan.closing_line(view, first))
      rescue ArgumentError => e
        raise Error, e.message
      end

      # The file with its closures as methods (ModelLift), a refusal as an
      # Error of this scan.
      def self.model_lift(file, source)
        ModelLift.lifted(file, source)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # The source with each declaration on its first line, a refusal as an
      # Error of this scan.
      def self.settled(file, source)
        DeclarationLines.of(file, source, MACROS + ["include"])
      rescue ArgumentError => e
        raise Error, e.message
      end

      # SourceView's refusal as an Error of this scan.
      def self.model_view(file, source)
        SourceView.of(file, source)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # The line (1-based) of the class a model file is read for: the one
      # named after the file (post.rb -> Post), else the first whose
      # superclass is a model base, else the first; 0 without a class, and
      # for a concern read as a model (within).
      def self.class_line_of(file, view, within)
        return 0 unless within.empty?

        spans = Unread.class_spans(view)
        expected = Inflector.camelize(File.basename(file, ".rb"))
        spans.each { |s| return s.span_first if s.span_name.split("::").last.to_s == expected }
        # One in another class of the file (`class Account`, `class Import`).
        ModelPlaces.places_in(file, view.view_source).each do |place|
          return place.place_line if place.place_super != "" && place.place_name.split("::").last.to_s == expected
        end
        spans.each { |s| return s.span_first if MODEL_BASES.include?(s.span_super) }
        spans.empty? ? 0 : spans[0].span_first
      end

      # The class on line first as the modules and classes around it name it:
      # "Feeds::Source" of `class Source` in `module Feeds`.
      def self.full_class_name(file, source, first, name)
        ModelPlaces.places_in(file, source).each { |place| return place.place_name if place.place_line == first }
        name.delete_prefix("::")
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Raises Error for a macro of the class body that scan_source passes
      # over: a spelling none of its readers takes (`has_many "posts"`), one
      # behind another statement or in a block, one in a method or nested
      # class (def_indent, skip_indent; -1 for none) whose `end` is not
      # aligned.
      def self.refuse_unread(file, view, lineno, def_indent, skip_indent, open_indent)
        raw = view.codes[lineno - 1].to_s
        code = raw.strip
        macro = Unread.macro_at(code, MACROS)
        why = ""
        if def_indent >= 0 || skip_indent >= 0
          open = skip_indent >= 0 ? skip_indent : open_indent
          why = Unread.swallowed_text(macro) if macro != "" && SourceText.indent_of(raw) <= open
        else
          # The readers of these refuse what follows them on the line.
          whole = ["scope", "default_scope", "has_many", "has_one", "belongs_to", "has_and_belongs_to_many",
                   "validate"].include?(macro)
          hidden = whole ? "" : Unread.hidden_macro(code, MACROS, macro == "" && !code.start_with?("def "))
          if hidden != ""
            why = Unread.hidden_text(hidden)
          elsif macro != "" && !macro_read?(view.lines[lineno - 1].to_s.strip, macro)
            why = "gen cannot read this #{macro}; write it as #{MACRO_USAGE[macro]}"
          end
        end
        return nil if why == ""

        raise Error, "#{file}:#{lineno}: #{why}"
      end

      # Whether one of scan_source's readers takes `line`, a call of macro
      # (and reads it, or refuses it with a message of its own).
      def self.macro_read?(line, macro)
        case macro
        when "scope" then scope_line?(line)
        when "has_many", "has_one", "belongs_to", "has_and_belongs_to_many" then association_kind(line) == macro
        when "validates" then validates_line?(line)
        when "validate" then validate_line?(line)
        when "encrypts" then encrypts_line?(line)
        when "enum" then EnumScan.enum_line?(line)
        else !line.start_with?("self.")
        end
      end

      # Raises Error for a macro outside the model class gen reads: outside
      # every class, on a `class` line, or in another model of the file.
      def self.refuse_outside(file, view, class_line, class_name)
        spans = Unread.class_spans(view)
        at = Unread.outside_line(view, MACROS, spans)
        why = at == 0 ? "" : Unread.outside_text(view, Unread.macro_at(view.codes[at - 1].to_s.strip, MACROS))
        spans.each do |span|
          next unless why == ""

          other = span.span_first != class_line
          next if other && !MODEL_BASES.include?(span.span_super) && span.span_super != class_name

          at = span.span_first
          hidden = Unread.hidden_macro(view.codes[at - 1].to_s.strip, MACROS, false)
          if hidden != ""
            why = Unread.hidden_text(hidden)
          elsif other && declares?(view, span)
            why = "gen reads one model a file; move #{span.span_name} to a file named after it in app/models"
          end
        end
        return nil if why == ""

        raise Error, "#{file}:#{at}: #{why}"
      end

      # Whether the class of span calls one of MACROS or a callback's, in its
      # own body: what a module or a class in it declares is not the class's.
      def self.declares?(view, span)
        i = span.span_first
        while i < span.span_last
          code = view.codes[i].to_s.strip
          i += 1
          if code.match?(/\A(?:module|class)\s/) && !SourceText.one_line_block?(code)
            i = ConcernScan.skip_block(view.codes, i, SourceText.indent_of(view.codes[i - 1].to_s))
            next
          end
          return true if Unread.macro_at(code, MACROS) != "" || ModelCallbackScan.callback_line?(code)
        end
        false
      end

      # What a model concern declares, read as a model: concern_source of
      # its file, so every line keeps its number and errors name the
      # concern's file. An `include` in its `included` body is expanded
      # against concerns; within names the concerns already being read
      # (a cycle through `included` bodies raises); above as scan_source's.
      def self.scan_concern(concern, concerns, within, above)
        if within.include?(concern.concern_name)
          chain = Array.new(0) { "" }
          started = false
          within.each do |w|
            started = true if w == concern.concern_name
            chain << w if started
          end
          chain << concern.concern_name
          msg = "concern cycle: #{chain.join(" includes ")}"
          raise ArgumentError, msg
        end
        inner = within.dup
        inner << concern.concern_name
        text = settled(concern.concern_file, concern.concern_lift_text)
        info = scan_source(concern.concern_file, concern_source(concern, text), concerns, inner, ModelBases.none, above)
        if info.nil?
          msg = "#{concern.concern_file}:#{concern.concern_line}: module #{concern.concern_name} could not be read as a model concern"
          raise Error, msg
        end
        view = model_view(concern.concern_file, concern.concern_lift_text)
        info.callback_source.merge_source(callbacks_in(concern.concern_file, view, concern.concern_line))
        info
      end

      # The concern's file as scan_source reads a model, line for line: the
      # concern's `module` line becomes `class Name`; the lines above it,
      # its own `include` lines (ConcernScan.expand brings those in), the
      # `included do` and `class_methods do` lines with their `end`, and
      # the `class_methods` body are blank. The `included` body stays, at
      # its own line numbers, among the module's methods.
      def self.concern_source(concern, source)
        lines = source.lines
        out = +""
        n = 0
        lines.each do |raw|
          n += 1
          keep = n > concern.concern_line && !concern.include_line_numbers.include?(n)
          concern.block_starts.each_with_index do |start, k|
            stop = concern.block_ends[k]
            next if n < start || n > stop

            # The body of an `included` block is model code; the rest of
            # the block goes.
            opener = lines[start - 1].to_s
            body = opener.match?(ConcernScan::INCLUDED_OPEN) || opener.match?(ConcernHook::EVAL_OPEN)
            keep = false if n == start || n == stop || !body
          end
          if n == concern.concern_line
            out << (" " * SourceText.indent_of(raw)) << "class " << concern.concern_name.split("::").last.to_s << "\n"
          elsif keep
            out << raw
          else
            out << "\n"
          end
        end
        out
      end

      # Adds what a concern declares (part) to the lists of the model being
      # scanned, as if written at its `include`. A scope or association
      # named like one the model already has raises Error naming both
      # places.
      def self.merge_concern(part, scopes, associations, validations, conditions, condition_lines, defined,
                             methods, encrypted, encrypted_lines, unique, unique_lines)
        part.scopes.each do |sc|
          scopes.each do |e|
            next unless e.name == sc.name

            raise Error, two_default_scopes("#{sc.file}:#{sc.line}", e) if sc.name == ScopeScan::DEFAULT_SCOPE

            msg = "#{sc.file}:#{sc.line}: scope :#{sc.name} is already defined at #{e.file}:#{e.line}; rename one of them"
            raise Error, msg
          end
          scopes << sc
        end
        part.associations.each do |a|
          associations.each do |e|
            next unless e.name == a.name

            msg = "#{a.file}:#{a.line}: an association named #{a.name} is already declared at #{e.file}:#{e.line}"
            raise Error, msg
          end
          associations << a
        end
        part.custom_validations.each { |v| validations << v }
        part.condition_methods.each_with_index do |name, k|
          next if conditions.include?(name)

          conditions << name
          condition_lines << part.condition_lines[k]
        end
        part.defined_methods.each { |name| defined << name unless defined.include?(name) }
        part.view_methods.each { |name| methods << name unless methods.include?(name) }
        part.encrypted.each_with_index do |name, k|
          next if encrypted.include?(name)

          encrypted << name
          encrypted_lines << part.encrypted_lines[k]
        end
        part.unique_columns.each_with_index do |name, k|
          unique << name
          unique_lines << part.unique_lines[k]
        end
        nil
      end
      # A `validates :attr, ...` call (`validates(:attr`, `validates "attr"`
      # and a list, `validates(*NAMES`, too). The options
      # are Ruby that CRuby and Spinel evaluate at load (Model.validates);
      # the scan only reads their if: / unless: names.
      def self.validates_line?(line)
        return false unless line.start_with?("validates ") || line.start_with?("validates(")

        Unread.macro_at(line, ["validates"]) != ""
      end

      # A `validate` macro line: `validate` then a Symbol, a block or a
      # parenthesis. `validate = 1` or `validate.x` are plain code.
      def self.validate_line?(line)
        return false unless line.start_with?("validate ") || line.start_with?("validate(") ||
                            line.start_with?("validate{")

        rest = line[8, line.size - 8].lstrip
        rest.start_with?(":") || rest.start_with?("(") || rest.start_with?("{") || rest == "do" ||
          rest.start_with?("do ") || rest.start_with?("do|")
      end

      # The EnumInfo of an `enum` line (EnumScan.parse), refused when an
      # earlier enum (`earlier`) has the same attribute.
      def self.enum_on(file, line, lineno, earlier, reader)
        checked_enum(EnumScan.enum_parse(file, line, lineno, reader), earlier)
      end

      # What reads the literals of a declaration of the file: its constants,
      # those of the concerns included above the line, and of the abstract
      # class above.
      def self.literals_of(file, source, concerns, concern_names, base)
        others = Array.new(0) { ["", ""] }
        concerns.each { |c| others << [c.concern_file, c.concern_lift_text] if concern_names.include?(c.concern_name) }
        others << [base.file, SourceText.ruby_text(base.file)] if !base.nil? && File.file?(base.file)
        LiteralReader.new(file, source, others)
      end

      def self.checked_enum(info, earlier)
        earlier.each do |e|
          next unless e.enum_attr == info.enum_attr

          raise Error, "#{info.enum_at} is already declared at #{e.enum_file}:#{e.enum_line}"
        end
        info
      end

      # What `self.locking_column = nil` is read as, no column's name.
      NO_LOCKING = "(none)"

      # A `self.locking_column = ...` line (Rails' optimistic locking
      # column, D147).
      def self.locking_column_line?(line)
        line.start_with?("self.locking_column ") || line.start_with?("self.locking_column=")
      end

      # The column of `self.locking_column = :lock_person` (a Symbol or a
      # String literal); anything else raises with the file and line.
      def self.locking_column_on(file, line, lineno)
        # As in Rails: the table then has no locking column.
        return NO_LOCKING if line.match?(/\Aself\.locking_column\s*=\s*nil\s*\z/)

        m = line.match(/\Aself\.locking_column\s*=\s*(?::([a-z_][a-z0-9_]*)|"([a-z_][a-z0-9_]*)")\s*\z/)
        if m.nil?
          raise Error, "#{file}:#{lineno}: self.locking_column takes a column name: self.locking_column = :lock_person"
        end

        sym = m[1].to_s
        sym == "" ? m[2].to_s : sym
      end

      # An `accepts_nested_attributes_for` line.
      def self.nested_line?(line)
        line.start_with?("accepts_nested_attributes_for ") || line.start_with?("accepts_nested_attributes_for(")
      end

      # The associations of `accepts_nested_attributes_for :a, :b,
      # allow_destroy: true, reject_if: :all_blank, update_only: true`
      # (D151). Another option, or another value, raises with the file and
      # line.
      def self.nested_on(file, line, lineno)
        where = "#{file}:#{lineno}"
        rest = line.sub(/\Aaccepts_nested_attributes_for\s*\(?/, "").sub(/\)\s*\z/, "")
        names = Array.new(0) { "" }
        allow_destroy = false
        reject = false
        update_only = false
        rest.split(",").each do |part|
          piece = part.strip
          next if piece == ""

          if piece.match?(/\A:[a-z_][a-z0-9_]*\z/)
            names << piece[1, piece.size - 1].to_s
          elsif piece.match?(/\Aallow_destroy:\s*(true|false)\z/)
            allow_destroy = piece.end_with?("true")
          elsif piece.match?(/\Aupdate_only:\s*(true|false)\z/)
            update_only = piece.end_with?("true")
          elsif piece.match?(/\Areject_if:\s*:all_blank\z/)
            reject = true
          else
            raise Error, "#{where}: accepts_nested_attributes_for takes association names and allow_destroy: " \
                         "true, reject_if: :all_blank, update_only: true (got #{piece})"
          end
        end
        raise Error, "#{where}: accepts_nested_attributes_for names no association" if names.empty?

        out = Array.new(0) { NestedInfo.new("", false, false, false, 0) }
        names.each { |n| out << NestedInfo.new(n, allow_destroy, reject, update_only, lineno) }
        out
      end

      # A `has_rich_text` macro line (D168).
      def self.rich_text_line?(line)
        line.start_with?("has_rich_text ") || line.start_with?("has_rich_text(")
      end

      # The name of `has_rich_text :content`; every option (encrypted:,
      # store_if_blank:, strict_loading:) is refused.
      def self.rich_text_on(file, line, lineno)
        rest = line["has_rich_text".size, line.size - "has_rich_text".size].to_s.strip
        rest = rest[1, rest.size - 1].to_s.strip if rest.start_with?("(")
        rest = rest[0, rest.size - 1].to_s.strip if rest.end_with?(")")
        usage = "#{file}:#{lineno}: has_rich_text takes a name as a Symbol and no option: has_rich_text :name"
        raise Error, usage unless rest.start_with?(":")

        name = word_at(rest, 1)
        raise Error, usage if name == "" || rest.size != name.size + 1

        AttachmentInfo.new(name, false, true, lineno)
      end

      # A `has_one_attached` / `has_many_attached` macro line.
      def self.attachment_line?(line)
        line.start_with?("has_one_attached ") || line.start_with?("has_one_attached(") ||
          line.start_with?("has_many_attached ") || line.start_with?("has_many_attached(")
      end

      # The AttachmentInfo of `has_one_attached :avatar, dependent: :purge`.
      # Options: `dependent:` (`:purge_later` and `:purge` purge, `false`
      # keeps the files); `service:` and `strict_loading:` are refused, as
      # is any other.
      def self.attachment_on(file, line, lineno)
        many = line.start_with?("has_many_attached")
        macro = many ? "has_many_attached" : "has_one_attached"
        rest = line[macro.size, line.size - macro.size].to_s.strip
        rest = rest[1, rest.size - 1].to_s.strip if rest.start_with?("(")
        rest = rest[0, rest.size - 1].to_s.strip if rest.end_with?(")")
        usage = "#{file}:#{lineno}: #{macro} takes a name as a Symbol: #{macro} :name"
        raise Error, usage unless rest.start_with?(":")

        name = word_at(rest, 1)
        raise Error, usage if name == ""

        purge = true
        after = rest[name.size + 1, rest.size - name.size - 1].to_s.strip
        unless after.empty?
          raise Error, usage unless after.start_with?(",")

          after[1, after.size - 1].to_s.split(",").each do |opt|
            o = opt.strip
            if o == "dependent: false"
              purge = false
            elsif o == "dependent: :purge_later" || o == "dependent: :purge"
              purge = true
            else
              raise Error, "#{file}:#{lineno}: #{macro} takes only dependent: (:purge_later, :purge or false), not #{o}"
            end
          end
        end
        AttachmentInfo.new(name, many, purge, lineno)
      end

      # A `has_secure_token` macro line: alone, or followed by a space or `(`.
      def self.secure_token_line?(line)
        line == "has_secure_token" || line.start_with?("has_secure_token ") || line.start_with?("has_secure_token(")
      end

      # The attribute of `has_secure_token :name, length: 36` (`token` when
      # the line names none); the options are the macro's to check when the
      # model loads. A first argument that is not a Symbol raises Error.
      def self.secure_token_on(file, line, lineno)
        rest = line[16, line.size - 16].to_s.strip
        rest = rest[1, rest.size - 1].to_s.lstrip if rest.start_with?("(")
        return "token" if rest == "" || rest == ")" || !rest.start_with?(":") && rest.include?(":")

        unless rest.start_with?(":")
          raise Error, "#{file}:#{lineno}: has_secure_token takes the attribute as a Symbol: has_secure_token :name"
        end

        name = word_at(rest, 1)
        if name == ""
          raise Error, "#{file}:#{lineno}: has_secure_token takes the attribute as a Symbol: has_secure_token :name"
        end

        name
      end

      # An `encrypts` macro line: `encrypts` then anything but `=` or `.`
      # (`encrypts = 1` is plain code). encrypts_on checks its shape.
      def self.encrypts_line?(line)
        return false unless line.start_with?("encrypts ") || line.start_with?("encrypts(")

        rest = line[8, line.size - 8].lstrip
        !(rest.start_with?("=") || rest.start_with?("."))
      end

      # The column names of `encrypts :a, :b` (or `encrypts(:a, :b)`): a
      # Symbol list on one line, no options; any other shape raises Error
      # with the file and line. Whether each names a string or text column
      # is the emitter's check (it has the schema).
      def self.encrypts_on(file, line, lineno)
        shape = "#{file}:#{lineno}: encrypts takes column names: encrypts :name, ... " \
                "(no options: deterministic encryption is not supported)"
        rest = line[8, line.size - 8].strip
        if rest.start_with?("(")
          raise Error, shape unless rest.end_with?(")")

          rest = rest[1, rest.size - 2].strip
        end
        names = Array.new(0) { "" }
        while true
          raise Error, shape unless rest.start_with?(":")

          name = word_at(rest, 1)
          raise Error, shape if name == "" || (name[0] >= "0" && name[0] <= "9")

          names << name
          rest = rest[name.size + 1, rest.size - name.size - 1].lstrip
          break if rest == ""
          raise Error, shape unless rest.start_with?(",")

          rest = rest[1, rest.size - 1].lstrip
        end
        names
      end

      # Whether a job's or a mailer's declaration goes on past this text: it ends with a
      # comma or a backslash, or a ( [ { is still open (quoted text skipped).
      def self.continued?(text)
        return true if text.end_with?(",") || text.end_with?("\\")

        depth = 0
        quote = ""
        escaped = false
        text.each_char do |ch|
          if quote != ""
            if escaped
              escaped = false
            elsif ch == "\\"
              escaped = true
            elsif ch == quote
              quote = ""
            end
          elsif ch == "\"" || ch == "'"
            quote = ch
          elsif ch == "(" || ch == "[" || ch == "{"
            depth += 1
          elsif ch == ")" || ch == "]" || ch == "}"
            depth -= 1
          end
        end
        depth > 0
      end

      # Adds the if: / unless: method names of a `validates` call to
      # `names` (first-seen order; `lines` gets the line of each). Quoted
      # text is skipped, so `message: "if: x"` is not an option. Anything
      # but a Symbol raises Error: the generated validation_condition? calls
      # the method by name, and a lambda has none (Spinel cannot call a
      # stored lambda on the record).
      # Both reads of one `validates` call: its if: / unless: names
      # (collect_conditions) and, when it validates uniqueness, its
      # attributes (collect_uniqueness).
      # A third read: the virtual attributes its `confirmation:` /
      # `acceptance:` rules need (virtual_attributes_of), added to virtuals
      # with their lines in virtual_lines.
      def self.collect_validates(file, text, lineno, names, lines, unique, unique_lines, virtuals, virtual_lines,
                                 validations, code)
        refuse_unnamed(file, text, lineno, code)
        refuse_rule_lambda(file, text, lineno, code)
        collect_conditions(file, text, lineno, names, lines, code)
        custom_rules_on(file, text, lineno, code).each { |v| validations << v }
        collect_uniqueness(text, lineno, unique, unique_lines, code)
        virtual_attributes_of(text, code).each do |name|
          next if virtuals.include?(name)

          virtuals << name
          virtual_lines << lineno
        end
        nil
      end

      # Raises Error for a lambda in a rule's options or in message: (its
      # conditions are methods by now, ModelLift): Model.validates keeps the
      # options on the class, and Spinel cannot call a lambda from there with
      # the record. An application's validator gets its options as written.
      def self.refuse_rule_lambda(file, text, lineno, code)
        call_parts(text, "validates", code).each do |part|
          key = word_at(part, 0)
          next unless VALIDATES_KEYS.include?(key) && part[key.size, 1] == ":"

          value = part[key.size + 1, part.size - key.size - 1].to_s
          next unless SourceText.blank_quoted(value).match?(/->|\b(?:lambda|proc)\s*(?:\{|do\b)/)

          what = value.match?(/\bconditions:/) ? "a lambda in conditions:" : "this lambda in #{key}:"
          raise Error, "#{file}:#{lineno}: validates: gen does not read #{what}; check the value in a method of " \
                       "the model and name it with validate :my_check"
        end
        nil
      end

      # Raises Error for a `validates` whose attributes are not written out
      # (`validates(*NAMES, email: true)`) when a rule of it needs them by
      # name: a confirmation, an acceptance, an application's validator.
      def self.refuse_unnamed(file, text, lineno, code)
        named = true
        needs = ""
        call_parts(text, "validates", code).each do |part|
          key = word_at(part, 0)
          if key != "" && part[key.size, 1] == ":" && part[key.size + 1, 1] != ":"
            value = part[key.size + 1, part.size - key.size - 1].to_s.strip
            next if value == "false" || value == "nil"

            needs = key if key == "confirmation" || key == "acceptance" || !VALIDATES_KEYS.include?(key)
          elsif !part.start_with?(":") && !part.start_with?("\"") && !part.start_with?("'") && !part.start_with?("**")
            named = false
          end
        end
        return nil if named || needs == ""

        raise Error, "#{file}:#{lineno}: gen needs the attributes of #{needs}: by name; write them as Symbols: " \
                     "validates :name, :other, #{needs}: true"
      end

      # The attributes a `validates` call reads that may be no column, so
      # gen writes an attr_accessor for them unless the table or the model
      # file has one: `<attr>_confirmation` for each attribute of a
      # `confirmation:` rule, the attribute itself for `acceptance:`
      # (`terms_of_service`), as Rails defines them at run time.
      def self.virtual_attributes_of(text, code)
        out = Array.new(0) { "" }
        attributes_with_key(text, "confirmation:", code).each { |name| out << "#{name}_confirmation" }
        attributes_with_key(text, "acceptance:", code).each { |name| out << name unless out.include?(name) }
        out
      end

      # Adds the attributes of a `validates :a, :b, ..., uniqueness: ...`
      # call to `names` (first-seen order, `lines` gets the line of each):
      # the leading Symbols, when a `uniqueness:` key appears outside quoted
      # text. Any other call adds nothing.
      def self.collect_uniqueness(text, lineno, names, lines, code)
        attributes_with_key(text, "uniqueness:", code).each do |name|
          next if names.include?(name)

          names << name
          lines << lineno
        end
        nil
      end

      # The leading Symbols (or Strings) of a `validates :a, :b, ...` call when `key`
      # (`"uniqueness:"`) appears in its code (SourceView#codes, where no
      # String or Regexp has text); else none.
      def self.attributes_with_key(text, key, code)
        names = Array.new(0) { "" }
        found = false
        i = 0
        while i < code.size && !found
          found = true if (i == 0 || !SourceText.word_char?(code[i - 1, 1])) && code[i, key.size] == key
          i += 1
        end
        return names unless found

        # `acceptance: false` (a rule switched off) needs no attribute.
        start = i - 1 + key.size
        value = text[start, text.size - start].to_s.lstrip
        return names if value.start_with?("false") && !SourceText.word_char?(value[5, 1].to_s)

        rest = text[9, text.size - 9].lstrip
        rest = rest[1, rest.size - 1].lstrip if rest.start_with?("(")
        # `:title` or `"title"` (Model.validates takes both).
        while rest.start_with?(":") || rest.start_with?("\"")
          name = word_at(rest, 1)
          break if name == ""

          quoted = rest.start_with?("\"")
          after = rest[name.size + 1, 1]
          break if quoted ? after != "\"" : after == ":"

          names << name unless names.include?(name)
          used = quoted ? name.size + 2 : name.size + 1
          rest = rest[used, rest.size - used].lstrip
          break unless rest.start_with?(",")

          rest = rest[1, rest.size - 1].lstrip
        end
        names
      end

      def self.collect_conditions(file, text, lineno, names, lines, code)
        quote = ""
        i = 0
        while i < code.size
          # In code a literal's inside is blank, so its closing quote is the
          # next one.
          ch = code[i, 1]
          if quote != ""
            quote = "" if ch == quote
          elsif ch == "\"" || ch == "'"
            refuse_condition_spelling(file, lineno, text[i + 1, text.size - i - 1], ch)
            quote = ch
          elsif ch == ":" && (i == 0 || !SourceText.word_char?(code[i - 1, 1]))
            refuse_condition_spelling(file, lineno, text[i + 1, text.size - i - 1], "")
            i += 1
          elsif (i == 0 || !SourceText.word_char?(code[i - 1, 1])) &&
                (code[i, 3] == "if:" || code[i, 7] == "unless:")
            key_size = code[i, 3] == "if:" ? 3 : 7
            rest = text[i + key_size, text.size - i - key_size].lstrip
            condition_value(file, lineno, rest).split(" ").each do |name|
              next if names.include?(name)

              names << name
              lines << lineno
            end
            i += key_size
            next
          end
          i += 1
        end
        nil
      end

      # Refuses `:if => :x` and `"if": :x` / `'unless': :x` (`rest` is the
      # text after the `:` or the opening `quote`): Ruby reads them as if: /
      # unless:, but the scan keys on the `if:` spelling, and a missed
      # condition would run or skip its rule silently.
      def self.refuse_condition_spelling(file, lineno, rest, quote)
        ["if", "unless"].each do |key|
          next unless rest.start_with?(key)

          tail = rest[key.size, rest.size - key.size]
          if quote == ""
            next if tail != "" && (SourceText.word_char?(tail[0, 1]) || tail[0, 1] == "?" || tail[0, 1] == "!")
            next unless tail.lstrip.start_with?("=>")
          else
            next unless tail.start_with?(quote + ":")
          end
          raise Error, "#{file}:#{lineno}: validates must spell its conditions if: :method and unless: :method " \
                       "(not :#{key} => or \"#{key}\":): the generator reads only that spelling"
        end
        nil
      end

      # The method names of an if: / unless: value, space-separated
      # (`:published?`, `[:published?, :live?]`), which must be all of the
      # value (condition_size); raises Error otherwise.
      def self.condition_value(file, lineno, rest)
        size = condition_size(rest)
        after = rest[size, rest.size - size].to_s.lstrip
        if size.zero? || !(after == "" || after.start_with?(",") || after.start_with?(")") || after.start_with?("}"))
          value = rest.split(",")[0].to_s.strip
          raise Error, "#{file}:#{lineno}: if: and unless: take a Symbol method name or an Array of them (got " \
                       "#{value}): name a method of the model"
        end
        condition_names(rest[0, size].to_s).join(" ")
      end

      # The length of the if: / unless: value `rest` starts with: a method's
      # name or an Array of them; 0 for anything else.
      def self.condition_size(rest)
        return symbol_name(rest) == "" ? 0 : symbol_name(rest).size + 1 unless rest.start_with?("[")

        close = rest.index("]")
        return 0 if close.nil? || condition_names(rest[0, close + 1].to_s).include?("")

        close + 1
      end

      # The names of `:a` or `[:a, :b]`, "" for an item that is none.
      def self.condition_names(value)
        return [symbol_name(value)] unless value.start_with?("[")

        names = Array.new(0) { "" }
        value[1, value.size - 2].to_s.split(",").each do |part|
          item = part.strip
          next if item == ""

          name = symbol_name(item)
          names << (name.size + 1 == item.size ? name : "")
        end
        names
      end

      # "ready?" of a text that starts with `:ready?`, else "".
      def self.symbol_name(text)
        name = text.start_with?(":") ? method_name_at(text, 1) : ""
        name != "" && name[0] >= "0" && name[0] <= "9" ? "" : name
      end

      # A method name at `from`: word characters and an optional ? or !.
      def self.method_name_at(text, from)
        name = word_at(text, from)
        return name if name == ""

        mark = text[from + name.size, 1]
        mark == "?" || mark == "!" ? name + mark : name
      end

      # The CustomValidationInfo of each name on a `validate` line: Symbol
      # method names, then on: / if: / unless: with Symbol values, all on
      # one line. Raises Error for any other shape.
      # The validator rules of a `validates` call (CustomValidationInfo
      # kind :rule): each key that is no rule or option of Model.validates
      # (VALIDATES_KEYS) names an app's validator class, Rails'
      # `"#{key.camelize}Validator"`, called with the line's attributes,
      # its allow_nil: / allow_blank: / strict:, and the key's options:
      # a Hash's contents, an Array or Range as `in:`, any other value
      # as `with:`, nothing for `true` (`false` turns the key off).
      def self.custom_rules_on(file, text, lineno, code)
        out = Array.new(0) { CustomValidationInfo.new("", "", "", "", "", 0) }
        parts = call_parts(text, "validates", code)
        attrs = Array.new(0) { "" }
        shared = Array.new(0) { "" }
        keys = Array.new(0) { "" }
        values = Array.new(0) { "" }
        on_value = ""
        except_value = ""
        condition_if = ""
        condition_unless = ""
        parts.each do |part|
          if part.start_with?(":")
            attrs << part
            next
          end
          if part.size > 2 && part.start_with?("\"") && part.end_with?("\"") && word_at(part, 1).size == part.size - 2
            attrs << ":#{part[1, part.size - 2]}"
            next
          end
          key = word_at(part, 0)
          next if key == "" || part[key.size, 1] != ":"

          value = part[key.size + 1, part.size - key.size - 1].strip
          if key == "allow_nil" || key == "allow_blank" || key == "strict"
            shared << "#{key}: #{value}"
          elsif key == "on"
            on_value = value
          elsif key == "except_on"
            except_value = value
          elsif key == "if"
            condition_if = condition_value(file, lineno, value)
          elsif key == "unless"
            condition_unless = condition_value(file, lineno, value)
          elsif !VALIDATES_KEYS.include?(key) && value != "false" && value != "nil"
            keys << key
            values << value
          end
        end
        return out if keys.empty?

        on = on_value == "" ? "" : context_value(file, lineno, on_value, "validates")
        on = "#{on} #{except_value(file, lineno, except_value, "validates")}".strip unless except_value == ""
        keys.each_with_index do |key, k|
          value = values[k]
          options = Array.new(0) { "" }
          options << "attributes: [#{attrs.join(", ")}]"
          shared.each { |x| options << x }
          if value.start_with?("{") && value.end_with?("}")
            inner = value[1, value.size - 2].strip
            options << inner unless inner == ""
          elsif value.start_with?("[") || (value.include?("..") && !quoted_or_pattern?(value))
            options << "in: #{value}"
          elsif value != "true"
            options << "with: #{value}"
          end
          name = "#{key.split("_").map { |w| w[0, 1].upcase + w[1, w.size - 1] }.join}Validator"
          out << CustomValidationInfo.new(file, name, on, condition_if, condition_unless, lineno, :rule,
                                          options.join(", "))
        end
        out
      end

      # The keys Model.validates takes itself (Validator::RULES and
      # COMMON_OPTIONS; test/gen_models.rb compares them): any other key
      # of a `validates` line names an app's validator.
      VALIDATES_KEYS = %w[presence absence length inclusion exclusion format numericality comparison confirmation
                          acceptance uniqueness allow_nil allow_blank on message if unless strict except_on]

      # A `validates_with A, B, key: value, on: ..., if: ..., unless: ...`
      # line: one CustomValidationInfo (kind :with) per class, with the
      # options other than on: / if: / unless: as written.
      def self.validates_with_on(file, line, lineno)
        at = "#{file}:#{lineno}: "
        out = Array.new(0) { CustomValidationInfo.new("", "", "", "", "", 0) }
        classes = Array.new(0) { "" }
        options = Array.new(0) { "" }
        on = ""
        condition_if = ""
        condition_unless = ""
        call_parts(line, "validates_with").each do |part|
          if options.empty? && on == "" && condition_if == "" && condition_unless == "" && constant_path?(part)
            classes << part
            next
          end
          key = word_at(part, 0)
          if key == "" || part[key.size, 1] != ":"
            raise Error, at + "validates_with takes validator classes, then literal options (got #{part})"
          end

          value = part[key.size + 1, part.size - key.size - 1].strip
          if key == "on"
            on = "#{context_value(file, lineno, value, "validates_with")} #{on}".strip
          elsif key == "except_on"
            on = "#{on} #{except_value(file, lineno, value, "validates_with")}".strip
          elsif key == "if"
            condition_if = condition_value(file, lineno, value)
          elsif key == "unless"
            condition_unless = condition_value(file, lineno, value)
          else
            options << part
          end
        end
        raise Error, at + "validates_with takes a validator class: validates_with GoodnessValidator" if classes.empty?

        classes.each do |name|
          out << CustomValidationInfo.new(file, name, on, condition_if, condition_unless, lineno, :with,
                                          options.join(", "))
        end
        out
      end

      # A `validates_associated :a, :b, on: ..., if: ..., unless: ...` line:
      # one CustomValidationInfo (kind :associated) per name.
      def self.validates_associated_on(file, line, lineno)
        at = "#{file}:#{lineno}: "
        out = Array.new(0) { CustomValidationInfo.new("", "", "", "", "", 0) }
        names = Array.new(0) { "" }
        on = ""
        condition_if = ""
        condition_unless = ""
        call_parts(line, "validates_associated").each do |part|
          if part.start_with?(":") && literal_size(part) == part.size
            names << part[1, part.size - 1]
            next
          end
          key = word_at(part, 0)
          value = key == "" ? "" : part[key.size + 1, part.size - key.size - 1].to_s.strip
          if key == "on" && part[2, 1] == ":"
            on = "#{context_value(file, lineno, value, "validates_associated")} #{on}".strip
          elsif key == "except_on" && part[9, 1] == ":"
            on = "#{on} #{except_value(file, lineno, value, "validates_associated")}".strip
          elsif key == "if" && part[2, 1] == ":"
            condition_if = condition_value(file, lineno, value)
          elsif key == "unless" && part[6, 1] == ":"
            condition_unless = condition_value(file, lineno, value)
          else
            raise Error, at + "validates_associated takes association names, then on:, if:, unless: (got #{part})"
          end
        end
        raise Error, at + "validates_associated takes an association name" if names.empty?

        names.each do |name|
          out << CustomValidationInfo.new(file, name, on, condition_if, condition_unless, lineno, :associated, "")
        end
        out
      end

      # The space-separated context names of an on: value, raising Error
      # (naming the macro) for anything but a Symbol or an Array of them.
      def self.context_value(file, lineno, value, macro)
        size = context_list_size(value)
        if size <= 0 || size != value.size
          raise Error, "#{file}:#{lineno}: #{macro}: on: takes a context name (a Symbol) or an Array of them " \
                       "(got #{value})"
        end
        context_list_names(value)
      end

      # The same of except_on:, each name after a "!".
      def self.except_value(file, lineno, value, macro)
        context_value(file, lineno, value, macro).split(" ").map { |name| "!#{name}" }.join(" ")
      end

      # The arguments of a call (`validates_with A, fields: [:a]`) split at
      # its top-level commas, each stripped: quoted text and brackets are
      # kept whole. `code` is the text with its literals blanked (a line of
      # SourceView#codes), the quoted Strings alone when not given.
      def self.call_parts(text, macro, code = "")
        code = SourceText.blank_quoted(text) if code == ""
        from = macro.size
        to = text.size
        from += 1 while from < to && text[from, 1] == " "
        if text[from, 1] == "(" && text.end_with?(")")
          from += 1
          to -= 1
        end
        parts = Array.new(0) { "" }
        depth = 0
        current = +""
        i = from
        while i < to
          ch = code[i, 1]
          if ch == "(" || ch == "[" || ch == "{"
            depth += 1
          elsif ch == ")" || ch == "]" || ch == "}"
            depth -= 1
          elsif ch == "," && depth == 0
            parts << current.strip
            current = +""
            i += 1
            next
          end
          current << text[i, 1].to_s
          i += 1
        end
        parts << current.strip unless current.strip == ""
        parts
      end

      # "GoodnessValidator", "Checks::Goodness": constant names joined by ::.
      def self.constant_path?(text)
        return false if text == ""

        text.split("::").each { |part| return false unless constant_name?(part) }
        true
      end

      def self.validate_on(file, line, lineno)
        at = "#{file}:#{lineno}: "
        shape = at + "validate takes method names and literal options: " \
                     "validate :name, ..., on: :create, if: :method, unless: :method"
        rest = line[8, line.size - 8].lstrip
        raise Error, shape unless rest.start_with?(":")

        names = Array.new(0) { "" }
        on = ""
        condition_if = ""
        condition_unless = ""
        first = true
        options_seen = false
        while rest != ""
          unless first
            raise Error, shape unless rest.start_with?(",")

            rest = rest[1, rest.size - 1].lstrip
          end
          first = false
          if rest.start_with?(":")
            name = method_name_at(rest, 1)
            raise Error, shape if name == "" || (name[0] >= "0" && name[0] <= "9") || options_seen

            names << name
            rest = rest[name.size + 1, rest.size - name.size - 1].lstrip
            next
          end
          key = word_at(rest, 0)
          raise Error, shape if key == "" || rest[key.size, 1] != ":"

          rest = rest[key.size + 1, rest.size - key.size - 1].lstrip
          options_seen = true
          if key == "if" || key == "unless"
            value = condition_value(file, lineno, rest)
            if key == "if"
              condition_if = value
            else
              condition_unless = value
            end
            size = condition_size(rest)
            rest = rest[size, rest.size - size].to_s.lstrip
          elsif key == "on" || key == "except_on"
            size = context_list_size(rest)
            raise Error, shape if rest == ""
            if size <= 0
              value = rest.split(",")[0].to_s.strip
              raise Error, at + "validate: #{key}: takes a context name (a Symbol) or an Array of them (got #{value})"
            end

            given = context_list_names(rest[0, size])
            given = given.split(" ").map { |name| "!#{name}" }.join(" ") if key == "except_on"
            on = "#{on} #{given}".strip
            rest = rest[size, rest.size - size].lstrip
          else
            raise Error, at + "validate: unknown option #{key}: (validate takes on:, except_on:, if:, unless:)"
          end
          raise Error, shape unless rest == "" || rest.start_with?(",")
        end
        raise Error, shape if names.empty?

        out = Array.new(0) { CustomValidationInfo.new("", "", "", "", "", 0) }
        names.each { |name| out << CustomValidationInfo.new(file, name, on, condition_if, condition_unless, lineno) }
        out
      end

      # SecurePasswordEmitter.read_line's refusal as an Error of this scan.
      def self.secure_password_on(file, line, lineno)
        SecurePasswordEmitter.read_line(file, line, lineno, "#{file}:#{lineno}")
      rescue ArgumentError => e
        raise Error, e.message
      end

      # The writers a line defines: `def nick=(text)`, `attr_accessor :nick,
      # :other`, `attr_writer :nick`.
      def self.writers_on(line)
        out = Array.new(0) { "" }
        defined = line.match(/\Adef\s+([a-z_][a-zA-Z0-9_]*)=\(/)
        if defined
          out << defined[1].to_s
        elsif line.match?(/\Aattr_(accessor|writer)[ (]/)
          line.scan(/:([a-z_][a-zA-Z0-9_]*)/) { |found| out << found[0].to_s }
        end
        out
      end

      # The name of any instance method a line defines (`def check`,
      # `def ready?(x)`, `def ok = 1`); "" for any other line and for
      # `def self.x`.
      def self.def_name(line)
        return "" unless line.start_with?("def ")

        rest = line[4, line.size - 4].lstrip
        return "" if rest.match?(/\A(?:self|[A-Z]\w*)\./)

        name = method_name_at(rest, 0)
        name == "initialize" ? "" : name
      end

      # "has_many", "has_one", "belongs_to" or "has_and_belongs_to_many" when
      # the line calls that macro
      # (the macro's name, then a Symbol: `has_many :x`, or `has_many(:x`,
      # which association_on refuses), else "". `has_many = 1` or
      # `belongs_to.x` are plain code.
      def self.association_kind(line)
        ["has_many", "has_one", "belongs_to", "has_and_belongs_to_many"].each do |kind|
          next unless line.start_with?(kind + " ") || line.start_with?(kind + "(")

          rest = line[kind.size, line.size - kind.size].lstrip
          rest = rest[1, rest.size - 1].lstrip if rest.start_with?("(")
          return kind if rest.start_with?(":")
        end
        ""
      end

      # What ModelLift makes of a belongs_to's `default: -> { }`.
      DEFAULT_METHOD = /\A:belongs_to_l\d+(?:_\d+)?__/

      # The AssociationInfo of a macro line; raises Error unless it is
      # `kind :name` followed by `, option: literal` pairs on one line, each
      # option one the macro takes (AssociationOptions), given once, with a
      # value of its type, and the name free among `earlier`. `nil` is an
      # option not given; for inverse_of: it is Rails' "no inverse".
      def self.association_on(file, line, lineno, earlier)
        kind = association_kind(line)
        at = "#{file}:#{lineno}: "
        shape = at + "#{kind} takes a name, a scope and literal options: #{kind} :name, -> { ... }, option: value, ..."
        rest = line[kind.size, line.size - kind.size].lstrip
        raise Error, shape unless rest.start_with?(":")

        name = word_at(rest, 1)
        raise Error, shape if name == "" || (name[0] >= "0" && name[0] <= "9")

        what = at + "#{kind} :#{name}: "
        rest = rest[name.size + 1, rest.size - name.size - 1].lstrip
        scope = rest.start_with?(",") ? rest[1, rest.size - 1].lstrip : ""
        lambda_size = ScopeScan.lambda_size(file, scope)
        rest = scope[lambda_size, scope.size - lambda_size].lstrip if lambda_size > 0
        class_name = ""
        foreign_key = ""
        primary_key = ""
        foreign_type = ""
        dependent = :none
        optional = false
        counter_cache = false
        through_name = ""
        source_name = ""
        source_type = ""
        join_table = ""
        association_foreign_key = ""
        polymorphic = false
        as_name = ""
        touch = ""
        default_method = ""
        autosave = ""
        validate = ""
        inverse = ""
        inverse_use = :automatic
        seen = Array.new(0) { "" }
        while rest != ""
          raise Error, shape unless rest.start_with?(",")

          rest = rest[1, rest.size - 1].lstrip
          key = word_at(rest, 0)
          raise Error, shape if key == "" || rest[key.size, 1] != ":"

          rest = rest[key.size + 1, rest.size - key.size - 1].lstrip
          size = word_at(rest, 0) == "nil" ? 3 : literal_size(rest)
          value = rest[0, size]
          usual = AssociationOptions.default_of(kind, key)
          if usual == AssociationOptions::REFUSED || (usual != "" && value != usual && value != "nil")
            only = usual == AssociationOptions::REFUSED ? "" : " (only #{key}: #{usual})"
            raise Error, what + "#{key}: is not supported#{only}: " + AssociationOptions.instead(kind, name, key)
          end
          if key == "default" && kind == "belongs_to" && value != "nil" && !value.match?(DEFAULT_METHOD)
            raise Error, what + "default: takes a lambda on the declaration's own line (default: -> { Current.user })"
          end
          raise Error, shape if size <= 0

          rest = rest[size, rest.size - size].lstrip
          raise Error, shape unless rest == "" || rest.start_with?(",")

          allowed = AssociationOptions.followed(kind)
          unless usual != "" || allowed.include?(key)
            raise Error, what + "unknown option #{key}: (#{kind} takes #{allowed.map { |o| o + ":" }.join(", ")})"
          end
          raise Error, what + "#{key}: is given twice" if seen.include?(key)

          inverse_use = :none if key == "inverse_of" && value == "nil"
          if key == "required" && value == "nil" && kind == "belongs_to"
            # Rails takes the key as given: a parent that is not required.
            seen << key
            optional = true
          end
          next if value == "nil" || usual != ""

          seen << key
          text = literal_text(value)
          if key == "dependent"
            dependent = dependent_on(kind, what, value, text)
          elsif key == "optional" || key == "required" || key == "counter_cache" || key == "polymorphic"
            raise Error, what + "#{key}: takes true or false (got #{value})" unless value == "true" || value == "false"

            # Rails' `required:` decides where both are given.
            optional = value == "true" if key == "optional" && !seen.include?("required")
            optional = value == "false" if key == "required"
            counter_cache = value == "true" if key == "counter_cache"
            polymorphic = value == "true" if key == "polymorphic"
          elsif key == "autosave" || key == "validate"
            raise Error, what + "#{key}: takes true or false (got #{value})" unless value == "true" || value == "false"

            autosave = value if key == "autosave"
            validate = value if key == "validate"
          elsif key == "touch"
            if value == "true" || value == "false"
              touch = value == "true" ? "true" : ""
            elsif (value.start_with?(":") || quoted_literal?(value)) && Ident.column?(text)
              touch = text
            else
              raise Error, what + "touch: takes true, false or a column name of the parent (got #{value})"
            end
          elsif key == "as"
            unless value.start_with?(":") && Ident.column?(text)
              raise Error, what + "as: takes the polymorphic belongs_to's name as a Symbol (got #{value})"
            end

            as_name = text
          elsif key == "class_name" || key == "source_type"
            unless (value.start_with?(":") || quoted_literal?(value)) && constant_path?(text.delete_prefix("::"))
              raise Error, what + "#{key}: takes a model name (got #{value})"
            end

            class_name = text if key == "class_name"
            source_type = text if key == "source_type"
          elsif key == "default"
            default_method = text
          elsif key == "inverse_of" && value == "false"
            inverse_use = :never
          elsif key == "through" || key == "source" || key == "inverse_of"
            unless (value.start_with?(":") || quoted_literal?(value)) && Ident.column?(text)
              raise Error, what + "#{key}: takes an association name (got #{value})"
            end

            through_name = text if key == "through"
            source_name = text if key == "source"
            inverse = text if key == "inverse_of"
            inverse_use = :named if key == "inverse_of"
          else
            unless (value.start_with?(":") || quoted_literal?(value)) && Ident.column?(text)
              raise Error, what + "#{key}: takes a #{key == "join_table" ? "table" : "column"} name (got #{value})"
            end

            join_table = text if key == "join_table"
            association_foreign_key = text if key == "association_foreign_key"
            foreign_key = text if key == "foreign_key"
            primary_key = text if key == "primary_key"
            foreign_type = text if key == "foreign_type"
          end
        end
        earlier.each do |a|
          next unless a.name == name

          where = a.file == file ? "on line #{a.line}" : "at #{a.file}:#{a.line}"
          raise Error, what + "an association named #{name} is already declared #{where}"
        end
        raise Error, what + "source: needs through:" if source_name != "" && through_name == ""
        raise Error, what + "source_type: needs through:" if source_type != "" && through_name == ""
        if through_name != ""
          # A through association reads its key and class from the
          # associations it goes through (docs/design.md D93).
          ["foreign_key", "primary_key", "as"].each do |o|
            if seen.include?(o)
              raise Error, what + "#{o}: does not go with through: (the key and class come from source:)"
            end
          end
          unless dependent == :none || restricts?(dependent)
            raise Error, what + "dependent: with through: takes :restrict_with_error or :restrict_with_exception; " \
                                "for the others write dependent: on :#{through_name}"
          end
          if kind == "has_one" && inverse != ""
            raise Error, what + "inverse_of: does not go with through: on a has_one; remove it"
          end
        end
        # A polymorphic belongs_to's parent has the class that the type
        # column names (D94).
        if polymorphic
          ["class_name", "primary_key", "counter_cache", "touch"].each do |taken|
            raise Error, what + "#{taken}: is not taken with polymorphic: true" if seen.include?(taken)
          end
        elsif foreign_type != "" && as_name == ""
          raise Error, what + "foreign_type: needs #{kind == "belongs_to" ? "polymorphic: true" : "as:"}"
        end
        info = AssociationInfo.new(file, kind.to_sym, name, class_name, foreign_key, dependent, optional, counter_cache,
                                   lineno)
        info.polymorphic!(polymorphic, as_name)
        info.set_through(through_name, source_name, source_type)
        info.set_touch(touch)
        info.set_keys(primary_key, foreign_type)
        info.set_join_table(join_table, association_foreign_key)
        info.set_inverse_of(inverse, inverse_use)
        info.set_default_method(default_method)
        info.set_saves(autosave, validate)
        if lambda_size > 0
          if polymorphic
            raise Error, what + "a scope is not read with polymorphic: true; write it as a scope of each parent"
          end
          info.set_association_scope(association_scope_on(file, kind, name, scope[0, lambda_size], lineno))
        end
        info
      end

      # The ScopeInfo of the lambda `code` of an association line.
      def self.association_scope_on(file, kind, name, code, lineno)
        ScopeScan.association_scope(file, kind, name, code, lineno)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # The `dependent:` of AssociationInfo that a line's value stands for.
      def self.dependent_on(kind, what, value, text)
        return :none if value == "false"

        takes = case kind
                when "has_many" then %w[destroy delete_all nullify restrict_with_error restrict_with_exception]
                when "has_one" then %w[destroy delete nullify restrict_with_error restrict_with_exception]
                else %w[destroy delete]
                end
        symbol = value.start_with?(":")
        if symbol && text == "destroy_async"
          raise Error, what + "dependent: :destroy_async is not supported (gen has no job that finds a record by its " \
                              "class name); write dependent: :destroy, or an after_destroy_commit that enqueues a job"
        end
        # A has_one's one DELETE is Rails' :delete (it has no :delete_all,
        # which is kept here for the files that use it).
        return :delete_all if symbol && kind != "has_many" && text == "delete"
        return text.to_sym if symbol && (takes.include?(text) || (kind == "has_one" && text == "delete_all"))

        list = takes.map { |t| ":#{t}" }
        raise Error, what + "dependent: takes #{list[0, list.size - 1].to_a.join(", ")} or #{list.last} (got #{value})"
      end

      def self.restricts?(dependent)
        dependent == :restrict_with_error || dependent == :restrict_with_exception
      end

      # `delegated_type :entryable, types: %w[Message Comment]` (D164),
      # with `dependent: :destroy` and `optional: true` allowed after it:
      # a polymorphic belongs_to (association_on reads the rest) whose
      # reader answers the listed models. `types:` must be a %w[] or an
      # Array of String literals naming at least one model.
      def self.delegated_type_on(file, line, lineno, earlier)
        at = "#{file}:#{lineno}: "
        shape = at + "delegated_type is read as delegated_type :name, types: %w[Model ...] " \
                     "(then dependent: :destroy, optional: true)"
        rest = line[14, line.size - 14].to_s.lstrip
        raise Error, shape unless rest.start_with?(":")

        name = word_at(rest, 1)
        raise Error, shape if name == ""

        rest = rest[name.size + 1, rest.size - name.size - 1].to_s.lstrip
        raise Error, shape unless rest.start_with?(",")

        rest = rest[1, rest.size - 1].to_s.lstrip
        raise Error, at + "delegated_type :#{name}: types: comes first, as %w[Model ...]" unless rest.start_with?("types:")

        rest = rest[6, rest.size - 6].to_s.lstrip
        close = rest.index("]")
        raise Error, at + "delegated_type :#{name}: types: takes %w[Model ...] or [\"Model\", ...]" if close.nil?

        types = Array.new(0) { "" }
        if rest.start_with?("%w[")
          rest[3, close - 3].to_s.split(" ").each { |t| types << t }
        elsif rest.start_with?("[")
          rest[1, close - 1].to_s.split(",").each do |part|
            t = part.strip
            unless quoted_literal?(t)
              raise Error, at + "delegated_type :#{name}: types: takes %w[Model ...] or [\"Model\", ...] (got #{t})"
            end
            types << literal_text(t)
          end
        else
          raise Error, at + "delegated_type :#{name}: types: takes %w[Model ...] or [\"Model\", ...]"
        end
        raise Error, at + "delegated_type :#{name}: types: names no model" if types.empty?

        types.each do |t|
          raise Error, at + "delegated_type :#{name}: types: #{t} is not a model name" unless constant_path?(t)
        end
        rest = rest[close + 1, rest.size - close - 1].to_s.lstrip
        destroy = false
        options = +""
        while rest != ""
          raise Error, shape unless rest.start_with?(",")

          comma = rest.index(",", 1)
          part = comma.nil? ? rest : rest[0, comma]
          rest = comma.nil? ? "" : rest[comma, rest.size - comma]
          option = part[1, part.size - 1].to_s.strip
          if option.start_with?("dependent:")
            value = option[10, option.size - 10].to_s.strip
            unless value == ":destroy"
              raise Error, at + "delegated_type :#{name}: dependent: takes :destroy (got #{value})"
            end

            destroy = true
          elsif option.start_with?("optional:")
            options << ", " << option
          else
            raise Error, at + "delegated_type :#{name}: unknown option #{option} (it takes types:, dependent: " \
                              "and optional:)"
          end
        end
        info = association_on(file, "belongs_to :#{name}, polymorphic: true#{options}", lineno, earlier)
        info.delegated!(types, destroy)
        info
      end

      # SourceText's, by the name its other callers use.
      def self.word_at(text, from) = SourceText.word_at(text, from)

      # The length of the literal option value at the start of `text`: a
      # Symbol (`:word`), a String without escapes or interpolation
      # (`"..."`, `'...'`), `true` or `false`; 0 when there is none.
      def self.literal_size(text)
        if text.start_with?(":")
          word = word_at(text, 1)
          return word == "" ? 0 : word.size + 1
        end
        if text.start_with?("\"") || text.start_with?("'")
          quote = text[0, 1]
          i = 1
          while i < text.size
            ch = text[i, 1]
            return 0 if ch == "\\" || (quote == "\"" && ch == "#" && text[i + 1, 1] == "{")
            return i + 1 if ch == quote

            i += 1
          end
          return 0
        end
        word = word_at(text, 0)
        word == "true" || word == "false" ? word.size : 0
      end

      # The size of an on: value at the start of text: `:name` or
      # `[:a, :b]` (Symbols only); 0 for anything else.
      def self.context_list_size(text)
        return literal_size(text) if text.start_with?(":")
        return 0 unless text.start_with?("[")

        close = text.index("]")
        return 0 if close.nil?

        inner = text[1, close - 1].to_s.strip
        return 0 if inner == ""

        inner.split(",").each do |part|
          item = part.strip
          return 0 unless item.start_with?(":") && literal_size(item) == item.size
        end
        close + 1
      end

      # The context names of an on: value (context_list_size's text),
      # space-separated: `[:create, :account_setup]` is "create account_setup".
      def self.context_list_names(value)
        names = Array.new(0) { "" }
        inner = value.start_with?("[") ? value[1, value.size - 2] : value
        inner.split(",").each do |part|
          name = part.strip
          name = name[1, name.size - 1]
          names << name unless names.include?(name)
        end
        names.join(" ")
      end

      # A literal's text: a Symbol's name, a String's contents, else itself.
      def self.literal_text(value)
        return value[1, value.size - 1] if value.start_with?(":")
        return value[1, value.size - 2] if quoted_literal?(value)

        value
      end

      def self.quoted_literal?(value)
        value.start_with?("\"") || value.start_with?("'")
      end

      # "Comment", "BlogPost": a capital letter, then word characters.
      def self.constant_name?(text)
        return false if text == "" || !(text[0] >= "A" && text[0] <= "Z")

        text.each_char { |ch| return false unless SourceText.word_char?(ch) }
        true
      end

      # A line calling the `scope` macro: `scope` then a Symbol, `scope :x,
      # ...` or `scope(:x, ...)`. `scope = ...`, `scope.where(...)` or
      # `scope ||= ...` are plain code.
      def self.scope_line?(line)
        return false unless line.start_with?("scope ") || line.start_with?("scope(")

        rest = line[5, line.size - 5].lstrip
        rest = rest[1, rest.size - 1].lstrip if rest.start_with?("(")
        rest.start_with?(":")
      end

      # SourceText's, by the name its other callers use.
      def self.def_opens_body?(line) = SourceText.def_opens_body?(line)

      # SourceText's, by the name its other callers use.
      def self.matching_close(text, open, close) = SourceText.matching_close(text, open, close)

      # The ScopeInfo of a `scope` line (ScopeScan); raises Error unless gen
      # reads its lambda and its name is free (RESERVED_SCOPE_NAMES,
      # `earlier`).
      def self.scope_on(file, line, lineno, earlier)
        info = scope_info(file, line, lineno)
        name = info.name
        at = "#{file}:#{lineno}: "
        if reserved_scope_name?(name)
          raise Error, at + "scope :#{name} clashes with the method #{name} of the model's Relation or class " \
                           "(a scope is generated as both); rename the scope"
        end
        earlier.each do |s|
          next unless s.name == name

          where = s.file == file ? "on line #{s.line}" : "at #{s.file}:#{s.line}"
          raise Error, at + "scope :#{name} is already defined #{where}; rename one of them"
        end
        info
      end

      # The `default_scope { ... }` line: a scope that `all` starts with.
      def self.default_scope_on(file, line, lineno, earlier)
        found = earlier.find { |scope| scope.name == ScopeScan::DEFAULT_SCOPE }
        raise Error, two_default_scopes("#{file}:#{lineno}", found) unless found.nil?

        begin
          ScopeScan.default_scope_info(file, line, lineno)
        rescue ArgumentError => e
          raise Error, e.message
        end
      end

      def self.two_default_scopes(at, found)
        "#{at}: a model has one default_scope here, and there is one at #{found.file}:#{found.line}; " \
          "write both conditions in one"
      end

      def self.scope_info(file, line, lineno)
        ScopeScan.scope_info(file, line, lineno)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Writes the owners of the constants into info's own scopes
      # (ScopeScan.name_constants).
      def self.name_scope_constants(info, owners)
        ScopeScan.name_constants(info, owners)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # The constants the class of line `first` sets and those of its
      # concerns, each with the name it is reached by, "" for a private one;
      # then the class's methods (info's constant_owners, class_methods).
      def self.note_class_names(info, file, source, first, within, concerns, places)
        tokens = LiftTokens.of(file, source)
        owners = { "" => "" }
        owners.delete("")
        k = 0
        k += 1 until k >= tokens.token_words.size ||
                     (tokens.word(k) == "class" && tokens.starts_line?(k) && tokens.line_of(tokens.from_of(k)) == first)
        concern = within.empty? ? nil : concerns.find { |c| c.concern_name == within.last }
        if concern.nil?
          hidden = Array.new(0) { "" }
          ConcernMethods.constants_in(tokens, k, hidden).each do |name|
            owners[name] = hidden.include?(name) ? "" : info.class_name
          end
          ModelPlaces.names_around(places, file, info.class_name).each do |outer, name|
            owners[name] = outer unless owners.key?(name)
          end
        else
          ConcernMethods.constants_of(concern).each { |name| owners[name] = concern.concern_name }
        end
        name_scope_constants(info, owners)
        unless concern.nil?
          info.lambda_scopes.each { |sc| sc.assign_scope_code(sc.params, sc.body, within.last) if sc.scope_owner == "" }
        end
        methods = Array.new(0) { "" }
        methods = ClosureLift.names_in(file, source, true) if concern.nil?
        concerns.each do |c|
          next unless info.concern_names.include?(c.concern_name)

          c.class_method_names.each { |name| methods << name }
          next unless concern.nil?

          ConcernMethods.constants_of(c).each { |name| owners[name] = c.concern_name unless owners.key?(name) }
        end
        info.assign_class_names(owners, methods)
        name_scope_constants(info, owners) if concern.nil?
        nil
      end

      # Every app/models/*.rb under `dir` that defines a class, sorted by
      # file, then the models of its directories (nested_files), with the
      # concerns of dir/concerns (and the module-only files
      # elsewhere under dir) that they include (`concerns`, as
      # ConcernScan.scan_dir reads them).
      def self.scan_dir(dir, concerns = concerns_for(dir))
        infos = Array.new(0) { ModelInfo.empty("", "", Array.new(0) { "" }) }
        ModelLift.use_forms(form_paths(dir))
        places = places_of(dir)
        bases = ModelBases.scan_dir(dir, concerns, places)
        (Dir.glob(dir + "/*.rb").sort + nested_files(dir, places)).each do |path|
          info = bases.find { |b| b.file == path }
          if info.nil?
            source = SourceText.ruby_text(path)
            next if ConcernScan.concern_file?(path, source)

            info = scan_source(path, source, concerns, Array.new(0) { "" }, bases, Array.new(0) { "" }, places)
          end
          infos << info unless info.nil?
        end
        # The files of the STI parents may come later.
        infos.each_with_index do |info, k|
          above = ModelBases.concerns_above(info, infos)
          next if info.abstract? || info.concern_names.none? { |name| above.include?(name) }

          again = scan_source(info.file, SourceText.ruby_text(info.file), concerns, Array.new(0) { "" }, bases, above,
                              places)
          infos[k] = again unless again.nil?
        end
        infos
      end

      # The concerns of dir, with those of app/forms beside an app/models.
      def self.concerns_for(dir)
        return ConcernScan.scan_dir(dir) unless dir.end_with?("/app/models")

        FormScan.concerns(dir.delete_suffix("/app/models"))
      end

      # The files of the form objects of the application whose app/models is
      # dir.
      def self.form_paths(dir)
        return Array.new(0) { "" } unless dir.end_with?("/app/models")

        FormScan.find(dir.delete_suffix("/app/models")).map { |form| form.form_path }
      rescue ArgumentError => e
        raise Error, e.message
      end

      # ModelPlaces.scan_dir, a refusal as an Error of this scan.
      def self.places_of(dir)
        ModelPlaces.scan_dir(dir)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # The files of dir's directories (not its concerns) whose class is a
      # model, sorted: account/import.rb of `class Account::Import <
      # ApplicationRecord`. The others are the application's own classes, which
      # gen does not read.
      def self.nested_files(dir, places)
        files = Array.new(0) { "" }
        places.each do |place|
          next if File.dirname(place.place_file) == dir || files.include?(place.place_file)
          next unless ModelPlaces.model?(place, places)

          files << place.place_file
        end
        files
      end

      # The classes the files under each of dirs define (`class X` lines,
      # any depth), each with the modules and classes it is nested in
      # (`module Checks` / `class Goodness` is "Checks::Goodness"): the
      # validator classes a model may name (D145).
      def self.class_names_in(dirs)
        names = Array.new(0) { "" }
        dirs.each do |dir|
          Dir.glob(dir + "/**/*.rb").sort.each do |path|
            scopes = Array.new(0) { "" }
            indents = Array.new(0) { 0 }
            SourceText.ruby_text(path).each_line do |raw|
              line = raw.strip
              name = class_name_in(line)
              name = module_name_in(line) if name == ""
              next if name == ""

              indent = SourceText.indent_of(raw)
              while !indents.empty? && indents.last >= indent
                indents.pop
                scopes.pop
              end
              full = (scopes + [name]).join("::")
              names << full if line.start_with?("class ") && !names.include?(full)
              scopes << name
              indents << indent
            end
          end
        end
        names
      end

      # "module Checks" -> "Checks"; "" for any other line.
      def self.module_name_in(line)
        return "" unless line.start_with?("module ")

        class_name_in("class " + line[7, line.size - 7].to_s)
      end

      # Whether line calls macro: `macro args` or `macro(args)`.
      def self.macro_line?(line, macro)
        line.start_with?("#{macro} ") || line.start_with?("#{macro}(")
      end

      # Whether a validates value is a String or a Regexp literal (whose
      # ".." is text, not a Range).
      def self.quoted_or_pattern?(value)
        value.start_with?("\"") || value.start_with?("'") || value.start_with?("/") || value.start_with?("%r")
      end

      # SourceText's, by the name its other callers use.
      def self.class_name_in(line) = SourceText.class_name_in(line)

      # The superclasses a model file may name that make it no STI
      # subclass (D164).
      MODEL_BASES = ["ApplicationRecord", "Cybertrain::Model", "::Cybertrain::Model", "ActiveRecord::Base"].freeze

      # "class Admin < User" -> "User"; "" without a superclass, for a
      # MODEL_BASES one, and for any line that is not a `class` line.
      def self.superclass_in(line)
        parent = written_superclass(line).delete_prefix("::")
        MODEL_BASES.include?(parent) ? "" : parent
      end

      # The superclass the `class` line names, "" for none.
      def self.written_superclass(line)
        name = class_name_in(line)
        return "" if name == ""

        rest = line[6, line.size - 6].lstrip
        rest = rest[name.size, rest.size - name.size].to_s.lstrip
        return "" unless rest.start_with?("<")

        parent = +""
        rest[1, rest.size - 1].to_s.lstrip.each_char do |ch|
          break unless SourceText.word_char?(ch) || ch == ":"
          parent << ch
        end
        parent
      end

      # "def summary = title[0, 3]" -> "summary"; "" when the line is not a
      # parameterless instance method definition.
      def self.view_method_name(line)
        return "" unless line.start_with?("def ")

        rest = line[4, line.size - 4].lstrip
        name = +""
        rest.each_char do |ch|
          break unless SourceText.word_char?(ch)
          name << ch
        end
        return "" if name == "" || name == "initialize"

        tail = rest[name.size, rest.size - name.size]
        if tail.start_with?("?") || tail.start_with?("!")
          name << tail[0]
          tail = tail[1, tail.size - 1]
        end
        tail = tail.lstrip
        tail = tail[2, tail.size - 2].lstrip if tail.start_with?("()")
        return name if tail == "" || tail.start_with?(";") || tail.start_with?("#")
        return name if tail == "=" || tail.start_with?("= ")

        ""
      end

    end
  end
end
