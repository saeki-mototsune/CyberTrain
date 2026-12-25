require "cybertrain/cli/line_diff"

module Cybertrain
  module CLI
    module Port
      module Compare
        # Which lines of two lists are the same ones, and the runs of lines
        # between them that are not.
        module Hunks
          # LineDiff's table grows with the product of the two sizes; past
          # this, the lines that are alone on both sides cut the lists first.
          MAX_CELLS = 1_000_000

          # [[[our line, their line], ...], [[our lines, their lines], ...]]:
          # the pairs that are equal, and the hunks.
          def self.between(ours, theirs)
            pairs = []
            match(ours, theirs, 0, ours.size, 0, theirs.size, pairs)
            hunks = []
            i = j = 0
            (pairs + [[ours.size, theirs.size]]).each do |a, b|
              hunks << [ours[i...a], theirs[j...b]] if a > i || b > j
              i = a + 1
              j = b + 1
            end
            [pairs.map { |a, b| [ours[a], theirs[b]] }, hunks]
          end

          # Adds to +pairs+ the indexes of the equal lines of
          # ours[a...a_end] and theirs[b...b_end], in order.
          def self.match(ours, theirs, a, a_end, b, b_end, pairs)
            while a < a_end && b < b_end && ours[a] == theirs[b]
              pairs << [a, b]
              a += 1
              b += 1
            end
            tail = []
            while a < a_end && b < b_end && ours[a_end - 1] == theirs[b_end - 1]
              a_end -= 1
              b_end -= 1
              tail << [a_end, b_end]
            end
            middle(ours, theirs, a, a_end, b, b_end, pairs) if a < a_end && b < b_end
            pairs.concat(tail.reverse)
          end

          def self.middle(ours, theirs, a, a_end, b, b_end, pairs)
            if (a_end - a) * (b_end - b) <= MAX_CELLS
              table(ours[a...a_end], theirs[b...b_end]).each { |i, j| pairs << [a + i, b + j] }
              return
            end

            # Without such a line the whole stretch is one hunk.
            anchors = ascending(anchors(ours, theirs, a...a_end, b...b_end))
            return if anchors.empty?

            anchors.each do |i, j|
              match(ours, theirs, a, i, b, j, pairs)
              pairs << [i, j]
              a = i + 1
              b = j + 1
            end
            match(ours, theirs, a, a_end, b, b_end, pairs)
          end

          def self.table(ours, theirs)
            kinds = []
            froms = []
            tos = []
            LineDiff.diff_steps(ours, theirs, kinds, froms, tos)
            kinds.each_index.select { |k| kinds[k] == LineDiff::SAME }.map { |k| [froms[k], tos[k]] }
          end

          def self.anchors(ours, theirs, our_range, their_range)
            left = alone(ours, our_range)
            right = alone(theirs, their_range)
            left.filter_map { |key, i| [i, right[key]] if right[key] && ours[i] == theirs[right[key]] }
          end

          def self.alone(lines, range)
            range.group_by { |i| lines[i].key }.select { |_, found| found.size == 1 }.transform_values(&:first)
          end

          # The longest run of pairs, sorted by their first index, whose second
          # index ascends too.
          def self.ascending(pairs)
            ends = []
            before = {}
            pairs.each do |pair|
              at = ends.bsearch_index { |last| last[1] >= pair[1] } || ends.size
              before[pair] = at.zero? ? nil : ends[at - 1]
              ends[at] = pair
            end
            out = []
            pair = ends.last
            while pair
              out << pair
              pair = before[pair]
            end
            out.reverse
          end
          private_class_method :match, :middle, :table, :anchors, :alone, :ascending
        end
      end
    end
  end
end
