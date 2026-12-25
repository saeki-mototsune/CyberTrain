require "date"

module Cybertrain
  # Builds CSV (RFC 4180): what Ruby's `CSV.generate` is for an export,
  # with a mark on the text a spreadsheet would run as a formula. It only
  # writes; reading CSV is not here.
  # @api public
  module Csv
    # The full-width `＝`, `＋`, `－` and `＠`, as bytes, so that a String in
    # any encoding is compared without raising.
    FULL_WIDTH_STARTS = ["＝".b, "＋".b, "－".b, "＠".b]

    # The CSV of the rows the block appends to the {Writer} it is given,
    # `""` when it appends none.
    #
    # Text that starts with `=`, `+`, `-`, `@` (or the full-width `＝`, `＋`,
    # `－`, `＠`), a tab, a CR or an LF may be run as a formula when the file
    # is opened in a spreadsheet, and text often comes from visitors. Such a
    # field gets a leading `'`, which makes it text there. Numbers are never
    # changed: `-5` stays a number, the String `"-5"` becomes `'-5`. The mark
    # is part of the data, so a program that reads the file back sees it too:
    # pass `escape_formulas: false` for a file that only programs read.
    #
    # The protection assumes that the file is read with the comma as its
    # separator. A spreadsheet that splits at `;` or a tab instead (Excel's
    # `;` follows the regional settings) can start a cell in the middle of a
    # field; fields that hold one are quoted, which does not cover every such
    # file. Excel may also drop the `'` when it saves the file again.
    # @example
    #   csv = Cybertrain::Csv.generate do |out|
    #     out << ["Page", "Visitors"]
    #     rows.each { |row| out << [row.path, row.visitors] }
    #   end
    #   send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
    # @param escape_formulas [Boolean] whether text that starts like a
    #   formula gets a leading `'`, and a field that holds a `;` or a tab
    #   goes in quotes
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
      #
      # A {ZonedTime} has no text of its own: pass its `to_time`, or a String
      # you formatted. Text is UTF-8: a binary String with other bytes than
      # ASCII, beside UTF-8 text in the same file, raises
      # Encoding::CompatibilityError.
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
        quoted?(text) ? "\"" + text.gsub("\"", "\"\"") + "\"" : text
      end

      def quoted?(text)
        return true if text.include?(",") || text.include?("\"") || text.include?("\r") || text.include?("\n")

        # What another reader may take for the separator (Csv.generate).
        @escape_formulas && (text.include?(";") || text.include?("\t"))
      end

      # Whether a spreadsheet may take the field for a formula (OWASP, "CSV
      # Injection"). An object's text is as unsafe as a String's.
      def formula?(value, text)
        case value
        when Numeric, Date, Time then false
        else
          text.start_with?("=", "+", "-", "@", "\t", "\r", "\n") ||
            FULL_WIDTH_STARTS.include?(text.byteslice(0, 3).b)
        end
      end
    end
  end
end
