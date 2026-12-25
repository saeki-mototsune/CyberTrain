require "cybertrain/cli/port/compare/times"

module Cybertrain
  module CLI
    module Port
      module Compare
        # A value that a rule replaced in a line: the rule's name, the text it
        # had, and what is known of the value: what a signed one says, the
        # parts of a stream's name, the seconds a cookie is kept.
        Mark = Struct.new(:rule, :raw, :id) do
          # Unknown on one side, nothing says that they differ.
          def same?(other)
            return true if other.nil? || id.nil? || other.id.nil?

            case id
            when Array then Signed.same_stream?(id, other.id)
            # 20 years are a number of seconds in one, a date in the other.
            when Integer then (id - other.id).abs <= [Times::TOLERANCE, [id, other.id].max / 1000].max
            else Signed.same?(id, other.id)
            end
          end
        end

        # One line of a response in its canonical form. +raw+ is what the
        # response said there, for the count of what the comparison forgave.
        class Line
          attr_reader :content, :marks, :raw

          def initialize(content, marks: [], raw: content, at: nil)
            @content = content
            @marks = marks
            @raw = raw
            @at = at
          end

          # The text with the values that may differ taken out.
          def key
            split
            @key
          end

          def instants
            split
            @instants
          end

          # Not transitive (three times can be 2 seconds apart, one after the
          # other), so it is no eql? and Lines are no Hash keys.
          def ==(other)
            return true if content == other.content
            return false unless key == other.key

            Times.near?(instants, other.instants) && marks.zip(other.marks).all? { |ours, theirs| ours.same?(theirs) }
          end

          # An empty line, a carriage return and spaces at the end are
          # invisible in a report, and an empty line would read as no line.
          def shown
            return "<empty line>" if content.empty?

            content.sub(/\r\z/, "<carriage return>").sub(/ +\z/) { |spaces| "<space>" * spaces.size }
          end

          private

          def split
            return if @key

            @key, @instants = Times.split(content.gsub(/<(signed|stream|kept):[^<>]*>/, '<\1>'), @at)
          end
        end
      end
    end
  end
end
