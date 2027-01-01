require "cybertrain/template/ast"

module Cybertrain
  module Check
    module Rules
      # `record.errors.each { |attribute, message| ... }`, as Rails before 6.1
      # and CyberTrain before D294 had it: the block is given one error now, so
      # the second parameter is nil. An error on what is surely a record's
      # errors, a warning on another value's `errors` (of a parameter, say).
      module ErrorsBlocks
        RULE = "errors-each-pair"
        RULES = [
          Rule.new(RULE, "error", "a block of `errors.each` that takes the attribute and the message, not the error")
        ].freeze
        # What hands its block each error, and nothing beside it.
        NAMES = %w[each map collect flat_map filter_map select filter reject find detect any? all? none? count sum sort_by
                   min_by max_by group_by partition to_h each_entry].to_set.freeze
        T = Cybertrain::Template

        def self.run(app, findings)
          ruby(app, findings)
          sites = app.render_sites
          return sites.leave(findings, RULES) if sites.unread

          sites.keys.each { |key| Templates.new(app, findings, key).run if sites.uses(key) }
        end

        def self.ruby(app, findings)
          app.types.uses.each { |use| judge(use, findings, use.severity) if use.on.present.only&.kind == :errors }
          app.types.unknown.each do |use|
            from = use.node.receiver
            next unless from.is_a?(Prism::CallNode) && from.name == :errors && from.arguments.nil?

            judge(use, findings, "warning")
          end
        end

        def self.judge(use, findings, severity)
          return unless NAMES.include?(use.name) && use.node.block.is_a?(Prism::BlockNode)

          params = use.node.block.parameters
          return unless params.is_a?(Prism::BlockParametersNode) && params.parameters

          names = params.parameters.requireds.map(&:slice)
          report(findings, use.source.span(params), names, severity) if names.size == 2
        end

        def self.report(findings, span, names, severity)
          hint = "take |error| alone: error.attribute is #{names[0]}, error.message #{names[1]}"
          findings.add(RULE, span, "errors gives its block one error, not #{names.join(" and ")}", severity: severity,
                       fixes: [Fix.hint(hint)])
        end

        # One template.
        class Templates
          def initialize(app, findings, key)
            @app = app
            @findings = findings
            @key = key
            @source = app.render_sites.template(key)
          end

          def run = walk(@source.nodes)

          private

          def walk(value)
            return value.each { |item| walk(item) } if value.is_a?(Array)
            return unless value.is_a?(T::Node)

            case value
            when T::EachNode then pair(value.iter_expr, value.vars) unless value.with_index
            when T::Call
              pair(value.recv, value.call_block.params) if value.call_block && NAMES.include?(value.name)
            end
            value.instance_variables.each { |name| walk(value.instance_variable_get(name)) }
          end

          def pair(from, names)
            return if from.nil? || names.size != 2

            type = @app.types.templates.type_of(from, @key).present
            sure = type.only&.kind == :errors
            return unless sure || (type.unknown? && from.is_a?(T::Call) && from.name == "errors")

            span = @source.name_span(from.src_at, from.respond_to?(:name) ? from.name : "") || @source.span(from.src_at)
            ErrorsBlocks.report(@findings, span, names, sure ? @app.render_sites.severity(@key) : "warning")
          end
        end
      end
    end
  end
end
