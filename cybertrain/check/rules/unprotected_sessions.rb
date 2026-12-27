module Cybertrain
  module Check
    module Rules
      # A controller under ActionController::API, which has no CSRF check, that
      # looks up a record (who is asking, most often) by the session or a cookie
      # in an action that changes something. A warning: the cookie's SameSite
      # may be enough for the application.
      module UnprotectedSessions
        RULES = [
          Rule.new("csrf-unprotected-session", "warning",
                   "an ActionController::API controller that looks up a record by a cookie, without a CSRF check")
        ].freeze

        API = "ActionController::API"
        # The queries that a credential is looked up with.
        FINDERS = %i[find find_by find_by! where exists? find_signed find_signed! find_or_create_by].freeze
        SAFE = %w[GET HEAD OPTIONS].freeze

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
            @models = app.models.map(&:model)
          end

          def run
            return if @classes.unread || @classes.sets?(:csrf=)

            open = @routed.all.reject { |controller| controller.unread || !api?(controller) || checked?(controller) }
            return if open.empty?

            @classes.calls.each { |call| lookup(open, call) if FINDERS.include?(call.name) }
          end

          private

          def api?(controller) = controller.chain.owners.any? { |owner| owner.name == API }

          # Whether a line turns the check on, for some action at least, or
          # one that may be the controller's stands outside the class bodies.
          def checked?(controller)
            return true if @classes.calls.any? { |call| call.name == :protect_from_forgery && call.method }

            @routed.declarations(controller).any? do |declared|
              declared.name == :protect_from_forgery ||
                @routed.names(declared).any? { |_, node| node.unescaped == "verify_authenticity_token" }
            end
          end

          def lookup(open, call)
            line = closure_line(call) unless call.method
            return unless line || call.in_instance?
            return unless @models.include?(@classes.find(written(call.node.receiver), call.owner.nesting)&.name)

            node = credential(call.node.arguments, line ? line.node : call.method.body) or return
            running = open.select { |controller| controller.chain.include?(call.owner) }
            return if running.empty?

            pairs = @app.action_runs.of(call) unless line
            return @findings.leave_unjudged if line.nil? && pairs.nil?

            running.each do |controller|
              action = writes(controller).find do |each|
                line ? runs?(controller, line, each) : pairs.include?([controller.path, each])
              end
              return report(call, node, controller, action) if action
            end
          end

          # The callback line whose block or lambda the call stands in, nil for
          # none and for one that may not run.
          def closure_line(call)
            at = call.node.location
            call.owner&.declarations.to_a.find do |declared|
              inside = declared.node.location
              Controllers::CALLBACKS.key?(declared.name) && !declared.maybe && declared.source.equal?(call.source) &&
                inside.start_offset <= at.start_offset && at.end_offset <= inside.end_offset
            end
          end

          def runs?(controller, line, action)
            only, except = @routed.actions_of(line)
            callback = Controllers::Callback.new(Controllers::CALLBACKS[line.name], nil, nil, only, except, line)
            callback.applies?(action) && !@routed.skipped?(controller, callback, action)
          end

          def written(node)
            node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode) ? node.slice : :unread
          end

          # The actions that a request with a token would be asked for.
          def writes(controller)
            controller.routes.reject { |spec| SAFE.include?(spec.verb.to_s.upcase) }.map(&:action)
          end

          # The read of the session or of a cookie below node, or the one that
          # a local variable there was given; nil for none.
          def credential(node, body)
            return nil if node.nil?
            return node if stored?(node)

            if node.is_a?(Prism::LocalVariableReadNode)
              given = below(body).grep(Prism::LocalVariableWriteNode).select { |write| write.name == node.name }
              return nil unless given.size == 1

              value = converted(given.first.value)
              return stored?(value) ? value : nil
            end
            node.compact_child_nodes.each { |child| credential(child, body)&.then { |found| return found } }
            nil
          end

          # What `to_s` or `to_i` is called on: `session[:session_id].to_s` in
          # the generated sign-in.
          def converted(node)
            node = node.receiver while node.is_a?(Prism::CallNode) && %i[to_s to_i].include?(node.name) && node.receiver
            node
          end

          # `session[:user_id]`, `session.fetch(:user_id)`, `session.dig(:user, "id")`, `cookies.signed[:user_id]`.
          def stored?(node)
            return false unless node.is_a?(Prism::CallNode) && %i[[] fetch dig].include?(node.name) &&
                                node.receiver.is_a?(Prism::CallNode)

            from = node.receiver
            from = from.receiver if %i[signed encrypted permanent].include?(from.name)
            from.is_a?(Prism::CallNode) && from.receiver.nil? && from.arguments.nil? &&
              %i[session cookies].include?(from.name)
          end

          def below(node) = [node, *node.compact_child_nodes.flat_map { |child| below(child) }]

          def report(call, node, controller, action)
            from = node.slice.start_with?("session") ? "the session" : "a cookie"
            @findings.add("csrf-unprotected-session", call.source.span(node),
                          "#{controller.name}##{action} looks up a record by #{from}, and #{API} checks no CSRF token: " \
                          "only the cookie's SameSite keeps another site's page out",
                          fixes: [Fix.hint("declare protect_from_forgery with: :exception in #{controller.name}, or read " \
                                           "a credential the browser does not send by itself")])
          end
        end
      end
    end
  end
end
