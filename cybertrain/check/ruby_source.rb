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

      # A rule passes over a file that is not (ruby-syntax reports it).
      def valid? = @result.errors.empty? && @text.valid_encoding?

      # Whether the Ruby that runs this does not take the file either: a
      # Prism as old as Ruby 3.3's refuses some code that is right.
      def refused?
        return false if valid?
        return true unless defined?(RubyVM::InstructionSequence)

        verbose = $VERBOSE
        $VERBOSE = nil
        RubyVM::InstructionSequence.compile(@text, @file)
        false
      rescue SyntaxError, ArgumentError, EncodingError
        true
      ensure
        $VERBOSE = verbose
      end

      # The place and the words of the first error of a file that is not valid?.
      def error_span
        return Check.encoding_span(@file, @text) unless @text.valid_encoding?

        span(@result.errors.first.location)
      end

      def error_message
        return Check::NOT_UTF8 unless @text.valid_encoding?

        "it does not parse: #{@result.errors.first.message}"
      end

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
