require "cybertrain/schema"
require "cybertrain/generator/inflector"
require "cybertrain/ident"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/collection_emitter"
require "cybertrain/generator/association_write_emitter"

module Cybertrain
  module Gen
    # The association half of ModelsEmitter (docs/design.md D47): emitting the
    # readers, caches, `dependent:`, counter_cache and read_association of
    # a model's associations from their AssociationPlans. Planning them
    # (the declared and the foreign-key-derived ones) and every check of
    # them is ModelValidation's. models_emitter.rb calls these and owns the
    # rest.
    module ModelsEmitter
      # The cache ivars' starting values, for `initialize`.
      def self.association_ivars(plan)
        n = "@" + plan.name
        return "    #{n}_preloaded = nil\n" if plan.kind == :has_many
        return "    #{n}_loaded = false\n    #{n}_record = nil\n" if plan.kind == :has_one

        no_key = plan.fk_integer ? "0" : "\"\""
        src = +"    #{n}_loaded = false\n    #{n}_loaded_key = #{no_key}\n    #{n}_record = nil\n"
        src << "    #{n}_loaded_type = \"\"\n" if plan.polymorphic?
        src << "    #{plan.key_ivar}_was = #{plan.fk_null ? "nil" : key_seed(!plan.fk_integer)}\n" if plan.counter_cache
        src
      end

      # A reader. has_many: the children's Relation, so
      # `post.comments.where(...).count` chains, created preloaded with the
      # records includes left in the cache (to_a, each, first,
      # last, size and empty? answer from memory until a chain method).
      # belongs_to: the parent, cached with the foreign key it was read
      # for, so a reassigned key never answers the old parent; a nil key
      # answers nil. has_one: the preload cache when includes filled it,
      # else a query. A belongs_to's reader is followed by its writer
      # (belongs_to_writer; polymorphic_reader and polymorphic_writer for a
      # polymorphic one).
      # delegated_type's readers (D164), "" for any other belongs_to:
      # `<role>_name` ("message" for a Message row), then per type
      # `message?`, `message` (the record when the row is a Message, else
      # nil) and `message_id`.
      def self.delegated_methods(plan)
        return "" unless plan.delegated?

        n = plan.name
        type = "@" + plan.type_column
        src = +"\n  def #{n}_name\n    case #{type}\n"
        plan.targets.each { |t| src << "    when \"#{t}\" then \"#{ModelValidation.delegated_singular(t)}\"\n" }
        src << "    else \"\"\n    end\n  end\n"
        plan.targets.each do |t|
          one = ModelValidation.delegated_singular(t)
          src << "\n  def #{one}? = #{type} == \"#{t}\"\n"
          src << "\n  def #{one}\n    rec = #{one}? ? self.#{n} : nil\n    rec.is_a?(#{t}) ? rec : nil\n  end\n"
          src << "\n  def #{one}_id = #{one}? ? @#{plan.foreign_key} : nil\n"
        end
        src
      end

      def self.association_reader(plan)
        n = plan.name
        if plan.polymorphic?
          return polymorphic_reader(plan) + "\n" + polymorphic_writer(plan) + delegated_methods(plan)
        end

        if plan.kind == :has_many
          rel = plan.through? ? through_relation(plan) : keyed_children(plan)
          owner = plan.through? ? plan.through_path.owner_key : plan.primary_key
          owner = "" if owner == "id"
          guard = owner == "" ? "" : "    require_attribute!(\"#{owner}\")\n"
          if plan.singular?
            # has_one :through (D152): the first of the through relation.
            return "  def #{n}\n#{guard}    rel = #{rel}\n    return rel.first if @#{n}_preloaded.nil?\n\n" \
                   "    rel.preloaded(@#{n}_preloaded).first\n  end\n"
          end
          # The relation knows its owner, for `<<` and `delete` (D152).
          through = CollectionEmitter.writable_through?(plan)
          back = plan.inverse_belongs_to
          inverse = back == "" ? "" : "    rel.association_inverse!(\"#{back}\")\n"
          # After the owner's keys, which `<<` writes and the scope's values
          # are not.
          inverse += "    rel = rel.scoped__assoc(#{scope_call(plan)})\n" if plan.scoped__assoc? && !plan.through?
          inverse += read_only_line(plan) unless through || !plan.through?
          kept = plan.saves_changed? ? ".autosaved__assoc" : ""
          return "  def #{n}\n#{guard}    rel = #{rel}\n    rel.association_owner!(self, \"#{n}\", #{through})\n#{inverse}" \
                 "    return rel#{kept} if @#{n}_preloaded.nil?\n\n    rel.preloaded(@#{n}_preloaded)#{kept}\n  end\n"
        end
        if plan.kind == :has_one
          back = plan.inverse_belongs_to
          find = "#{plan.model}.find_by(#{type_condition(plan)}#{plan.foreign_key}: #{owner_key(plan)})\n"
          find = "#{children_relation(plan)}.first\n" if plan.scoped__assoc?
          src = +"  def #{n}\n    return @#{n}_record if @#{n}_loaded\n"
          src << "    return nil if #{no_key?(plan.own_text, plan.own_ivar)}\n\n"
          src << "    require_attribute!(\"#{plan.primary_key}\")\n" unless plan.primary_key == "id"
          # `autosave: true` saves what was read of it.
          return src << autosaved_one(plan, find, back) if plan.saves_changed? && !plan.inverse_early?
          return src << "    " << find << "  end\n" if back == ""
          if plan.inverse_early?
            src << "    rel = #{children_relation(plan)}\n    rel.association_owner!(self, \"#{n}\", false)\n" \
                   "    rel.association_inverse!(\"#{back}\")\n"
            return src << (plan.saves_changed? ? autosaved_one(plan, "rel.first\n", "") : "    rel.first\n  end\n")
          end

          return src << "    found = " << find << "    found.#{back}_preload!(self) unless found.nil?\n    found\n  end\n"
        end

        key = plan.key_ivar
        src = +"  def #{n}\n"
        # The key is read from its ivar: a record whose select left it out
        # raises, as its reader does (issue #358).
        src << "    require_attribute!(\"#{plan.foreign_key}\")\n"
        # Before the key's nil: a parent that is not saved yet has none.
        src << "    return @#{n}_record if @#{n}_loaded && @#{n}_loaded_key == #{AssociationWriteEmitter.asked_key(plan)}\n"
        src << "    return nil if #{key}.nil?\n" if plan.fk_null
        src << "\n"
        found = "#{plan.model}.find_by(#{plan.primary_key}: #{key})"
        if plan.scoped__assoc?
          found = "#{plan.model}Relation.new(\"#{plan.target_table}\").where(#{plan.primary_key}: #{key})" \
                  ".scoped__assoc(#{scope_call(plan)}).first"
        end
        src << "    @#{n}_record = #{found}\n"
        src << "    @#{n}_loaded = true\n"
        src << "    @#{n}_loaded_key = #{loaded_key_expr(plan)}\n"
        src << inverse_ones(plan, "@#{n}_record", "    ")
        src << "    linked__assoc! unless @#{n}_record.nil?\n" if plan.saves_changed?
        src << "    @#{n}_record\n"
        src << "  end\n"
        src << "\n"
        src << belongs_to_writer(plan)
        src
      end

      # The value a has_many's or has_one's children have in their key: the
      # record's id, or its `primary_key:` column, whose nil matches none.
      def self.owner_key(plan)
        return plan.own_ivar if plan.primary_key == "id"

        key = ivar_name(plan.primary_key)
        plan.pk_null ? "#{key}.nil? ? Cybertrain::Cast.empty_array : #{key}" : key
      end

      # Whether the record with the key `expr` has none yet.
      def self.no_key?(text, expr) = "#{expr} == #{key_seed(text)}"

      # Gives the parent in the variable `parent` this record as the one its
      # has_one reads, when that is the inverse of the belongs_to; "" else.
      def self.inverse_ones(plan, parent, indent, given = "self")
        return "" if plan.inverse_ones.empty?
        unless plan.polymorphic?
          return "#{indent}#{parent}.#{plan.inverse_ones[0][1]}_preload!(#{given}) unless #{parent}.nil?\n"
        end

        src = +"#{indent}case #{parent}\n"
        plan.inverse_ones.each do |model, name|
          src << "#{indent}when #{model} then #{parent}.#{name}_preload!(#{given})\n"
        end
        src << "#{indent}end\n"
        src
      end

      # A writer given nil: the parent it held has no record any more.
      def self.inverse_ones_left(plan)
        return "" if plan.inverse_ones.empty?

        "    if record.nil?\n#{inverse_ones(plan, "@#{plan.name}_record", "      ", "nil")}    end\n"
      end

      # A belongs_to's writer (docs/design.md D230): `comment.article =
      # article` stores the record's id through write_attribute, which casts
      # it to the key's column (nil becomes NULL, or 0 in a NOT NULL key),
      # and fills the reader's cache as includes does. Another model's
      # record raises ArgumentError. An unsaved record has no id to store:
      # the key is nil until the save of this record, which saves it first.
      def self.belongs_to_writer(plan)
        n = plan.name
        src = +"  def #{n}=(record)\n"
        src << "    raise ArgumentError, \"#{n}= takes #{plan.model} (or nil); give a key as #{plan.foreign_key}:\" " \
               "unless record.nil? || record.is_a?(#{plan.model})\n"
        src << "\n"
        src << inverse_ones_left(plan)
        none = plan.primary_key == "id" ? "record.nil? || #{no_key?(plan.target_text, "record.id")}" : "record.nil?"
        src << "    write_attribute(:#{plan.foreign_key}, #{none} ? nil : record.#{reader_name(plan.primary_key)})\n"
        src << "    #{n}_preload!(record)\n"
        src << inverse_ones(plan, "record", "    ")
        src << linked_parent(plan)
        src << inverse_manys(plan)
        src << "  end\n"
        src
      end

      # The save of either then looks at the other: an unsaved parent is
      # saved first, and a parent whose has_one this record is saves it.
      def self.linked_parent(plan)
        return "    linked__assoc! unless record.nil?\n" if plan.saves_changed? && plan.inverse_ones.empty?
        return "    linked__assoc! unless record.nil? || record.persisted?\n" if plan.inverse_ones.empty?

        "    unless record.nil?\n      linked__assoc!\n      record.linked__assoc!\n    end\n"
      end

      # The parent's has_many that `inverse_of:` names holds this record.
      def self.inverse_manys(plan)
        return "" if plan.inverse_manys.empty?
        unless plan.polymorphic?
          return "    record.hold_inverse__assoc(\"#{plan.inverse_manys[0][1]}\", self) unless record.nil?\n"
        end

        src = +"    case record\n"
        plan.inverse_manys.each do |model, name|
          src << "    when #{model} then record.hold_inverse__assoc(\"#{name}\", self)\n"
        end
        src << "    end\n"
      end

      def self.autosaved_one(plan, find, back)
        n = plan.name
        src = +"    found = #{find}    unless found.nil?\n"
        src << "      found.#{back}_preload!(self)\n" unless back == ""
        src << "      linked__assoc!\n    end\n    #{n}_preload!(found)\n    found\n  end\n"
      end

      # `<name>_preload!(value)`, which the Relation's preload_association
      # calls on each record to fill the reader's cache (a `!` name, so no
      # column reader can be spelled like it): has_many the children's
      # Array, belongs_to the parent (or nil) with the key it was read for,
      # has_one the child (or nil); a polymorphic belongs_to the parent with
      # the type and the key it was read for.
      def self.association_preload_setter(plan)
        n = plan.name
        linked = plan.saves_changed? ? "    linked__assoc! unless found.nil?\n" : ""
        if plan.polymorphic?
          return "  def #{n}_preload!(found)\n    @#{n}_record = found\n    @#{n}_loaded = true\n#{linked}" \
                 "    @#{n}_loaded_type = Cybertrain::Cast.str(#{ivar_name(plan.type_column)})\n" \
                 "    @#{n}_loaded_key = #{key_expr(plan, plan.key_ivar)}\n    nil\n  end\n"
        end
        if plan.kind == :has_many
          return "  def #{n}_preload!(records)\n    @#{n}_preloaded = records\n    nil\n  end\n"
        end
        if plan.kind == :has_one
          return "  def #{n}_preload!(found)\n    @#{n}_record = found\n    @#{n}_loaded = true\n#{linked}    nil\n  end\n"
        end

        "  def #{n}_preload!(found)\n    @#{n}_record = found\n    @#{n}_loaded = true\n#{linked}" \
          "    @#{n}_loaded_key = #{loaded_key_expr(plan)}\n    nil\n  end\n"
      end

      # What a belongs_to's cache stores as the key it was filled for: an
      # integer column's Integer (a nullable one's through Cast.int), any
      # other column's text. Cast to an Integer, "1x" would be the key "1".
      # A copy, since the key's String can be changed in place.
      def self.loaded_key_expr(plan)
        key = plan.key_ivar
        return "Cybertrain::Cast.str(#{key}).dup" unless plan.fk_integer

        plan.fk_null ? "Cybertrain::Cast.int(#{key})" : key
      end

      # What a Relation's `includes(*names)` (docs/design.md D47, D95; in
      # Cybertrain::TypedRelation, D137) reaches through the model's hooks:
      # `check_include_path`, by which every path is checked against the
      # models' case tables (no computed send, NOTES rule 1) before any is
      # taken, so an unknown name at any depth is an ArgumentError naming it
      # and its model and leaves the relation as it was; and `include_path`,
      # which takes one checked path: its first name is an add_include, a
      # longer path is kept for the child's preload_nested. With no
      # association every name is unknown, and include_path is the base
      # stub.
      def self.emit_includes(model, plans)
        emit_check_include_path(model, plans) + emit_include_path(plans)
      end

      # `check_include_path(path)`, a class method: the first name of a
      # dotted path must be one of the model's associations, and the rest
      # is checked by the associated model's own (recursively; a cycle
      # such as comments.post.comments only follows the path given), by
      # every target's for a polymorphic belongs_to.
      def self.emit_check_include_path(model, plans)
        src = +"  def self.check_include_path(path)\n"
        unknown = "raise ArgumentError, \"unknown association \#{Cybertrain::Relation.path_head(path)} for #{model}\""
        if plans.empty?
          src << "    #{unknown}\n"
        else
          src << "    rest = Cybertrain::Relation.path_rest(path)\n"
          src << "    case Cybertrain::Relation.path_head(path)\n"
          plans.each do |plan|
            # A polymorphic belongs_to (D94): the rest must be an
            # association of every target, since each loads its own.
            unless plan.polymorphic?
              src << "    when \"#{plan.name}\" then #{plan.model}Relation.check_include_path(rest) unless rest == \"\"\n"
              next
            end
            src << "    when \"#{plan.name}\"\n"
            src << "      unless rest == \"\"\n"
            plan.targets.each { |m| src << "        #{m}Relation.check_include_path(rest)\n" }
            src << "      end\n"
          end
          src << "    else #{unknown}\n"
          src << "    end\n"
        end
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # `join_path(path, kind, joins, tables)`, a class method (D148): the
      # JOIN of the first name of a dotted path onto `table` (through
      # Relation.add_join, which answers the joined table), the rest joined
      # from the associated model's own; a through association is the
      # path through its middle association. Answers the last joined
      # table. A polymorphic belongs_to cannot be joined (its table is
      # only known per row), as in Rails.
      def self.emit_join_path(model, table, plans)
        src = +"  def self.join_path(path, kind, joins, tables)\n"
        unknown = "raise ArgumentError, \"joins: unknown association \#{Cybertrain::Relation.path_head(path)} for #{model}\""
        if plans.empty?
          src << "    #{unknown}\n"
        else
          src << "    rest = Cybertrain::Relation.path_rest(path)\n"
          src << "    case Cybertrain::Relation.path_head(path)\n"
          plans.each { |plan| src << join_branch(model, table, plan) }
          src << "    else #{unknown}\n"
          src << "    end\n"
        end
        src << "    \"\"\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # One `when` of join_path.
      def self.join_branch(model, table, plan)
        src = +"    when \"#{plan.name}\"\n"
        if plan.polymorphic?
          src << "      raise ArgumentError, \"joins: #{plan.name} is a polymorphic belongs_to of #{model} " \
                 "(it cannot be joined)\"\n"
          return src
        end
        if plan.through?
          src << through_join(model, table, plan)
          return src
        end
        target = plan.target_table
        key = plan.primary_column
        on = if plan.kind == :belongs_to
               join_on(target, key, table.name, plan.foreign_column)
             else
               join_on(target, plan.foreign_column, table.name, key)
             end
        unless plan.type_value == ""
          type = "Cybertrain::Relation.join_type(\"#{target}\", \"#{plan.type_column}\", \"#{plan.type_value}\")"
          on = "#{on} + #{type}"
        end
        if plan.scoped__assoc?
          return src << "      #{owner_scope_refused(model, plan)}\n" if plan.owner_scoped__assoc?

          on = "#{scope_call(plan)}.joined_on__assoc(\"#{model}##{plan.name}\", #{on})"
        end
        src << "      joined = Cybertrain::Relation.add_join(joins, tables, kind, \"#{target}\", #{on})\n"
        src << "      return joined if rest == \"\"\n"
        src << "      return #{plan.model}Relation.join_path(rest, kind, joins, tables)\n"
        src
      end

      # The lines of join_branch for a through: its way is joined apart from
      # the other associations' joins (Relation.add_way__assoc). The last join
      # gets the conditions of its own scope; with a source_type:, whose
      # source cannot be joined by its name, the type is a condition of the
      # join of the table that has it.
      def self.through_join(model, table, plan)
        return "      #{owner_scope_refused(model, plan)}\n" if plan.owner_scoped__assoc?

        name = "#{model}##{plan.name}"
        src = +"      unless Cybertrain::Relation.way_joined__assoc?(joins, kind, \"#{name}\")\n"
        src << "        way = Array.new(0) { \"\" }\n"
        src << "        passed = [\"#{table.name}\"]\n"
        src << way_joins(model, table, plan)
        src << "        #{scope_call(plan)}.scope_last_join__assoc(\"#{name}\", way)\n" if plan.scoped__assoc?
        src << "        Cybertrain::Relation.add_way__assoc(\"#{name}\", kind, joins, tables, way, passed)\n"
        src << "      end\n"
        src << "      return \"#{plan.target_table}\" if rest == \"\"\n"
        src << "      return #{plan.model}Relation.join_path(rest, kind, joins, tables)\n"
      end

      def self.way_joins(model, table, plan)
        path = plan.through_path
        first = path.steps.first
        last = path.steps.last
        add = "        Cybertrain::Relation.add_join(way, passed, kind, "
        if path.habtm?
          return add + "\"#{first.step_table}\", " \
                       "#{join_on(first.step_table, first.step_key, table.name, first.from_column)})\n" + add +
                 "\"#{last.step_table}\", #{join_on(last.step_table, last.key_column, first.step_table, last.step_from)})\n"
        end
        walk = "        #{model}Relation.join_path("
        return walk + "\"#{path.via}.#{path.source_assoc}\", kind, way, passed)\n" unless plan.source_type?

        middle = path.via_plans[0].target_table
        walk + "\"#{path.via}\", kind, way, passed)\n" \
               "        way << (way.pop.to_s#{types_on(last.from_types, middle)})\n" + add +
          "\"#{last.step_table}\", #{join_on(last.step_table, last.key_column, middle, last.from_column)})\n"
      end

      # What a `where` Hash asks of an association's name (Relation, "hooks
      # of the generated Relation"): `association_key__where` and
      # `association_targets__where` for the belongs_to's,
      # `association_primary__where` for those with a `primary_key:`,
      # `association_type__where` for the polymorphic ones, and
      # `association_table__where` for those a join can follow. A hook
      # without a line keeps the base method.
      def self.emit_where_hooks(plans)
        parents = plans.select { |plan| plan.kind == :belongs_to }
        joined = plans.reject { |plan| plan.polymorphic? && plan.kind == :belongs_to }
        src = +""
        src << where_hook("association_key", parents.map { |p| "when \"#{p.name}\" then \"#{p.foreign_key}\"" })
        src << where_hook("association_primary", parents.reject { |p| p.primary_key == "id" }
                                                        .map { |p| "when \"#{p.name}\" then \"#{p.primary_key}\"" })
        src << where_hook("association_type", parents.select { |p| p.polymorphic? }
                                                     .map { |p| "when \"#{p.name}\" then \"#{p.type_column}\"" })
        src << where_hook("association_targets", parents.map do |p|
          models = p.polymorphic? ? p.targets : [p.model]
          "when \"#{p.name}\" then [#{models.map { |m| "\"#{m}\"" }.join(", ")}]"
        end)
        src << where_hook("association_table", joined.map { |p| "when \"#{p.name}\" then \"#{p.target_table}\"" })
        src
      end

      # One hook, "" without a `when` line.
      def self.where_hook(name, lines)
        return "" if lines.empty?

        src = +"  def #{name}__where(name)\n    case name\n"
        lines.each { |line| src << "    #{line}\n" }
        src << "    else super\n    end\n  end\n\n"
        src
      end

      # `include_path(path)`: one path check_include_path accepted.
      def self.emit_include_path(plans)
        return "" if plans.empty?

        src = +"  def include_path(path)\n"
        src << "    case Cybertrain::Relation.path_head(path)\n"
        plans.each { |plan| src << "    when \"#{plan.name}\" then add_include(:#{plan.name})\n" }
        src << "    end\n"
        src << "    add_nested_include(path) if path.include?(\".\")\n"
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # The end of a `when` body of preload_association: the paths below
      # this association, if any, handed with every record `loaded` holds
      # to the associated model's preload_nested (the next level). An
      # association kind that preloads gathers its records into `loaded`
      # (typed by the associated model) and ends with this; a polymorphic
      # belongs_to ends with one per target, each with its own records.
      #
      # Paths that start with the inverse lead back to the records at hand
      # (`includes(comments: { post: :user })`): what is below it is loaded
      # for them, by `owners`, the Relation of their model.
      def self.preload_nested_tail(plan, owners, model = plan.model, table = plan.target_table, loaded = "loaded")
        src = +"      subs = nested_include_paths(\"#{plan.name}\")\n"
        back = plan.inverse_belongs_to
        back = one_of(plan, model) if back == ""
        unless back == ""
          src << "      back = Cybertrain::Relation.paths_back__assoc(subs, \"#{back}\", \"#{plan.name}\")\n"
          src << "      #{owners}.preload_nested(records, back) unless back.empty?\n"
          src << "      subs = Cybertrain::Relation.paths_on__assoc(subs, \"#{back}\")\n"
        end
        src << "      #{model}Relation.new(\"#{table}\").preload_nested(#{loaded}, subs) unless subs.empty?\n"
        src
      end

      # `expr`, the value of a foreign key column, as the Integer it is
      # matched by: a nullable or non-integer column through Cast.int.
      def self.key_expr(plan, expr)
        return "Cybertrain::Cast.str(#{expr})" if plan.poly_text?

        plan.fk_null || !plan.fk_integer ? "Cybertrain::Cast.int(#{expr})" : expr
      end

      # The has_one of `model` that is the inverse of the belongs_to, "" for
      # none.
      def self.one_of(plan, model)
        plan.inverse_ones.each { |parent, name| return name if parent == model }
        ""
      end

      # The first record of each key: Rails gives that one to an inverse when
      # two of the records are the same row.
      def self.firsts_seed(seed, name = "firsts")
        "      #{name} = { #{seed} => records[0] }\n      #{name}.delete(#{seed})\n"
      end

      # The Relation's `preload_association(name, records)`, which to_a
      # runs for each included name: per association, one query per chunk
      # of at most Connection#variable_limit ids, its rows distributed into
      # every record's cache through `<name>_preload!` -- has_many an
      # Array per record (empty for a record with no child), belongs_to
      # and has_one the row or nil -- so no reader queries again -- and
      # every record loaded handed on with the paths below the association
      # (nested includes, D95: preload_nested_tail). No statement for no
      # records. The Hashes are seeded with the concrete types (NOTES rule
      # 9). "" without associations (the base stub).
      #
      # An association whose keys are text (`primary_key:`) has a method of
      # its own: the others' locals are typed by Integer keys. So have one
      # with a scope and a through, whose Relation is a local.
      def self.emit_preload_association(model, table, plans, attachment_branches = "")
        return "" if plans.empty? && attachment_branches.empty?

        owners = "#{model}Relation.new(\"#{table.name}\")"
        src = +"  def preload_association(name, records)\n"
        src << "    return nil if records.empty?\n"
        src << "\n"
        src << "    step = Cybertrain::DB.with { |c| c.variable_limit }\n" unless plans.empty?
        src << "    case name\n"
        plans.each do |plan|
          src << "    when :#{plan.name}\n"
          src << (own_preload?(plan) ? "      #{own_preload(plan.name)}(records, step)\n" : preload_body(plan, owners))
        end
        src << attachment_branches
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n"
        plans.each do |plan|
          next unless own_preload?(plan)

          src << "\n  def #{own_preload(plan.name)}(records, step)\n"
          preload_body(plan, owners).each_line { |line| src << line.delete_prefix("  ") }
          src << "    nil\n  end\n"
        end
        src
      end

      def self.own_preload?(plan) = plan.through? || plan.text_key? || plan.scoped__assoc?

      def self.own_preload(name) = "preload_#{name}__assoc"

      def self.preload_body(plan, owners)
        return preload_each(plan, owners) if plan.needs_owner__assoc?
        return preload_through(plan, owners) if plan.through?
        return preload_polymorphic_parents(plan, owners) if plan.polymorphic?

        plan.kind == :belongs_to ? preload_parents(plan, owners) : preload_children(plan, owners)
      end

      # An empty Array or Hash of these keys starts with one of its type.
      def self.key_seed(text) = text ? "\"\"" : "0"

      # `expr`, a key read from a column, as what it is matched by: its text
      # for `text`, else an Integer.
      def self.match_key(text, null, integer, expr)
        text ? "Cybertrain::Cast.str(#{expr})" : cast_key(null, integer, expr)
      end

      # The `when` body for a has_many / has_one: the records' ids, the
      # children `where(fk: ids)` in id order (so the preloaded first and
      # last are the queried ones) grouped (has_many) or indexed, lowest id
      # kept (has_one, as its reader's find_by), by their foreign key.
      def self.preload_children(plan, owners)
        many = plan.kind == :has_many
        fk = reader_name(plan.foreign_key)
        back = plan.inverse_belongs_to
        seed = key_seed(plan.text_key?)
        owner = match_key(plan.text_key?, plan.pk_null, plan.pk_integer, "records[i].#{reader_name(plan.primary_key)}")
        src = +"      ids = Array.new(0) { #{seed} }\n"
        src << "      loaded = Array.new(0) { #{plan.model}.new }\n"
        if many
          src << "      groups = { #{seed} => Array.new(0) { #{plan.model}.new } }\n"
          src << "      groups.delete(#{seed})\n"
        else
          src << "      index = { #{seed} => #{plan.model}.new }\n"
          src << "      index.delete(#{seed})\n"
        end
        src << firsts_seed(seed) unless back == ""
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        # A record without a key has no children, and two may share one.
        body = +"ids << #{owner}\n"
        body << "groups[#{owner}] = Array.new(0) { #{plan.model}.new }\n" if many
        body << "firsts[#{owner}] = records[i] unless firsts.key?(#{owner})\n" unless back == ""
        src << unless_nil("records[i].#{reader_name(plan.primary_key)}", plan.pk_null, body, 8)
        src << "        i += 1\n"
        src << "      end\n"
        # An `as:` child's type column is one more bind (D94): its chunks
        # leave room for it under the variable limit, and for a scope's.
        chunk = type_condition(plan) == "" && !plan.scoped__assoc? ? "step" : "chunk"
        src << scope_local(plan)
        src << "      chunk = step#{type_condition(plan) == "" ? "" : " - 1"}#{scope_binds(plan)}\n" unless chunk == "step"
        src << "      start = 0\n"
        src << "      while start < ids.size\n"
        src << "        found = #{plan.model}Relation.new(\"#{plan.target_table}\")" \
               "#{scope_taken(plan)}.where(#{type_condition(plan)}#{plan.foreign_key}: ids[start, #{chunk}])" \
               ".order(id: :asc).to_a\n"
        src << "        j = 0\n"
        src << "        while j < found.size\n"
        src << "          key = #{match_key(plan.text_key?, plan.fk_null, plan.fk_integer, "found[j].#{fk}")}\n"
        if many
          src << "          list = groups[key]\n"
          src << "          unless list.nil?\n"
          src << "            found[j].#{back}_preload!(firsts[key])\n" unless back == ""
          src << "            list << found[j]\n"
          src << "            loaded << found[j]\n"
          src << "          end\n"
        else
          src << "          unless index.key?(key)\n"
          src << "            found[j].#{back}_preload!(firsts[key])\n" unless back == ""
          src << "            index[key] = found[j]\n"
          src << "            loaded << found[j]\n"
          src << "          end\n"
        end
        src << "          j += 1\n"
        src << "        end\n"
        src << "        start += #{chunk}\n"
        src << "      end\n"
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        # An integer key of nil casts to 0, which a record may have.
        none = many ? "Array.new(0) { #{plan.model}.new }" : "nil"
        given = "#{many ? "groups" : "index"}[#{owner}]"
        given = "records[i].#{reader_name(plan.primary_key)}.nil? ? #{none} : #{given}" if plan.pk_null
        src << "        records[i].#{plan.name}_preload!(#{given})\n"
        src << "        i += 1\n"
        src << "      end\n"
        src << preload_nested_tail(plan, owners)
        src
      end

      # The `when` body for a belongs_to: the records' distinct non-nil
      # keys, the parents `where(id: keys)` indexed by id; a record whose
      # parent is missing gets nil.
      def self.preload_parents(plan, owners)
        fk = reader_name(plan.foreign_key)
        text = plan.text_key?
        seed = key_seed(text)
        pk = reader_name(plan.primary_key)
        src = +"      ids = Array.new(0) { #{seed} }\n"
        src << "      seen = { #{seed} => true }\n"
        src << "      seen.delete(#{seed})\n"
        src << "      index = { #{seed} => #{plan.model}.new }\n"
        src << "      index.delete(#{seed})\n"
        src << "      loaded = Array.new(0) { #{plan.model}.new }\n"
        one = plan.inverse_ones.empty? ? "" : plan.inverse_ones[0][1]
        src << firsts_seed(seed) unless one == ""
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        if plan.fk_null
          src << "        raw = records[i].#{fk}\n"
          src << "        key = #{match_key(text, plan.fk_null, plan.fk_integer, "raw")}\n"
          src << "        unless raw.nil? || seen.key?(key)\n"
        else
          src << "        key = #{match_key(text, plan.fk_null, plan.fk_integer, "records[i].#{fk}")}\n"
          src << "        unless seen.key?(key)\n"
        end
        src << "          seen[key] = true\n"
        src << "          firsts[key] = records[i]\n" unless one == ""
        src << "          ids << key\n"
        src << "        end\n"
        src << "        i += 1\n"
        src << "      end\n"
        chunk = plan.scoped__assoc? ? "chunk" : "step"
        src << scope_local(plan)
        src << "      chunk = step#{scope_binds(plan)}\n" if plan.scoped__assoc?
        src << "      start = 0\n"
        src << "      while start < ids.size\n"
        src << "        found = #{plan.model}Relation.new(\"#{plan.target_table}\")" \
               "#{scope_taken(plan)}.where(#{plan.primary_key}: ids[start, #{chunk}]).to_a\n"
        src << "        j = 0\n"
        src << "        while j < found.size\n"
        if plan.primary_key == "id"
          src << "          index[found[j].id] = found[j]\n"
        else
          src << "          key = #{match_key(text, plan.pk_null, plan.pk_integer, "found[j].#{pk}")}\n"
          src << "          index[key] = found[j] unless index.key?(key)\n"
        end
        unless one == ""
          src << "          found[j].#{one}_preload!(firsts[#{match_key(text, plan.pk_null, plan.pk_integer, "found[j].#{pk}")}])\n"
        end
        src << "          loaded << found[j]\n"
        src << "          j += 1\n"
        src << "        end\n"
        src << "        start += #{chunk}\n"
        src << "      end\n"
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        if plan.primary_key != "id" || text
          given = "index[#{match_key(text, plan.fk_null, plan.fk_integer, "raw")}]"
          src << "        raw = records[i].#{fk}\n"
          src << "        records[i].#{plan.name}_preload!(#{plan.fk_null ? "raw.nil? ? nil : " : ""}#{given})\n"
        elsif plan.fk_integer
          src << "        records[i].#{plan.name}_preload!(index[#{key_expr(plan, "records[i].#{fk}")}])\n"
        else
          # The index is by Integer, so "1x" finds the parent of "1": such a
          # record is left to its reader, which asks the database.
          found = "parent_#{plan.name}"
          src << "        raw = records[i].#{fk}\n"
          src << "        #{found} = index[#{key_expr(plan, "raw")}]\n"
          src << "        records[i].#{plan.name}_preload!(#{found}) " \
                 "if #{found}.nil? || #{found}.id#{plan.fk_text? ? ".to_s" : ""} == raw\n"
        end
        src << "        i += 1\n"
        src << "      end\n"
        src << preload_nested_tail(plan, owners)
        src
      end

      # `expr`, a key read from a column, as the Integer it is matched by.
      def self.cast_key(null, integer, expr)
        null || !integer ? "Cybertrain::Cast.int(#{expr})" : expr
      end

      # The `<Model>Relation` of a `has_many ..., through:` (docs/design.md
      # D93): the target's rows joined with every table on the way, for this
      # record's key: its id, or for a belongs_to via its foreign key (nil
      # matches no row). As in Rails a target comes once for each row that
      # leads to it, and the conditions and the order may name those tables.
      def self.through_relation(plan)
        path = plan.through_path
        step = path.steps[0]
        key = path.owner_key == "" ? plan.own_ivar : ivar_name(path.owner_key)
        key = "#{key}.nil? ? Cybertrain::Cast.empty_array : #{key}" if step.from_null
        way = "#{path.path_owner}Relation.#{through_method(plan)}#{path.owner_scoped? ? "(self)" : ""}"
        "#{way}.owned__assoc(\"#{step.step_table}\", \"#{step.joined_as}\", \"#{step.key_column}\", #{key})"
      end

      def self.through_method(plan) = "through_#{plan.name}__assoc"

      # A class method of the owner's Relation for each through: the target's
      # Relation joined with the tables on the way, the scopes met there
      # taken (its own order first, then that of the table next to the
      # target), without the condition on the owner's key. The reader and
      # the preload add that.
      def self.emit_throughs(plans)
        src = +""
        plans.each do |plan|
          next unless plan.through?

          path = plan.through_path
          steps = path.steps
          src << "  def self.#{through_method(plan)}#{path.owner_scoped? ? "(owner)" : ""}\n"
          src << "    rel = #{plan.model}Relation.new(\"#{plan.target_table}\")\n"
          i = steps.size - 1
          while i > 0
            on = step_on(steps[i], steps[i - 1])
            on += types_on(steps[0].key_types, steps[0].joined_as) if i == 1
            before = steps[i - 1]
            src << "    rel.join_step__assoc(\"#{before.step_table}\", \"#{before.joined_as}\", #{on})\n"
            i -= 1
          end
          i = steps.size - 1
          while i >= 0
            step = steps[i]
            step.step_scopes.reverse_each do |scope|
              call = "#{scope.scope_model}Relation.new(\"#{scope.scope_table}\").#{scope.scope_method}" \
                     "#{scope.with_owner ? "(owner)" : ""}"
              src << if i == steps.size - 1
                       "    rel = rel.scoped__assoc(#{call})\n"
                     else
                       "    rel.take_step_scope__assoc(#{call}, \"#{step.joined_as}\")\n"
                     end
            end
            i -= 1
          end
          src << "    rel\n  end\n\n"
        end
        src
      end

      # What the row of `step` is joined on with that of the table before it,
      # as the join of a belongs_to has it, and the types of both.
      def self.step_on(step, before)
        on = if step.step_parent?
               join_on(step.joined_as, step.key_column, before.joined_as, step.from_column)
             else
               join_on(before.joined_as, step.from_column, step.joined_as, step.key_column)
             end
        on + types_on(step.key_types, step.joined_as) + types_on(step.from_types, before.joined_as)
      end

      def self.join_on(table, column, other, other_column)
        "Cybertrain::Relation.join_on(\"#{table}\", \"#{column}\", \"#{other}\", \"#{other_column}\")"
      end

      def self.types_on(types, table)
        parts = types.map do |column, value|
          " + Cybertrain::Relation.join_type(\"#{table}\", \"#{column}\", \"#{value}\")"
        end
        parts.join
      end

      # The `when` body for a has_many through: one query per chunk of the
      # records' keys (their ids, or a belongs_to via's non-nil foreign
      # keys), whose rows are the targets with the key they were reached by.
      # Each record gets its rows' targets in the scope's order, else in
      # that of the ids on the way, as Rails, which loads the tables one by
      # one; a target met again is the same object. A record without a key
      # gets an empty Array.
      def self.preload_through(plan, owners)
        path = plan.through_path
        step = path.steps[0]
        model = plan.model
        by_key = path.owner_key != ""
        text = path.text?
        seed = key_seed(text)
        owner = "records[i].id"
        owner = match_key(text, step.from_null, step.from_integer, "raw") if by_key
        none = "Array.new(0) { #{model}.new }"
        # A has_one's reader takes the first by its order, else by its id.
        ways = plan.singular? ? [] : path.steps[0, path.steps.size - 1].select { |s| s.step_model != "" }
        src = +"      keys = Array.new(0) { #{seed} }\n"
        src << "      loaded = #{none}\n"
        src << "      groups = { #{seed} => #{none} }\n"
        src << "      groups.delete(#{seed})\n"
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        src << "        raw = records[i].#{reader_name(path.owner_key)}\n" if by_key
        body = +"key = #{owner}\n"
        body << "unless groups.key?(key)\n"
        body << "  groups[key] = #{none}\n"
        body << "  keys << key\n"
        body << "end\n"
        src << unless_nil("raw", by_key && step.from_null, body, 8)
        src << "        i += 1\n"
        src << "      end\n"
        src << "      way = #{path.path_owner}Relation.#{through_method(plan)}\n"
        src << "      way.check_preload__assoc(\"#{plan.name}\")\n" if path.scoped_steps?
        chunk = path.scoped_steps? ? "chunk" : "step"
        src << "      keys.clear if way.no_rows__sql?\n" if path.scoped_steps?
        src << "      chunk = step - way.binds.size\n" if path.scoped_steps?
        src << "      index = { #{key_seed(plan.target_text)} => #{model}.new }\n"
        src << "      index.delete(#{key_seed(plan.target_text)})\n"
        src << "      once = eager_loaded__assoc?(\"#{plan.name}\")\n"
        src << "      start = 0\n"
        src << "      while start < keys.size\n"
        src << "        part = way.owned__assoc(\"#{step.step_table}\", \"#{step.joined_as}\", \"#{step.key_column}\", " \
               "keys[start, #{chunk}], true)\n"
        src << "        rows = part.owner_rows__assoc(\"#{step.joined_as}\", \"#{step.key_column}\", " \
               "\"#{ways.map { |s| s.own_key == "id" ? s.joined_as : "#{s.joined_as}.#{s.own_key}" }.join(",")}\")\n"
        src << "        part.new_records__assoc(rows, index).each { |rec| loaded << rec }\n"
        src << "        j = 0\n"
        src << "        while j < rows.size\n"
        src << "          list = groups[Cybertrain::Cast.#{text ? "str" : "int"}(rows[j][\"cybertrain_owner\"])]\n"
        src << "          found = index[Cybertrain::Cast.#{plan.target_text ? "str" : "int"}(rows[j][\"#{plan.target_key}\"])]\n"
        src << "          list << found unless list.nil? || found.nil? || (once && list.include?(found))\n"
        src << "          j += 1\n"
        src << "        end\n"
        src << "        start += #{chunk}\n"
        src << "      end\n"
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        src << "        raw = records[i].#{reader_name(path.owner_key)}\n" if by_key
        given = "groups[#{owner}]"
        given = "raw.nil? ? #{none} : #{given}" if by_key && step.from_null
        src << "        records[i].#{plan.name}_preload!(#{given})\n"
        src << "        i += 1\n"
        src << "      end\n"
        src << preload_nested_tail(plan, owners)
        src
      end

      # `body` (lines without indent) indented by `by` spaces, inside
      # `unless <var>.nil?` when `guard` (a nullable column's value).
      def self.unless_nil(var, guard, body, by)
        pad = " " * by
        inner = guard ? pad + "  " : pad
        src = +""
        src << pad + "unless #{var}.nil?\n" if guard
        body.each_line { |line| src << inner + line }
        src << pad + "end\n" if guard
        src
      end

      # The `<Model>Relation` over the children of a has_many / has_one.
      def self.children_relation(plan)
        return keyed_children(plan) unless plan.scoped__assoc?

        "#{keyed_children(plan)}.scoped__assoc(#{scope_call(plan)})"
      end

      # The line by which the reader refuses the writes of a through whose
      # middle rows cannot be written, with Rails' reason.
      def self.read_only_line(plan)
        path = plan.through_path
        via = path.via_plans[0]
        source = path.via_plans[1]
        nested = path.steps.size > 2
        text = "Cannot modify association '#{path.path_owner}##{plan.name}' because "
        text += if nested
                  "it goes through more than one other association"
                elsif source.kind == :belongs_to
                  "no #{via.model} of :#{via.name} is found by both ids alone"
                else
                  "the source reflection class '#{plan.model}' is associated to '#{via.model}' via :#{source.kind}"
                end
        text += "; write #{via.model}##{source.name} or the rows between"
        "    rel.association_readonly!(\"#{text}\", #{nested})\n"
      end

      # The scope of the association alone: a method of a new relation of the
      # other model, called in this one's record.
      def self.scope_call(plan)
        owner = plan.owner_scoped__assoc? ? "(self)" : ""
        "#{plan.model}Relation.new(\"#{plan.target_table}\").#{plan.scope_method}#{owner}"
      end

      # The lines and parts by which a preload takes the scope; "" without.
      def self.scope_local(plan)
        return "" unless plan.scoped__assoc?

        "      scope = #{scope_call(plan)}\n      scope.check_preload__assoc(\"#{plan.name}\")\n"
      end

      def self.scope_binds(plan) = plan.scoped__assoc? ? " - scope.binds.size" : ""

      def self.scope_taken(plan) = plan.scoped__assoc? ? ".scoped__assoc(scope)" : ""

      # A join has no record to give the scope, as in Rails.
      def self.owner_scope_refused(model, plan)
        "raise ArgumentError, \"joins: the association scope '#{plan.name}' of #{model} is instance dependent (the " \
          "scope block takes an argument), and a join has no such record; write the condition in the query\""
      end

      # The `when` body for a scope that takes the record: one query for
      # each, by its reader, as in Rails.
      def self.preload_each(plan, owners)
        n = plan.name
        many = plan.kind == :has_many && !plan.singular?
        src = +"      loaded = Array.new(0) { #{plan.model}.new }\n"
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        keyed = plan.through? ? "" : ".keyed__assoc"
        if plan.through? && plan.through_path.scoped_steps?
          src << "        #{plan.through_path.path_owner}Relation.#{through_method(plan)}(records[i])" \
                 ".check_way_scope__assoc(\"#{plan.name}\")\n"
        end
        src << "        found = records[i].#{n}#{many ? "#{keyed}.to_a" : ""}\n"
        if many
          src << "        found.each { |rec| loaded << rec }\n"
        else
          src << "        loaded << found unless found.nil?\n"
        end
        src << "        records[i].#{n}_preload!(found)\n"
        src << "        i += 1\n"
        src << "      end\n"
        src << preload_nested_tail(plan, owners)
        src
      end

      def self.keyed_children(plan) = children_of_key(plan, "")

      # The children with the owner's key, also when their scope unscoped it.
      def self.children_of_key(plan, scope = plan.scoped__assoc? ? ".scoped__assoc(#{scope_call(plan)})" : "")
        "#{plan.model}Relation.new(\"#{plan.target_table}\")#{scope}" \
          ".where(#{type_condition(plan)}#{plan.foreign_key}: #{owner_key(plan)})"
      end

      # `commentable_type: "Post", ` for a has_many / has_one with `as:`
      # (D94), the condition on the children's type column that goes
      # before the key's; "" otherwise.
      def self.type_condition(plan)
        return "" if plan.type_value == ""

        "#{plan.type_column}: \"#{plan.type_value}\", "
      end

      # The opening lines of a polymorphic belongs_to's reader: nil without
      # a type or a key, then the locals `type` and `key` (`key` an
      # Integer, as key_expr makes it).
      def self.polymorphic_locals(plan, indent, type_expr, key_expr_text)
        guard = "#{type_expr}.nil?"
        guard += " || #{key_expr_text}.nil?" if plan.fk_null
        src = +"#{indent}return nil if #{guard}\n"
        src << "#{indent}type = Cybertrain::Cast.str(#{type_expr})\n"
        src << "#{indent}key = #{key_expr(plan, key_expr_text)}\n"
        src
      end

      # A polymorphic belongs_to's reader (D94): the type column names the
      # parent's model, one of the plan's targets, read by id and cached
      # with the type and the key it was read for. Its return type is the
      # union of the targets (Spinel boxes it; spikes/phase6/polymorphic_reader.rb),
      # so a caller narrows with `case record when Post`. An empty type
      # answers nil; a type that is no target raises ArgumentError.
      def self.polymorphic_reader(plan)
        n = plan.name
        type_iv = ivar_name(plan.type_column)
        src = +"  def #{n}\n"
        src << "    require_attribute!(\"#{plan.type_column}\")\n"
        src << "    require_attribute!(\"#{plan.foreign_key}\")\n"
        held = "@#{n}_loaded && @#{n}_loaded_key == #{AssociationWriteEmitter.asked_key(plan)}"
        src << "    return @#{n}_record if #{held} && @#{n}_loaded_type == Cybertrain::Cast.str(#{type_iv})\n"
        src << polymorphic_locals(plan, "    ", type_iv, plan.key_ivar)
        src << "    return nil if type == \"\"\n"
        src << "\n"
        src << "    unless #{plan.targets.map { |t| "type == \"#{t}\"" }.join(" || ")}\n"
        src << "      message = \"#{plan.type_column} \#{type.inspect} is not #{target_list(plan, "or")} " \
               "(the models that declare as: :#{n})\"\n"
        src << "      raise ArgumentError, message\n"
        src << "    end\n"
        src << "    @#{n}_record =\n"
        src << "      case type\n"
        plan.targets.each { |t| src << "      when \"#{t}\" then #{t}.find_by(id: key)\n" }
        src << "      end\n"
        src << "    @#{n}_loaded = true\n"
        src << "    @#{n}_loaded_key = key\n"
        src << "    @#{n}_loaded_type = type\n"
        src << inverse_ones(plan, "@#{n}_record", "    ")
        src << "    linked__assoc! unless @#{n}_record.nil?\n" if plan.saves_changed?
        src << "    @#{n}_record\n"
        src << "  end\n"
        src
      end

      # "Post, Photo or Video"
      def self.target_list(plan, word)
        list = plan.targets
        return list[0] if list.size == 1

        list[0, list.size - 1].join(", ") + " #{word} " + list[list.size - 1]
      end

      # A polymorphic belongs_to's writer (D94): `comment.commentable = post`
      # stores the record's class name and id (Rails' `commentable_type`
      # and `commentable_id`) and caches the record; nil clears both. A
      # record of no target raises ArgumentError. An unsaved record is
      # saved, and its id stored, by the save of this one.
      def self.polymorphic_writer(plan)
        n = plan.name
        type_iv = ivar_name(plan.type_column)
        key_iv = plan.key_ivar
        src = +"  def #{n}=(record)\n"
        src << "    case record\n"
        src << "    when nil\n"
        src << "      #{type_iv} = #{plan.type_null ? "nil" : "\"\""}\n"
        src << "      #{key_iv} = #{plan.fk_null ? "nil" : key_seed(plan.poly_text?)}\n"
        plan.targets.each do |t|
          src << "    when #{t}\n"
          src << "      #{type_iv} = \"#{t}\"\n"
          given = "record.id"
          given = "record.no_key__id? ? #{plan.fk_null ? "nil" : "\"\""} : record.id.to_s" if plan.poly_text?
          given = "record.id == 0 ? nil : record.id" if plan.fk_null && !plan.poly_text?
          src << "      #{key_iv} = #{given}\n"
        end
        src << "    else\n"
        src << "      message = \"#{n}= takes #{target_list(plan, "or")} (or nil)\"\n"
        src << "      raise ArgumentError, message\n"
        src << "    end\n"
        src << inverse_ones_left(plan)
        src << "    @#{n}_record = record\n"
        src << "    @#{n}_loaded = true\n"
        src << "    @#{n}_loaded_type = Cybertrain::Cast.str(#{type_iv})\n"
        src << "    @#{n}_loaded_key = Cybertrain::Cast.#{plan.poly_text? ? "str" : "int"}(#{key_iv})\n"
        src << inverse_ones(plan, "record", "    ")
        src << linked_parent(plan)
        src << inverse_manys(plan)
        src << "    nil\n"
        src << "  end\n"
        src
      end

      # The `when` body for a polymorphic belongs_to: the records' distinct
      # keys per type, one query per target type (chunked as
      # preload_parents), and each record given its parent or nil; a record
      # whose type is no target is left unloaded, so its reader raises.
      # Each target's parents go on to its own preload_nested (D95).
      def self.preload_polymorphic_parents(plan, owners)
        n = plan.name
        fk = reader_name(plan.foreign_key)
        tc = reader_name(plan.type_column)
        src = +""
        ones = plan.targets.map { |t| one_of(plan, t) }
        seed = key_seed(plan.poly_text?)
        as_key = plan.poly_text? ? ".to_s" : ""
        plan.targets.each_with_index do |t, k|
          src << "      ids_#{n}_#{k} = Array.new(0) { #{seed} }\n"
          src << "      seen_#{n}_#{k} = { #{seed} => true }\n"
          src << "      seen_#{n}_#{k}.delete(#{seed})\n"
          src << "      index_#{n}_#{k} = { #{seed} => #{t}.new }\n"
          src << "      index_#{n}_#{k}.delete(#{seed})\n"
          src << "      loaded_#{n}_#{k} = Array.new(0) { #{t}.new }\n"
          src << firsts_seed(seed, "firsts_#{n}_#{k}") unless ones[k] == ""
        end
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        src << polymorphic_preload_locals(plan, fk, tc)
        src << "        case poly_type\n"
        plan.targets.each_with_index do |t, k|
          src << "        when \"#{t}\"\n"
          src << "          unless seen_#{n}_#{k}.key?(key)\n"
          src << "            seen_#{n}_#{k}[key] = true\n"
          src << "            firsts_#{n}_#{k}[key] = records[i]\n" unless ones[k] == ""
          src << "            ids_#{n}_#{k} << key\n"
          src << "          end\n"
        end
        src << "        end\n"
        src << "        i += 1\n"
        src << "      end\n"
        plan.targets.each_with_index do |t, k|
          src << "      start = 0\n"
          src << "      while start < ids_#{n}_#{k}.size\n"
          src << "        found_#{n}_#{k} = #{t}Relation.new(\"#{plan.target_tables[k]}\")" \
                 "#{plan.default_target?(t) ? ".#{ScopeScan::DEFAULT_SCOPE}" : ""}" \
                 ".where(id: ids_#{n}_#{k}[start, step]).to_a\n"
          src << "        j = 0\n"
          src << "        while j < found_#{n}_#{k}.size\n"
          src << "          index_#{n}_#{k}[found_#{n}_#{k}[j].id#{as_key}] = found_#{n}_#{k}[j]\n"
          unless ones[k] == ""
            src << "          found_#{n}_#{k}[j].#{ones[k]}_preload!(firsts_#{n}_#{k}[found_#{n}_#{k}[j].id#{as_key}])\n"
          end
          src << "          loaded_#{n}_#{k} << found_#{n}_#{k}[j]\n"
          src << "          j += 1\n"
          src << "        end\n"
          src << "        start += step\n"
          src << "      end\n"
        end
        src << "      i = 0\n"
        src << "      while i < records.size\n"
        src << polymorphic_preload_locals(plan, fk, tc)
        src << "        case poly_type\n"
        src << "        when \"\" then records[i].#{n}_preload!(nil)\n"
        plan.targets.each_with_index do |t, k|
          src << "        when \"#{t}\" then records[i].#{n}_preload!(index_#{n}_#{k}[key])\n"
        end
        src << "        end\n"
        src << "        i += 1\n"
        src << "      end\n"
        plan.targets.each_with_index do |t, k|
          src << preload_nested_tail(plan, owners, t, plan.target_tables[k], "loaded_#{n}_#{k}")
        end
        src
      end

      # Inside preload_polymorphic_parents' loops: `poly_type` (a String,
      # "" for a nil type or key) and `key` of records[i].
      def self.polymorphic_preload_locals(plan, fk, tc)
        src = +"        raw_type = records[i].#{tc}\n"
        src << "        raw_key = records[i].#{fk}\n"
        guard = "raw_type.nil?"
        guard += " || raw_key.nil?" if plan.fk_null
        src << "        poly_type = #{guard} ? \"\" : Cybertrain::Cast.str(raw_type)\n"
        src << "        key = #{guard} ? 0 : #{key_expr(plan, "raw_key")}\n"
        src
      end

      # `destroy_dependents__assoc`, which the callback of a has_many's or
      # has_one's `dependent:` line calls with the association's name: the
      # children destroyed one by one, each with this record as its parent
      # (their callbacks run; one that stays keeps this record), one DELETE,
      # one UPDATE setting the key to NULL, or a refusal while there is a
      # child. "" when nothing is dependent (the database's foreign key
      # decides).
      def self.emit_destroy_dependents(plans)
        body = +""
        plans.each do |plan|
          next if plan.kind == :belongs_to

          rows = plan.through? ? through_relation(plan) : children_relation(plan)
          act = +""
          case plan.dependent
          when :destroy then act << destroy_children(plan, rows)
          when :delete_all
            act << (plan.kind == :has_one ? on_one_child(plan, "delete_parent__assoc") : "      #{rows}.delete_all\n")
          when :nullify
            type_nil = plan.type_value == "" ? "" : ", #{plan.type_column}: nil"
            keys = "(#{plan.foreign_key}: nil#{type_nil})"
            act << (plan.kind == :has_one ? on_one_child(plan, "update_columns#{keys}", " && child.persisted?")
                                          : "      #{rows}.update_all#{keys}\n")
          when :restrict_with_error, :restrict_with_exception
            one = plan.kind == :has_one || plan.singular?
            hook = plan.dependent == :restrict_with_error ? "dependents_refused__assoc" : "dependents_raise__assoc"
            act << "      #{hook}(\"#{plan.name}\", #{one}) if #{rows}.exists?\n"
          end
          body << "    when \"#{plan.name}\"\n" << act unless act == ""
        end
        by_name("destroy_dependents__assoc", body)
      end

      def self.destroy_children(plan, rows)
        return on_one_child(plan, "destroy_one__assoc(\"#{plan.foreign_key}\")") if plan.kind == :has_one

        held = "@#{plan.name}_preloaded"
        # Rails destroys what is loaded, and includes loaded by the key.
        rows = "#{held}.nil? ? #{rows} : #{children_of_key(plan)}" if plan.scope_unscopes?
        src = +"      rel = #{rows}\n"
        back = plan.inverse_belongs_to
        unless back == ""
          src << "      rel.association_owner!(self, \"#{plan.name}\", false)\n"
          src << "      rel.association_inverse!(\"#{back}\")\n"
        end
        src << "      rel.loaded_before__assoc(#{held}) unless #{held}.nil?\n"
        src << "      rel.destroy_dependent__assoc(\"#{plan.foreign_key}\")\n"
      end

      # `call` on the record that the reader of a has_one answers: another
      # row with this record's key is left alone, as in Rails.
      def self.on_one_child(plan, call, also = "")
        src = +"      child = self.#{plan.name}\n"
        src << (also == "" ? "      child.#{call} unless child.nil?\n" : "      child.#{call} if !child.nil?#{also}\n")
        src
      end

      # `def <method>(name)` with the `when` lines body; "" without any.
      def self.by_name(method, body)
        return "" if body == ""

        "  def #{method}(name)\n    case name\n#{body}    end\n    nil\n  end\n\n"
      end

      # `destroy_parent_of__assoc`, which the callback of a belongs_to's
      # `dependent:` line (and of a delegated_type's, D164) calls after this
      # record's own DELETE; and `assign_default__assoc`, that of its
      # `default:`, whose lambda ModelLift made a method of. "" without them.
      def self.emit_parents(plans)
        body = +""
        defaults = +""
        plans.each do |plan|
          next unless plan.kind == :belongs_to

          head = "    when \"#{plan.name}\"\n"
          unless plan.dependent == :none
            act = plan.dependent == :destroy ? "destroy_parent__assoc" : "delete_parent__assoc"
            parent = "parent__#{plan.name}"
            body << head << "      #{parent} = self.#{plan.name}\n"
            body << "      #{parent}.#{act} unless #{parent}.nil?\n"
          end
          method = plan.declaration.default_method
          defaults << head << "      self.#{plan.name} = #{method} if self.#{plan.name}.nil?\n" unless method == ""
        end
        by_name("destroy_parent_of__assoc", body) + by_name("assign_default__assoc", defaults)
      end

      # The child Relation's hook for Rails' inverse (TypedRelation#
      # load_record, build and <<): `rec`, which `owner`'s association
      # answers, gets the owner as its belongs_to `name`, when it has the
      # owner's key: a chain may have dropped the condition. "" when no
      # has_many leads to one.
      def self.emit_inverse_hook(plans)
        read = plans.select { |plan| plan.inverse_read? }
        return "" if read.empty?

        src = +"  def set_inverse__assoc(rec, owner, name)\n"
        src << "    case name\n"
        read.each do |plan|
          src << "    when \"#{plan.name}\"\n"
          models = plan.polymorphic? ? plan.targets : [plan.model]
          models.each { |model| src << inverse_line(plan, model) }
        end
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      def self.inverse_line(plan, model)
        key = "rec.#{reader_name(plan.foreign_key)}"
        own = "owner.#{reader_name(plan.primary_key)}"
        columns = [plan.foreign_key]
        columns << plan.type_column if plan.polymorphic?
        tests = columns.map { |column| "!rec.attribute_missing?(\"#{column}\")" }
        tests << "rec.#{reader_name(plan.type_column)} == \"#{model}\"" if plan.polymorphic?
        # Without a key there is no parent: NULL is not "", nor another NULL.
        tests << "!#{key}.nil?" if plan.fk_null && !(plan.fk_integer && !plan.pk_null)
        tests << if plan.fk_integer && plan.pk_integer
                   "#{key} == #{own}"
                 else
                   "Cybertrain::Cast.str(#{key}) == Cybertrain::Cast.str(#{own})"
                 end
        "      rec.#{plan.name}_preload!(owner) if owner.is_a?(#{model}) && #{tests.join(" && ")}\n"
      end

      # `reset_association_caches`, which Model#reload calls: every cache
      # back to empty. "" without associations (the base method's nil).
      def self.emit_reset_association_caches(plans, attachment_lines = "")
        return "" if plans.empty? && attachment_lines.empty?

        src = +"  def reset_association_caches\n"
        plans.each do |plan|
          n = "@" + plan.name
          if plan.kind == :has_many
            src << "    #{n}_preloaded = nil\n"
          else
            src << "    #{n}_loaded = false\n    #{n}_record = nil\n"
          end
        end
        src << attachment_lines
        src << "    nil\n  end\n\n"
        src
      end

      # parent_hidden__assoc?, which validates_foreign_key asks, for the
      # required belongs_to's with a scope: as in Rails the parent is looked
      # for when the key changed.
      def self.emit_hidden_parents(plans)
        scoped = plans.select do |plan|
          plan.declared && plan.kind == :belongs_to && !plan.optional && plan.scoped__assoc?
        end
        return "" if scoped.empty?

        src = +"  def parent_hidden__assoc?(key)\n    case key\n"
        scoped.each do |plan|
          src << "    when \"#{plan.foreign_key}\"\n"
          src << "      return false unless attribute_changed?(\"#{plan.foreign_key}\")\n\n"
          src << "      self.#{plan.name}.nil?\n"
        end
        src << "    else false\n    end\n  end\n\n"
      end

      # The class-body lines declarations add (after emit_date_presence): a
      # declared belongs_to without `optional: true` validates its foreign
      # key (validates_foreign_key: nil or 0, the id of no saved record, is
      # blank); counter_cache registers five callbacks, touch: four, each a
      # block calling the generated method.
      def self.emit_association_rules(plans)
        src = +AssociationWriteEmitter.link_lines(plans)
        plans.each do |plan|
          next unless plan.declared && plan.kind == :belongs_to && !plan.optional

          src << "  validates_foreign_key :#{plan.foreign_key}\n"
          # A polymorphic one's type is blank while it is nil or "" (D94).
          src << "  validates_foreign_key :#{plan.type_column}\n" if plan.polymorphic?
        end
        # Between the two calls a callback is not one of the application's
        # lines, which gen/concerns.rb counts to place a concern's.
        counted = !plans.select { |plan| plan.counter_cache }.empty?
        touched = !plans.select { |plan| plan.touch != "" }.empty?
        any = counted || touched
        src << "  model_concern_insert_at(0)\n" if any
        if counted
          src << "  after_create { |record| record.counter_cache_created }\n"
          src << "  before_update { |record| record.counter_cache_was }\n"
          src << "  after_update { |record| record.counter_cache_moved }\n"
          src << "  before_destroy { |record| record.counter_cache_was }\n"
          src << "  after_destroy { |record| record.counter_cache_destroyed }\n"
        end
        if touched
          src << "  after_save { |record| record.touch_parents__touch }\n"
          src << "  after_update { |record| record.touch_moved__touch }\n"
          src << "  after_destroy { |record| record.touch_parents__touch }\n"
          src << "  after_touch { |record| record.touch_parents__touch }\n"
        end
        src << "  model_concern_insert_done\n" if any
        src << "\n" unless src == ""
        src
      end

      # `belongs_to ..., touch:` (docs/design.md D146): touch_parents__touch
      # touches each parent the keys name now (after a save, a destroy or a
      # touch), as the reader answers it: the record this one holds has the
      # new time too, and its own callbacks and touch: parents follow.
      # touch_moved__touch touches the one a key named before an update that
      # changed it (its value before the save, the dirty snapshot), found by
      # that key, as in Rails. "" without touch:.
      def self.emit_touch(plans)
        touched = plans.select { |plan| plan.touch != "" }
        return "" if touched.empty?

        src = +"  def touch_parents__touch\n"
        touched.each do |plan|
          # A parent that is being destroyed and takes this record along is
          # touched as the object this one holds, never as another of its row:
          # that would leave its lock_version stale.
          taken = "@destroyed_by__assoc == \"#{plan.foreign_key}\" && !@#{plan.name}_loaded"
          src << touch_block(plan, "#{plan.key_ivar}.nil? || (#{taken})", "self.#{plan.name}")
        end
        src << "    nil\n  end\n\n"
        src << "  def touch_moved__touch\n"
        touched.each do |plan|
          key = plan.key_ivar
          src << touch_block(plan, "#{key}__saved_was.nil? || #{key}__saved_was == #{key}",
                             "#{plan.model}.find_by(#{plan.primary_key}: #{key}__saved_was)")
        end
        src << "    nil\n  end\n\n"
        src
      end

      # Touches the parent that the expression `parent` answers, unless
      # `skip` holds or the parent has no row.
      def self.touch_block(plan, skip, parent)
        names = plan.touch == "true" ? "" : "(:#{plan.touch})"
        src = +"    unless #{skip}\n"
        src << "      parent = #{parent}\n"
        src << "      parent.touch#{names} if !parent.nil? && parent.persisted?\n"
        src << "    end\n"
        src
      end

      # The counter_cache methods: increment the parent's counter
      # after create; for an update or a destroy, read the persisted foreign
      # key inside the transaction (before_update / before_destroy:
      # counter_cache_was, which also notes whether the row was there), then
      # move one count from the old parent to the new one when it changed
      # (after_update) or take one from the persisted parent (after_destroy).
      # The key is read from the row, not kept from load time, so a second
      # instance of the same child, an unsaved reassignment or a rolled-back
      # save leaves no stale key; a row already gone, or a nil key, counts
      # nothing. The parent the record holds counts in memory too, with no
      # change to save, and as in Rails keeps that after a rollback.
      # "" without counter_cache.
      def self.emit_counter_cache(table, plans, dialect)
        cached = plans.select { |plan| plan.counter_cache }
        return "" if cached.empty?

        src = +"  def counter_cache_created\n"
        cached.each { |plan| src << "    #{counter_update(plan, plan.key_ivar, 1)}\n" }
        src << "    nil\n  end\n\n"
        src << "  def counter_cache_destroyed\n"
        src << "    return nil unless @counter_cache_found\n\n"
        cached.each do |plan|
          key = plan.key_ivar + "_was"
          guard = " unless @destroyed_by__assoc == \"#{plan.foreign_key}\""
          guard += " || #{key}.nil?" if plan.fk_null
          src << "    #{counter_update(plan, key, -1)}#{guard}\n"
        end
        src << "    nil\n  end\n\n"
        cached.each { |plan| src << counter_method(plan) }
        columns = cached.map { |plan| dialect.quote_ident(plan.foreign_column) }.join(", ")
        sql = "SELECT #{columns} FROM #{dialect.quote_ident(table.name)} WHERE #{dialect.quote_ident(table.key_name)} = ?"
        src << "  def counter_cache_was\n"
        src << "    id = #{KeyEmitter.key_ivar(table)}\n"
        src << "    found = Cybertrain::DB.with { |c| c.execute(#{ruby_string(sql)}, [id]) }\n"
        src << "    @counter_cache_found = !found.empty?\n"
        cached.each do |plan|
          cast = (plan.fk_integer ? "int" : "str") + (plan.fk_null ? "_or_nil" : "")
          src << "    #{plan.key_ivar}_was = Cybertrain::Cast.#{cast}(found.empty? ? nil : " \
                 "found[0][\"#{plan.foreign_column}\"])\n"
        end
        src << "    nil\n  end\n\n"
        src << "  def counter_cache_moved\n"
        src << "    return nil unless @counter_cache_found\n\n"
        cached.each do |plan|
          key = plan.key_ivar
          src << "    unless #{key}_was == #{key}\n"
          src << "      #{counter_update(plan, key + "_was", -1)}\n"
          src << "      #{counter_update(plan, key, 1)}\n"
          src << "    end\n"
        end
        src << "    nil\n  end\n\n"
        src
      end

      # `counter_cache_columns`, the columns Model#update_row leaves out of
      # this model's UPDATE (the children keep them; Rails' attr_readonly).
      # "" when there are none (the base method's empty Array).
      def self.emit_counter_cache_columns(names)
        return "" if names.empty?

        "  def counter_cache_columns = [#{names.map { |n| "\"#{n}\"" }.join(", ")}]\n\n"
      end

      def self.counter_update(plan, key, by) = "count_#{plan.name}__counter(#{key}, #{by})"

      # `count_post__counter`: adds to the counter of the parent with this
      # key: in the record held for it too, unless the key has moved on (as
      # Rails, which leaves the former parent it held alone), else in the row.
      def self.counter_method(plan)
        n = "@" + plan.name
        src = +"  def count_#{plan.name}__counter(key, by)\n"
        src << "    parent = #{n}_record\n"
        held = "#{n}_loaded && #{n}_loaded_key == key && #{plan.key_ivar} == key"
        src << "    if #{held} && !parent.nil? && parent.persisted?\n"
        src << "      parent.increment!(:#{plan.counter_column}, by)\n"
        src << "    else\n"
        src << "      #{plan.model}Relation.new(\"#{plan.target_table}\").where(id: key)" \
               ".update_counters(#{plan.counter_column}: by)\n"
        src << "    end\n    nil\n  end\n\n"
        src
      end

      # read_association: the reader, a has_many's Relation as an Array (the
      # template interpreter iterates it), or a one-line nil stub.
      def self.emit_read_association(plans)
        return "  def read_association(name) = nil\n" if plans.empty?

        src = +"  def read_association(name)\n"
        src << "    case name\n"
        # `self.` because a reader may be capitalised (Ident.column? admits
        # `Author_id` -> def Author): bare, Ruby would read `Author` as a
        # constant.
        plans.each do |plan|
          tail = plan.kind == :has_many && !plan.singular? ? ".to_a" : ""
          src << "    when :#{plan.name} then self.#{plan.name}#{tail}\n"
        end
        src << "    else nil\n"
        src << "    end\n"
        src << "  end\n"
        src
      end

    end
  end
end
