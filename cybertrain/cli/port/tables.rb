require "cybertrain/cli/port"

module Cybertrain
  module CLI
    module Port
      # Writing Markdown into @out, for the report and for what `--setup`
      # leaves in the application: names of the application stay text, and a
      # finding is a row of a table.
      module Tables
        PLACES = 3

        private

        def say(*lines) = @out.concat(lines)

        def section(title) = say("", "## #{title}", "")

        def table(heads, right, rows)
          say("| #{heads.join(" | ")} |")
          say("| #{heads.each_index.map { |i| right.include?(i) ? "--:" : "---" }.join(" | ")} |")
          rows.each { |row| say("| #{row.map { |value| cell(value) }.join(" | ")} |") }
          say("")
        end

        # One line, no control characters, no column of its own.
        def cell(value) = Port.plain(value).gsub(/(\\*)\|/) { Regexp.last_match(1).size.odd? ? $& : "#{$1}\\|" }.strip

        # Text of the application outside code: it is no Markdown or HTML.
        def own(value) = Port.plain(value).gsub(/[\\<>&\[\]`*|]/) { |sign| "\\#{sign}" }.strip

        # Source text as inline code, whatever backticks it holds.
        def code(text)
          fence = "`" * ((text.scan(/`+/).map(&:size).max || 0) + 1)
          pad = text.start_with?("`") || text.end_with?("`") ? " " : ""
          "#{fence}#{pad}#{text}#{pad}#{fence}"
        end

        def count(number, one, many = "#{one}s") = "#{thousands(number)} #{number == 1 ? one : many}"

        def thousands(number) = number.to_s.gsub(/(\d)(?=(\d{3})+\z)/, "\\1,")

        def places(found, limit = PLACES)
          spots = found.group_by(&:path).map { |path, hits| "#{own(path)}:#{hits.map(&:line).uniq.join(", ")}" }
          return spots.join("; ") if @full || spots.size <= limit

          "#{spots.first(limit).join("; ")} and #{count(spots.size - limit, "more file")}"
        end

        def marks?(finding) = finding.rule.marks?

        def detail(title, list)
          return if list.empty?

          say("### #{title}", "") if title
          ordered = list.sort_by { |rule, found| [found.first.path, found.first.line, rule.id] }
          table(["Found", "Where", "Write instead", "Size"], [], ordered.map { |rule, found| detail_row(rule, found) })
        end

        def detail_row(rule, found)
          mark = { unsupported: " (unsupported)", check: " (check)" }.fetch(rule.kind, "")
          times = found.size > 1 ? " ×#{found.size}" : ""
          silent = rule.silent? ? ". **Silent**: #{rule.silent}" : ""
          ["#{rule.found}#{mark}#{times}", places(found), rule.write + silent, rule.size]
        end
      end
    end
  end
end
