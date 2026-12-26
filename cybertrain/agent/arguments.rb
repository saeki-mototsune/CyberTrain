require "cybertrain/cast"
require "cybertrain/http/query"
require "cybertrain/agent/tool"
require "cybertrain/agent/result"

module Cybertrain
  module Agent
    # Checks what a program sends against the tool's Fields before the action
    # runs: a value of another type, a name the tool does not have and null
    # are refused, each with a message under the argument's name. A column
    # would take "abc" for 0, and permit drops a name in silence.
    #
    # Whether a value is there, and long enough, is left to the model, whose
    # messages are the application's own.
    #
    # The arguments come side by side ({.check_flat}: the path's, the
    # query's and the action's) or as the REST request's body
    # ({.check_body}: the action's, under the tool's key).
    # @api private
    module Arguments
      # The messages one answer carries at most: the names may be a client's
      # invention.
      MAX_PROBLEMS = 20

      INTEGER_MIN = -9_223_372_036_854_775_807
      INTEGER_MAX = 9_223_372_036_854_775_807

      # The characters of an unknown name that a message repeats.
      MAX_NAME = 64

      UNKNOWN = "is not an argument of this tool"
      MISSING = "is required"

      # @param tool [Tool]
      # @param members [Hash{String => Object}] parsed JSON
      # @return [Hash{String => Array<String>}] empty when all are fine
      def self.check_flat(tool, members)
        out = Result.no_errors
        fields = Cast.empty_hash
        members.each_key do |name|
          if tool.tool_path_names.include?(name)
            add_problem(out, name, path_problem(members[name]))
          elsif tool.tool_query_names.include?(name)
            add_problem(out, name, text_or_number_problem(members[name]))
          else
            fields[name] = members[name]
          end
        end
        tool.tool_path_names.each { |name| add_problem(out, name, MISSING) unless members.key?(name) }
        check_level(out, "", tool.tool_fields, fields)
        out
      end

      # @param tool [Tool]
      # @param members [Hash{String => Object}] the body, parsed
      # @return [Hash{String => Array<String>}] empty when all are fine
      def self.check_body(tool, members)
        out = Result.no_errors
        key = tool.tool_key
        if key.empty?
          check_level(out, "", tool.tool_fields, members)
          return out
        end

        members.each_key { |name| add_problem(out, short_name(name), UNKNOWN) unless name == key }
        if !members.key?(key)
          add_problem(out, key, MISSING)
        elsif object?(members[key])
          check_level(out, "", tool.tool_fields, Cast.hash(members[key]))
        else
          add_problem(out, key, "must be an object")
        end
        out
      end

      # The names in a query string, against what the tool's action reads.
      # @param tool [Tool]
      # @param query [String]
      # @return [Hash{String => Array<String>}]
      # @raise [QueryInvalid] when it cannot be decoded
      def self.check_query(tool, query)
        out = Result.no_errors
        Query.utf8!(query).split("&").each do |pair|
          next if pair.empty?

          name = Query.decode(pair.split("=", 2)[0].to_s)
          parts = Query.split_key(name)
          base = parts[0].to_s
          if !tool.tool_query_names.include?(base)
            add_problem(out, short_name(base), UNKNOWN)
          elsif parts.size > 1
            add_problem(out, base, "must be a string")
          end
        end
        out
      end

      # A checked body in the shape the action's params take: a list of
      # records is keyed by its indexes, as a form sends it, which `permit`
      # reads with one pair of brackets or two.
      # @param tool [Tool]
      # @param members [Hash{String => Object}]
      # @return [Hash{String => Object}]
      def self.action_body(tool, members)
        key = tool.tool_key
        return shaped(tool.tool_fields, members) if key.empty?

        out = Cast.empty_hash
        out[key] = shaped(tool.tool_fields, Cast.hash(members[key]))
        out
      end

      # The action's own arguments among those side by side, as the REST
      # request's body has them: under the tool's key.
      # @param tool [Tool]
      # @param members [Hash{String => Object}] checked by {.check_flat}
      # @return [Hash{String => Object}]
      def self.wrapped_body(tool, members)
        level = Cast.empty_hash
        members.each_key do |name|
          next if tool.tool_path_names.include?(name) || tool.tool_query_names.include?(name)

          level[name] = members[name]
        end
        return level if tool.tool_key.empty?

        out = Cast.empty_hash
        out[tool.tool_key] = level
        out
      end

      # Whether the action would find nothing under the tool's key, and raise
      # for it: no argument was sent, or only empty lists of records.
      # @param tool [Tool]
      # @param body [Hash{String => Object}]
      # @return [Boolean]
      def self.nothing_to_write?(tool, body)
        key = tool.tool_key
        !key.empty? && Cast.hash(action_body(tool, body)[key]).empty?
      end

      # The names of the arguments side by side that the tool has.
      # @param tool [Tool]
      # @param members [Hash{String => Object}]
      # @return [Array<String>]
      def self.flat_names(tool, members)
        names = Field.no_words
        tool.tool_path_names.each { |name| names << name }
        tool.tool_query_names.each { |name| names << name }
        tool.tool_fields.each { |field| names << field.field_name unless names.include?(field.field_name) }
        names.select { |name| members.key?(name) }
      end

      # The names of a body's arguments that the tool has: what the audit log
      # may keep, as a name a client made up could hold anything.
      # @param tool [Tool]
      # @param members [Hash{String => Object}]
      # @return [Array<String>]
      def self.body_names(tool, members)
        level = tool.tool_key.empty? ? members : Cast.hash(members[tool.tool_key])
        out = Field.no_words
        tool.tool_fields.each { |field| out << field.field_name if level.key?(field.field_name) }
        out
      end

      # @return [Array<String>] the names of a query string that the tool has
      def self.query_names(tool, query)
        out = Field.no_words
        tool.tool_query_names.each { |name| out << name unless Query.value_of(query, name).empty? }
        out
      end

      def self.shaped(fields, members)
        out = Cast.empty_hash
        fields.each do |field|
          name = field.field_name
          next unless members.key?(name)

          case field.field_shape
          when :object then out[name] = shaped(field.field_children, Cast.hash(members[name]))
          when :object_list
            rows = Cast.empty_hash
            items = Cast.array(members[name])
            # Params reads an empty Hash as one record without values.
            next if items.empty?

            i = 0
            while i < items.size
              rows[i.to_s] = shaped(field.field_children, Cast.hash(items[i]))
              i += 1
            end
            out[name] = rows
          else out[name] = members[name]
          end
        end
        out
      end

      # One level's members, `at` being where it stands ("", or "badge.").
      def self.check_level(out, at, fields, members)
        members.each_key do |name|
          index = field_index(fields, name)
          if index < 0
            add_problem(out, "#{at}#{short_name(name)}", UNKNOWN)
          else
            check_value(out, "#{at}#{name}", fields[index], members[name])
          end
        end
        nil
      end

      # A name a client made up may be as long as its request.
      def self.short_name(name)
        name.size > MAX_NAME ? "#{name[0, MAX_NAME]}..." : name
      end

      def self.field_index(fields, name)
        i = 0
        while i < fields.size
          return i if fields[i].field_name == name

          i += 1
        end
        -1
      end

      def self.check_value(out, where, field, value)
        return add_problem(out, where, null_problem(field)) if value.nil?

        case field.field_shape
        when :list
          return add_problem(out, where, "must be an array") unless array?(value)

          items = Cast.array(value)
          i = 0
          while i < items.size
            add_problem(out, "#{where}[#{i}]", scalar_problem(field, items[i]))
            i += 1
          end
        when :object
          check_object(out, where, field, value)
        when :object_list
          return add_problem(out, where, "must be an array") unless array?(value)

          items = Cast.array(value)
          i = 0
          while i < items.size
            check_object(out, "#{where}[#{i}]", field, items[i])
            i += 1
          end
        else add_problem(out, where, scalar_problem(field, value))
        end
        nil
      end

      def self.check_object(out, where, field, value)
        return add_problem(out, where, "must be an object") unless object?(value)

        members = Cast.hash(value)
        check_level(out, "#{where}.", field.field_children, members)
        field.field_children.each do |child|
          next unless child.field_needed

          # An id of 0 is none to the model.
          name = child.field_name
          sent = members[name]
          add_problem(out, "#{where}.#{name}", MISSING) if !members.key?(name) || sent == 0
        end
        nil
      end

      def self.null_problem(field)
        clears = field.field_shape == :scalar && (field.field_nullable || field.field_type == :string)
        clears ? "must not be null; an empty string clears it" : "must not be null"
      end

      # What is wrong with one value of the field's type, "" for nothing.
      def self.scalar_problem(field, value)
        type = field.field_type
        fits = false
        case value
        when String then return text_problem(field, value.to_s)
        when true, false then fits = type == :boolean
        when Integer
          fits = type == :integer || type == :number
          return "is out of range" if fits && (value > INTEGER_MAX || value < INTEGER_MIN)
        when Float
          fits = type == :number
          # 1e400 reads as Infinity, which JSON cannot write either.
          return "is out of range" if fits && !value.finite?
        end
        fits ? "" : expected(type)
      end

      def self.text_problem(field, text)
        return "" if text.empty? && field.field_nullable

        case field.field_type
        when :string, :json
          labels = field.field_enum
          labels.empty? || labels.include?(text) ? "" : "must be one of #{labels.join(", ")}"
        when :date then Cast.absent?(text) || Cast.malformed_date?(text) ? expected(:date) : ""
        when :datetime then Cast.absent?(text) || Cast.malformed_time?(text) ? expected(:datetime) : ""
        else expected(field.field_type)
        end
      end

      def self.expected(type)
        case type
        when :integer then "must be an integer"
        when :number then "must be a number"
        when :boolean then "must be true or false"
        when :date then "must be a date (YYYY-MM-DD)"
        when :datetime then "must be a date and time (YYYY-MM-DDTHH:MM:SSZ)"
        else "must be a string"
        end
      end

      # An argument of the path or the query: a string, and an id is often
      # given as a number.
      def self.text_or_number_problem(value)
        case value
        when String, Integer then ""
        else "must be a string"
        end
      end

      # A segment of the path cannot be empty.
      def self.path_problem(value)
        case value
        when String then value.to_s.empty? ? "must not be empty" : ""
        else text_or_number_problem(value)
        end
      end

      def self.object?(value)
        case value
        when Hash then true
        else false
        end
      end

      def self.array?(value)
        case value
        when Array then true
        else false
        end
      end

      def self.add_problem(out, name, text)
        return nil if text.empty? || (out.size >= MAX_PROBLEMS && !out.key?(name))

        list = out[name]
        if list.nil?
          out[name] = [text]
        elsif !list.include?(text)
          list << text
        end
        nil
      end
    end
  end
end
