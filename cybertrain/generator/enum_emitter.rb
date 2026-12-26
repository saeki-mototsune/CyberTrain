require "cybertrain/generator/inflector"
require "cybertrain/generator/enum_scan"
require "cybertrain/generator/model_naming"

module Cybertrain
  module Gen
    # The code gen/models/<model>.rb carries for the model's `enum` lines
    # (docs/design.md D136), for ModelsEmitter. The attribute's ivar keeps
    # the stored value (an Integer or a String, nil for NULL: always the
    # `_or_nil` cast, since a blank label assigns nil), so load_row and
    # to_row do not change; the reader answers the label; the writer is a
    # `def name=` that maps a label to its value through
    # `Model.<name>__enum_value`; `@<name>__invalid` holds a value
    # `validate:` kept (nil otherwise). Every helper is named
    # `<name>__enum_<what>`, a name no column or method of the application
    # takes (a column name holds no `__`... and if one did, the scan of its
    # labels would still not reach these).
    module EnumEmitter
      # The column `name` of table, or nil.
      def self.enum_column_of(table, name)
        table.columns.each { |c| return c if c.name == name }
        nil
      end

      def self.enum_ivar(e) = ModelNaming.ivar_name(e.enum_attr)
      def self.enum_invalid_ivar(e) = ModelNaming.ivar_name(e.enum_attr) + "__invalid"
      def self.enum_cast(e) = e.enum_kind == :integer ? "int_or_nil" : "str_or_nil"

      # What `initialize` assigns the ivar: the default label's value, else
      # the column's own initial value (ModelsEmitter.initial_value) through
      # the `_or_nil` cast.
      def self.enum_initial(e, column_initial)
        return "Cybertrain::Cast.#{enum_cast(e)}(#{e.enum_value_of(e.enum_default)})" unless e.enum_default == ""

        "Cybertrain::Cast.#{enum_cast(e)}(#{column_initial})"
      end

      # The Relation's hooks (Relation#enum_column?, #enum_stored,
      # #enum_cell) and each label's scopes (`member`, `not_member`).
      def self.enum_relation_methods(model, enums)
        return "" if enums.empty?

        src = +"\n"
        names = enums.map { |e| "\"#{e.enum_attr}\"" }.join(", ")
        src << "  def enum_column?(name)\n"
        src << "    case name\n"
        src << "    when #{names} then true\n"
        src << "    else false\n"
        src << "    end\n"
        src << "  end\n"
        src << "\n"
        src << "  def enum_stored(name, value)\n"
        src << "    case name\n"
        enums.each { |e| src << "    when \"#{e.enum_attr}\" then #{model}.#{e.enum_attr}__enum_stored(value)\n" }
        src << "    else value\n"
        src << "    end\n"
        src << "  end\n"
        src << "\n"
        src << "  def enum_cell(name, cell)\n"
        src << "    case name\n"
        enums.each do |e|
          src << "    when \"#{e.enum_attr}\" then #{model}.#{e.enum_attr}__enum_name(Cybertrain::Cast.#{enum_cast(e)}(cell))\n"
        end
        src << "    else cell\n"
        src << "    end\n"
        src << "  end\n"
        enums.each do |e|
          next unless e.enum_scopes

          src << "\n" unless e.enum_labels.empty?
          e.enum_labels.each_with_index do |label, k|
            base = e.enum_method_base(label)
            src << "  def #{base} = where(#{e.enum_attr}: #{e.enum_values[k]})\n"
            src << "  def not_#{base} = where.not(#{e.enum_attr}: #{e.enum_values[k]})\n"
          end
        end
        src
      end

      # The class side: `Model.roles`, the scopes' delegations, and the
      # two maps (`role__enum_value`: a label, a Symbol or String, or a
      # stored value -> the stored value, nil for anything else;
      # `role__enum_name`: a stored value -> its label, nil for nil or an
      # unknown one).
      def self.enum_class_methods(model, enums)
        return "" if enums.empty?

        src = +""
        enums.each do |e|
          src << "\n"
          pairs = Array.new(0) { "" }
          e.enum_labels.each_with_index { |label, k| pairs << "#{EnumScan.enum_ruby_string(label)} => #{e.enum_values[k]}" }
          src << "  def self.#{Inflector.pluralize(e.enum_attr)} = { #{pairs.join(", ")} }\n"
          if e.enum_scopes
            e.enum_labels.each do |label|
              base = e.enum_method_base(label)
              src << "  def self.#{base} = all.#{base}\n"
              src << "  def self.not_#{base} = all.not_#{base}\n"
            end
          end
          src << "\n"
          src << "  def self.#{e.enum_attr}__enum_value(value)\n"
          src << "    return nil if value.nil?\n"
          if e.enum_kind == :integer
            checks = e.enum_values.map { |v| "value == #{v}" }.join(" || ")
            src << "    if value.is_a?(Integer)\n"
            src << "      return value if #{checks}\n"
            src << "\n"
            src << "      return nil\n"
            src << "    end\n"
          end
          src << "    case value.to_s\n"
          e.enum_labels.each_with_index { |label, k| src << "    when #{EnumScan.enum_ruby_string(label)} then #{e.enum_values[k]}\n" }
          if e.enum_kind == :string
            e.enum_values.each do |v|
              next if e.enum_labels.include?(v[1, v.size - 2])

              src << "    when #{v} then #{v}\n"
            end
          end
          src << "    else nil\n"
          src << "    end\n"
          src << "  end\n"
          src << "\n"
          # where, where.not, update_all and the bulk writes: nil stays
          # nil (IS NULL), anything that is not a label or stored value
          # raises, as the writer does.
          src << "  def self.#{e.enum_attr}__enum_stored(value)\n"
          src << "    return nil if value.nil?\n"
          src << "\n"
          src << "    stored = #{model}.#{e.enum_attr}__enum_value(value)\n"
          src << "    raise ArgumentError, \"'\#{value}' is not a valid #{e.enum_attr}\" if stored.nil?\n"
          src << "\n"
          src << "    stored\n"
          src << "  end\n"
          src << "\n"
          src << "  def self.#{e.enum_attr}__enum_name(stored)\n"
          src << "    case stored\n"
          e.enum_labels.each_with_index { |label, k| src << "    when #{e.enum_values[k]} then #{EnumScan.enum_ruby_string(label)}\n" }
          src << "    else nil\n"
          src << "    end\n"
          src << "  end\n"
        end
        src
      end

      # The bulk writes' rows with each enum attribute's label mapped to
      # its value (`enum_row`), for insert_all, upsert_all and upsert.
      def self.enum_bulk_methods(model, enums)
        return "" if enums.empty?

        src = +""
        src << "  def self.enum_rows(rows)\n"
        src << "    out = [Cybertrain::Model.bulk_empty_row]\n"
        src << "    out.clear\n"
        src << "    Cybertrain::Model.bulk_given(rows).each { |row| out << #{model}.enum_row(row) }\n"
        src << "    out\n"
        src << "  end\n"
        src << "\n"
        src << "  def self.enum_row(row)\n"
        src << "    out = Cybertrain::Model.bulk_empty_row\n"
        src << "    Cybertrain::PermittedParams.assignable(row).each do |key, value|\n"
        src << "      name = key.to_s\n"
        src << "      out[name] = case name\n"
        enums.each { |e| src << "                  when \"#{e.enum_attr}\" then #{model}.#{e.enum_attr}__enum_stored(value)\n" }
        src << "                  else value\n"
        src << "                  end\n"
        src << "    end\n"
        src << "    out\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # The instance side of one enum: the reader (the label, or the value
      # validate: kept), the writer, `<name>_before_type_cast`, the assign
      # step write_attribute calls, and each label's `x?` and `x!`.
      def self.enum_instance_source(model, e)
        ivar = enum_ivar(e)
        bad = enum_invalid_ivar(e)
        src = +""
        src << "  def #{e.enum_attr}\n"
        src << "    require_attribute!(\"#{e.enum_attr}\")\n"
        src << "    invalid = #{bad}\n"
        src << "    return invalid unless invalid.nil?\n"
        src << "\n"
        src << "    #{model}.#{e.enum_attr}__enum_name(#{ivar})\n"
        src << "  end\n"
        src << "\n"
        src << "  def #{e.enum_attr}=(value)\n"
        src << "    #{e.enum_attr}__enum_assign(value)\n"
        src << "  end\n"
        src << "\n"
        src << "  def #{e.enum_attr}_before_type_cast\n"
        src << "    require_attribute!(\"#{e.enum_attr}\")\n"
        src << "    #{ivar}\n"
        src << "  end\n"
        src << "\n"
        # A blank value (nil, false, "" or only spaces) is nil, as Rails'
        # EnumType#cast (`value.blank?`).
        src << "  def #{e.enum_attr}__enum_assign(value)\n"
        src << "    attribute_written!(:#{e.enum_attr})\n"
        src << "    #{bad} = nil\n"
        src << "    if value.nil? || value == false || value.to_s.strip.empty?\n"
        src << "      #{ivar} = nil\n"
        src << "      return nil\n"
        src << "    end\n"
        src << "\n"
        src << "    stored = #{model}.#{e.enum_attr}__enum_value(value)\n"
        src << "    if stored.nil?\n"
        if e.enum_validate
          src << "      #{bad} = value.to_s\n"
          src << "      return nil\n"
        else
          src << "      message = \"'\#{value}' is not a valid #{e.enum_attr}\"\n"
          src << "      raise ArgumentError, message\n"
        end
        src << "    end\n"
        src << "\n"
        src << "    #{ivar} = stored\n"
        src << "    nil\n"
        src << "  end\n"
        if e.enum_instance_methods
          e.enum_labels.each_with_index do |label, k|
            base = e.enum_method_base(label)
            src << "\n"
            src << "  def #{base}? = #{e.enum_attr}_before_type_cast == #{e.enum_values[k]} && #{bad}.nil?\n"
            src << "\n"
            src << "  def #{base}!\n"
            src << "    #{e.enum_attr}__enum_assign(#{e.enum_values[k]})\n"
            src << "    save!\n"
            src << "  end\n"
          end
        end
        src << "\n"
        src
      end

      # `validate:` (Rails' inclusion validation): a kept value that is no
      # label, or nil unless allow_nil, adds "is not included in the
      # list". Called from run_custom_validations.
      def self.enum_validation_method(model, e)
        record = Inflector.underscore(model)
        src = +""
        src << "  def #{e.enum_attr}__enum_validate\n"
        src << "    included = #{enum_invalid_ivar(e)}.nil?\n"
        src << "    included = false if #{enum_ivar(e)}.nil? && included\n" unless e.enum_allow_nil
        src << "    errors.add(:#{e.enum_attr}, I18n.error_message(\"#{record}\", :#{e.enum_attr}, :inclusion)) unless included\n"
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # The predicates templates may call (call_view_method), each label's
      # `x?` when instance_methods.
      def self.enum_view_methods(enums)
        out = Array.new(0) { "" }
        enums.each do |e|
          next unless e.enum_instance_methods

          e.enum_labels.each { |label| out << e.enum_method_base(label) + "?" }
        end
        out
      end
    end
  end
end
