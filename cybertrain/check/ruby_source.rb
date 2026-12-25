require "prism"
require "cybertrain/check/finding"

module Cybertrain
  module Check
    # A Ruby file (or a .rake one) read by Prism.
    class RubySource
      attr_reader :file, :text

      def initialize(file, text)
        @file = file
        @text = text
        @result = Prism.parse(text)
      end

      # Prism's ProgramNode; of a file that is not valid?, only a guess.
      def tree = @result.value

      # A rule passes over a file that is not: Ruby and Spinel both say so
      # themselves.
      def valid? = @result.errors.empty? && @text.valid_encoding?

      # The span of a Prism node, or of one of its locations (`message_loc`).
      def span(place)
        location = place.is_a?(Prism::Location) ? place : place.location
        Span.new(@file,
                 Position.new(location.start_line, location.start_character_column + 1),
                 Position.new(location.end_line, location.end_character_column + 1))
      end

      # As TemplateSource#comments: each `#` comment, without its `#`.
      def comments
        @result.comments.grep(Prism::InlineComment).map do |comment|
          [comment.location.slice.sub(/\A#+/, "").strip, span(comment)]
        end
      end

      def anchor_lines(line) = [line]
    end
  end
end
