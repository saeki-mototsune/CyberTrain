module Cybertrain
  module Check
    module Rules
      # The route helpers (`article_path(article)`, `articles_url`) against
      # what config/routes.rb draws. In a template a call by such a name goes
      # to Gen::Routes.path_for, which raises for a name no route has and for
      # a segment without a value ("missing route parameter"); in Ruby it is
      # a method (Gen::UrlHelpers), an unknown one a NoMethodError and one
      # short of a segment an ArgumentError. Extra arguments are not judged:
      # a template ignores them.
      #
      # Silent where something else may answer the name: a method, a Symbol
      # or a String of that name anywhere in the application, a package, in a
      # template a local or a helper of its own (TemplateLookup), in Ruby any
      # class that was not read to its end (Classes#settled?).
      module RouteHelpers
        RULES = [
          Rule.new("route-unknown-helper", "error", "a route helper no route of config/routes.rb has"),
          Rule.new("route-helper-arguments", "error", "a route helper without a value for each segment")
        ].freeze
        NAME = /\A[a-z_]\w*_(?:path|url)\z/
        # Where a call by such a name is one of a route helper.
        RUBY = %r{\Aapp/(?:controllers|helpers|mailers|components)/}

        def self.run(app, findings)
          Judge.new(app, findings).run
        end

        # One run.
        class Judge
          def initialize(app, findings)
            @app = app
            @findings = findings
            # The segments' names by helper.
            @helpers = app.routes.specs.flat_map { |spec| spec.helper_names.product([spec.needed_args]) }.to_h
            blocks = app.routes.helper_blocks
            app.routes.direct_names.each { |name| @helpers[name] = blocks.key?(name) ? blocks[name].block_params : [] }
            @classes = app.classes
            @elsewhere = app.elsewhere
            @sites = app.render_sites
          end

          def run
            if @sites.unread
              @sites.leave(@findings, RULES)
            else
              in_templates
            end
            @classes.calls.each { |call| in_ruby(call) if route_call?(call) }
          end

          private

          def segments(name) = @helpers[name.sub(/_(?:path|url)\z/, "")]

          def in_templates
            @lookup = @app.template_lookup
            # An application's own resolver answers other names.
            @resolved = @classes.sets?(:url_resolver=)
            @sites.keys.each do |key|
              @sites.uses(key).names.each do |use|
                next if !use.name.match?(NAME) || TemplateLookup::Framework.helper?(use.name)

                in_template(key, use)
              end
            end
          end

          def in_template(key, use)
            name = use.name
            wanted = segments(name)
            given = use.argument_count
            return if wanted && (given.nil? || given >= wanted.size)

            local = use.maybe_local? ? @lookup.local?(key, name) : false
            return if local

            found = @lookup.meanings(key, use)
            # A helper of the application's, wherever it is rendered.
            return if found && !found.include?(TemplateLookup::UNDEFINED)
            return @findings.leave_unjudged if local.nil? || @resolved || !found&.all?(TemplateLookup::UNDEFINED) ||
                                               @classes.words.include?(name) || @elsewhere.answers?(name)

            source = @sites.template(key)
            severity = @sites.severity(key)
            span = source.name_span(use.node.src_at, name) || source.span(use.node.src_at)
            return too_few(name, wanted, given, span, severity) if wanted

            unknown(name, given.to_i, span, severity, variable: use.bare? && @lookup.variable?(key, name))
          end

          def route_call?(call) = call.own? && call.source.file.match?(RUBY) && call.name.match?(NAME)

          # A name that only the routes define, or nothing: not the
          # application, nor what its class inherits from, nor the framework,
          # nor a package.
          def in_ruby(call)
            name = call.name.to_s
            wanted = segments(name)
            given = given_in(call)
            return if own_method?(call.owner, name) || (wanted && (given.nil? || given >= wanted.size))
            return @findings.leave_unjudged if call.method.nil? || call.guarded || @classes.words.include?(name) ||
                                               !@classes.settled?(call.owner)
            return if @elsewhere.framework_method?(name)
            return @findings.leave_unjudged if @elsewhere.answers?(name)

            span = call.source.span(call.node.message_loc)
            return too_few(name, wanted, given, span, nil) if wanted

            unknown(name, given ? call.arguments.size : 0, span, nil)
          end

          # The arguments a call gives a method without keywords, which takes
          # `page: 2` as one Hash; nil when that is not to be counted.
          def given_in(call)
            arguments = call.node.arguments&.arguments.to_a
            return nil if arguments.any? do |argument|
              argument.is_a?(Prism::SplatNode) || argument.is_a?(Prism::ForwardingArgumentsNode)
            end

            arguments.size
          end

          def own_method?(owner, name) = !owner.nil? && !@classes.chain(owner).method(name).nil?

          # variable: whether the template may have an instance variable of
          # the name.
          def unknown(name, given, span, severity, variable: false)
            suffix = name[/_(?:path|url)\z/]
            close = Check.similar(name, @helpers.keys.map { |helper| "#{helper}#{suffix}" })
            near = Check.nearest(name, close.select { |other| segments(other).size <= given })
            fixes = near ? [Fix.replace("write #{near}", span, near)] : []
            fixes.unshift(Fix.hint("write @#{name}")) if variable
            fixes << Fix.hint("draw the route in config/routes.rb, or name one it has") if fixes.empty?
            @findings.add("route-unknown-helper", span, "no route has the helper #{name}",
                          severity: severity, did_you_mean: close, fixes: fixes)
          end

          def too_few(name, wanted, given, span, severity)
            @findings.add("route-helper-arguments", span,
                          "#{name} needs #{wanted.size} #{wanted.size == 1 ? "argument" : "arguments"} " \
                          "(#{wanted.join(", ")}), #{given} given",
                          severity: severity, fixes: [Fix.hint("write #{name}(#{wanted.join(", ")})")])
          end
        end
      end
    end
  end
end
