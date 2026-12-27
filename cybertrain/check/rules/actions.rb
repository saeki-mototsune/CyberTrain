module Cybertrain
  module Check
    module Rules
      # What the routes and the controllers' class bodies name: controllers,
      # actions and callbacks' methods. Judged for each controller a route
      # leads to, with all it inherits and includes.
      module Actions
        RULES = [
          Rule.new("route-missing-action", "error", "a route to a controller or an action that does not exist"),
          Rule.new("callback-undefined-method", "error",
                   "a callback naming a method the controller does not have, or with an option it does not take")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @classes = app.classes
            @routed = app.routed_controllers
          end

          def run
            if @classes.unread
              @findings.incomplete(RULES.map(&:id), @classes.unread, lasting: @classes.broken.empty?)
            end
            routes
            callbacks
            options
          end

          private

          # --- routes -------------------------------------------------------------

          def routes
            specs = @app.routes.specs.select { |spec| spec.redirect_location.empty? }
            jobs_page = @app.routes.jobs_page_spec
            by_name = @routed.all.to_h { |controller| [controller.name, controller] }
            specs.group_by { |spec| [spec.controller_class, spec.method_name] }.each do |(name, _), same|
              spec = same.first
              # gen writes the jobs page's controller itself.
              next if spec.equal?(jobs_page) || name.start_with?("Cybertrain")

              controller = by_name[name]
              controller ? action(controller, spec) : missing_controller(spec)
            end
          end

          def missing_controller(spec)
            name = spec.controller_class
            return if (@missing ||= []).include?(name)
            return @findings.leave_unjudged if @classes.unread || @app.elsewhere.mention?(name.split("::").last)

            @missing << name
            owners = @classes.owners.each_value.select { |owner| @classes.controller?(owner) }
            names = owners.map(&:name) - Classes::CONTROLLER_BASES
            near = Check.similar(spec.controller, names.map { |owner| Controllers.path(owner) })
            file = "app/controllers/#{spec.controller}_controller.rb"
            @findings.add("route-missing-action", place(spec), "#{route(spec)} leads to #{name}, which does not exist",
                          did_you_mean: near, fixes: [Fix.hint("define #{name} in #{file}, or drop the route")])
          end

          def action(controller, spec)
            method = controller.action_method(spec)
            return if method && method.visibility == :public && method.owner.name != Classes::CONTROLLER
            # Private, or a method every object or controller has: whether
            # it answers is not the class's to say.
            name = controller.method_name(spec)
            return @findings.leave_unjudged if @routed.method?(controller, name)
            return @findings.leave_unjudged if controller.unread || !@classes.controller?(controller.owner)
            if [name, spec.method_name].any? { |each| added_elsewhere?(controller, each) }
              return @findings.leave_unjudged
            end

            missing_action(controller, spec, name)
          end

          def missing_action(controller, spec, name)
            own = controller.chain.owners.reject { |owner| owner.name == Classes::CONTROLLER }
            actions = own.flat_map { |owner| owner.methods.values.select { |method| method.visibility == :public } }
            near = Check.similar(name, actions.map(&:name).grep_v(/=\z/))
            fixes = [Fix.hint("define #{name} in #{controller.owner.name}, or draw the route without it " \
                              "(only:, except:)")]
            @findings.add("route-missing-action", place(spec), "#{route(spec)} leads to #{controller.name}##{name}, " \
                                                               "which is not defined", did_you_mean: near, fixes: fixes)
          end

          # A package may reopen a class it is made of.
          def added_elsewhere?(controller, name) = @app.elsewhere.adds?(name, controller.chain.owners.map(&:name))

          def route(spec) = "#{spec.verb} #{spec.pattern}"

          def place(spec) = Span.line(*(@app.route_places[spec] || ["config/routes.rb", 1]))

          # --- callbacks ------------------------------------------------------------

          def callbacks
            found = {}.compare_by_identity
            @routed.all.each do |controller|
              @routed.callbacks(controller).each do |callback|
                next if @routed.method?(controller, callback.name)

                (found[callback.target] ||= []) << [controller, callback]
              end
            end
            found.each_value { |all| undefined(all) }
          end

          # all: the controllers without the method, each with its Callback.
          def undefined(all)
            callback = all.first.last
            known = all.reject { |controller, _| controller.unread }
            running = known.select { |controller, each| runs?(controller, each) }
            return @findings.leave_unjudged if running.empty? || added_elsewhere?(running.first.first, callback.name)

            controller = running.first.first
            source = callback.declaration.source
            own = controller.chain.owners.reject { |owner| owner.name == Classes::CONTROLLER }
            actions = controller.routes.map { |spec| controller.method_name(spec) }
            names = own.flat_map { |owner| owner.methods.keys }.grep_v(/=\z/) - actions
            near = Check.similar(callback.name, names)
            place = callback.target.value_loc
            fixes = [Fix.hint("define #{callback.name} in #{callback.declaration.owner.name}, or drop the line")]
            close = Check.nearest(callback.name, near)
            fixes.unshift(Fix.replace("use #{close}", source.span(place), close)) if close
            verb = callback.kind == :condition ? "asks" : "names"
            @findings.add("callback-undefined-method", source.span(place),
                          "#{callback.declaration.name} #{verb} #{callback.name}, which #{controller.name} " \
                          "does not define",
                          did_you_mean: near, fixes: fixes)
          end

          # `before_action :x, onyl: :y` raises as the class is read.
          def options
            seen = Set.new.compare_by_identity
            @routed.all.each do |controller|
              @routed.declarations(controller).each do |declared|
                next unless callback?(declared.name) && seen.add?(declared.node)

                given = Controllers.options(declared.node)
                taken = @classes.controller_options(declared.name)
                next if given == :unread || taken.nil? || (given.keys - taken).empty?
                # A method of the application's own by that name, or a package's.
                name = declared.name.to_s
                own = controller.chain.owners.any? do |owner|
                  !Classes::CONTROLLER_BASES.include?(owner.name) && owner.class_methods.key?(name)
                end
                next @findings.leave_unjudged if own || controller.unread || added_elsewhere?(controller, name)

                option(declared, (given.keys - taken).first, taken)
              end
            end
          end

          def callback?(name) = Controllers::CALLBACKS.key?(name) || Controllers::SKIPS.key?(name)

          def option(declared, name, taken)
            pair = declared.node.arguments.arguments.last.elements.find { |each| Classes.literal(each.key) == name }
            near = Check.similar(name, taken)
            close = Check.nearest(name, near)
            place = pair.key.is_a?(Prism::SymbolNode) && pair.key.value_loc
            fixes = [Fix.hint("drop it")]
            fixes.unshift(Fix.replace("use #{close}:", declared.source.span(place), close)) if close && place
            words = taken.map { |each| "#{each}:" }
            @findings.add("callback-undefined-method", declared.source.span(place || pair.key),
                          "#{declared.name} takes no #{name}:, and raises as the class is read: it takes " \
                          "#{words[..-2].join(", ")} and #{words.last}",
                          did_you_mean: near, fixes: fixes)
          end

          # Whether some action of the controller surely runs the callback, or
          # the one that asks the condition.
          def runs?(controller, callback)
            controller.actions.any? { |action| callback.applies?(action) && kept?(controller, callback, action) }
          end

          def kept?(controller, callback, action)
            return true if callback.kind == :rescue
            return !@routed.skipped?(controller, callback, action) unless callback.kind == :condition

            asking = @routed.callbacks(controller).select do |other|
              other.declaration.equal?(callback.declaration) && Controllers::KINDS.include?(other.kind)
            end
            asking.empty? || asking.any? { |other| !@routed.skipped?(controller, other, action) }
          end
        end
      end
    end
  end
end
