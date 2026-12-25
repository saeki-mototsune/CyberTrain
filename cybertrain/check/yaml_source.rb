require "psych"
require "cybertrain/check/finding"

module Cybertrain
  module Check
    # A dictionary (config/locales/**/*.yml), read here for its comments
    # alone: its entries are App#locales, with their files and lines.
    class YamlSource
      attr_reader :file, :text

      def initialize(file, text)
        @file = file
        @text = text
        @document = Psych.parse_stream(text) if text.valid_encoding?
      rescue Psych::SyntaxError
        @document = nil
      end

      def valid? = !@document.nil?

      # As TemplateSource#comments. A `#` starts one after a blank or at the
      # start of a line, outside every scalar.
      def comments
        return [] unless valid?

        @text.each_line.with_index(1).filter_map do |line, number|
          body = line.chomp
          at = (0...body.length).find do |i|
            body[i] == "#" && (i.zero? || body[i - 1].match?(/\s/)) && !in_scalar?(number - 1, i)
          end
          next if at.nil?

          [body[at..].sub(/\A#+/, "").strip,
           Span.new(@file, Position.new(number, at + 1), Position.new(number, body.length + 1))]
        end
      end

      def anchor_lines(line) = [line]

      private

      def in_scalar?(line, column)
        @scalars ||= @document.each.grep(Psych::Nodes::Scalar).map do |node|
          [[node.start_line, node.start_column], [node.end_line, node.end_column]]
        end
        place = [line, column]
        @scalars.any? { |from, to| (from <=> place) <= 0 && (place <=> to).negative? }
      end
    end
  end
end
