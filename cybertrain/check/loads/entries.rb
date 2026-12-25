module Cybertrain
  module Check
    class Loads
      # What starts running: the routed actions, the mailers' methods, and then
      # every method that none of those reached, with nothing known of what it
      # is given.
      class Entries
        # Whose methods are read. A migration and db/seeds.rb run once.
        DIRS = %w[app/ lib/].freeze

        def initialize(loads, app)
          @loads = loads
          @app = app
          @classes = app.classes
          @routed = app.routed_controllers
        end

        def run
          @routed.all.each do |controller|
            controller.routes.uniq { |spec| [spec.method_name, spec.action] }.each { |spec| action(controller, spec) }
          end
          @loads.action = nil
          mailers
          rest
        end

        private

        def code = @loads.code

        def action(controller, spec)
          chain = controller.chain
          method = chain.method(spec.method_name)
          callbacks = @routed.callbacks(controller)
          @loads.action = "#{controller.name}##{spec.action}"
          code.as(controller.owner) do
            frame = Code::Frame.new(NONE, controller.owner, false, {}, {}, nil, nil, [], 0, controller.path)
            before = callbacks.select { |callback| callback.kind == :before && callback.applies?(spec.action) }
            before.reject! { |callback| @routed.skipped?(controller, callback, spec.action) }
            [*before.map { |callback| chain.method(callback.name) }, method].compact.each do |each|
              code.run(each, NONE, [], {}, ivars: frame.ivars, dir: controller.path)
            end
            code.within(frame) do
              @loads.pages.page(spec.action, {}, frame)
              pages = @app.render_sites.page_keys(controller.path, spec.action)
              @loads.pages.layout(layout_of(controller), frame) if pages.any?
            end
          end
        end

        # The layout its controllers name last, else the application's.
        def layout_of(controller)
          named = @routed.declarations(controller).reverse.filter_map do |declared|
            Classes.literal(declared.arguments.first) if declared.name == :layout
          end
          named.first || "application"
        end

        def mailers
          @app.mailers.each do |info|
            owner = @classes.owners[info.mailer_name] or next
            info.mailer_actions.each do |action|
              method = @classes.chain(owner).method(action.action_name) or next
              ivars = {}
              code.as(owner) { code.run(method, NONE, ivars: ivars) }
              dir = Gen::MailerScan.view_path(info.mailer_name)
              @app.render_sites.page_keys(dir, action.action_name).each { |key| @loads.pages.mail(key, ivars) }
            end
          end
        end

        def rest
          @classes.owners.each_value.to_a.each do |owner|
            [[owner.methods, false], [owner.class_methods, true]].each do |methods, own|
              methods.each_value.to_a.each do |method|
                next if code.ran?(method) || DIRS.none? { |dir| method.source.file.start_with?(dir) }

                on = NONE
                if !own && @loads.models.model?(owner.name)
                  on = @loads.stranger(owner.name, method.source.span(method.node))
                end
                code.as(owner) { code.run(method, on, [], {}, own: own) }
              end
            end
          end
        end
      end
    end
  end
end
