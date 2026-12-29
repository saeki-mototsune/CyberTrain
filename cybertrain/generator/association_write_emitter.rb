require "cybertrain/generator/model_validation"
require "cybertrain/generator/collection_emitter"

module Cybertrain
  module Gen
    # What gen writes into a model so that its associations can be written
    # (docs/design.md D152): a class-body line per association for
    # Cybertrain::Model's association_writes.rb, which does the work; the
    # methods by which that reaches the typed cache of a has_one or a
    # belongs_to; and `profile=`, `build_profile`, `create_profile` and the
    # like. A has_many's are CollectionEmitter's.
    module AssociationWriteEmitter
      # The kind of AssociationLink the plan has, "" for one that is only read.
      def self.kind_of(plan)
        return "parent" if plan.kind == :belongs_to
        return plan.through? ? "" : "one" if plan.kind == :has_one
        return "" if plan.singular?
        return "many" unless plan.through?

        CollectionEmitter.writable_through?(plan) ? "through" : ""
      end

      # The children's belongs_to that is given this record.
      def self.back(plan)
        plan.inverse_belongs_to == "" ? plan.inverse : plan.inverse_belongs_to
      end

      def self.link_lines(plans)
        src = +""
        plans.each do |plan|
          kind = kind_of(plan)
          src << "  association_link__assoc(\"#{plan.name}\", :#{kind}#{link_options(plan, kind)})\n" unless kind == ""
        end
        src
      end

      # What the line says besides the defaults of association_link__assoc.
      def self.link_options(plan, kind)
        src = kind == "through" ? +", \"\"" : +", \"#{plan.foreign_key}\""
        unless kind == "through"
          src << ", primary: \"#{plan.primary_key}\"" unless plan.primary_key == "id"
          src << ", back: \"#{back(plan)}\"" unless kind == "parent" || back(plan) == ""
          src << ", null: false" unless plan.fk_null
        end
        if kind == "many" || kind == "one"
          src << ", dependent: :#{plan.dependent}" if %i[destroy delete_all nullify].include?(plan.dependent)
          src << ", type: \"#{plan.type_column}\", type_value: \"#{plan.type_value}\"" unless plan.type_value == ""
        end
        src << ", autosave: :#{plan.saves}" unless plan.saves == :new
        src << ", validate: false" unless plan.validates?
        src << ", declared: false" unless plan.declared
        src
      end

      # held_one__assoc and give_one__assoc.
      def self.one_hooks(plans)
        ones = plans.select { |plan| %w[parent one].include?(kind_of(plan)) }
        return "" if ones.empty?

        src = +"  def held_one__assoc(name)\n    case name\n"
        ones.each do |plan|
          n = plan.name
          held = "@#{n}_loaded"
          if plan.kind == :belongs_to
            held += " && @#{n}_loaded_key == #{asked_key(plan)}"
            held += " && @#{n}_loaded_type == Cybertrain::Cast.str(@#{plan.type_column})" if plan.polymorphic?
          end
          src << "    when \"#{n}\" then #{held} ? @#{n}_record : nil\n"
        end
        src << "    end\n  end\n\n  def give_one__assoc(name, record)\n    case name\n"
        ones.each do |plan|
          n = plan.name
          unless plan.polymorphic?
            src << "    when \"#{n}\" then #{n}_preload!(record) if record.nil? || record.is_a?(#{plan.model})\n"
            next
          end
          src << "    when \"#{n}\"\n      case record\n"
          (["nil"] + plan.targets).each { |t| src << "      when #{t} then #{n}_preload!(record)\n" }
          src << "      end\n"
        end
        src << "    end\n    nil\n  end\n\n"
      end

      # count_rows__assoc: this record's counter_cache column moves with rows
      # whose callbacks do not run.
      def self.count_hook(plans)
        counted = plans.select { |plan| kind_of(plan) == "many" && plan.own_counter != "" }
        return "" if counted.empty?

        src = +"  def count_rows__assoc(name, by)\n    case name\n"
        counted.each { |plan| src << "    when \"#{plan.name}\" then increment!(:#{plan.own_counter}, by)\n" }
        src << "    end\n    nil\n  end\n\n"
      end

      # The value of a belongs_to's key as its cache keeps it.
      def self.asked_key(plan)
        key = ModelNaming.ivar_name(plan.foreign_key)
        return ModelsEmitter.key_expr(plan, key) if plan.polymorphic?
        return "Cybertrain::Cast.str(#{key})" unless plan.fk_integer

        plan.fk_null ? "Cybertrain::Cast.int(#{key})" : key
      end

      # The writer of a has_one, and for a declared association build_,
      # create_, create_! (not of a polymorphic belongs_to, nor of a
      # has_one :through), reload_ and reset_.
      def self.one_methods(plan)
        n = plan.name
        src = +""
        src << one_writer(plan) if kind_of(plan) == "one"
        return src unless plan.declared && (plan.kind != :has_many || plan.singular?)

        src << one_makers(plan) if kind_of(plan) != "" && !plan.polymorphic?
        src << "\n  def reload_#{n}\n    reset_#{n}\n    self.#{n}\n  end\n\n  def reset_#{n}\n"
        src << if plan.singular?
                 "    @#{n}_preloaded = nil\n"
               else
                 "    @#{n}_loaded = false\n    @#{n}_record = nil\n"
               end
        src << "    nil\n  end\n"
      end

      # `user.profile = profile` (Model#replace_one__assoc).
      def self.one_writer(plan)
        n = plan.name
        src = +"\n  def #{n}=(record)\n"
        src << "    raise ArgumentError, \"#{n}= takes #{plan.model} (or nil)\" " \
               "unless record.nil? || record.is_a?(#{plan.model})\n\n"
        src << "    replace_one__assoc(\"#{n}\", self.#{n}, record, true)\n"
        src << "    #{n}_preload!(record)\n  end\n"
      end

      def self.one_makers(plan)
        n = plan.name
        one = plan.kind == :has_one
        src = +"\n  def new_#{n}__assoc(attrs)\n"
        if one
          src << "    rel = #{ModelsEmitter.children_relation(plan)}\n"
          src << "    rel.association_owner!(self, \"#{n}\", false)\n"
          src << "    rel.association_inverse!(\"#{back(plan)}\")\n" unless back(plan) == ""
        else
          scope = plan.scoped__assoc? ? ".scoped__assoc(#{ModelsEmitter.scope_call(plan)})" : ""
          src << "    rel = #{plan.model}Relation.new(\"#{plan.target_table}\")#{scope}\n"
        end
        src << "    rel.made__assoc(attrs)\n  end\n"
        ["build", "create", "create!"].each do |how|
          name = how == "create!" ? "create_#{n}!" : "#{how}_#{n}"
          src << "\n  def #{name}(attrs = {}, &blk) = make_#{n}__assoc(attrs, blk, \"#{how}\")\n"
        end
        src << "\n  def make_#{n}__assoc(attrs, blk, how)\n"
        src << "    check_saved__assoc! unless how == \"build\"\n    old = self.#{n}\n" if one
        src << "    record = new_#{n}__assoc(attrs)\n"
        src << "    blk.call(record) unless blk.nil?\n"
        src << "    saved = how == \"build\" || record.save\n"
        src << (one ? "    replace_one__assoc(\"#{n}\", old, record, false)\n    #{n}_preload!(record)\n"
                    : "    self.#{n} = record\n")
        src << "    record.created__assoc!(saved) if how == \"create!\"\n"
        src << "    record\n  end\n"
      end

      # Whether `comments=` and `comment_ids=` are written, for `new` and
      # `update` too: not of an association that a foreign key alone makes.
      def self.assigned?(plan)
        kind = kind_of(plan)
        kind == "one" || (plan.declared && (kind == "many" || kind == "through"))
      end

      # write_attribute's arms for a has_one and the has_manys: by their
      # writers, which the model file may have its own of (`own`, the names
      # of its writers): one gets whatever is given.
      def self.write_arms(plans, own)
        src = +""
        plans.each do |plan|
          next if plan.kind == :belongs_to

          guard = ""
          unless own.include?("#{plan.name}=")
            next unless assigned?(plan)

            guard = kind_of(plan) == "one" ? " if parent_value__assoc?(value)" : " if records_value__assoc?(value)"
          end
          src << "    when :#{plan.name} then self.#{plan.name} = value#{guard}\n"
        end
        src
      end
    end
  end
end
