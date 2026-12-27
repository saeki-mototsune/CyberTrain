require "cybertrain/generator/model_naming"
require "cybertrain/generator/secure_password_emitter"

module Cybertrain
  module Gen
    # How the rules of a model read what they validate (docs/design.md D48).
    # Rails calls the public method of that name; read_attribute answers the
    # columns and the declared attributes, and gen writes the rest: an
    # association, an attachment, a rich text, or a method of the model.
    module ValidatedRead
      # The RuleCall uses that name what a rule reads.
      USES = [:attribute, :listed, :within].freeze

      # The names among the attributes that the rules of info validate which
      # read_attribute does not answer as the model's reader does. chain:
      # info and the classes above it.
      def self.names(info, chain, validated)
        out = Array.new(0) { "" }
        stored = stored_names(validated, chain)
        chain.each do |part|
          part.rule_calls.each do |c|
            name = c.rule_method
            next if !USES.include?(c.rule_use) || out.include?(name)
            # A uniqueness counts within columns, or an association's key.
            next if c.rule_use == :within && validated.plans.none? { |plan| plan.name == name }

            own = info.callback_source.source_methods.include?(reader_of(validated, name))
            next if stored.include?(name) && !own
            # What a class above wrote does for this one too.
            next if part.class_name != info.class_name && !own

            out << name
          end
        end
        out
      end

      # What the model's read_attribute answers.
      def self.stored_names(validated, chain)
        names = ["id"]
        validated.source_table.columns.each { |c| names << c.name }
        validated.virtual_attributes.each { |n| names << n }
        validated.attribute_lines.attribute_names__lines.each { |n| names << n }
        SecurePasswordEmitter.all_names(validated.secure_passwords).each { |n| names << n }
        chain.each { |info| info.attribute_lines.attribute_names__lines.each { |n| names << n } }
        names
      end

      # The method that reads the attribute: a column's may have another name.
      def self.reader_of(validated, name)
        validated.source_table.columns.each { |c| return ModelNaming.reader_name(c.name) if c.name == name }
        name
      end

      # The methods of the class for these names. own: the methods of the
      # model's file, which take the place of gen's of the same name.
      def self.methods(names, validated, own)
        return "" if names.empty?

        after = +""
        arms = +""
        names.each do |name|
          plan = own.include?(name) ? nil : validated.plans.find { |p| p.name == name }
          text = plan.nil? ? "" : association_method(plan, validated)
          after << "\n#{text}" unless text == ""
          read = text == "" ? "self.#{reader_of(validated, name)}" : "#{name}_validated__rule"
          arms << "    when :#{name} then #{read}\n"
        end
        src = +"\n  def validated_value__rule(name)\n    case name\n"
        src << arms
        src << "    else super\n    end\n  end\n"
        files = validated.attachments.select { |a| names.include?(a.name) && !own.include?(a.name) }
        texts = validated.rich_texts.select { |a| names.include?(a.name) && !own.include?(a.name) }
        src << blank_method(files, texts)
        src << size_method(files.select { |a| a.many })
        src << after
        src
      end

      # What a rule reads of the association, "" for its plain reader: of a
      # belongs_to, which keeps its record. A new record has no children in
      # the database, and those that nested attributes gave are not there yet.
      def self.association_method(plan, validated)
        return "" if plan.kind == :belongs_to

        nested = validated.nested.any? { |n| n.name == plan.name }
        return children_method(plan, nested) if plan.kind == :has_many && !plan.singular?

        child_method(plan, nested)
      end

      def self.children_method(plan, nested)
        n = plan.name
        new = plan.through? && plan.through_path.owner_key != "" ? "" : " if @id == 0 && @#{n}_preloaded.nil?"
        return "" if new == "" && !nested

        src = +"  def #{n}_validated__rule\n    rel = self.#{n}\n"
        src << "    rel.preloaded(Array.new(0) { #{plan.model}.new })#{new}\n" unless new == ""
        if CollectionEmitter.writable_through?(plan)
          # Those given to a new record (`tag_ids=`, `<<`) are saved with it.
          src << "    unless @#{n}__ids_pending.empty?\n"
          src << "      given = #{plan.model}Relation.new(\"#{plan.target_table}\").where(id: @#{n}__ids_pending).to_a\n"
          src << "      rel.preloaded(@#{n}__ids_replace ? given : rel.to_a + given)\n"
          src << "    end\n"
        end
        if nested
          src << "    return rel if @#{n}__nested.empty? && @#{n}__nested_destroy.empty?\n\n"
          src << "    given = @#{n}__nested + @#{n}__nested_destroy\n"
          src << "    rel.preloaded(rel.to_a.reject { |rec| given.any? { |g| g.id == rec.id } } + @#{n}__nested)\n"
        end
        src << "    rel\n  end\n"
        src
      end

      # The record of a has_one, which its reader finds anew at each call,
      # kept for the other rules of the validation.
      def self.child_method(plan, nested)
        n = plan.name
        src = +"  def #{n}_validated__rule\n"
        if nested
          src << "    return @#{n}__nested[0] unless @#{n}__nested.empty?\n"
          src << "    return nil unless @#{n}__nested_destroy.empty?\n"
        end
        src << "    return kept_value__rule(:#{n}) if keeps_value__rule?(:#{n})\n\n"
        unless plan.singular?
          src << "    return nil if @id == 0 && !@#{n}_loaded\n\n"
        end
        src << "    keep_value__rule(:#{n}, self.#{n})\n"
        src << "  end\n"
        src
      end

      # Whether an attachment or a rich text is blank: a file that was
      # assigned and not saved yet is one.
      def self.blank_method(files, texts)
        return "" if files.empty? && texts.empty?

        src = +"\n  def validated_blank__rule?(name, value)\n    case name\n"
        files.each do |a|
          src << "    when :#{a.name}\n"
          src << "      return @#{a.name}__attached.empty? if @#{a.name}__assigned\n\n"
          src << "      case value\n"
          src << "      when Cybertrain::Storage::#{a.many ? "Attachments then value.empty?" : "Attachment then !value.attached?"}\n"
          src << "      else true\n      end\n"
        end
        texts.each do |a|
          src << "    when :#{a.name}\n      case value\n      when Cybertrain::RichText then value.blank?\n"
          src << "      else true\n      end\n"
        end
        src << "    else super\n    end\n  end\n"
        src
      end

      def self.size_method(files)
        return "" if files.empty?

        src = +"\n  def validated_size__rule(name, value)\n    case name\n"
        files.each do |a|
          src << "    when :#{a.name}\n"
          src << "      return @#{a.name}__attached.size if @#{a.name}__assigned\n\n"
          src << "      case value\n      when Cybertrain::Storage::Attachments then value.count\n"
          src << "      else 0\n      end\n"
        end
        src << "    else super\n    end\n  end\n"
        src
      end
    end
  end
end
