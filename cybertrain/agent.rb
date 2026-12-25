# Cybertrain::Agent -- the actions a program may call with a user's access
# token (`agent:` in config/routes.rb). gen/app.rb requires this file and
# gen/agent.rb, which registers a Tool per opted-in action and the
# application's Store.
require "cybertrain/feature"
require "cybertrain/middleware/host_authorization"
require "cybertrain/middleware/static"
require "cybertrain/rate_limit"
require "cybertrain/agent/schema"
require "cybertrain/agent/tool"
require "cybertrain/agent/store"
require "cybertrain/agent/token_gate"
require "cybertrain/agent/mcp"
require "cybertrain/agent/access"

module Cybertrain
  # What programs may do in the application on a user's behalf.
  # @api private
  module Agent
    # Constants, which Spinel roots for the collector (spikes/NOTES.md rule
    # 64), seeded with the element type and emptied (rule 9).
    TOOLS = Array.new(0) { Tool.new("", :list, "", "", "", "", [""], Field.no_fields, [""], "") }

    @store = Store.new

    # The tools, in the order config/routes.rb draws them.
    # @return [Array<Tool>]
    def self.tools
      TOOLS
    end

    # The tool named `name`, nil for none.
    # @param name [String]
    # @return [Tool, nil]
    def self.tool_named(name)
      TOOLS.each { |tool| return tool if tool.tool_name == name }
      nil
    end

    # Adds a tool; gen/agent.rb calls it.
    # @param tool [Tool]
    # @return [nil]
    def self.register_tool(tool)
      TOOLS << tool
      nil
    end

    # @return [Store]
    def self.store
      @store
    end

    # @param store [Store]
    def self.store=(store)
      @store = store
    end
  end

  # The agent subsystem's place among the features.
  # @api private
  class AgentFeature < Feature
    def feature_name
      "agent"
    end

    def feature_rank
      60
    end

    def boot_problem(config)
      Agent::OpenApi.path_problem(config.openapi_path)
    end

    # The document and the MCP server are answered before the health check,
    # the stream endpoint and the routes, and would hide what has their path.
    def feature_route_problem(router, config)
      return "" if Agent.tools.empty?

      problem = path_clash("openapi_path", config.openapi_path, config)
      return problem unless problem.empty?

      problem = path_clash("agent_path", config.agent_path, config)
      return problem unless problem.empty?

      path = config.agent_path
      if !path.empty? && path == config.openapi_path
        return "agent_path must differ from openapi_path (both are #{path.inspect})"
      end

      Agent::Mcp.path_problem(path, router)
    end

    # Nothing to answer, and nothing in the request's way, without a tool.
    def feature_entry(app, router, config, name)
      return nil if Agent.tools.empty?

      files = config.static_files ? Static.new(app, config.public_root) : nil
      openapi = Agent::OpenApi.new(config.openapi_path, name, config.release, router, files)
      gate = Agent::TokenGate.new(name, config.agent_rate_limit, config.agent_failure_limit)
      # The names of the host check, where it is on: elsewhere no host is
      # known to be the application's. The uploads' own host is left out, as
      # a page there is a user's file.
      names = config.host_check? ? config.allowed_hosts + config.hosts_from_env : Agent::Field.no_words
      hosts = HostAuthorization.new(app, names)
      dispatcher = Agent::Dispatcher.new(router)
      mcp = Agent::Mcp.new(config.agent_path, name, config.release, dispatcher, gate, hosts)
      Agent::Access.new(app, dispatcher, gate, openapi, mcp)
    end

    private

    # Which of the framework's own paths the one of the setting `name` hides.
    def path_clash(name, path, config)
      return "" if path.empty?
      return "#{name} must differ from health_path (both are #{path.inspect})" if path == config.health_path
      return "#{name} must differ from stream_path (both are #{path.inspect})" if path == config.stream_path

      ""
    end
  end
end

Cybertrain::Features.register_feature(Cybertrain::AgentFeature.new)
