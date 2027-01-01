require "json"
require "cybertrain/cast"

module Cybertrain
  module Migration
    # A `default:` of a Rails migration, a Ruby value, as the SQL text the
    # schema keeps (Cybertrain::Schema::Column#default). The value is cast by
    # the column's type first, as Rails casts it: "0" for an integer is 0.
    module ColumnDefault
      FALSE_TEXTS = ["false", "f", "0", "off", "n", "no"].freeze

      # @param value [Object] a lambda answers SQL text, written as it is
      # @param type [Symbol] the column's
      # @return [String, nil] nil for no default
      def self.sql(value, type)
        case value
        when nil then none
        when Proc then value.call.to_s
        else cast(value, type)
        end
      end

      # nil typed as the String-or-nil a default holds.
      def self.none
        Operation.no_default
      end

      def self.cast(value, type)
        return document(value) if type == :json

        text = value_text(value)
        case type
        when :boolean
          return none if text == ""

          FALSE_TEXTS.include?(text.downcase) ? "false" : "true"
        when :integer
          return none if text == ""
          return "1" if text == "true"

          text.to_i.to_s
        when :float, :decimal
          return none if text == ""

          number(text)
        when :exact_decimal then text
        when :datetime, :date then text == "" ? none : quoted(text)
        when :binary then "x'#{text.unpack1("H*")}'"
        else quoted(text)
        end
      end

      def self.value_text(value)
        case value
        when Time then Cybertrain::Cast.to_sql(value).to_s
        when String then value
        else value.to_s
        end
      end

      # "0.50" -> "0.5", "3" -> "3.0": the Float's text, but for a number no
      # Float holds, which stays as written.
      def self.number(text)
        return text if text.size > 15

        text.to_f.to_s
      end

      def self.document(value)
        quoted(JSON.generate(value))
      end

      def self.quoted(text)
        "'#{text.gsub("'", "''")}'"
      end

      # A default made without knowing the type (change_column_default), for a
      # column of `type`: only a quoted text can be of another.
      def self.retyped(sql, type)
        return sql if sql.nil?

        text = sql.to_s
        if text.size < 2 || !text.start_with?("'") || !text.end_with?("'")
          return document_of(text, type)
        end

        inner = text[1, text.size - 2].to_s.gsub("''", "'")
        case type
        when :string, :text, :datetime, :date, :json then sql
        else cast(inner, type)
        end
      end

      # What was no quoted text: a number or a truth value for a column of
      # text is quoted, one for a boolean named.
      def self.document_of(text, type)
        plain = text == "true" || text == "false" || text.match?(/\A-?\d+(\.\d+)?\z/)
        return text unless plain

        case type
        when :string, :text, :boolean, :float, :decimal, :integer then cast(text, type)
        else text
        end
      end
    end
  end
end
