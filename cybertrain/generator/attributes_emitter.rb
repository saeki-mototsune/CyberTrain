require "cybertrain/generator/attributes_scan"

module Cybertrain
  module Gen
    # What gen writes for the attributes API (docs/design.md D154):
    # `attribute` declarations (a typed ivar with its default, reached by
    # read_attribute / write_attribute and its reader and writer),
    # `store_accessor` keys (a reader and writer over the json column's
    # Hash), and `normalizes` (a class method per attribute, applied by the
    # attribute's writer, by write_attribute, and by `where` / `find_by`
    # through the Relation's normalize_where_value__norm).
    module AttributesEmitter
      # The Cast method an `attribute`'s value goes through.
      def self.cast_of(type)
        case type
        when "integer" then "int_or_nil"
        when "float", "decimal" then "float_or_nil"
        when "boolean" then "bool_or_nil"
        when "date" then "date_or_nil"
        when "datetime" then "time_or_nil"
        else "str_or_nil"
        end
      end

      def self.normalized?(name, normalizes)
        normalizes.any? { |n| n.names.include?(name) }
      end

      def self.normalizer(model, name) = "#{model}.normalize_#{name}__norm"

      # A value written to `name`, cast, then normalized when it is.
      def self.assigned(model, name, cast_expr, normalizes)
        normalized?(name, normalizes) ? "#{normalizer(model, name)}(#{cast_expr})" : cast_expr
      end

      def self.ivars(attributes)
        src = +""
        attributes.each do |a|
          init = a.default == "" || a.default == "nil" ? "nil" : "Cybertrain::Cast.#{cast_of(a.type)}(#{a.default})"
          src << "    @#{a.name} = #{init}\n"
        end
        src
      end

      def self.read_arms(attributes, stores)
        src = +""
        attributes.each { |a| src << "    when :#{a.name} then @#{a.name}\n" }
        stores.each { |st| st.keys.each { |k| src << "    when :#{k} then self.#{k}\n" } }
        src
      end

      def self.write_arms(model, attributes, stores, normalizes)
        src = +""
        attributes.each do |a|
          value = assigned(model, a.name, "Cybertrain::Cast.#{cast_of(a.type)}(value)", normalizes)
          src << "    when :#{a.name} then @#{a.name} = #{value}\n"
        end
        stores.each { |st| st.keys.each { |k| src << "    when :#{k} then self.#{k} = value\n" } }
        src
      end

      # The names call_view_method answers (templates and forms read them).
      def self.view_names(attributes, stores)
        out = Array.new(0) { "" }
        attributes.each { |a| out << a.name }
        stores.each { |st| st.keys.each { |k| out << k } }
        out
      end

      # The columns whose writer is a `def`, left out of attr_writer: the
      # normalized ones, and the date and datetime ones, whose reader answers
      # the column's type whatever was assigned.
      def self.def_writer_columns(table, normalizes)
        table.columns.select { |c| c.type == :date || c.type == :datetime || normalized?(c.name, normalizes) }
             .map { |c| c.name }
      end

      # Their writers (NOTES rule 43 is about an attr_accessor beside a
      # `def x=`; enums write theirs the same way), so `user.email = x`
      # normalizes, and `event.held_on = Time.now` casts, as Rails' does.
      def self.column_writers(columns)
        columns.map do |name|
          writer = ModelNaming.reader_name(name)
          "  def #{writer}=(value)\n    write_attribute(:#{writer}, value)\n  end\n\n"
        end.join
      end

      def self.methods(model, table, attributes, stores, normalizes)
        return "" if attributes.empty? && stores.empty? && normalizes.empty?

        src = +"\n"
        attributes.each do |a|
          src << "  def #{a.name} = @#{a.name}\n\n"
          src << "  def #{a.name}=(value)\n    write_attribute(:#{a.name}, value)\n  end\n\n"
        end
        stores.each do |st|
          st.keys.each do |k|
            src << "  def #{k}\n"
            src << "    store = self.#{st.store}\n"
            src << "    store.nil? ? nil : store[\"#{k}\"]\n"
            src << "  end\n\n"
            # A new Hash, so the column reads as changed (dirty tracking
            # compares the objects).
            src << "  def #{k}=(value)\n"
            src << "    store = Cybertrain::Cast.empty_hash\n"
            src << "    old = self.#{st.store}\n"
            # Still unread after its reader: the stored text is no object,
            # and writing one key would replace all of it. The save is
            # refused instead (D188); assigning the column replaces it.
            pending = "#{ModelsEmitter.ivar_name(st.store)}.equal?(Cybertrain::Cast::JSON_PENDING)"
            src << "    return malformed_input__cast(\"#{st.store}\", true) if #{pending}\n"
            src << "\n"
            src << "    old.each { |key, v| store[key] = v } unless old.nil?\n"
            src << "    store[\"#{k}\"] = value\n"
            src << "    write_attribute(:#{st.store}, store)\n"
            src << "  end\n\n"
          end
        end
        normalizes.each do |n|
          n.names.each do |name|
            src << "  def self.normalize_#{name}__norm(#{n.param})\n"
            src << "    return #{n.param} if #{n.param}.nil?\n" unless n.apply_to_nil
            src << "    #{n.body}\n"
            src << "  end\n\n"
          end
        end
        src << normalize_value_for(model, table, attributes, normalizes) unless normalizes.empty?
        src = src[0, src.size - 1].to_s if src.end_with?("\n\n")
        src
      end

      # Rails' `Model.normalize_value_for(:email, value)`: the value cast
      # as the attribute's and normalized; other names as given.
      def self.normalize_value_for(model, table, attributes, normalizes)
        src = +"  def self.normalize_value_for(name, value)\n"
        src << "    case name.to_s\n"
        normalizes.each do |n|
          n.names.each do |name|
            cast = cast_name(table, attributes, name)
            src << "    when \"#{name}\" then #{normalizer(model, name)}(Cybertrain::Cast.#{cast}(value))\n"
          end
        end
        src << "    else value\n"
        src << "    end\n"
        src << "  end\n\n"
        src
      end

      def self.cast_name(table, attributes, name)
        attributes.each { |a| return cast_of(a.type) if a.name == name }
        column = table.columns.find { |c| c.name == name }
        ModelsEmitter.writer_cast_for(column)
      end

      # The Relation's hook: `where(email: " A@B ")` and find_by normalize
      # a scalar value as the writer does (Arrays and Ranges as given).
      def self.relation_hook(model, normalizes)
        return "" if normalizes.empty?

        "\n  def normalize_where_value__norm(name, value)\n" \
          "    case value\n" \
          "    when Array, Range then value\n" \
          "    else #{model}.normalize_value_for(name, value)\n" \
          "    end\n" \
          "  end\n"
      end
    end
  end
end
