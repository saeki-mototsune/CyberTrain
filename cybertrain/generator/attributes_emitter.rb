require "cybertrain/generator/attributes_scan"

module Cybertrain
  module Gen
    # What gen writes for the attributes API (docs/design.md D154):
    # `attribute` declarations (a typed ivar with its default, reached by
    # read_attribute / write_attribute and its reader and writer),
    # `store_accessor` keys (a reader and writer over the json column's
    # Hash), `normalizes` (a class method per attribute, applied by the
    # attribute's writer, by write_attribute, and by `where` / `find_by`
    # through the Relation's normalize_where_value__norm), `alias_attribute`
    # (the attribute's methods under the other name, and the name's column for
    # the Relation) and `attr_readonly` (a check in the writers).
    module AttributesEmitter
      # `expr` as an `attribute` of the type holds it.
      def self.cast_expr(type, expr)
        case type
        when "integer" then "Cybertrain::Cast.int_or_nil(#{expr})"
        when "float", "decimal" then "Cybertrain::Cast.float_or_nil(#{expr})"
        when "boolean" then "Cybertrain::Cast.bool_or_nil(#{expr})"
        when "date" then "Cybertrain::Cast.date_or_nil(#{expr})"
        when "datetime" then "Cybertrain::Cast.time_or_nil(#{expr})"
        when "value" then expr
        else "Cybertrain::Cast.str_or_nil(#{expr})"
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

      def self.ivars(model, attributes, normalizes)
        src = +""
        attributes.each do |a|
          init = "nil"
          unless a.default == "" || a.default == "nil"
            # Rails normalizes a default as it does a value given.
            init = assigned(model, a.name, cast_expr(a.type, default_expr(model, a)), normalizes)
          end
          src << "    @#{a.name} = #{init}\n"
        end
        src
      end

      # `reload` gives an attribute without a column its default back. `above`:
      # whether a class above has some.
      def self.reset_method(model, attributes, normalizes, above)
        return "" if attributes.empty?

        src = +"  def reset_attributes__attribute\n"
        src << "    super\n" if above
        src << ivars(model, attributes, normalizes) << "    nil\n  end\n\n"
      end

      # A copy's (`dup`) own String for each attribute that holds one.
      def self.own_strings(attributes)
        src = +""
        attributes.each do |a|
          src << ModelsEmitter.own_string("@#{a.name}", true) if a.type == "string"
        end
        src
      end

      # What an STI subclass's attributes add to start_copy__record.
      def self.sti_start_copy(attributes)
        own = own_strings(attributes)
        return "" if own == ""

        "\n  def start_copy__record\n    super\n#{own}    nil\n  end\n"
      end

      # What the default of an `attribute` is: the literal, or the lambda's
      # class method.
      def self.default_expr(model, attribute)
        attribute.default_asked? ? "#{model}.#{attribute.name}__attribute_default" : attribute.default
      end

      # The class methods of the lambdas of `default:`, with the class as
      # `self` as in Rails.
      def self.default_methods(lines)
        src = +""
        (lines.attribute_decls + lines.column_defaults).each do |a|
          next unless a.default_asked?

          src << "  def self.#{a.name}__attribute_default\n    #{a.default_text}\n  end\n\n"
        end
        src
      end

      # The defaults of columns, which a new record gets over the table's: a
      # change, as in Rails, so assigned after the snapshots. `above`: whether
      # a class above has some.
      def self.column_defaults(model, lines, above)
        return "" if lines.column_defaults.empty?

        src = +"  def assign_defaults__attribute\n"
        src << "    super\n" if above
        lines.column_defaults.each { |a| src << "    write_attribute(:#{a.name}, #{default_expr(model, a)})\n" }
        src << "    nil\n  end\n\n"
        src
      end

      DEFAULTS_LINE = "    assign_defaults__attribute unless attrs.equal?(Cybertrain::Model::NO_ATTRIBUTES)\n"

      def self.read_arms(lines)
        src = +""
        lines.attribute_decls.each { |a| src << "    when :#{a.name} then @#{a.name}\n" }
        lines.store_accessors.each { |st| st.store_methods.each { |k| src << "    when :#{k} then self.#{k}\n" } }
        # Not the method, which a model may write over.
        lines.attribute_aliases.each do |a|
          src << "    when :#{a.alias_name} then read_attribute(:#{a.alias_target})\n"
        end
        src
      end

      # `numbers`: the attributes whose assigned values are kept (Model#number_input__cast).
      def self.write_arms(model, lines, numbers = Array.new(0) { "" })
        src = +""
        lines.attribute_decls.each do |a|
          value = assigned(model, a.name, cast_expr(a.type, "value"), lines.normalizes)
          if numbers.include?(a.name) && NUMBER_TYPES.any? { |t| t.to_s == a.type }
            src << "    when :#{a.name}\n"
            src << readonly_check(a.name) if lines.readonly_names.include?(a.name)
            src << "      @#{a.name} = #{value}\n#{number_input(a.name, "@#{a.name}")}"
          else
            src << readonly_arm(lines, a.name, "@#{a.name} = #{value}")
          end
        end
        lines.store_accessors.each do |st|
          st.store_methods.each { |k| src << "    when :#{k} then self.#{k} = value\n" }
        end
        lines.attribute_aliases.each do |a|
          src << "    when :#{a.alias_name} then write_attribute(:#{a.alias_target}, value)\n"
        end
        src
      end

      NUMBER_TYPES = [:integer, :float, :decimal].freeze

      # The line of write_attribute that keeps what a number was assigned as.
      def self.number_input(name, ivar, scale = -1)
        "      number_input__cast(:#{name}, value, #{ivar}#{scale < 0 ? "" : ", #{scale}"})\n"
      end

      # Whether write_attribute keeps what the column was assigned as.
      def self.number_kept?(column, numbers) = numbers.include?(column.name) && NUMBER_TYPES.include?(column.type)

      # `when :name then ...`, after the check of an attr_readonly name.
      def self.readonly_arm(lines, name, code)
        return "    when :#{name} then #{code}\n" unless lines.readonly_names.include?(name)

        "    when :#{name}\n#{readonly_check(name)}      #{code}\n"
      end

      def self.readonly_check(name) = "      check_readonly__attribute(\"#{name}\")\n"

      # The columns whose writer is a `def`, left out of attr_writer: the
      # normalized ones, the attr_readonly ones, and the date and datetime
      # ones, whose reader answers the column's type whatever was assigned.
      def self.def_writer_columns(table, lines)
        table.columns.select do |c|
          c.type == :date || c.type == :datetime || normalized?(c.name, lines.normalizes) ||
            lines.readonly_names.include?(c.name)
        end.map { |c| c.name }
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

      # `above`: the lines of the classes above an STI subclass.
      def self.methods(model, table, lines, above = AttributesScan::AttributeLines.new, parent = "")
        return "" if lines.declares_nothing?

        attributes = lines.attribute_decls
        normalizes = lines.normalizes
        src = +"\n"
        src << default_methods(lines)
        src << column_defaults(model, lines, !above.column_defaults.empty?)
        src << reset_method(model, attributes, normalizes, !above.attribute_decls.empty?)
        attributes.each do |a|
          src << "  def #{a.name} = @#{a.name}\n\n"
          src << "  def #{a.name}=(value)\n    write_attribute(:#{a.name}, value)\n  end\n\n"
        end
        lines.store_accessors.each do |st|
          st.keys.each_with_index do |k, n|
            name = st.store_methods[n]
            src << "  def #{name}\n"
            src << "    store = self.#{st.store}\n"
            src << "    store.nil? ? nil : store[\"#{k}\"]\n"
            src << "  end\n\n"
            # A new Hash, so the column reads as changed (dirty tracking
            # compares the objects).
            src << "  def #{name}=(value)\n"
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
        unless normalizes.empty?
          rest = above.normalizes.empty? ? "value" : "#{parent}.normalize_value_for(name, value)"
          src << normalize_value_for(model, table, attributes + above.attribute_decls, normalizes, rest)
        end
        src = src[0, src.size - 1].to_s if src.end_with?("\n\n")
        src
      end

      # Rails' `Model.normalize_value_for(:email, value)`: the value cast
      # as the attribute's and normalized; other names as given.
      def self.normalize_value_for(model, table, attributes, normalizes, rest)
        src = +"  def self.normalize_value_for(name, value)\n"
        src << "    case name.to_s\n"
        normalizes.each do |n|
          n.names.each do |name|
            src << "    when \"#{name}\" then #{normalizer(model, name)}(#{cast_name(table, attributes, name)})\n"
          end
        end
        src << "    else #{rest}\n"
        src << "    end\n"
        src << "  end\n\n"
        src
      end

      def self.cast_name(table, attributes, name)
        attributes.each { |a| return cast_expr(a.type, "value") if a.name == name }
        column = table.columns.find { |c| c.name == name }
        ModelsEmitter.writer_expression(column, "value")
      end

      # The Relation's hooks: a query's values (`where(email: " A@B ")`) and
      # update_all's are normalized as the writer does, and a query takes an
      # alias for its column.
      def self.relation_hook(model, normalizes, aliases, key = "id")
        src = +""
        unless normalizes.empty?
          src << "\n  def normalizes_values__norm? = true\n" \
                 "  def normalize_where_value__norm(name, value) = #{model}.normalize_value_for(name, value)\n"
        end
        columns = aliases
        return src if columns.empty? && key == "id"

        src << "\n  def column_name__alias(name)\n    case name\n"
        src << "    when \"id\" then \"#{key}\"\n" unless key == "id"
        columns.each do |a|
          src << "    when \"#{a.alias_name}\" then \"#{a.alias_target == "id" ? key : a.alias_target}\"\n"
        end
        src << "    else name\n    end\n  end\n"
        src
      end

      # The methods an alias has: the attribute's reader, writer, predicate and
      # dirty methods under its name (Rails defines them so, and each reads
      # the attribute, not a method the model writes over it).
      def self.alias_methods(model, table, enums, lines, above, taken, numbers)
        src = +""
        return src if lines.attribute_aliases.empty?

        lines.attribute_aliases.each do |a|
          column = DirtyEmitter.dirty_columns(table).find { |c| c.name == a.alias_target }
          if column.nil?
            type = "value"
            (lines.attribute_decls + above.attribute_decls).each { |d| type = d.type if d.name == a.alias_target }
            column = Cybertrain::Schema::Column.new(a.alias_target, type.to_sym, true, nil, 0)
            src << "\n  def #{a.alias_name} = @#{a.alias_target}\n"
            src << alias_writer(a)
            src << "  def #{a.alias_name}? = #{ModelsEmitter.predicate_of(column, a.alias_name, false)}\n"
            next
          end
          enum = ModelsEmitter.enum_named(enums, column.name)
          src << "\n"
          if !enum.nil? || column.type == :json || column.name == "id"
            src << "  def #{a.alias_name} = #{ModelNaming.reader_name(column.name)}\n"
          else
            src << ModelsEmitter.column_reader(column).sub("def #{ModelNaming.reader_name(column.name)}\n",
                                                           "def #{a.alias_name}\n").chomp
          end
          src << alias_writer(a)
          unless taken.include?("#{a.alias_name}?") || column.type == :binary
            src << "  def #{a.alias_name}? = #{ModelsEmitter.predicate_of(column, a.alias_name, !enum.nil?)}\n"
          end
          src << "\n"
          src << DirtyEmitter.column_methods(model, column, enums, taken, numbers, a.alias_name).chomp
        end
        src << "\n" << alias_columns(lines)
        src
      end

      def self.alias_writer(a)
        "\n  def #{a.alias_name}=(value)\n    write_attribute(:#{a.alias_target}, value)\n  end\n\n"
      end

      # The column a key of a record loaded with `select` stands for
      # (Model#attribute_column_of).
      def self.alias_columns(lines)
        src = +"  def attribute_column_of(key)\n    case Cybertrain::Key.string_of(key)\n"
        lines.attribute_aliases.each { |a| src << "    when \"#{a.alias_name}\" then \"#{a.alias_target}\"\n" }
        src << "    else super\n    end\n  end\n"
        src
      end

      # What an STI subclass's class has for the attributes API lines of its
      # own file, beside its methods: the arms of read_attribute, and those of
      # write_attribute, which hand a column's value on to the class above.
      def self.sti_read(lines)
        arms = read_arms(lines)
        return "" if arms == ""

        "\n  def read_attribute(name)\n    case name\n#{arms}    else super(name)\n    end\n  end\n"
      end

      def self.sti_write_arms(model, table, lines, numbers)
        src = +write_arms(model, lines, numbers)
        def_writer_columns(table, lines).each do |name|
          next unless normalized?(name, lines.normalizes) || lines.readonly_names.include?(name)

          column = table.columns.find { |c| c.name == name }
          value = assigned(model, name, "value", lines.normalizes)
          if value != "value"
            value = assigned(model, name, ModelsEmitter.writer_expression(column, "value"), lines.normalizes)
          end
          src << readonly_arm(lines, name, "super(name, #{value})")
        end
        src
      end

      # The writers of the columns such a subclass normalizes or keeps.
      def self.sti_writers(table, enums, lines)
        own = def_writer_columns(table, lines).select do |name|
          normalized?(name, lines.normalizes) || lines.readonly_names.include?(name)
        end
        plain = own.select { |name| ModelsEmitter.enum_named(enums, name).nil? }
        src = +(plain.empty? ? "" : "\n#{column_writers(plain).chomp}")
        own.each do |name|
          next if plain.include?(name)

          src << "\n  def #{name}__enum_assign(value)\n#{readonly_check(name).delete_prefix("  ")}    super(value)\n  end\n"
        end
        src
      end
    end
  end
end
