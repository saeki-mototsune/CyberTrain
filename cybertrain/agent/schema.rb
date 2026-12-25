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
        fields.each do |field|
          notes = Field.no_words
          schema = value_schema(field, context)
          needed = apply_rules(schema, notes, field, models, context)
          notes << CLEARS if context != :create && !needed && clearing_unsaid?(field)
          schema["description"] = notes.join(" ") unless notes.empty?
          properties[field.field_name] = schema
          required << field.field_name if needed && context == :create && !field.field_defaulted
        end
        nil
      end

      # Whether "" clears the field and its type does not say so.
      def self.clearing_unsaid?(field)
        return false unless field.field_nullable

        field.field_type != :string || !field.field_enum.empty?
      end

      # The rules the models have for the field; whether one of them refuses
      # a record without a value.
      def self.apply_rules(schema, notes, field, models, context)
        type = field.field_shape == :scalar ? field.field_type : :none
        needed = false
        models.each do |model|
          Model.validators_for(model).each do |rule|
            next unless rule.attr.to_s == field.field_name

            needed = true if rule.add_schema_keywords(schema, notes, type, context)
          end
        end
        needed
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
        end
        out
      end

      # The records under one that is created are new too; under one that is
      # updated they may be either.
      def self.nested_schema(field, context)
        properties = empty_schema
        required = Field.no_words
        inner = context == :create ? :create : :any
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
