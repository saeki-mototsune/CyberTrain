require "date"
require "cybertrain/number_helper"

module Cybertrain
  # Builds CSV (RFC 4180): what Ruby's `CSV.generate` is for an export,
  # with the text a spreadsheet would run as a formula disarmed. It only
  # writes; reading CSV is not here.
  # @api public
  module Csv
    # The CSV of the rows the block appends to the {Writer} it is given,
    # `""` when it appends none.
    #
    # Text that starts with `=`, `+`, `-`, `@`, a tab or a CR is run as a
    # formula when the file is opened in a spreadsheet, and text often comes
    # from visitors. Such a field gets a leading `'`, which makes it text
    # there. Numbers are never changed: `-5` stays a number, the String
    # `"-5"` becomes `'-5`. The mark is part of the data, so a program that
    # reads the file back sees it too: pass `escape_formulas: false` for a
    # file that only programs read.
    # @example
    #   csv = Cybertrain::Csv.generate do |out|
    #     out << ["Page", "Visitors"]
    #     rows.each { |row| out << [row.path, row.visitors] }
    #   end
    #   send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
    # @param escape_formulas [Boolean] whether text that starts like a
    #   formula gets a leading `'`
    # @yieldparam out [Writer]
    # @return [String]
    # @api public
    def self.generate(escape_formulas: true)
      writer = Writer.new(escape_formulas)
      yield writer
      writer.csv_text
    end

    # What {Csv.generate} gives its block.
    # @api public
    class Writer
      # @api private
      def initialize(escape_formulas)
        @escape_formulas = escape_formulas
        @csv_text = +""
      end

      # The rows written so far.
      # @api private
      def csv_text = @csv_text

      # Appends one row, ended by CRLF. A nil is an empty field, any other
      # value is written as its `to_s`; a field that holds a comma, a double
      # quote, a CR or an LF goes in quotes, its quotes doubled.
      # @example
      #   out << ["Page", "Visitors"] << ["/", 12]
      # @param row [Array<Object>] the fields: Strings, Symbols, numbers,
      #   `true` / `false`, Dates, Times, nil
      # @return [Writer] self, so that rows chain
      # @api public
      def <<(row)
        line = +""
        count = 0
        row.each do |value|
          line << "," if count > 0
          line << csv_field(value)
          count += 1
        end
        # One empty field alone would be a blank line, which readers skip.
        line << "\"\"" if count == 1 && line.empty?
        line << "\r\n"
        @csv_text << line
        self
      end

      private

      def csv_field(value)
        text = value.to_s
        text = "'" + text if @escape_formulas && formula?(value, text)
        return text unless text.include?(",") || text.include?("\"") || text.include?("\r") || text.include?("\n")

        "\"" + text.gsub("\"", "\"\"") + "\""
      end

      # A BigDecimal cannot be named here (it would load the package into
      # every program), so a value of another class is told by its text: a
      # number is left alone, anything else is as unsafe as a String.
      def formula?(value, text)
        # What a spreadsheet takes for a formula (OWASP, "CSV Injection").
        return false unless text.start_with?("=", "+", "-", "@", "\t", "\r")

        case value
        when Integer, Float, Date, Time then false
        when String, Symbol then true
        else NumberHelper.parse_text(text).nil?
        end
      end
    end
  end
end
