require "cybertrain/template/ast"

module Cybertrain
  module Check
    module Rules
      # `render component: "card", title: x` in a template, as the generated
      # Gen::Components.build answers it: a component there is not raises
      # Component::Unknown, a keyword its `initialize` does not take, or a
      # required one left out, ArgumentError. A template's keywords are all
      # written out, so only a computed name is left alone.
      module Components
        RULES = [
          Rule.new("template-component", "error", "a component, or a keyword of one, that does not exist or is missing")
        ].freeze
        RULE = "template-component"
        T = Cybertrain::Template

        def self.run(app, findings)
          components = app.components.to_h { |info| [info.component_name, info] }
          # An application's own builder answers other names.
          own_builder = app.classes.sets?(:component_builder=)
          sites = app.render_sites
          app.templates.select(&:valid?).each do |source|
            sites.uses(source.key).calls.each do |node|
              next unless node.recv.nil? && node.name == "render" && node.args.empty?

              component = TemplateUses.keyword(node, "component")
              next if component.nil? || component.is_a?(T::NilLit)

              name = TemplateUses.literal(component)
              next findings.leave_unjudged if name.nil? || own_builder

              Render.new(source, node, component, components, sites.severity(source.key), findings).judge(name)
            end
          end
        end

        # One `render component:`.
        class Render
          def initialize(source, call, component, components, severity, findings)
            @source = source
            @call = call
            @component = component
            @components = components
            @severity = severity
            @findings = findings
          end

          def judge(name)
            info = @components[name]
            return unknown(name) if info.nil?
            return @findings.leave_unjudged if @call.kwarg_names.include?("**")

            given = (@call.kwarg_names - ["component"]).uniq
            many = !Gen::ComponentsEmitter.collection_keyword(info).empty?
            return collection(name, info, given - ["collection"]) if many && given.include?("collection")

            known = info.keywords_required + info.keywords_optional
            keywords(name, given - known, info.keywords_required - given, known - given)
          end

          private

          def unknown(name)
            close = Check.similar(name, @components.keys)
            span = @source.name_span(@component.src_at, name)
            fixes = [Check.nearest(name, close)].compact.filter_map do |other|
              next Fix.hint("render #{other}") if span.nil? || (@component.is_a?(T::SymLit) && !other.match?(/\A\w+\z/))
              next unless takes?(@components[other])

              Fix.replace("render #{other}", span, other)
            end
            fixes << Fix.hint("add app/components/#{name}_component.rb and its template") if fixes.empty?
            add(span || @source.span(@component.src_at), "there is no component #{name}", close, fixes)
          end

          # Whether info would take the call's keywords as they are.
          def takes?(info)
            given = @call.kwarg_names - ["component"]
            return !Gen::ComponentsEmitter.collection_keyword(info).empty? && given.size == 1 if given == ["collection"]

            (info.keywords_required - given).empty? &&
              (given - info.keywords_required - info.keywords_optional).empty?
          end

          # `collection: items`, of a component whose one required keyword is
          # named after it: no other keyword goes with it.
          def collection(name, info, others)
            others.each do |keyword|
              add(keyword_span(keyword), "component #{name} with collection: takes no other keyword (#{keyword}:)", [],
                  [Fix.hint("give #{keyword}: a default in #{info.file}, or render the component in an each")])
            end
          end

          # unknown: the keywords given that it does not take; missing: the
          # required ones not given; free: every one not given. A misspelled
          # keyword is one finding, not an unknown one and a missing one.
          def keywords(name, unknown, missing, free)
            unknown.each do |keyword|
              close = (Check.similar(keyword, missing) + Check.similar(keyword, free)).uniq
              missing -= close.first(1)
              span = keyword_span(keyword)
              meant = Check.nearest(keyword, close)
              fixes = meant ? [Fix.replace("write #{meant}:", span, meant)] : []
              fixes << Fix.hint("take #{keyword}: out, or add it to the component's initialize") if fixes.empty?
              add(span, "component #{name} takes no keyword #{keyword}:", close, fixes)
            end
            return if missing.empty?

            words = missing.map { |keyword| "#{keyword}:" }.join(", ")
            add(@source.span(@call.src_at, "render".length), "component #{name} needs #{words}", [],
                [Fix.hint("give it #{words}")])
          end

          def keyword_span(keyword)
            at = @call.kwarg_ats[@call.kwarg_names.rindex(keyword)]
            @source.name_span(at, keyword) || @source.span(at)
          end

          def add(span, message, close, fixes)
            @findings.add(RULE, span, message, severity: @severity, did_you_mean: close, fixes: fixes)
          end
        end
      end
    end
  end
end
