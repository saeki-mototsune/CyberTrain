require "cybertrain/generator/model_naming"
require "cybertrain/generator/collection_emitter"

module Cybertrain
  module Gen
    # `super` in a method of app/models that has the name of a generated one
    # (`def title = super.presence || "none"`), as Rails' generated methods
    # are in a module of the model: the class file reopens the generated
    # class, so its method would take the place of gen's. For a model with
    # such a method, and only there, the generated methods of these names go
    # into a module that the class includes (docs/design.md D152). A column's
    # writer in the model file also gets what `new` and `update` are given.
    module SuperEmitter
      # What `src`, the source of the model's class, becomes.
      def self.apply(src, validated)
        sources = [validated.callback_source] + validated.sti_subclasses.map { |sub| sub.sti_callbacks }
        writers = own_writers(validated, sources)
        names = Array.new(0) { "" }
        known = readers(validated)
        sources.each do |source|
          source.source_supers.each { |name| names << name if known.include?(base_of(name)) && !names.include?(name) }
        end
        writers.each { |name| names << "#{name}=" unless names.include?("#{name}=") }
        return src if names.empty?

        body = +""
        rest = src
        names.each do |name|
          rest, found = take(rest, name)
          body << found
        end
        return src if body == ""

        placed(rest, validated, body, writers)
      end

      def self.placed(src, validated, body, writers)
        made = "#{validated.model.gsub("::", "")}Generated__super"
        text = "# What a method of app/models/ reaches by `super`.\nmodule #{made}\n#{body.chomp}end\n\n"
        head = "class #{validated.model} < "
        line = "  include Cybertrain::TypedRecord\n"
        out = src.sub(head) { text + head }.sub(line) { "#{line}  include #{made}\n" }
        return out if writers.empty?

        out.sub("  def load_row(row)\n") { "#{assign_method(validated, writers)}  def load_row(row)\n" }
      end

      # The columns whose writer the model file has.
      def self.own_writers(validated, sources)
        out = Array.new(0) { "" }
        validated.source_table.columns.each do |c|
          name = ModelNaming.reader_name(c.name)
          out << name if sources.any? { |source| source.source_writers.include?("#{name}=") }
        end
        out
      end

      # The names that generated readers have.
      def self.readers(validated)
        out = Array.new(0) { "" }
        validated.source_table.columns.each { |c| out << ModelNaming.reader_name(c.name) }
        validated.attribute_lines.attribute_names__lines.each { |name| out << name }
        validated.plans.each do |plan|
          out << plan.name
          out << CollectionEmitter.ids_name(plan, validated.source_table, validated.plans) if plan.kind == :has_many
        end
        validated.nested.each { |n| out << "#{n.name}_attributes" }
        out
      end

      # The writers of the model file, of its STI subclasses too.
      def self.source_writers(validated)
        sources = [validated.callback_source] + validated.sti_subclasses.map { |sub| sub.sti_callbacks }
        out = Array.new(0) { "" }
        sources.each { |source| source.source_writers.each { |name| out << name unless out.include?(name) } }
        out
      end

      # The reader that `build_profile`, `title=` or `published?` goes by.
      def self.base_of(name) = name.sub(/\A(?:build|create|reload|reset)_/, "").sub(/[=?!]\z/, "")

      # The source without the method `name`, and that method.
      def self.take(src, name)
        lines = src.lines
        at = lines.index { |line| line.start_with?("  def ") && defines?(line, name) }
        if at.nil?
          return [src, ""] unless name.end_with?("=")

          column = name.delete_suffix("=")
          plain = lines.index { |line| line.start_with?("  attr_writer ") && line.match?(/:#{column}\b/) }
          return [src, ""] if plain.nil?

          kept = lines[plain].to_s.strip.delete_prefix("attr_writer ").split(", ") - [":#{column}"]
          lines[plain] = kept.empty? ? "" : "  attr_writer #{kept.join(", ")}\n"
          return [lines.join, "  def #{name}(value)\n    write_attribute(:#{column}, value)\n  end\n\n"]
        end
        last = at
        last += 1 until lines[last] == "  end\n" || one_line?(lines[at].to_s)
        method = lines[at..last].to_a.join
        last += 1 if lines[last + 1] == "\n"
        [(lines[0, at].to_a + lines[last + 1, lines.size].to_a).join, "#{method}\n"]
      end

      def self.defines?(line, name)
        rest = line.delete_prefix("  def ")
        return false unless rest.start_with?(name)

        after = rest[name.size, rest.size].to_s
        after == "\n" || after.start_with?("(") || after.start_with?(" = ")
      end

      def self.one_line?(line) = line.match?(/\A  def [^\s(]+(?:\(.*?\))? = /)

      # assign_attributes with the writers of the model file, which may
      # call write_attribute themselves.
      def self.assign_method(validated, writers)
        src = +"  def assign_attributes(attrs)\n"
        src << "    Cybertrain::PermittedParams.assignable(attrs).each do |key, value|\n"
        src << "      name = key.to_s.to_sym\n"
        src << "      case name\n"
        validated.source_table.columns.each do |c|
          writer = ModelNaming.reader_name(c.name)
          next unless writers.include?(writer)

          src << "      when #{ModelsEmitter.attribute_keys(c.name)} then self.#{writer} = value\n"
        end
        src << "      else write_attribute(name, value)\n"
        src << "      end\n    end\n    self\n  end\n\n"
      end
    end
  end
end
