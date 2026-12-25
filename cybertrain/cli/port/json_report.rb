require "json"
require "cybertrain/version"
require "cybertrain/cli/port/analysis"
require "cybertrain/cli/port/estimate"

module Cybertrain
  module CLI
    module Port
      # The report for a program: every finding, and each rule met once.
      module JsonReport
        FORMAT = 1

        def self.document(analysis, rails: {})
          facts = analysis.facts
          "#{JSON.pretty_generate(
            format: FORMAT, application: analysis.name, cybertrain: Cybertrain::VERSION,
            rails: facts[:rails], ruby: facts[:ruby], database: facts[:adapter], tables: facts[:tables],
            tables_from: facts[:tables_from],
            tests: facts[:tests], areas: areas(analysis), gems: facts[:gems], resources: resources(analysis),
            rules: rules(analysis), findings: analysis.findings.map { |finding| finding(finding) },
            routes: facts[:routes], unread_routes: facts[:unread_routes],
            names_to_check: facts[:names_to_check], estimate: estimate(rails),
            not_read: analysis.source.unread.sort.to_h, directories_not_read: analysis.unknown_directories
          )}\n"
        end

        def self.areas(analysis)
          analysis.areas.to_h { |area| [area.label, { files: area.files.size, lines: area.lines, **area.classes }] }
        end

        def self.resources(analysis)
          analysis.resources.each_with_index.map do |entry, i|
            { order: i + 1, name: entry.name, at_switch: entry.at_switch, routes: entry.routes,
              files: entry.files.map { |path| { path: path, class: analysis.class_of(path) } } }
          end
        end

        def self.rules(analysis)
          analysis.findings.map(&:rule).uniq.sort_by(&:id).to_h do |rule|
            [rule.id, { class: rule.kind, size: rule.size, found: rule.found, write: rule.write,
                        silent: rule.silent, decide: rule.decide, doc: rule.doc }.compact]
          end
        end

        def self.finding(finding)
          { rule: finding.rule.id, path: finding.path, line: finding.line, text: finding.text }
        end

        # Ratios, and with the application's own figures what they give.
        def self.estimate(rails)
          Estimate::LABELS.keys.to_h do |key|
            given = rails[key]
            applied = given && Estimate.apply(key, given).map { |value| value.round(3) }
            [key, { unit: Estimate::UNITS[key], ratio: Estimate.ratios(key).map { |ratio| ratio.round(1) },
                    rails: given, cybertrain_estimated: applied }.compact]
          end
        end
      end
    end
  end
end
