# The agent access (`agent:` in config/routes.rb) as an extension of gen:
# gen/agent.rb while a route has `agent:`, and its lines in gen/app.rb.
require "cybertrain/generator/extension"
require "cybertrain/generator/agent_emitter"

module Cybertrain
  module Gen
    class AgentExtension < Extension
      def extension_name = "agent"

      # Without the access tokens' models an `agent:` route is refused, and so
      # is one whose action's permit gen cannot make a tool from.
      def extension_refusal(tree)
        no_tokens = AgentEmitter.refusal(tree.tree_root)
        return no_tokens unless no_tokens == ""

        AgentEmitter.permit_refusal(tree.tree_specs, tree.tree_controllers, tree.tree_concerns)
      end

      def extension_outputs(tree)
        out = Array.new(0) { ["", ""] }
        return out unless Cybertrain::Routes.agent_routes?

        out << [AgentEmitter::PATH, AgentEmitter.emit(tree.tree_specs, tree.tree_controllers, tree.tree_concerns,
                                                      tree.tree_models)]
        out
      end

      def extension_files = [[AgentEmitter::PATH, AgentEmitter::HEADER]]

      def extension_requires(root)
        out = Array.new(0) { "" }
        out << "cybertrain/agent" if Cybertrain::Routes.agent_routes?
        out
      end

      def extension_loads(root)
        out = Array.new(0) { "" }
        out << "agent" if Cybertrain::Routes.agent_routes?
        out
      end
    end
  end
end

Cybertrain::Gen::Extensions.register_extension(Cybertrain::Gen::AgentExtension.new)
