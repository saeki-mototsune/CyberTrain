require "cybertrain/generator/model_lift"
require "cybertrain/generator/model_naming"
require "cybertrain/generator/secure_password_emitter"
require "cybertrain/generator/source_text"

module Cybertrain
  module Gen
    # How the rules of a model read what they validate (docs/design.md D48).
    # Rails calls the public method of that name; read_attribute answers the
    # columns and the declared attributes, and gen writes the rest: an
    # association, an attachment, a rich text, or a method of the model.
    module ValidatedRead
      # The RuleCall uses that name what a rule reads.
      USES = [:attribute, :listed, :within].freeze
      # The files whose texts reach errors.add.
      TEXTS = "{{app,lib}/**/*.{rb,erb,rake},config/locales/**/*.{rb,yml,yaml}}"

      @shows = false

      # Reads whether a text of the application shows a value (`%{value}`),
      # without which nothing calls the tables of the messages: gen writes them
      # only then.
      def self.use_root(root)
        @shows = shown_in?(Dir.glob("#{root}/#{TEXTS}"))
        nil
      end

      def self.shown_in?(paths)
        paths.any? { |path| File.file?(path) && SourceText.ruby_text(path).include?("%{value}") }
      end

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

      # The methods of info that `%{value}` of a message calls and that no
      # table of a template has: an accessor, one that is private, one in the
      # place of a column's reader. dispatched: what call_view_method answers.
      def self.shown_names(info, chain, validated, dispatched)
        stored = stored_names(validated, chain)
        others = stored.dup
        validated.plans.each { |plan| others << plan.name }
        callable(info.plain_methods(others)).reject { |name| dispatched.include?(name) && !stored.include?(name) }
      end

      # Without the names gen makes of closures.
      def self.callable(names)
        names.select { |name| name.match?(/\A[a-z_]\w*[?!]?\z/) && !name.match?(ModelLift::RESERVED) }
      end

      # The table of those names (Validated#shown_value__errors), and whether
      # gen has read every method of the class (Validated#all_names__errors?).
      # below: a class above it has said so; what that one knows, this one
      # does.
      def self.shown_method(names, open, below)
        return "" unless @shows

        src = +""
        unless names.empty?
          src << "\n  def shown_value__errors(name)\n    case name\n"
          names.each { |name| src << "    when :#{name} then self.#{name}\n" }
          src << "    else super\n    end\n  end\n"
        end
        src << "\n  def all_names__errors? = #{!open}\n" if open || !below
        src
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
          text = plan.nil? ? "" : association_method(plan)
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

      # What a rule reads of the association, "" for its plain reader. One that
      # saves its records' changes leaves out those marked for destruction,
      # as Rails' presence and length do.
      def self.association_method(plan)
        return "" if plan.kind == :belongs_to
        return child_method(plan) unless plan.kind == :has_many && !plan.singular?
        return "" unless plan.saves_changed?

        n = plan.name
        "  def #{n}_validated__rule\n    rel = self.#{n}\n" \
          "    rel.preloaded(rel.to_a.reject { |rec| rec.marked_for_destruction? })\n  end\n"
      end

      # The record of a has_one, which its reader finds anew at each call,
      # kept for the other rules of the validation.
      def self.child_method(plan)
        n = plan.name
        src = +"  def #{n}_validated__rule\n"
        if plan.saves_changed?
          src << "    found = self.#{n}\n    found.nil? || found.marked_for_destruction? ? nil : found\n  end\n"
          return src
        end
        src << "    return kept_value__rule(:#{n}) if keeps_value__rule?(:#{n})\n\n"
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
