require "json"
require "yaml"
require "cybertrain/version"
require "cybertrain/cli/port"
require "cybertrain/cli/port/compare/route_filter"

module Cybertrain
  module CLI
    module Port
      module Compare
        # The result of a replay as Markdown. A difference stands as the entry
        # that would accept it, so it can be copied into port/accepted.yml.
        class Report
          SHOWN = 20
          LINES = 30
          PLACES = 5

          # Whether +pattern+, where * is any text, is +path+.
          def self.covers?(pattern, path)
            Accepted::Entry.new(request: pattern).covers?(path)
          end

          def initialize(recording, results, applied, accepted, only:, full:, log: nil)
            @recording = recording
            @results = results
            @applied = applied
            @accepted = accepted
            @only = only
            @full = full
            @log = log
          end

          def clean? = unexplained.zero? && stale.empty? && !@results.empty?

          def to_s
            [heading, differences, accepted, stale_entries, limits, routes, equalled].reject(&:empty?).join("\n")
          end

          private

          def unexplained = @results.sum { |result| result.unexplained.size }

          # Part of the requests cannot show that an entry is of no use.
          def stale = @only ? [] : @accepted.stale

          def heading
            differing = @results.count { |result| result.unexplained.any? }
            verdict = if @results.empty? then "No recorded request matches #{Port.plain(@only)}."
                      elsif unexplained.zero? then "No unexplained difference in #{count(@results.size, "request")}."
                      else "#{count(unexplained, "unexplained difference")} in #{differing} of " \
                           "#{count(@results.size, "request")}."
                      end
            lines = ["# Replay of #{Port.plain(File.basename(File.expand_path(@recording.directory)))}", "",
                     "Recorded on Rails #{Port.plain(@recording.rails)}, replayed on cybertrain #{VERSION}.", "",
                     "**#{verdict}**"]
            lines << "Only #{Port.plain(@only)} was compared." if @only && @results.any?
            "#{lines.join("\n")}\n"
          end

          def failed_here?
            @results.flat_map(&:unexplained).any? { |found| found.kind == "status" && found.cybertrain >= "500" }
          end

          def differences
            groups = @results.flat_map { |r| r.unexplained.map { |difference| [difference, r.exchange] } }
                             .group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
            return "" if groups.empty?

            shown = @full ? groups.to_a : groups.first(SHOWN)
            text = +"## Unexplained differences\n\nFix each in the application. One that is to stay goes into " \
                    "#{ACCEPTED} as it stands here, with its reason.\n"
            text << "The exceptions are in #{@log}.\n" if @log && failed_here?
            shown.each { |difference, exchanges| text << "\n" << group(difference, exchanges) }
            text << "\n#{groups.size - shown.size} more: --full\n" if shown.size < groups.size
            text
          end

          def group(difference, exchanges)
            where = exchanges.map { |e| "#{e.verb} #{e.path}" }.tally
            places = where.map { |place, times| times > 1 ? "#{place} (#{times} times)" : place }
            places = places.first(PLACES) << "and #{places.size - PLACES} more" if places.size > PLACES && !@full
            text = "### #{Port.plain(difference.kind)}: #{Port.plain(places.join(", "))}\n\n"
            if exchanges.all?(&:overlapped)
              text += "Another request was running at the same time, which may explain it.\n\n"
            end
            text + fenced(entry(difference, where.size == 1 ? where.keys.first : "*"))
          end

          def entry(difference, request)
            fields = { "request" => request, "difference" => difference.kind, "rails" => difference.rails,
                       "cybertrain" => difference.cybertrain, "reason" => "" }
            yaml = fields.map { |name, value| field(name, value) }.join
            yaml.lines.each_with_index.map { |line, i| "#{i.zero? ? "- " : "  "}#{line}" }.join
          end

          # Text with control characters, or with characters that reorder a
          # line, is written with escapes.
          def field(name, value)
            return "#{name}: #{escaped(value)}\n" if value.match?(/[[:cntrl:]&&[^\n]]|\p{Cf}/)

            { name => value }.to_yaml(line_width: -1).delete_prefix("---\n")
          end

          def escaped(value)
            JSON.generate(value).gsub(/\p{Cf}|\u007F/) do |char|
              format(char.ord > 0xFFFF ? "\\U%08X" : "\\u%04X", char.ord)
            end
          end

          def fenced(text)
            lines = text.lines
            cut = lines.size - LINES
            text = lines.first(LINES).join + "# #{cut} more lines: --full\n" if cut.positive? && !@full
            fence = "`" * [3, text.scan(/`+/).map(&:size).max.to_i + 1].max
            "#{fence}yaml\n#{text}#{fence}\n"
          end

          def accepted
            return "" if @accepted.reasons.empty?

            list("Accepted differences", @accepted.reasons.map { |reason, times| "#{times}: #{Port.plain(reason)}" })
          end

          def stale_entries
            return "" if stale.empty?

            list("Accepted differences that are gone", stale.map { |entry| Port.plain(entry) },
                 "Remove these from the file: they would hide the next difference in their place.")
          end

          def limits
            notes = @recording.skipped.map { |s| "#{s.method} #{s.path} was not recorded: #{s.reason}" }
            notes += @recording.unknown_cookies.map do |client, name|
              "client #{client} sent a cookie #{name} that no answer in the recording had set. " \
                "The replay does not send it: a sign-in from before the recording is missing here"
            end
            notes += @recording.exchanges.select(&:refused_token?).map do |e|
              "#{e.verb} #{e.path} was refused for its CSRF token on Rails. It was not sent: the replay runs with that " \
                "check off, and outside the test environment the answer is 403"
            end
            notes += @recording.exchanges.select { |e| e.response.status >= 500 }.map do |e|
              "#{e.verb} #{e.path} answered #{e.response.status}#{" (#{e.error})" if e.error} on Rails"
            end
            return "" if notes.empty?

            notes = notes.map { |note| Port.plain(note) }.tally
            list("Not compared", notes.map { |note, times| times > 1 ? "#{note} (#{times} times)" : note })
          end

          def routes
            missing = @recording.unrecorded_routes.select { |route| asked_for?(route) }
            failed = @recording.failed_routes.select { |route, _| asked_for?(route) }
            if missing.empty? && failed.empty?
              return "## Routes\n\nEvery route#{" of #{Port.plain(@only)}" if @only} was recorded at least once.\n"
            end

            texts = []
            unless missing.empty?
              texts << list("Routes never recorded", missing.map { |route| described(route) },
                            "Nothing here says that these work.")
            end
            unless failed.empty?
              texts << list("Routes that only redirected or failed",
                            failed.map { |route, statuses| "#{described(route)}: #{statuses.join(", ")}" },
                            "Record each once as it works, signed in and with valid values.")
            end
            texts.join("\n")
          end

          # Of a resource that is not ported yet, --only wants to know nothing.
          def asked_for?(route)
            @only.nil? || RouteFilter.new(@only).covers?(route["pattern"].to_s)
          end

          def described(route)
            Port.plain([route["verb"], route["pattern"], route["action"]].reject { |s| s.to_s.empty? }.join(" "))
          end

          def equalled
            return "" if @applied.empty?

            rules = @applied.sort_by { |rule, times| [-times, rule] }.map { |rule, times| "#{rule} #{times}" }
            "## Taken as equal\n\nWhat the two frameworks write differently and mean the same: #{rules.join(", ")}.\n"
          end

          def list(title, items, note = nil)
            "## #{title}\n\n#{"#{note}\n\n" if note}#{items.map { |item| "- #{item}\n" }.join}"
          end

          def count(number, noun) = "#{number} #{noun}#{"s" unless number == 1}"
        end
      end
    end
  end
end
