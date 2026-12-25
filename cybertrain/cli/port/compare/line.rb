require "cybertrain/cli/port/compare/times"

module Cybertrain
  module CLI
    module Port
      module Compare
        # A value that a rule replaced in a line: the rule's name, the text it
        # had, and for a signed one the record's id when its payload says it.
        Mark = Struct.new(:rule, :raw, :id)

        # One line of a response in its canonical form. +raw+ is what the
        # response said there, for the count of what the comparison forgave.
        class Line
          attr_reader :content, :marks, :raw

          def initialize(content, marks: [], raw: content)
            @content = content
            @marks = marks
            @raw = raw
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

            Times.near?(instants, other.instants) && marks.zip(other.marks).all? do |ours, theirs|
              ours.id.nil? || theirs.nil? || theirs.id.nil? || ours.id == theirs.id
            end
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

            @key, @instants = Times.split(content.gsub(/<(signed|stream):[^<>]*>/, '<\1>'))
          end
        end
      end
    end
  end
end
