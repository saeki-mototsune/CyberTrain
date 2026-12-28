require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"

module Cybertrain
  module Gen
    # `accepts_nested_attributes_for` (docs/design.md D151): what gen writes
    # into a model for each nested association. `<name>_attributes` is
    # reached through write_attribute (so `Model.new(params)`,
    # `assign_attributes` and `update` take it); the records it builds or
    # changes wait in `@<name>__nested` (and those to remove in
    # `@<name>__nested_destroy`) until the parent's save, which validates
    # them with the parent and writes them in its transaction.
    module NestedEmitter
      # The pending lists' starting values, for `initialize`.
      def self.ivars(nested, validated_plans)
        return "" if nested.empty?

        src = +"    @busy__nested = false\n"
        nested.each do |n|
          plan = plan_of(n, validated_plans)
          src << "    @#{n.name}__nested = Array.new(0) { #{plan.model}.new }\n"
          src << "    @#{n.name}__nested_destroy = Array.new(0) { #{plan.model}.new }\n"
          src << "    @#{n.name}__nested_saved = nil\n"
          src << "    @#{n.name}__nested_destroyed = nil\n"
          next unless plan.kind == :has_one

          src << "    @#{n.name}__nested_replaced = Array.new(0) { #{plan.model}.new }\n"
          src << "    @#{n.name}__nested_unlinked = nil\n"
        end
        src
      end

      # write_attribute's arms: `comments_attributes` (either spelling).
      def self.write_arms(nested)
        src = +""
        nested.each { |n| src << "    when :#{n.name}_attributes then assign_#{n.name}_attributes__nested(value)\n" }
        src
      end

      # The methods: the assigners, and the hooks Model#valid? and
      # Model#save call (validate_nested__nested, nested_pending__nested?,
      # save_nested__nested) and FormBuilder#fields_for reads
      # (nested_kind__nested, nested_records__nested).
      def self.methods(model, nested, plans)
        return "" if nested.empty?

        src = +"\n"
        nested.each do |n|
          plan = plan_of(n, plans)
          src << (plan.kind == :has_many ? many_assigner(model, n, plan) : one_assigner(model, n, plan))
        end
        src << "  def nested_pending__nested?\n"
        checks = Array.new(0) { "" }
        nested.each do |n|
          checks << "!@#{n.name}__nested.empty?"
          checks << "!@#{n.name}__nested_destroy.empty?"
        end
        src << "    #{checks.join(" || ")}\n"
        src << "  end\n\n"
        # A child reaches this record: its rule or its callback may validate
        # or save it, which then leaves the children to the first call.
        src << "  def validate_nested__nested(context)\n"
        src << "    return nil if @busy__nested\n\n"
        src << "    @busy__nested = true\n"
        src << "    begin\n"
        nested.each do |n|
          src << "      @#{n.name}__nested.each { |rec| Cybertrain::Model.nested_errors(self, \"#{n.name}\", rec) " \
                 "unless rec.valid? }\n"
        end
        src << "    ensure\n"
        src << "      @busy__nested = false\n"
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n\n"
        src << "  def save_nested__nested\n"
        src << "    return true if @busy__nested\n\n"
        src << "    @busy__nested = true\n"
        src << "    saved = false\n"
        src << "    begin\n"
        src << "      saved = save_each__nested\n"
        src << "    ensure\n"
        src << "      @busy__nested = false\n"
        src << "    end\n"
        src << "    saved\n"
        src << "  end\n\n"
        src << "  def save_each__nested\n"
        nested.each do |n|
          plan = plan_of(n, plans)
          src << save_lines(n, plan)
        end
        src << "    true\n"
        src << "  end\n\n"
        src << "  def settle_nested__nested(committed)\n"
        nested.each do |n|
          list_pairs(n, plan_of(n, plans)).each do |list, kept|
            src << "    #{list} = #{kept} + #{list} unless committed || #{kept}.nil?\n"
            src << "    #{kept} = nil\n"
          end
        end
        src << "    nil\n"
        src << "  end\n\n"
        src << "  def nested_kind__nested(name)\n"
        src << "    case name\n"
        nested.each do |n|
          src << "    when \"#{n.name}\" then #{plan_of(n, plans).kind == :has_many ? 2 : 1}\n"
        end
        src << "    else 0\n"
        src << "    end\n"
        src << "  end\n\n"
        src << "  def nested_records__nested(name)\n"
        src << "    case name\n"
        nested.each do |n|
          plan = plan_of(n, plans)
          saved = plan.kind == :has_many ? "self.#{n.name}.to_a" : "(@id == 0 ? @#{n.name}__nested : #{children_scope(plan)}.to_a)"
          src << "    when \"#{n.name}\" then @#{n.name}__nested.empty? ? #{saved} : @#{n.name}__nested\n"
        end
        src << "    else nil\n"
        src << "    end\n"
        src << "  end\n"
        src
      end

      # The children of this record, as a Relation expression.
      def self.children_scope(plan)
        cond = "#{plan.foreign_key}: #{ModelsEmitter.owner_key(plan)}"
        cond += ", #{plan.type_column}: \"#{plan.type_value}\"" if plan.type_column != ""
        keyed = "#{plan.model}Relation.new(\"#{plan.target_table}\").where(#{cond})"
        plan.scoped__assoc? ? "#{keyed}.scoped__assoc(#{ModelsEmitter.scope_call(plan)})" : keyed
      end

      # A new child, with the values that the association's scope has.
      def self.new_child(plan)
        given = "(Cybertrain::Model.nested_assignable(attrs))"
        plan.scoped__assoc? ? "#{children_scope(plan)}.build#{given}" : "#{plan.model}.new#{given}"
      end

      # The child with id `id` of this record, else RecordNotFound.
      def self.find_lines(model, plan, indent)
        src = +""
        src << "#{indent}found = @id == 0 ? Array.new(0) { #{plan.model}.new } : " \
               "#{children_scope(plan)}.where(id: id).to_a\n"
        src << "#{indent}Cybertrain::Model.nested_not_found!(\"#{plan.model}\", id, \"#{model}\", @id) if found.empty?\n"
        src
      end

      # Writes this record's key, id 0 before its save, in the child `rec`.
      def self.key_lines(plan, indent)
        src = +"#{indent}rec.write_attribute(:#{plan.foreign_key}, #{ModelsEmitter.ivar_name(plan.primary_key)})\n"
        src << "#{indent}rec.write_attribute(:#{plan.type_column}, \"#{plan.type_value}\")\n" if plan.type_column != ""
        src
      end

      # Gives the child `rec` this record as its parent, for the key it has:
      # its rules and callbacks then read the parent's unsaved values, not
      # the row.
      def self.parent_line(plan, indent)
        plan.inverse == "" ? "" : "#{indent}rec.#{plan.inverse}_preload!(self)\n"
      end

      def self.many_assigner(model, n, plan)
        src = +"  def assign_#{n.name}_attributes__nested(value)\n"
        src << "    Cybertrain::Model.nested_entries(value).each do |attrs|\n"
        src << "      id = Cybertrain::Model.nested_id(attrs)\n"
        src << "      if id == 0\n"
        src << "        next if Cybertrain::Model.nested_all_blank?(attrs)\n" if n.reject_all_blank
        src << "        next if Cybertrain::Model.nested_destroy?(attrs)\n"
        src << "        rec = #{new_child(plan)}\n"
        src << "        rec.nested_owned__nested!\n"
        src << key_lines(plan, "        ") << parent_line(plan, "        ") unless plan.inverse == ""
        src << "        @#{n.name}__nested << rec\n"
        src << "      else\n"
        src << find_lines(model, plan, "        ")
        src << "        rec = found[0]\n"
        src << parent_line(plan, "        ")
        if n.allow_destroy
          src << "        if Cybertrain::Model.nested_destroy?(attrs)\n"
          src << "          @#{n.name}__nested_destroy << rec\n"
          src << "          next\n"
          src << "        end\n"
        end
        src << "        rec.assign_attributes(Cybertrain::Model.nested_assignable(attrs))\n"
        src << "        @#{n.name}__nested << rec\n"
        src << "      end\n"
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      def self.one_assigner(model, n, plan)
        src = +"  def assign_#{n.name}_attributes__nested(value)\n"
        src << "    attrs = Cybertrain::Model.nested_single(value)\n"
        src << "    id = Cybertrain::Model.nested_id(attrs)\n"
        src << "    current = @id == 0 ? Array.new(0) { #{plan.model}.new } : #{children_scope(plan)}.to_a\n"
        src << "    if id != 0\n"
        src << "      if current.empty? || current[0].id != id\n"
        src << "        Cybertrain::Model.nested_not_found!(\"#{plan.model}\", id, \"#{model}\", @id)\n"
        src << "      end\n"
        src << "      rec = current[0]\n"
        src << parent_line(plan, "      ")
        if n.allow_destroy
          src << "      if Cybertrain::Model.nested_destroy?(attrs)\n"
          src << "        @#{n.name}__nested_destroy << rec\n"
          src << "        return nil\n"
          src << "      end\n"
        end
        src << "      rec.assign_attributes(Cybertrain::Model.nested_assignable(attrs))\n"
        src << "      @#{n.name}__nested.clear\n"
        src << "      @#{n.name}__nested << rec\n"
        src << "      return nil\n"
        src << "    end\n"
        src << "    return nil if Cybertrain::Model.nested_all_blank?(attrs)\n" if n.reject_all_blank
        src << "    return nil if Cybertrain::Model.nested_destroy?(attrs)\n"
        if n.update_only
          src << "    unless current.empty?\n"
          src << "      rec = current[0]\n"
          src << parent_line(plan, "      ")
          src << "      rec.assign_attributes(Cybertrain::Model.nested_assignable(attrs))\n"
          src << "      @#{n.name}__nested.clear\n"
          src << "      @#{n.name}__nested << rec\n"
          src << "      return nil\n"
          src << "    end\n"
        end
        src << "    rec = #{new_child(plan)}\n"
        src << "    rec.nested_owned__nested!\n"
        src << key_lines(plan, "    ") << parent_line(plan, "    ") unless plan.inverse == ""
        src << "    @#{n.name}__nested.clear\n"
        src << "    @#{n.name}__nested << rec\n"
        src << "    current.each { |old| @#{n.name}__nested_replaced << old }\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      # Each list a save empties, and where it keeps what was in it until
      # the transaction ends (settle_nested__nested).
      def self.list_pairs(n, plan)
        pairs = [["@#{n.name}__nested", "@#{n.name}__nested_saved"],
                 ["@#{n.name}__nested_destroy", "@#{n.name}__nested_destroyed"]]
        pairs << ["@#{n.name}__nested_replaced", "@#{n.name}__nested_unlinked"] if plan.kind == :has_one
        pairs
      end

      # save_nested__nested's lines for one association: a replaced has_one
      # child is unlinked (its key set to NULL when it may be, else
      # destroyed), the children to remove destroyed, the others given this
      # record's key and saved; then the lists are emptied. A child that a
      # callback keeps raises RecordNotDestroyed, except, as in Rails, a
      # has_one's to remove, which stays; one that a callback does not let
      # save stops the parent's save.
      def self.save_lines(n, plan)
        src = +""
        if plan.kind == :has_one
          src << "    @#{n.name}__nested_replaced.each do |old|\n"
          src << "      old.enlist__transaction!\n" unless plan.fk_null
          src << (plan.fk_null ? "      old.update_columns(#{plan.foreign_key}: nil)\n" : "      old.destroy!\n")
          src << "    end\n"
        end
        src << "    @#{n.name}__nested_destroy.each do |rec|\n"
        src << "      rec.enlist__transaction!\n"
        src << "      rec.destroy#{plan.kind == :has_one ? "" : "!"}\n"
        src << "    end\n"
        src << "    @#{n.name}__nested.each do |rec|\n"
        src << key_lines(plan, "      ")
        src << parent_line(plan, "      ")
        src << "      return false unless rec.saved_nested__nested?\n"
        src << "    end\n"
        list_pairs(n, plan).each do |list, kept|
          src << "    #{kept} = #{kept}.nil? ? #{list} : #{kept} + #{list} if tracked__transaction?\n"
          src << "    #{list} = Array.new(0) { #{plan.model}.new }\n"
        end
        src << "    #{plan.kind == :has_many ? "@#{n.name}_preloaded = nil" : "@#{n.name}_loaded = false"}\n"
        src
      end

      def self.plan_of(n, plans)
        plans.each { |p| return p if p.declared && p.name == n.name }
        raise ArgumentError, "no association #{n.name}"
      end
    end
  end
end
