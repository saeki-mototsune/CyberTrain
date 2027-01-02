require "cybertrain/generator/association_write_emitter"
require "cybertrain/generator/model_validation"

module Cybertrain
  module Gen
    # What gen writes into a model for `post.association(:author)`
    # (docs/design.md D278, cybertrain/association_handle): only for the
    # associations whose names the application asks for that way, and for all
    # of them when it asks with a variable.
    module AssociationHandleEmitter
      # `association(:author)`, `association(name)`.
      ASKED = /(?<![\w@$:])association\(\s*(?::([a-z_]\w*[?!]?)|"([a-z_]\w*)"|([a-z_]))/

      # The names asked for; `*` for one that is not written out.
      # @param sources [Array<String>] the text of the application's files
      # @return [Array<String>]
      def self.names_in(sources)
        out = Array.new(0) { "" }
        sources.each do |source|
          next unless source.include?("association(")

          source.scan(ASKED).each do |found|
            name = found[0].to_s
            name = found[1].to_s if name == ""
            out << (name == "" ? "*" : name)
          end
        end
        out.uniq
      end

      # @param plans [Array<AssociationPlan>] the model's
      def self.methods(plans, names)
        every = names.include?("*")
        asked = plans.select { |plan| every || names.include?(plan.name) }
        return "" if asked.empty?

        src = +"\n  def handled__assoc?(name) = [#{asked.map { |plan| "\"#{plan.name}\"" }.join(", ")}].include?(name)\n"
        src << table("handle_loaded__assoc?(name)", asked, "false") { |plan| loaded(plan) }
        src << table("handle_target__assoc(name)", asked, "nil") { |plan| held(plan) }
        src << table("take_target__assoc(name, value)", asked, "nil") { |plan| taken(plan) }
        src << table("forget_handled__assoc(name)", asked, "nil") { |plan| forgotten(plan) }
        src
      end

      def self.table(head, plans, other, &line)
        src = +"\n  def #{head}\n    case name\n"
        plans.each { |plan| src << "    when \"#{plan.name}\" then #{line.call(plan)}\n" }
        src << "    else #{other}\n    end\n  end\n"
        src
      end

      def self.one?(plan) = plan.kind != :has_many

      def self.loaded(plan)
        return "!@#{plan.name}_preloaded.nil?" unless one?(plan)

        AssociationWriteEmitter.held_when(plan)
      end

      def self.held(plan)
        n = plan.name
        return "#{loaded(plan)} ? @#{n}_record : nil" if one?(plan)

        "#{loaded(plan)} ? self.#{n}#{plan.singular? ? "" : ".to_a"} : #{plan.singular? ? "nil" : "Array.new(0) { #{plan.model}.new }"}"
      end

      def self.taken(plan)
        n = plan.name
        return "take_#{n}__assoc(value)" unless one?(plan)

        "give_one__assoc(name, value)"
      end

      def self.forgotten(plan)
        n = plan.name
        return "@#{n}_loaded = false" if one?(plan)
        return "@#{n}_preloaded = nil" if plan.singular?

        "forget_target__assoc(name)"
      end

      # `take_comments__assoc`, the writers the table calls for lists.
      def self.list_writers(plans, names)
        every = names.include?("*")
        src = +""
        plans.each do |plan|
          next if one?(plan) || !(every || names.include?(plan.name))

          n = plan.name
          src << "\n  def take_#{n}__assoc(value)\n"
          src << "    forget_target__assoc(\"#{n}\")\n" unless plan.singular?
          src << "    list = Array.new(0) { #{plan.model}.new }\n"
          src << "    given = value.is_a?(Array) ? value : [value]\n"
          src << "    given.each { |record| list << record if record.is_a?(#{plan.model}) }\n"
          src << "    #{n}_preload!(list)\n    nil\n  end\n"
        end
        src
      end
    end
  end
end
