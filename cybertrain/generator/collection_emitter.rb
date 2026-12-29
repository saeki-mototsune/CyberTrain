require "cybertrain/generator/model_validation"
require "cybertrain/generator/inflector"

module Cybertrain
  module Gen
    # Writing a has_many (docs/design.md D152): what gen writes into the
    # owner so `post.comments << comment`, `post.comments.delete(comment)`,
    # `post.tags << tag`, `post.tag_ids` and `post.tag_ids = [...]` work.
    # The relation (Cybertrain::TypedRelation) reaches the owner through
    # collection_add__assoc and collection_delete__assoc; a has_many
    # :through that writes (through a has_many to the middle model, whose
    # belongs_to is the source) keeps the ids a new owner was given in
    # `@<name>__ids_pending` until its save (collections_pending__assoc?,
    # save_collections__assoc). So does a has_and_belongs_to_many, whose
    # join table has no model: Relation's join_rows__assoc and
    # add_join_row__assoc read and write its rows.
    module CollectionEmitter
      # Whether a plan's middle rows can be written: a has_many through a
      # has_many (the middle's key is the owner's id) whose source is the
      # middle model's belongs_to (the middle's link column holds the
      # target's id), neither of them a through.
      def self.writable_through?(plan)
        return false unless plan.kind == :has_many && plan.through? && !plan.singular?

        steps = plan.through_path.steps
        steps.size == 2 && !steps[0].step_parent? && steps[0].step_from == "id" && steps[1].step_parent? &&
          steps[1].step_key == "id"
      end

      # Whether a middle row has nothing to say but its two keys.
      def self.plain_middle?(plan)
        path = plan.through_path
        return false if path.habtm?

        steps = path.steps
        !plan.scoped__assoc? && !path.via_plans[0].scoped__assoc? && steps[0].key_types.empty? &&
          steps[1].from_types.empty?
      end

      # A plain has_many (no through:, not a has_one through).
      def self.plain_many?(plan)
        plan.kind == :has_many && !plan.through? && !plan.singular?
      end

      # `<singular>_ids`, or "" when that name is a column or another
      # association of the model.
      def self.ids_name(plan, table, plans)
        name = "#{Inflector.singularize(plan.name)}_ids"
        return "" if table.columns.any? { |c| c.name == name }
        return "" if plans.any? { |p| p.name == name }

        name
      end

      # The pending lists, for `initialize`.
      def self.ivars(plans)
        src = +""
        plans.each do |plan|
          next unless writable_through?(plan)

          src << "    @#{plan.name}__ids_pending = Array.new(0) { 0 }\n"
          src << "    @#{plan.name}__ids_replace = false\n"
          src << "    @#{plan.name}__ids_undone = nil\n"
          src << "    @#{plan.name}__ids_undone_replace = false\n"
        end
        src
      end

      # write_attribute's arms: `tag_ids` for a writable through.
      def self.write_arms(table, plans)
        src = +""
        plans.each do |plan|
          next unless writable_through?(plan)

          ids = ids_name(plan, table, plans)
          src << "    when :#{ids} then assign_#{ids}__assoc(value)\n" unless ids == ""
        end
        src
      end

      # The ids readers, the assigners and the owner's hooks.
      def self.methods(table, plans)
        many = plans.select { |plan| plan.kind == :has_many && !plan.singular? }
        return "" if many.empty?

        src = +"\n"
        many.each do |plan|
          ids = ids_name(plan, table, plans)
          if writable_through?(plan)
            src << through_methods(plan, ids)
          elsif ids != ""
            src << "  def #{ids} = self.#{plan.name}.ids\n\n"
          end
        end
        src << add_hook(plans)
        src << delete_hook(plans)
        src << join_rows_hook(plans)
        src << pending_hooks(plans)
        # No blank line before the class's `end`.
        src = src[0, src.size - 1].to_s if src.end_with?("\n\n")
        src
      end

      # The middle relation of a writable through, for this owner; with
      # `ids`, code of an id or an Array of them, the rows of those targets.
      def self.middle_rows(plan, ids = "")
        path = plan.through_path
        rows = "middle_#{plan.name}__assoc"
        if path.habtm?
          return "Cybertrain::Relation.join_rows__assoc(\"#{path.middle_table}\", #{rows})" if ids == ""

          return "Cybertrain::Relation.join_rows__assoc(\"#{path.middle_table}\", #{rows}, " \
                 "\"#{path.middle_link}\", #{ids})"
        end
        return "#{middle_rows(plan)}.where(#{path.middle_link}: #{ids})" unless ids == ""
        return rows unless plain_middle?(plan)

        "#{path.middle_model}Relation.new(\"#{path.middle_table}\").where(#{path.middle_key}: @id)"
      end

      # The middle rows when an association on the way has a scope or a type,
      # or the through a scope that asks for values of theirs: those have
      # them, and a row built from it gets them.
      def self.middle_method(plan)
        return "" if plain_middle?(plan)

        path = plan.through_path
        return join_values(plan) if path.habtm?

        types = path.steps[1].from_types.map { |column, value| ".where(#{column}: \"#{value}\")" }.join
        src = +"  def middle_#{plan.name}__assoc\n"
        src << "    #{ModelsEmitter.children_of_key(path.via_plans[0])}#{types}"
        if plan.scoped__assoc?
          src << "\n      .where(#{ModelsEmitter.scope_call(plan)}.middle_values__assoc(\"#{path.middle_table}\"))"
        end
        src << "\n  end\n\n"
      end

      # Of a has_and_belongs_to_many: the values its join rows have, but for
      # the target's id.
      def self.join_values(plan)
        path = plan.through_path
        src = +"  def middle_#{plan.name}__assoc\n"
        src << "    values = Cybertrain::Cast.empty_hash\n"
        src << "    values[\"#{path.middle_key}\"] = @id\n"
        if plan.scoped__assoc?
          src << "    #{ModelsEmitter.scope_call(plan)}.middle_values__assoc(\"#{path.middle_table}\")" \
                 ".each { |k, v| values[k] = v }\n"
        end
        src << "    values\n  end\n\n"
      end

      def self.through_methods(plan, ids)
        n = plan.name
        path = plan.through_path
        src = +""
        if ids != ""
          src << "  def #{ids}\n"
          src << "    return @#{n}__ids_pending.dup if @id == 0 || @#{n}__ids_replace\n\n"
          src << "    self.#{n}.ids\n"
          src << "  end\n\n"
          # A `def` writer, as an enum's (NOTES rule 43 is about a column's
          # attr_accessor beside one; no column has this name).
          src << "  def #{ids}=(value)\n    assign_#{ids}__assoc(value)\n  end\n\n"
          # Rails writes at once for a saved owner, at its save otherwise.
          src << "  def assign_#{ids}__assoc(value)\n"
          src << "    wanted = Cybertrain::Model.collection_ids(value)\n"
          if path.habtm?
            # No validation of a middle row asks for it, and the join table
            # may have no foreign key: a wrong id raises here, as in Rails.
            src << "    #{plan.model}Relation.new(\"#{plan.target_table}\").find(wanted) unless wanted.empty?\n"
          end
          src << "    if @id == 0\n"
          src << "      @#{n}__ids_pending = wanted\n"
          src << "      @#{n}__ids_replace = true\n"
          src << "      return nil\n"
          src << "    end\n"
          src << "    if Cybertrain::DB.in_transaction?\n"
          src << "      replace_#{n}__assoc(wanted)\n"
          src << "    else\n"
          src << "      Cybertrain::DB.transaction { |_c| replace_#{n}__assoc(wanted) }\n"
          src << "    end\n"
          src << "    nil\n"
          src << "  end\n\n"
        end
        # The middle rows to remove are deleted, as Rails' through default;
        # the new ones are saved, so their callbacks run.
        src << middle_method(plan)
        src << "  def replace_#{n}__assoc(wanted)\n"
        if plan.scoped__assoc?
          src << "    @#{n}_preloaded = nil\n"
          src << "    current = self.#{n}.ids\n"
        else
          src << "    current = #{middle_rows(plan)}.pluck_int(:#{path.middle_link})\n"
        end
        src << "    gone = current.select { |x| !wanted.include?(x) }\n"
        src << "    #{middle_rows(plan, "gone")}.delete_all unless gone.empty?\n"
        src << "    wanted.each { |x| add_#{n}__assoc(x) unless current.include?(x) }\n"
        src << "    @#{n}_preloaded = nil\n"
        src << "    nil\n"
        src << "  end\n\n"
        src << "  def add_#{n}__assoc(id)\n"
        if path.habtm?
          src << "    Cybertrain::Relation.add_join_row__assoc(\"#{path.middle_table}\", middle_#{n}__assoc, " \
                 "\"#{path.middle_link}\", id, \"#{path.stamps.join(",")}\")\n"
          return src << "    @#{n}_preloaded = nil\n    nil\n  end\n\n"
        end
        if plain_middle?(plan)
          src << "    row = #{path.middle_model}.new\n"
          src << "    row.write_attribute(:#{path.middle_key}, @id)\n"
        else
          src << "    row = #{middle_rows(plan)}.build\n"
        end
        src << "    row.write_attribute(:#{path.middle_link}, id)\n"
        src << "    row.save!\n"
        src << "    @#{n}_preloaded = nil\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      # collection_add__assoc: a writable through's middle row (pending
      # for a new owner). A plain has_many's `<<` is the relation's own.
      def self.add_hook(plans)
        return "" if plans.none? { |plan| writable_through?(plan) }

        src = +"  def collection_add__assoc(name, id)\n"
        src << "    case name\n"
        plans.each do |plan|
          next unless writable_through?(plan)

          n = plan.name
          src << "    when \"#{n}\"\n"
          src << "      if @id == 0\n"
          src << "        @#{n}__ids_pending << id unless @#{n}__ids_pending.include?(id)\n"
          src << "      else\n"
          src << "        add_#{n}__assoc(id)\n"
          src << "      end\n"
        end
        src << "    else\n"
        src << "      raise ArgumentError, \"#{"\#{model_name}"} cannot add to #{"\#{name}"}\"\n"
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      # collection_delete__assoc: a has_many's child by its dependent:
      # (destroy, delete, else its key set to NULL), a writable through's
      # middle rows.
      def self.delete_hook(plans)
        return "" if plans.none? { |plan| plain_many?(plan) || writable_through?(plan) }

        src = +"  def collection_delete__assoc(name, id)\n"
        src << "    case name\n"
        plans.each do |plan|
          n = plan.name
          if writable_through?(plan)
            src << "    when \"#{n}\"\n"
            src << "      if @id == 0\n"
            src << "        @#{n}__ids_pending.delete(id)\n"
            src << "      else\n"
            src << "        #{middle_rows(plan, "id")}.delete_all\n"
            src << "      end\n"
            src << "      @#{n}_preloaded = nil\n"
          elsif plain_many?(plan)
            # Rails destroys the record it is given, whether or not the
            # scope shows it.
            all = plan.dependent == :destroy && !plan.scope_unscopes?
            rows = "#{all ? ModelsEmitter.children_of_key(plan, "") : ModelsEmitter.children_relation(plan)}.where(id: id)"
            src << "    when \"#{n}\"\n"
            case plan.dependent
            when :destroy then src << "      #{rows}.destroy_all\n"
            when :delete_all then src << "      #{rows}.delete_all\n"
            else
              type_nil = plan.type_value == "" ? "" : ", #{plan.type_column}: nil"
              src << "      #{rows}.update_all(#{plan.foreign_key}: nil#{type_nil})\n"
            end
            src << "      @#{n}_preloaded = nil\n"
          end
        end
        src << "    else\n"
        src << "      raise ArgumentError, \"#{"\#{model_name}"} cannot delete from #{"\#{name}"}\"\n"
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      # delete_join_rows__assoc: the rows of each join table that name this
      # record go before it does, whatever scope an association has.
      def self.join_rows_hook(plans)
        rows = Array.new(0) { "" }
        plans.each do |plan|
          path = plan.through_path
          next unless path.habtm?

          line = "    Cybertrain::Relation.join_rows__assoc(\"#{path.middle_table}\", { \"#{path.middle_key}\" => @id })" \
                 ".delete_all\n"
          rows << line unless rows.include?(line)
        end
        rows.empty? ? "" : "  def delete_join_rows__assoc\n#{rows.join}    nil\n  end\n\n"
      end

      # What a new owner's save writes: the pending ids, replacing (ids=)
      # or adding (<<).
      def self.pending_hooks(plans)
        throughs = plans.select { |plan| writable_through?(plan) }
        return "" if throughs.empty?

        pending = throughs.map { |plan| "@#{plan.name}__ids_replace || !@#{plan.name}__ids_pending.empty?" }
        src = +"  def collections_pending__assoc?\n    #{pending.join(" || ")}\n  end\n\n"
        src << "  def save_collections__assoc\n"
        throughs.each do |plan|
          n = plan.name
          src << "    if @#{n}__ids_replace\n"
          src << "      replace_#{n}__assoc(@#{n}__ids_pending)\n"
          src << "    else\n"
          src << "      @#{n}__ids_pending.each { |x| add_#{n}__assoc(x) }\n"
          src << "    end\n"
          src << "    if tracked__transaction?\n"
          src << "      @#{n}__ids_undone = @#{n}__ids_undone.nil? ? @#{n}__ids_pending : @#{n}__ids_undone + @#{n}__ids_pending\n"
          src << "      @#{n}__ids_undone_replace = true if @#{n}__ids_replace\n"
          src << "    end\n"
          src << "    @#{n}__ids_pending = Array.new(0) { 0 }\n"
          src << "    @#{n}__ids_replace = false\n"
        end
        src << "    nil\n"
        src << "  end\n\n"
        src << "  def settle_collections__assoc(committed)\n"
        throughs.each do |plan|
          n = plan.name
          src << "    unless @#{n}__ids_undone.nil?\n"
          src << "      @#{n}__ids_pending = @#{n}__ids_undone + @#{n}__ids_pending unless committed\n"
          src << "      @#{n}__ids_replace = true if @#{n}__ids_undone_replace && !committed\n"
          src << "    end\n"
          src << "    @#{n}__ids_undone = nil\n"
          src << "    @#{n}__ids_undone_replace = false\n"
        end
        src << "    nil\n"
        src << "  end\n"
        src
      end
    end
  end
end
