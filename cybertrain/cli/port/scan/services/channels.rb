require "cybertrain/cli/port/scan/services/class_bodies"

module Cybertrain
  module CLI
    module Port
      class ChannelScan < ClassScan
        HOOKS = %i[on_subscribe on_unsubscribe before_subscribe after_subscribe before_unsubscribe after_unsubscribe
                   after_connect after_disconnect].freeze
        # Methods the page does not call.
        OWN = %i[subscribed unsubscribed initialize].freeze
        BROADCASTS = {
          broadcast: :broadcast_rule, broadcast_to: :broadcast_to_rule, disconnect: :disconnect_rule
        }.freeze
        REJECTS = %i[reject reject_subscription].freeze

        private

        def scan
          each_class("app/channels/**/*.rb") do |path, body|
            scan_channel(path, body) if body.node.is_a?(Prism::ClassNode)
          end
          scan_files(BROADCASTS, "app/**/*.rb", "lib/**/*.rb")
        end

        def scan_channel(path, body)
          return scan_connection(path, body) if body.superclass == "ActionCable::Connection::Base"
          return hit("channels.base", path, body.node) if body.methods.empty? && body.macros.empty?

          before = @findings.size
          reject = Ast.calls(body.node).find { |call| call.receiver.nil? && REJECTS.include?(call.name) }
          hit("channels.access", path, reject) if reject
          hook = body.macros.find { |call| HOOKS.include?(call.name) } ||
                 body.methods.find { |method| method.name == :unsubscribed && method.body }
          hit("channels.hook", path, hook) if hook
          actions = body.methods.select { |method| body.public.include?(method.name) && !OWN.include?(method.name) }
          hit("channels.client_action", path, actions.first, actions.map(&:name).join(", ")) if actions.any?
          hit("channels.stream", path, body.node) if @findings.size == before
        end

        def scan_connection(path, body)
          empty = body.methods.empty? && body.macros.empty?
          identified = body.macros.find { |call| call.name == :identified_by }
          hit(empty ? "channels.base" : "channels.connection", path, identified || body.node)
        end

        def broadcast_rule(call)
          "channels.broadcast" if Ast.receiver(call).to_s.delete_prefix("::") == "ActionCable.server"
        end

        def broadcast_to_rule(call) = ("channels.broadcast" if Ast.receiver(call).to_s.end_with?("Channel"))

        def disconnect_rule(call) = ("channels.disconnect" if Ast.receiver(call).to_s.include?("remote_connections"))
      end
    end
  end
end
