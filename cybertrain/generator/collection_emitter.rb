require "cybertrain/generator/model_validation"
require "cybertrain/generator/inflector"
require "cybertrain/generator/association_write_emitter"

module Cybertrain
  module Gen
    # Writing a has_many (docs/design.md D152): what gen writes into the
    # owner so `post.comments = [...]`, `post.comment_ids = [...]` and, for a
    # has_many :through that writes (through a has_many to the middle model,
    # whose belongs_to is the source), `post.tags << tag` and the like work.
    # The relation (Cybertrain::TypedRelation) and the owner's save
    # (cybertrain/model/association_writes.rb) reach the rows between through
    # collection_add__assoc and collection_unlink__assoc. A
    # has_and_belongs_to_many has a join table without a model: Relation's
    # join_rows__assoc and add_join_row__assoc read and write its rows.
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

      # `<singular>_ids`, or "" when that name is a column or another
      # association of the model.
      def self.ids_name(plan, table, plans)
        name = "#{Inflector.singularize(plan.name)}_ids"
        return "" if table.columns.any? { |c| c.name == name }
        return "" if plans.any? { |p| p.name == name }

        name
      end

      # write_attribute's arms: `tag_ids`.
      def self.write_arms(table, plans)
        src = +""
        plans.each do |plan|
          written = plan.kind == :has_many && AssociationWriteEmitter.kind_of(plan) != ""
          ids = written ? ids_name(plan, table, plans) : ""
          src << "    when :#{ids} then self.#{ids} = value\n" unless ids == ""
        end
        src
      end

      # The writers, the ids' readers and writers, and the owner's hooks.
      def self.methods(table, plans)
        many = plans.select { |plan| plan.kind == :has_many && !plan.singular? }
        return "" if many.empty?

        src = +"\n"
        many.each do |plan|
          ids = ids_name(plan, table, plans)
          src << "  def #{ids} = self.#{plan.name}.ids\n\n" unless ids == ""
          next if AssociationWriteEmitter.kind_of(plan) == ""

          src << writers(plan, ids)
          src << through_methods(plan) if plan.through?
        end
        src << through_hooks(plans)
        src << unload_hook(plans)
        src << join_rows_hook(plans)
        # No blank line before the class's `end`.
        src = src[0, src.size - 1].to_s if src.end_with?("\n\n")
        src
      end

      # `comments=` and `comment_ids=`: an id that no record has raises
      # RecordNotFound before anything is written, as in Rails.
      def self.writers(plan, ids)
        n = plan.name
        src = +"  def #{n}=(records)\n    self.#{n}.replace(records)\n  end\n\n"
        return src if ids == ""

        src << "  def #{ids}=(value)\n"
        src << "    self.#{n}.replace(#{plan.model}Relation.new(\"#{plan.target_table}\")" \
               ".find_all__write(Cybertrain::Model.collection_ids(value)))\n  end\n\n"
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

      # Adds the row between for the target `id`, saved so its callbacks run,
      # and removes those of the targets `ids`: deleted, as Rails' default of
      # a through, or destroyed. A DELETE runs no callbacks, so the counters
      # that the rows count for are moved here.
      def self.through_methods(plan)
        n = plan.name
        path = plan.through_path
        src = +middle_method(plan)
        src << "  def add_#{n}__assoc(id)\n"
        if path.habtm?
          src << "    Cybertrain::Relation.add_join_row__assoc(\"#{path.middle_table}\", middle_#{n}__assoc, " \
                 "\"#{path.middle_link}\", id, \"#{path.stamps.join(",")}\")\n"
        else
          if plain_middle?(plan)
            src << "    row = #{path.middle_model}.new\n"
            src << "    row.write_attribute(:#{path.middle_key}, @id)\n"
          else
            src << "    row = #{middle_rows(plan)}.build\n"
          end
          src << "    row.write_attribute(:#{path.middle_link}, id)\n"
          src << "    row.save!\n"
        end
        src << "    @#{n}_preloaded = nil\n"
        src << "    nil\n"
        src << "  end\n\n"
        src << "  def unlink_#{n}__assoc(ids, destroying)\n"
        src << "    rows = #{middle_rows(plan, "ids")}\n"
        src << "    @#{n}_preloaded = nil\n"
        src << "    return rows.destroy_all.size if destroying\n\n" unless path.habtm?
        src << "    gone = rows.pluck_int(:#{path.middle_link})\n" unless plan.target_counter == ""
        src << "    count = rows.delete_all\n"
        unless plan.target_counter == ""
          src << "    #{plan.model}Relation.new(\"#{plan.target_table}\").uncount_rows__assoc(" \
                 "\"#{plan.target_counter}\", gone)\n"
        end
        src << "    increment!(:#{plan.own_counter}, -count) unless count == 0\n" unless plan.own_counter == ""
        src << "    count\n  end\n\n"
      end

      # collection_add__assoc and collection_unlink__assoc, by the name.
      def self.through_hooks(plans)
        throughs = plans.select { |plan| writable_through?(plan) }
        return "" if throughs.empty?

        src = +"  def collection_add__assoc(name, id)\n    case name\n"
        throughs.each { |plan| src << "    when \"#{plan.name}\" then add_#{plan.name}__assoc(id)\n" }
        src << "    end\n    nil\n  end\n\n"
        src << "  def collection_unlink__assoc(name, ids, destroying)\n    case name\n"
        throughs.each { |plan| src << "    when \"#{plan.name}\" then unlink_#{plan.name}__assoc(ids, destroying)\n" }
        src << "    else 0\n    end\n  end\n\n"
      end

      # unload__assoc: a write leaves what includes loaded behind.
      def self.unload_hook(plans)
        written = plans.select { |plan| plan.kind == :has_many && AssociationWriteEmitter.kind_of(plan) != "" }
        return "" if written.empty?

        src = +"  def unload__assoc(name)\n    case name\n"
        written.each { |plan| src << "    when \"#{plan.name}\" then @#{plan.name}_preloaded = nil\n" }
        src << "    end\n    nil\n  end\n\n"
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
    end
  end
end
