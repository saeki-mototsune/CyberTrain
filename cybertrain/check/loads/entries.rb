module Cybertrain
  module Check
    class Loads
      # What starts running: the routed actions, the mailers' methods, and then
      # every method that none of those reached, with nothing known of what it
      # is given.
      class Entries
        # Whose methods are read. A migration and db/seeds.rb run once.
        DIRS = %w[app/ lib/].freeze
        # A callback above the controllers does the same before each action:
        # read this often, it leaves what it left the last time.
        ENOUGH = 20

        def initialize(loads, app)
          @loads = loads
          @app = app
          @classes = app.classes
          @routed = app.routed_controllers
          @left = Hash.new { |all, method| all[method] = [] }.compare_by_identity
          @called = {}.compare_by_identity
        end

        def run
          @routed.all.each do |controller|
            controller.routes.uniq(&:action).each { |spec| action(controller, spec) }
          end
          @loads.action = nil
          mailers
          rest
        end

        private

        def code = @loads.code

        def action(controller, spec)
          chain = controller.chain
          method = controller.action_method(spec)
          callbacks = @routed.callbacks(controller)
          @loads.action = "#{controller.name}##{spec.action}"
          code.as(controller.owner) do
            frame = Code::Frame.new(NONE, controller.owner, false, {}, {}, nil, nil, [], 0, controller.path)
            before = callbacks.select do |callback|
              %i[before around].include?(callback.kind) && callback.applies?(spec.action)
            end
            before.reject! { |callback| @routed.skipped?(controller, callback, spec.action) }
            before.filter_map { |callback| chain.method(callback.name) }
                  .each { |each| callback(controller, each, frame) }
            code.run(method, NONE, [], {}, ivars: frame.ivars, dir: controller.path) if method
            code.within(frame) do
              @loads.pages.page(spec.action, {}, frame)
              pages = @app.render_sites.page_keys(controller.path, spec.action)
              @loads.pages.layout(layout_of(controller), frame) if pages.any?
            end
          end
        end

        def callback(controller, method, frame)
          had = frame.ivars.keys
          left = @left[method].find { |each| each[:had] == had && each[:times] >= ENOUGH }
          return frame.ivars.merge!(left[:ivars]) if left && !redefines?(controller, method)

          code.run(method, NONE, [], {}, ivars: frame.ivars, dir: controller.path)
          return if redefines?(controller, method)

          left = @left[method].find { |each| each[:had] == had }
          @left[method] << (left = { had: had, times: 0 }) if left.nil?
          left[:times] += 1
          left[:ivars] = frame.ivars.except(*had)
        end

        # Whether a class below the callback's defines something that the
        # methods from there on up call on themselves.
        def redefines?(controller, method)
          at = controller.chain.owners.index { |owner| owner.equal?(method.owner) } || 0
          below = controller.chain.owners.first(at).flat_map { |owner| owner.methods.keys }
          return at.zero? if below.empty?

          controller.chain.owners.drop(at).any? do |owner|
            called = @called[owner] ||= called(owner)
            below.any? { |name| called.include?(name) }
          end
        end

        def called(owner)
          rest = owner.methods.values.map(&:node)
          names = Set.new
          while (node = rest.pop)
            rest.concat(node.compact_child_nodes)
            next unless node.is_a?(Prism::CallNode)

            names << node.name.to_s if node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
          end
          names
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
              Gen::MailerScan.view_paths(info, @app.mailers).each do |dir|
                @app.render_sites.page_keys(dir, action.action_name).each { |key| @loads.pages.mail(key, ivars) }
              end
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
