require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"

module Cybertrain
  module Gen
    # `accepts_nested_attributes_for` (docs/design.md D151): what gen writes
    # into a model for each nested association. `<name>_attributes` is
    # reached through write_attribute (so `Model.new(params)`,
    # `assign_attributes` and `update` take it); the records it builds,
    # changes or marks for destruction are held as those of any association
    # with `autosave: true` (cybertrain/model/association_writes.rb), whose
    # save validates and writes them with this record.
    module NestedEmitter
      # write_attribute's arms: `comments_attributes` (either spelling).
      def self.write_arms(nested)
        src = +""
        nested.each { |n| src << "    when :#{n.name}_attributes then self.#{n.name}_attributes = value\n" }
        src
      end

      # The assigners, and what FormBuilder#fields_for reads
      # (nested_kind__nested, nested_records__nested).
      def self.methods(model, nested, plans)
        return "" if nested.empty?

        src = +"\n"
        nested.each do |n|
          plan = plan_of(n, plans)
          src << (plan.kind == :has_many ? many_assigner(model, n, plan) : one_assigner(model, n, plan))
        end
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
          if plan_of(n, plans).kind == :has_many
            src << "    when \"#{n.name}\" then self.#{n.name}.to_a\n"
          else
            src << "    when \"#{n.name}\" then self.#{n.name}.nil? ? nil : [self.#{n.name}]\n"
          end
        end
        src << "    else nil\n"
        src << "    end\n"
        src << "  end\n"
        src
      end

      # The lines that give `rec` the attributes, and with `_destroy` mark it.
      def self.assign_lines(n, indent)
        src = +"#{indent}rec.assign_attributes(Cybertrain::Model.nested_assignable(attrs))\n"
        src << "#{indent}rec.mark_for_destruction if Cybertrain::Model.nested_destroy?(attrs)\n" if n.allow_destroy
        src
      end

      def self.many_assigner(model, n, plan)
        none = ModelsEmitter.key_seed(plan.target_text)
        src = +"  def #{n.name}_attributes=(value)\n"
        src << "    Cybertrain::Model.nested_entries(value).each do |attrs|\n"
        src << "      id = Cybertrain::Model.nested_#{plan.target_text ? "text_" : ""}id(attrs)\n"
        src << "      if id == #{none}\n"
        src << "        next if Cybertrain::Model.nested_all_blank?(attrs)\n" if n.reject_all_blank
        src << "        next if Cybertrain::Model.nested_destroy?(attrs)\n"
        src << "        self.#{n.name}.build(Cybertrain::Model.nested_assignable(attrs))\n"
        src << "        next\n"
        src << "      end\n"
        src << "      rec = self.#{n.name}.nested_row__assoc(id)\n"
        src << "      Cybertrain::Model.nested_not_found!(\"#{plan.model}\", id, \"#{model}\", #{plan.own_ivar}) if rec.nil?\n"
        src << assign_lines(n, "      ")
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      # A new one takes the place of the one there is at the save, not before
      # as Rails' build_profile: a form that is refused has changed nothing.
      def self.one_assigner(model, n, plan)
        name = n.name
        none = ModelsEmitter.key_seed(plan.target_text)
        src = +"  def #{name}_attributes=(value)\n"
        src << "    attrs = Cybertrain::Model.nested_single(value)\n"
        src << "    id = Cybertrain::Model.nested_#{plan.target_text ? "text_" : ""}id(attrs)\n"
        src << "    rec = self.#{name}\n"
        src << "    if !rec.nil? && #{n.update_only ? "(id == #{none} || rec.id == id)" : "id != #{none} && rec.id == id"}\n"
        src << assign_lines(n, "      ")
        src << "      return nil\n"
        src << "    end\n"
        src << "    Cybertrain::Model.nested_not_found!(\"#{plan.model}\", id, \"#{model}\", #{plan.own_ivar}) if id != #{none}\n"
        src << "    return nil if Cybertrain::Model.nested_all_blank?(attrs)\n" if n.reject_all_blank
        src << "    return nil if Cybertrain::Model.nested_destroy?(attrs)\n\n"
        src << "    made = new_#{name}__assoc(Cybertrain::Model.nested_assignable(attrs))\n"
        src << "    hold_one__assoc(\"#{name}\", rec, made)\n"
        src << "    #{name}_preload!(made)\n"
        src << "    nil\n"
        src << "  end\n\n"
        src
      end

      def self.plan_of(n, plans)
        plans.each { |p| return p if p.declared && p.name == n.name }
        raise ArgumentError, "no association #{n.name}"
      end
    end
  end
end
