module Cybertrain
  module Agent
    # One argument of a tool: a name the action permits, with what gen knows
    # of its column. gen/agent.rb makes them; the model's rules are added
    # when the schema is built (Agent::Schema).
    #
    # The readers of this class and of Tool carry a prefix because a method
    # name has one return type across a program (spikes/NOTES.md rules 10 and
    # 34), and an application's columns may be called name, kind, key or
    # description.
    # @api private
    class Field
      # @return [String] the name the action permits ("title",
      #   "comments_attributes")
      attr_reader :field_name

      # What a value, or each item of a list, is.
      # @return [Symbol] :string, :integer, :number, :boolean, :date,
      #   :datetime or :json (JSON as text); :string for a nested record or
      #   records
      attr_reader :field_type

      # @return [Boolean] whether the column takes NULL, so that an empty
      #   String clears it
      attr_reader :field_nullable

      # @return [Array<String>] an enum column's labels; empty for another
      attr_reader :field_enum

      # @return [Symbol] :scalar, :list (an Array of values), :object (one
      #   nested record) or :object_list (an Array of them)
      attr_reader :field_shape

      # @return [Array<Field>] a nested record's arguments
      attr_reader :field_children

      # @return [Array<String>] the classes whose rules a nested record
      #   follows, the table's model first; empty when gen found none
      attr_reader :field_models

      # What a new record holds before anything is assigned: a rule that
      # refuses it makes the argument required.
      # @return [Object] nil, a String, a number or a Boolean; :given for a
      #   value gen does not know, which no rule is held against
      attr_reader :field_start

      # @return [Boolean] whether the enum's `validate:` refuses a record
      #   without a label
      attr_reader :field_enum_checked

      # @return [Boolean] whether a new record holds nil where the table takes
      #   no NULL and no rule says so: without a value the save would raise
      attr_reader :field_not_null

      # @return [Boolean] whether the argument has to be sent whatever the
      #   models' rules say: the id of the one nested record, without which
      #   the update would replace it
      attr_reader :field_needed

      def initialize(name, type, nullable, start, enum, enum_checked, not_null, needed, shape, models, children)
        @field_name = name
        @field_type = type
        @field_nullable = nullable
        @field_start = start
        @field_enum = enum
        @field_enum_checked = enum_checked
        @field_not_null = not_null
        @field_needed = needed
        @field_shape = shape
        @field_models = models
        @field_children = children
      end

      # The typed empty Arrays the constructor takes.
      def self.no_fields
        Array.new(0) { Field.new("", :string, false, nil, [""], false, false, false, :scalar, [""], []) }
      end

      def self.no_words
        Array.new(0) { "" }
      end

      def self.scalar_field(name, type, nullable, start, enum = Field.no_words, enum_checked = false)
        Field.new(name, type, nullable, start, enum, enum_checked, false, false, :scalar, Field.no_words,
                  Field.no_fields)
      end

      # A NOT NULL column that is nil in a new record (field_not_null).
      def self.not_null_field(name, type)
        Field.new(name, type, false, nil, Field.no_words, false, true, false, :scalar, Field.no_words, Field.no_fields)
      end

      # The id a nested record's arguments have to hold.
      def self.needed_id
        Field.new("id", :integer, false, nil, Field.no_words, false, false, true, :scalar, Field.no_words,
                  Field.no_fields)
      end

      def self.list_field(name, type)
        Field.new(name, type, false, nil, Field.no_words, false, false, false, :list, Field.no_words, Field.no_fields)
      end

      def self.nested_field(name, shape, models, children)
        Field.new(name, :string, false, nil, Field.no_words, false, false, false, shape, models, children)
      end
    end

    # One action a program may call: an opted-in route with what its action
    # permits.
    # @api private
    class Tool
      # @return [String] "articles_create"
      attr_reader :tool_name

      # @return [Symbol] :list, :get, :create, :update or :delete
      attr_reader :tool_kind

      # @return [String] "GET", "POST", "PATCH" or "DELETE"
      attr_reader :tool_verb

      # @return [String] the route's pattern ("/articles/:id")
      attr_reader :tool_pattern

      # @return [Array<String>] the names of the pattern's segments ("id")
      attr_reader :tool_path_names

      # @return [String] the level the action's permit is under ("article"
      #   for `params.require(:article)`), "" for none
      attr_reader :tool_key

      # The singular of what the tool works on: the key, or the controller's
      # name when there is none. The controller's instance variable of this
      # name holds the record.
      # @return [String]
      attr_reader :tool_record_name

      # @return [Array<String>] the classes whose rules the record follows,
      #   the table's model first; empty when gen found none
      attr_reader :tool_models

      # @return [Array<Field>]
      attr_reader :tool_fields

      # @return [Array<String>] what a list's action reads from the query
      attr_reader :tool_query_names

      # @return [String]
      attr_reader :tool_description

      def initialize(name, kind, verb, pattern, key, record_name, models, fields, query_names, description)
        @tool_name = name
        @tool_kind = kind
        @tool_verb = verb
        @tool_pattern = pattern
        @tool_key = key
        @tool_record_name = record_name
        @tool_models = models
        @tool_fields = fields
        @tool_query_names = query_names
        @tool_description = description
        @tool_path_names = Field.no_words
        pattern.split("/").each do |segment|
          next unless segment.start_with?(":") || segment.start_with?("*")

          @tool_path_names << segment[1, segment.size - 1].to_s
        end
        @input_schema = Schema.empty_schema
        @body_schema = Schema.empty_schema
      end

      # @return [String] the record's class ("Article"), "" when gen found
      #   none
      def tool_model
        @tool_models.empty? ? "" : @tool_models.last.to_s
      end

      # Whether the tool sends a body.
      # @return [Boolean]
      def tool_body?
        @tool_kind == :create || @tool_kind == :update
      end

      # The JSON Schema of the arguments, side by side: the path's, then the
      # action's own. It is built on the first call: the models' rules are
      # there once the application has loaded.
      # @return [Hash{String => Object}]
      def tool_input_schema
        @input_schema = Schema.input_of(self) if @input_schema.empty?
        @input_schema
      end

      # The JSON Schema of the REST request's body, the arguments under the
      # tool's key as the action reads them; empty for a tool without a body.
      # @return [Hash{String => Object}]
      def tool_body_schema
        @body_schema = Schema.body_of(self) if @body_schema.empty? && tool_body?
        @body_schema
      end
    end
  end
end
