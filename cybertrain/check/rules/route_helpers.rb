require "cybertrain/check/packages"
require "cybertrain/check/template_walk"
require "cybertrain/generator/helper_scan"

module Cybertrain
  module Check
    module Rules
      # The route helpers (`article_path(article)`, `articles_url`) against
      # what config/routes.rb draws. In a template a call by such a name goes
      # to Gen::Routes.path_for, which raises for a name no route has and for
      # a segment without a value ("missing route parameter"); in Ruby it is
      # a method, and an unknown one a NoMethodError. Extra arguments are
      # ignored in a template, and not judged.
      #
      # Silent where something else may answer the name: a method, a Symbol
      # or a String of that name anywhere in the application, a package, and
      # for a bare name in a template, which may be a local, any word of a
      # template, or `locals:` that cannot be read.
      module RouteHelpers
        RULES = [
          Rule.new("template-unknown-route", "error", "a route helper no route of config/routes.rb has"),
          Rule.new("template-route-arguments", "error", "a route helper without a value for each segment")
        ].freeze
        T = Cybertrain::Template
        NAME = /\A[a-z_]\w*_(?:path|url)\z/
        # Where a call by such a name is one of a route helper.
        RUBY = %r{\Aapp/(?:controllers|helpers|mailers|components)/}
        # Methods and assignments that answer a template's names themselves.
        ANSWERS = %w[feature_helper? helper_call app_helper_call helper_method? call_helper_method
                     view_method_with_args? view_method?].freeze

        def self.run(app, findings)
          Judge.new(app, findings).run
        end

        # One run.
        class Judge
          def initialize(app, findings)
            @app = app
            @findings = findings
            # The segments' names by helper.
            @helpers = app.routes.specs.reject { |spec| spec.helper_name.empty? }
                          .to_h { |spec| [spec.helper_name, spec.helper_args] }
            app.routes.direct_names.each { |name| @helpers[name] = [] }
            @index = app.ruby_index
            @elsewhere = {}
          end

          def run
            @app.templates.select(&:valid?).each do |source|
              TemplateWalk.each(source.nodes) do |node|
                next unless (node.is_a?(T::Call) && node.recv.nil?) || node.is_a?(T::LVar)

                in_template(source, node) if node.name.match?(NAME) && !built_in?(node.name)
              end
            end
            @index.sites.each { |site| in_ruby(site) if route_call?(site) }
          end

          private

          def built_in?(name)
            Gen::HelperScan::RESERVED_HELPER_NAMES.include?(name) || !FeatureCatalog.helper_subsystem(name).empty?
          end

          def segments(name) = @helpers[name.sub(/_(?:path|url)\z/, "")]

          def in_template(source, node)
            name = node.name
            wanted = segments(name)
            given = node.is_a?(T::Call) ? node.args.size : 0
            return if wanted && given >= wanted.size
            return @findings.leave_unjudged if other_answer?(name) || (node.is_a?(T::LVar) && local?(name)) ||
                                               (wanted.nil? && Packages.may_define?(@app.root, name))

            severity = @app.rendered.severity(source)
            span = source.name_span(node.src_at, name) || source.span(node.src_at)
            wanted ? too_few(name, wanted, given, span, severity) : unknown(name, given, span, severity)
          end

          def other_answer?(name)
            @index.names.include?(name) || @index.dynamic? || @index.methods.intersect?(ANSWERS) ||
              @index.settings.any? { |setting, _, _| %w[url_resolver= helpers_builder=].include?(setting) }
          end

          def local?(name)
            @app.template_names.names.include?(name) || @app.template_names.unread? || @index.dynamic_locals?
          end

          def route_call?(site)
            site.source.file.match?(RUBY) && site.node.name.match?(NAME) &&
              (site.node.receiver.nil? || site.node.receiver.is_a?(Prism::SelfNode))
          end

          # A name nothing defines: not the application, nor what its class
          # inherits from, nor the framework, nor a package.
          def in_ruby(site)
            name = site.node.name.to_s
            return if segments(name) || own_method?(site.owner, name)
            return @findings.leave_unjudged if !site.in_def || site.guarded || @index.dynamic? ||
                                               @index.names.include?(name) || !@index.settled?(site.owner)
            return if Packages.framework_method?(name)
            return @findings.leave_unjudged if Packages.may_define?(@app.root, name)

            arguments = site.node.arguments&.arguments.to_a
            given = arguments.count { |argument| !argument.is_a?(Prism::KeywordHashNode) }
            given = 0 if arguments.any? { |argument| argument.is_a?(Prism::SplatNode) }
            unknown(name, given, site.source.span(site.node.message_loc), nil)
          end

          def own_method?(owner, name)
            owner && @index.chain(owner).to_a.any? do |from|
              from.is_a?(RubyIndex::Owner) && from.methods.key?(name)
            end
          end

          def unknown(name, given, span, severity)
            suffix = name[/_(?:path|url)\z/]
            close = Check.similar(name, @helpers.keys.map { |helper| "#{helper}#{suffix}" })
            fixes = close.select { |other| segments(other).size <= given }
                         .map { |other| Fix.replace("write #{other}", span, other) }
            fixes << Fix.hint("draw the route in config/routes.rb, or name one it has") if fixes.empty?
            @findings.add("template-unknown-route", span, "no route has the helper #{name}",
                          severity: severity, did_you_mean: close, fixes: fixes)
          end

          def too_few(name, wanted, given, span, severity)
            @findings.add("template-route-arguments", span,
                          "#{name} needs #{wanted.size} #{wanted.size == 1 ? "argument" : "arguments"} " \
                          "(#{wanted.join(", ")}), #{given} given",
                          severity: severity, fixes: [Fix.hint("write #{name}(#{wanted.join(", ")})")])
          end
        end
      end
    end
  end
end
