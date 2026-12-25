require "base64"
require "json"
require "cybertrain/cast"
require "cybertrain/config"
require "cybertrain/http/json_body"
require "cybertrain/http/query"
require "cybertrain/middleware/host_authorization"
require "cybertrain/agent/arguments"
require "cybertrain/agent/dispatcher"
require "cybertrain/agent/mcp_tools"
require "cybertrain/agent/openapi"
require "cybertrain/agent/result"
require "cybertrain/agent/token_gate"

module Cybertrain
  module Agent
    # One JSON-RPC message of a client, read as far as it can be.
    # @api private
    class McpMessage
      # @return [String] the id as JSON ("7", "\"a\""), to be repeated as it
      #   came; "" when there is none or none can be read
      attr_accessor :mcp_id
      # @return [Boolean] whether the message has no id, so that it takes no
      #   answer
      attr_accessor :mcp_notice
      # @return [String]
      attr_accessor :mcp_method
      # @return [Hash{String => Object}]
      attr_accessor :mcp_params
      # @return [Hash{String => Object}] `_meta` of the params
      attr_accessor :mcp_meta
      # @return [Boolean] whether it is a request of 2026-07-28
      attr_accessor :mcp_modern

      def initialize
        @mcp_id = ""
        @mcp_notice = false
        @mcp_method = ""
        @mcp_params = Cast.empty_hash
        @mcp_meta = Cast.empty_hash
        @mcp_modern = false
      end
    end

    # The MCP door (Config#agent_path): the Model Context Protocol's
    # Streamable HTTP transport, over which an AI agent lists the tools and
    # calls them as the owner of its access token. One POST holds one
    # message and gets one JSON answer; there is no stream and no session.
    #
    # It serves two eras of the protocol. A request of 2026-07-28 names its
    # version in `_meta`, and in headers that have to agree. One without is
    # of an earlier version, whose client begins with `initialize` and may
    # leave out the version afterwards.
    #
    # What is wrong with the HTTP request (its method, its Origin, its token,
    # its type) is answered with the framework's own error body, since no
    # message has been read; what is wrong with the message, with a JSON-RPC
    # error. A tool that refuses or fails is neither: its result says so
    # (McpTools), for the model to read.
    # @api private
    class Mcp
      MODERN = "2026-07-28"
      # The versions that begin with `initialize`, the latest first.
      LEGACY = ["2025-11-25", "2025-06-18"]

      VERSION_KEY = "io.modelcontextprotocol/protocolVersion"
      CAPABILITIES_KEY = "io.modelcontextprotocol/clientCapabilities"
      SERVER_KEY = "io.modelcontextprotocol/serverInfo"

      PARSE_ERROR = -32_700
      INVALID_REQUEST = -32_600
      METHOD_NOT_FOUND = -32_601
      INVALID_PARAMS = -32_602
      INTERNAL_ERROR = -32_603
      HEADER_MISMATCH = -32_020
      UNSUPPORTED_VERSION = -32_022

      # The methods that are requests in some version: without an id they are
      # refused, as a call nobody hears of must not run.
      REQUESTS = ["server/discover", "initialize", "ping", "tools/list", "tools/call"]

      # How long a client may keep a list: five minutes, as the tools change
      # only when the application is deployed.
      LIST_TTL_MS = 300_000

      # The largest number an id may be. A longer one is no id a client keeps,
      # and writing a million digits out again takes seconds.
      MAX_ID = 9_223_372_036_854_775_807

      # What marks a Base64 value in a header.
      BASE64_START = "=?base64?"
      BASE64_END = "?="

      # The answer to a notification.
      ACCEPTED = 202

      # Why the application must not boot with the server at `path`: a route
      # of its own there would never run. "" when none has it. A pattern with
      # a parameter only loses this one path and stands.
      # @param path [String] Config#agent_path
      # @param router [Router]
      # @return [String]
      def self.path_problem(path, router)
        return "" if path.empty?

        # The Router takes "/mcp.json" for "/mcp".
        plain = path.end_with?(".json") ? path[0, path.size - 5].to_s : path
        router.routes.each do |route|
          pattern = route.path_pattern
          next unless pattern == path || pattern == plain

          return "agent_path (#{path.inspect}) is the path of the route #{route.verb} #{pattern}: give the MCP " \
                 "server another path (CYBERTRAIN_AGENT_PATH, or \"\" to turn it off)"
        end
        ""
      end

      # @param path [String] Config#agent_path; "" serves nothing
      # @param name [String] the application's name
      # @param release [String] Config#release
      # @param dispatcher [Dispatcher]
      # @param gate [TokenGate]
      # @param hosts [HostAuthorization] whose names a web page may come from
      def initialize(path, name, release, dispatcher, gate, hosts)
        @mcp_path = path
        version = release.empty? ? OpenApi::NO_RELEASE : release
        @server_info = "{\"name\":#{JSON.generate(name)},\"version\":#{JSON.generate(version)}}"
        @dispatcher = dispatcher
        @gate = gate
        @hosts = hosts
        @tools_text = ""
      end

      # @param request [Request]
      # @return [Boolean]
      def mcp_at?(request)
        !@mcp_path.empty? && request.path == @mcp_path
      end

      # @param request [Request]
      # @return [Result]
      def mcp_answer(request)
        unless request.method == "POST"
          out = Result.failure(405, "Method not allowed")
          out.result_headers["Allow"] = "POST"
          return out
        end
        return Result.failure(403, "This Origin may not use the MCP server") unless origin_allowed?(request)

        passage = @gate.gate_passage(request)
        refusal = passage.gate_refusal
        return refusal unless refusal.nil?

        grant = passage.gate_grant
        return @gate.gate_challenge if grant.nil?
        return Result.failure(415, "The Content-Type must be application/json") unless request.json?

        guarded_answer(request, grant)
      end

      private

      # Whether the request comes from no web page, or from one of a host the
      # application was told is its own (HostAuthorization's names, whatever
      # the port). The request's own Host proves nothing: with DNS rebinding
      # it is the attacker's name, as the Origin is. A forwarded host proves
      # as little.
      def origin_allowed?(request)
        origin = request.header("origin").to_s
        return true if origin.empty?
        return false unless TokenGate.plain_text?(origin)

        name = Config.origin_host(origin)
        !name.empty? && @hosts.allowed?(name)
      end

      # What fails outside an action (a body too large, a schema that cannot
      # be built) is reported, and answered in JSON.
      def guarded_answer(request, grant)
        message = McpMessage.new
        begin
          answer(message, request.decoded_body, request, grant)
        rescue StandardError => e
          fault = Dispatcher.fault(e, "agent")
          return fault if fault.result_status < 500

          failure(500, message, INTERNAL_ERROR, fault.result_message)
        end
      end

      def answer(message, text, request, grant)
        problem = read_message(message, text)
        return problem unless problem.nil?
        return notice_answer(message, request) if message.mcp_notice

        problem = version_problem(message, request)
        return problem unless problem.nil?

        method = message.mcp_method
        case method
        when "tools/list" then return tools_list(message)
        when "tools/call" then return tools_call(message, grant, request)
        when "server/discover" then return discover(message) if message.mcp_modern
        when "initialize" then return initialized(message) unless message.mcp_modern
        when "ping" then return complete(message, "") unless message.mcp_modern
        end
        # The earlier versions have no status of their own for this error.
        status = message.mcp_modern ? 404 : 200
        failure(status, message, METHOD_NOT_FOUND, "Unknown method: #{Arguments.short_name(method)}")
      end

      # Fills `message` from the body; the answer to one that is no message,
      # nil for one that is.
      def read_message(message, text)
        doc = parsed(text)
        return failure(400, message, PARSE_ERROR, "The body is not valid JSON") if doc == :unreadable

        case doc
        when Hash then fill_message(message, Cast.hash(doc))
        when Array
          failure(400, message, INVALID_REQUEST, "A batch is not taken: send one message in each request")
        else failure(400, message, INVALID_REQUEST, "The body must be a JSON-RPC message, an object")
        end
      end

      # The document, or :unreadable. This method does not yield
      # (spikes/NOTES.md rule 32).
      def parsed(text)
        JsonBody.parse(Query.utf8!(text))
      rescue StandardError
        :unreadable
      end

      def fill_message(message, members)
        # A response, or nothing known: its id is not of a request to answer.
        return failure(400, message, INVALID_REQUEST, "method must be a string") unless members.key?("method")

        message.mcp_notice = !members.key?("id")
        unless message.mcp_notice
          message.mcp_id = id_text(members["id"])
          if message.mcp_id.empty?
            return failure(400, message, INVALID_REQUEST, "id must be a string or a 64-bit integer")
          end
        end
        return failure(400, message, INVALID_REQUEST, "jsonrpc must be \"2.0\"") unless members["jsonrpc"] == "2.0"

        method = members["method"]
        return failure(400, message, INVALID_REQUEST, "method must be a string") unless method.is_a?(String)

        message.mcp_method = Cast.str(method)
        return nil unless members.key?("params")

        params = members["params"]
        return failure(400, message, INVALID_REQUEST, "params must be an object") unless params.is_a?(Hash)

        message.mcp_params = Cast.hash(params)
        return nil unless message.mcp_params.key?("_meta")

        meta = message.mcp_params["_meta"]
        return failure(400, message, INVALID_PARAMS, "params._meta must be an object") unless meta.is_a?(Hash)

        message.mcp_meta = Cast.hash(meta)
        nil
      end

      # A string or a 64-bit integer as JSON, "" for what may not be an id.
      def id_text(value)
        case value
        when String then JSON.generate(value)
        when Integer then value > MAX_ID || value < -MAX_ID - 1 ? "" : value.to_s
        else ""
        end
      end

      # The protocol has no answer to a notification, so one that means
      # nothing here is taken as well.
      def notice_answer(message, request)
        method = message.mcp_method
        if REQUESTS.include?(method)
          return failure(400, message, INVALID_REQUEST, "#{method} is a request and needs an id")
        end

        version = request.header("mcp-protocol-version").to_s
        return unsupported(message, version) unless version.empty? || supported?(version)

        Result.new(ACCEPTED, :empty, "")
      end

      # Settles which version the request is of; the answer to one that does
      # not say so as its version asks, nil when it does.
      def version_problem(message, request)
        header = request.header("mcp-protocol-version").to_s
        meta = message.mcp_meta
        if meta.key?(VERSION_KEY) || meta.key?(CAPABILITIES_KEY)
          return named_version_problem(message, request, header)
        end

        # No version is named: `initialize` asks for one in its params, and
        # what follows it may come without the header.
        if message.mcp_method == "initialize"
          return nil unless header == MODERN

          return mismatch(message, "MCP-Protocol-Version is #{MODERN}, which has no initialize")
        end
        if header == MODERN
          return failure(400, message, INVALID_PARAMS, "params._meta needs #{VERSION_KEY} and #{CAPABILITIES_KEY}")
        end
        return nil if header.empty? || LEGACY.include?(header)

        unsupported(message, header)
      end

      def named_version_problem(message, request, header)
        meta = message.mcp_meta
        value = meta[VERSION_KEY]
        unless value.is_a?(String)
          return failure(400, message, INVALID_PARAMS, "params._meta needs #{VERSION_KEY}, a string")
        end

        version = Cast.str(value)
        unless header.empty? || header == version
          return mismatch(message, "MCP-Protocol-Version is not the version in params._meta")
        end
        return unsupported(message, version) unless supported?(version)
        return nil if LEGACY.include?(version)

        message.mcp_modern = true
        unless meta[CAPABILITIES_KEY].is_a?(Hash)
          return failure(400, message, INVALID_PARAMS, "params._meta needs #{CAPABILITIES_KEY}, an object")
        end
        return mismatch(message, "The header MCP-Protocol-Version is missing") if header.empty?

        headers_problem(message, request)
      end

      # The headers that repeat the body for whoever routes the request
      # without reading it: a proxy must not see another call than the one
      # that runs.
      def headers_problem(message, request)
        method = request.header("mcp-method").to_s
        return mismatch(message, "The header Mcp-Method is missing") if method.empty?
        return mismatch(message, "Mcp-Method is not the method of the body") unless method == message.mcp_method
        return nil unless message.mcp_method == "tools/call"

        name = request.header("mcp-name").to_s
        return mismatch(message, "The header Mcp-Name is missing") if name.empty?

        # A name that is no string is the call's own error.
        asked = message.mcp_params["name"]
        return nil unless asked.is_a?(String)
        sent = header_text(name)
        return nil if !sent.empty? && sent == Cast.str(asked)

        mismatch(message, "Mcp-Name is not params.name")
      end

      # A header's value, decoded when it is marked as Base64; "" for one
      # that cannot be read.
      def header_text(value)
        return "" unless TokenGate.plain_text?(value)

        size = value.size - BASE64_START.size - BASE64_END.size
        return value unless size >= 0 && value.start_with?(BASE64_START) && value.end_with?(BASE64_END)

        decoded(value[BASE64_START.size, size].to_s)
      end

      def decoded(text)
        Query.utf8!(Base64.strict_decode64(text))
      rescue StandardError
        ""
      end

      def supported?(version)
        version == MODERN || LEGACY.include?(version)
      end

      def discover(message)
        complete(message, "\"supportedVersions\":#{JSON.generate([MODERN] + LEGACY)}," \
                          "\"capabilities\":{\"tools\":{}},#{cache_members}")
      end

      # The version the client asks for when it is here, else the latest that
      # begins as it does: the client then decides.
      def initialized(message)
        asked = message.mcp_params["protocolVersion"]
        unless asked.is_a?(String)
          return failure(200, message, INVALID_PARAMS, "params.protocolVersion must be a string")
        end

        version = Cast.str(asked)
        version = LEGACY[0] unless LEGACY.include?(version)
        complete(message, "\"protocolVersion\":#{JSON.generate(version)},\"capabilities\":{\"tools\":{}}," \
                          "\"serverInfo\":#{@server_info}")
      end

      # Every tool, on one page: which of them a user may call is the
      # actions' to say, when they are called.
      def tools_list(message)
        if message.mcp_params.key?("cursor")
          return failure(200, message, INVALID_PARAMS, "The list has one page, so there is no cursor to follow")
        end

        # Built on the first call: the models' rules are there once the
        # application has loaded. Two threads that both build it make the
        # same text.
        @tools_text = McpTools.list_members(Agent.tools) if @tools_text.empty?
        complete(message, message.mcp_modern ? "#{@tools_text},#{cache_members}" : @tools_text)
      end

      def cache_members
        "\"ttlMs\":#{LIST_TTL_MS},\"cacheScope\":\"private\""
      end

      def tools_call(message, grant, request)
        params = message.mcp_params
        asked = params["name"]
        return failure(200, message, INVALID_PARAMS, "params.name must be a string") unless asked.is_a?(String)

        name = Cast.str(asked)
        tool = Agent.tool_named(name)
        given = params["arguments"]
        if !tool.nil? && params.key?("arguments") && !given.is_a?(Hash)
          text = "params.arguments must be an object"
          @dispatcher.refuse_tool(tool, text, grant, request)
          return failure(200, message, INVALID_PARAMS, text)
        end

        members = given.is_a?(Hash) ? Cast.hash(given) : Cast.empty_hash
        if tool.nil?
          # Run all the same, for its line in the audit log.
          @dispatcher.run_tool(name, members, grant, request)
          return failure(200, message, INVALID_PARAMS, "Unknown tool: #{Arguments.short_name(name)}")
        end

        complete(message, result_members(tool, members, grant, request))
      end

      # The call and its answer. What raises here does so after the action,
      # whose own failures are Results already: an error of the protocol would
      # have the agent send a write again that was saved.
      def result_members(tool, members, grant, request)
        McpTools.call_members(tool, @dispatcher.run_tool(tool.tool_name, members, grant, request), members)
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
        McpTools.lost_members(tool)
      end

      # The answer whose `result` has `members`, JSON text without its
      # braces, and what 2026-07-28 asks of every result.
      def complete(message, members)
        out = +"{\"jsonrpc\":\"2.0\",\"id\":"
        out << message.mcp_id << ",\"result\":{"
        out << "\"resultType\":\"complete\"," if message.mcp_modern
        out << members
        out << ",\"_meta\":{\"#{SERVER_KEY}\":" << @server_info << "}" if message.mcp_modern
        out << "}}"
        Result.new(200, :json, out.to_s)
      end

      def unsupported(message, version)
        data = "{\"supported\":#{JSON.generate([MODERN] + LEGACY)}," \
               "\"requested\":#{JSON.generate(printable(version))}}"
        failure(400, message, UNSUPPORTED_VERSION, "Unsupported protocol version", data)
      end

      # A version as it was asked for; a header may hold any bytes.
      def printable(version)
        version.valid_encoding? ? Arguments.short_name(version) : ""
      end

      def mismatch(message, text)
        failure(400, message, HEADER_MISMATCH, text)
      end

      # A JSON-RPC error, with the message's id when it could be read.
      def failure(status, message, code, text, data = "")
        out = +"{\"jsonrpc\":\"2.0\","
        out << "\"id\":" << message.mcp_id << "," unless message.mcp_id.empty?
        out << "\"error\":{\"code\":" << code.to_s << ",\"message\":" << JSON.generate(text)
        out << ",\"data\":" << data unless data.empty?
        out << "}}"
        Result.new(status, :json, out.to_s)
      end
    end
  end
end
