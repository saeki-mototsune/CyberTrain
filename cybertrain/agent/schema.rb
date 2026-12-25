require "cybertrain/model"

module Cybertrain
  module Agent
    # The JSON Schemas of a tool's arguments (JSON Schema 2020-12, which MCP
    # and OpenAPI 3.1 read): the types from gen's Fields, the limits from the
    # models' own rules (Validator#add_schema_keywords).
    #
    # A schema tells a program what to send. What may be written is still the
    # action's permit, and what is valid the model's rules.
    # @api private
    module Schema
      CLEARS = "An empty string clears it.".freeze
      FOR_NEW = "Needed for a new record.".freeze
      MAY_BE_SET = "Needed for a new record, unless the application sets it.".freeze
      REPLACES = "Replaces the whole list.".freeze
      JSON_TEXT = "JSON as text.".freeze

      # A Hash of keywords, empty (seeded so that its values are typed:
      # spikes/NOTES.md rule 9).
      def self.empty_schema
        out = { "" => [nil, "", 0, 0.0, true][0] }
        out.delete("")
        out
      end

      # @param tool [Tool]
      # @return [Hash{String => Object}]
      def self.input_of(tool)
        properties = empty_schema
        required = Field.no_words
        tool.tool_path_names.each do |name|
          properties[name] = typed(:string)
          required << name
        end
        tool.tool_query_names.each { |name| properties[name] = typed(:string) }
        add_fields(properties, required, tool.tool_fields, tool.tool_models, context_of(tool))
        object_schema(properties, required)
      end

      # @param tool [Tool]
      # @return [Hash{String => Object}]
      def self.body_of(tool)
        properties = empty_schema
        required = Field.no_words
        add_fields(properties, required, tool.tool_fields, tool.tool_models, context_of(tool))
        inner = object_schema(properties, required)
        return inner if tool.tool_key == ""

        level = empty_schema
        level[tool.tool_key] = inner
        object_schema(level, [tool.tool_key])
      end

      def self.context_of(tool)
        tool.tool_kind == :create ? :create : :update
      end

      # context is the record's: :create, :update, or :any for one that a
      # nested level may add or change.
      def self.add_fields(properties, required, fields, models, context)
        names = Field.no_words
        fields.each { |field| names << field.field_name }
        # A before_validation callback may give a value to what was left out,
        # so nothing is required of a program that the model may do itself.
        filled = models.any? { |model| callback?(model, "before_validation") }
        saved = filled || models.any? { |model| callback?(model, "before_save") || callback?(model, "before_create") }
        fields.each do |field|
          notes = Field.no_words
          notes << JSON_TEXT if field.field_type == :json
          schema = value_schema(field, context)
          apply_rules(schema, notes, field, models, context, names, filled)
          missed = !filled && refused?(field, models, context, field.field_start)
          if field.field_not_null && context != :update
            missed ||= !saved
            notes << MAY_BE_SET unless missed
          end
          notes << FOR_NEW if missed && context == :any
          if context != :create && clearable?(field) && !refused?(field, models, context, nil)
            schema = clearing(schema, field)
            notes << CLEARS
          end
          # Only the ids of an association are a list of Integers.
          notes << REPLACES if context != :create && field.field_shape == :list && field.field_type == :integer
          schema["description"] = notes.join(" ") unless notes.empty?
          properties[field.field_name] = schema
          required << field.field_name if field.field_needed || (missed && context == :create)
        end
        nil
      end

      def self.callback?(model, kind)
        list = Model.callbacks_for(model, kind)
        !list.nil? && !list.empty?
      end

      # Whether an empty string makes the field NULL; a text without labels
      # just holds it.
      def self.clearable?(field)
        field.field_nullable && (field.field_type != :string || !field.field_enum.empty?)
      end

      # The schema with the empty string among what it takes. JSON text is a
      # string already.
      def self.clearing(schema, field)
        return schema if field.field_type == :json

        blank = empty_schema
        if field.field_type == :string
          labels = Field.no_words
          Cast.array(schema["enum"]).each { |label| labels << Cast.str(label) }
          labels << "" unless labels.include?("")
          schema["enum"] = [nil, "", 0, labels][3]
          return schema
        end
        blank["const"] = ""
        out = empty_schema
        out["anyOf"] = [nil, "", 0, [schema, blank]][3]
        out
      end

      # Whether a rule refuses every record of the context that holds
      # `value`.
      def self.refused?(field, models, context, value)
        return true if field.field_enum_checked && value.nil?

        models.any? do |model|
          Model.validators_for(model).any? do |rule|
            rule.attr.to_s == field.field_name && rule.refuses_value?(value, context)
          end
        end
      end

      # What the models' rules say of the field, into the schema and notes.
      def self.apply_rules(schema, notes, field, models, context, names, filled)
        type = field.field_shape == :scalar ? field.field_type : :none
        models.each do |model|
          Model.validators_for(model).each do |rule|
            next unless rule.attr.to_s == field.field_name

            rule.add_schema_keywords(schema, notes, type, context, names, filled)
          end
        end
        nil
      end

      def self.value_schema(field, context)
        case field.field_shape
        when :list
          out = array_schema(typed(field.field_type))
        when :object
          out = nested_schema(field, context)
        when :object_list
          out = array_schema(nested_schema(field, context))
        else
          out = typed(field.field_type)
          out["enum"] = field.field_enum unless field.field_enum.empty?
          out["minimum"] = 1 if field.field_needed
        end
        out
      end

      # The records under one that is created are new too; under one that is
      # updated they may be either, except the one whose id has to be sent.
      def self.nested_schema(field, context)
        properties = empty_schema
        required = Field.no_words
        inner = context == :create ? :create : :any
        inner = :update if field.field_children.any? { |child| child.field_needed }
        add_fields(properties, required, field.field_children, field.field_models, inner)
        object_schema(properties, required)
      end

      def self.typed(type)
        out = empty_schema
        case type
        when :date
          out["type"] = "string"
          out["format"] = "date"
        when :datetime
          out["type"] = "string"
          out["format"] = "date-time"
        when :json then out["type"] = "string"
        else out["type"] = type.to_s
        end
        out
      end

      def self.array_schema(items)
        out = empty_schema
        out["type"] = "array"
        out["items"] = items
        out
      end

      def self.object_schema(properties, required)
        out = empty_schema
        out["type"] = "object"
        out["properties"] = properties
        out["required"] = required unless required.empty?
        out["additionalProperties"] = false
        out
      end
    end
  end
end
