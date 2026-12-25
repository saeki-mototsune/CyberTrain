require "json"
require "securerandom"
require "cybertrain/context"
require "cybertrain/session"
require "cybertrain/flash"
require "cybertrain/cookie_jar"
require "cybertrain/router"
require "cybertrain/http/json_body"
require "cybertrain/model"
require "cybertrain/i18n"
require "cybertrain/logger"
require "cybertrain/error_reporter"
require "cybertrain/http/client_error"
require "cybertrain/middleware/request_id"
require "cybertrain/agent/arguments"
require "cybertrain/agent/result"
require "cybertrain/agent/store"
require "cybertrain/agent/tool"

module Cybertrain
  module Agent
    # What the answer says of the record an action worked on, read once from
    # the controller's assigns.
    # @api private
    class RecordState
      # @return [String] the id and the to_param; "" when no stored record was
      #   found
      attr_accessor :state_id, :state_param
      # @return [Hash{String => Array<String>}] its messages by attribute
      attr_accessor :state_errors
      # @return [String] the messages as sentences
      attr_accessor :state_message
      # @return [Boolean] whether the database holds it
      attr_accessor :state_stored
      # @return [String] its id and the columns that were sent, as JSON
      attr_accessor :state_json

      def initialize
        @state_id = ""
        @state_param = ""
        @state_errors = Result.no_errors
        @state_message = ""
        @state_stored = false
        @state_json = "{}"
      end
    end

    # Runs an action of the application for the user of an access token: the
    # router gets a request of its own, without the cookies, the session or
    # the CSRF token of the one that asked, and what the action did becomes a
    # Result. Every call writes one line of the audit log (Store).
    #
    # The outcome is read from what the controller recorded (AgentCall, the
    # record's errors, flash[:alert]) before the status: an action written
    # for a browser answers a success and a refusal alike with a redirect.
    # @api private
    class Dispatcher
      # JSON where the action has it, else its HTML. Never JSON alone: an
      # action that has only HTML would answer 406 after it has saved.
      ACCEPT = "application/json, text/html"

      VERBS = ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"]

      # Headers of the outer request the action does not see: the browser's
      # identity, the token, what would answer 304 or a part, and what
      # describes the body and the connection.
      DROPPED_REQUEST_HEADERS = [
        "cookie", "authorization", "proxy-authorization", "accept", "content-type", "content-length",
        "content-encoding", "transfer-encoding", "range", "if-match", "if-none-match", "if-modified-since",
        "if-unmodified-since", "if-range"
      ]

      # Headers of the action's answer that are written anew, or not at all.
      DROPPED_ANSWER_HEADERS = [
        "set-cookie", "location", "content-type", "content-length", "cache-control", "etag", "last-modified",
        "retry-after", "transfer-encoding", "www-authenticate"
      ]

      # The longest id of a record in the audit log: a path may hold anything.
      MAX_RECORD_ID = 255

      # @param router [Router]
      def initialize(router)
        @router = router
        # The jar has no cookie to read. The key lets cookies.signed answer
        # nil instead of raising, and nothing it signs leaves the process.
        @jar_key = SecureRandom.random_bytes(32)
      end

      # Runs the action behind `verb` and `path`.
      # @param tool_name [String] the only tool that may answer; "" leaves it
      #   to the route
      # @param verb [String]
      # @param path [String] with its query string
      # @param json_body [String] the action's arguments under the tool's key,
      #   "" for none
      # @param grant [Grant]
      # @param outer_request [Request] whose address, id and headers the
      #   action sees
      # @return [Result]
      def run(tool_name, verb, path, json_body, grant, outer_request)
        perform(tool_name, verb, path, json_body, nil, grant, outer_request)
      end

      # Runs the action the request itself names.
      # @param request [Request]
      # @param grant [Grant]
      # @return [Result]
      def run_request(request, grant)
        query = request.query_string
        path = query.empty? ? request.path : "#{request.path}?#{query}"
        refusal = body_refusal(request)
        text = refusal.nil? && !read_verb?(request.method) ? request.decoded_body : ""
        perform("", request.method, path, text, refusal, grant, request)
      end

      # The answer to an exception, reported as the error pages report it. A
      # client's fault keeps its status and message; anything else is a 500
      # that does not repeat the message.
      # @param error [StandardError]
      # @param where [String]
      # @return [Result]
      def self.fault(error, where)
        status = ClientError.classify(error, Cybertrain.logger)
        return Result.failure(status, error.message) if status < 500

        Cybertrain.error.report_unhandled(error, where, ErrorReporter::NO_CONTEXT)
        Result.failure(500, "Internal server error")
      end

      private

      def read_verb?(verb)
        verb == "GET" || verb == "HEAD"
      end

      # Why the request's body cannot be read, nil when it can (a read's body
      # is not looked at).
      def body_refusal(request)
        return nil if read_verb?(request.method)

        if !request.json? && (request.method != "DELETE" || !request.body.empty?)
          return Result.failure(415, "The Content-Type of a write must be application/json")
        end
        Query.utf8!(request.decoded_body)
        nil
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
      end

      # `refusal` is what the caller found wrong with the request already;
      # a path no tool has is reported before it.
      def perform(tool_name, verb, path, text, refusal, grant, outer)
        probe = new_context(verb, path, "", grant, tool_name, outer)
        route = @router.matched_route(probe)
        tool = tool_of(route, probe)
        entry = Entry.new(grant)
        entry.agent_request_id = outer.request_id
        entry.agent_client_ip = outer.client_ip
        known_verb = VERBS.include?(verb) ? verb : ""
        entry.agent_route = route.nil? ? known_verb : "#{verb} #{route.path_pattern}"
        return record_refusal(entry, Result.failure(404, "Not found")) if route.nil? || tool.nil?

        captured = probe.route_params
        entry.agent_tool = tool.tool_name
        id = captured["id"].to_s
        entry.agent_record_id = id[0, MAX_RECORD_ID].to_s
        members = Cast.empty_hash
        problem = refusal
        if problem.nil?
          problem = query_refusal(tool, probe.request.query_string)
          if problem.nil? && !text.strip.empty?
            problem = document_refusal(text)
            members = Cast.hash(JsonBody.parse(text)) if problem.nil?
          end
          entry.agent_arguments = argument_names(tool, probe.request.query_string, members) if problem.nil?
          if problem.nil? && (tool.tool_body? || !members.empty?)
            errors = Arguments.check_body(tool, members)
            problem = Result.invalid(errors) unless errors.empty?
          end
        end
        return record_refusal(entry, problem) unless problem.nil?

        body = tool.tool_body? ? JSON.generate(Arguments.action_body(tool, members)) : ""
        event = start_event(entry)
        # A write that would leave no trace is not made.
        if event < 1 && !read_verb?(verb)
          return Result.failure(503, "The audit log cannot be written, so the action was not run")
        end

        ctx = new_context(verb, path, body, grant, tool.tool_name, outer)
        run_recorded(event, entry, tool, ctx, members)
      end

      # The tool of the route that takes the request, nil when a program may
      # not have it. The router would answer the same; asked here, the
      # arguments are checked before the action runs.
      def tool_of(route, probe)
        call = probe.agent_call
        return nil if route.nil? || call.nil? || !route.takes_agent?(call)

        extension = route.matched_extension(probe.request.path_segments)
        return nil unless extension.empty? || extension == "json"

        Agent.tool_named(route.agent_tool)
      end

      def new_context(verb, path, body, grant, tool_name, outer)
        headers = Result.no_headers
        outer.headers.each_key do |name|
          headers[name] = outer.headers[name].to_s unless DROPPED_REQUEST_HEADERS.include?(name.downcase)
        end
        headers["accept"] = ACCEPT
        headers["content-type"] = "application/json" unless body.empty?
        request = Request.new(verb, path, headers, body, outer.remote_addr, outer.http_version)
        request.request_id = outer.request_id
        request.log_context = outer.log_context
        ctx = Context.new(request)
        ctx.session = Session.new
        ctx.flash = Flash.new
        ctx.cookie_jar = CookieJar.new(Result.no_headers, ctx.response, signed_key: @jar_key, encrypted_key: @jar_key)
        ctx.agent_call = AgentCall.new(grant.agent_user_id, tool_name)
        ctx
      end

      def query_refusal(tool, query)
        return nil if query.empty?

        if tool.tool_verb != "GET"
          return Result.failure(400, "A write takes its arguments in the body, not in the query string")
        end
        errors = Arguments.check_query(tool, query)
        errors.empty? ? nil : Result.invalid(errors)
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
      end

      def document_refusal(text)
        case JsonBody.parse(text)
        when Hash then nil
        else Result.failure(400, "The body must be a JSON object")
        end
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
      end

      def argument_names(tool, query, members)
        names = Field.no_words
        tool.tool_path_names.each { |name| names << name }
        Arguments.query_names(tool, query).each { |name| names << name }
        Arguments.body_names(tool, members).each { |name| names << name }
        names.join(" ")
      end

      # The line of a call that is refused before the action: it is written
      # when it can be, and the refusal stands either way.
      def record_refusal(entry, result)
        event = start_event(entry)
        finish_event(event, entry, result)
        result
      end

      # @return [Integer] the line's id, 0 when it could not be written
      def start_event(entry)
        Agent.store.start_agent_event(entry)
      rescue StandardError => e
        Dispatcher.fault(e, "agent audit log")
        0
      end

      def finish_event(event, entry, result)
        return nil if event < 1

        entry.agent_status = result.result_status
        entry.agent_result = result.result_word
        record_id = result.result_record_id
        entry.agent_record_id = record_id[0, MAX_RECORD_ID].to_s unless record_id.empty?
        Agent.store.finish_agent_event(event, entry)
        nil
      rescue StandardError => e
        # The action has run and its answer stands: the line keeps no result.
        Dispatcher.fault(e, "agent audit log")
        nil
      end

      # The action, with its line of the audit log completed whatever ends it
      # (an exception outside StandardError passes through as a 500). This
      # method does not yield (spikes/NOTES.md rule 32).
      def run_recorded(event, entry, tool, ctx, members)
        result = Result.failure(500, "Internal server error")
        result = run_scoped(tool, ctx, members)
        result
      ensure
        finish_event(event, entry, result)
      end

      # The action, with the thread's locale and the log's `where` put back
      # after it: a caller may run several actions in one request.
      def run_scoped(tool, ctx, members)
        locale = I18n.locale
        scope = Logger.current_scope
        where = scope.scope_where
        fault = route_action(ctx)
        fault.nil? ? result_of(tool, ctx, members) : fault
      ensure
        I18n.locale = locale
        scope.scope_where = where
      end

      # nil when the router returned.
      def route_action(ctx)
        @router.call(ctx)
        nil
      rescue StandardError => e
        Dispatcher.fault(e, RequestId.where_for(ctx))
      end

      def result_of(tool, ctx, members)
        call = ctx.agent_call
        return Result.failure(500, "Internal server error") if call.nil?

        status = ctx.response.status
        alert = alert_of(ctx.flash)
        write = tool.tool_verb != "GET"
        case call.agent_outcome
        when :limited then return Result.limited(call.agent_retry_after)
        when :refused then return Result.failure(403, "This action is not open to access tokens")
        when :none
          return status >= 400 ? refused_by_action(ctx.response) : Result.failure(404, "Not found")
        when :halted
          return status >= 400 ? refused_by_action(ctx.response) : forbidden(alert)
        end

        state = RecordState.new
        state = record_state(call.agent_assigns[tool.tool_record_name], tool, members) if write
        out = finished_result(tool, ctx, call.agent_outcome == :raised, state, alert)
        out.result_record_id = state.state_id
        out
      end

      # The result of an action that ran to its end, or raised what a
      # rescue_from handler answered.
      def finished_result(tool, ctx, raised, state, alert)
        response = ctx.response
        status = response.status
        write = tool.tool_verb != "GET"
        return invalid_record(state) unless state.state_errors.empty?

        if raised
          return refused_by_action(response) if status >= 400
          return forbidden(alert) if status >= 300

          return Result.failure(500, "Internal server error")
        end
        return Result.failure(422, alert) if !alert.empty? && (write || (status >= 300 && status < 400))
        # The action has no format to answer in, and has saved by then.
        return written(tool, ctx, state) if write && status == 406 && state.state_stored == (tool.tool_kind != :delete)
        return refused_by_action(response) if status >= 400

        write ? written(tool, ctx, state) : read_answer(response)
      end

      def alert_of(flash)
        return "" if flash.nil?

        shown = flash["alert"].to_s
        shown.empty? ? flash.queued_value("alert").to_s : shown
      end

      def forbidden(alert)
        Result.failure(403, alert.empty? ? "Not allowed" : alert)
      end

      def invalid_record(state)
        Result.failure(422, state.state_message, state.state_errors)
      end

      # The calls on the record stay inside the `when` that narrows it
      # (spikes/NOTES.md rule 71).
      def record_state(value, tool, members)
        out = RecordState.new
        case value
        when Cybertrain::Model
          out.state_stored = value.persisted?
          errors = value.errors
          errors.keys.each { |name| out.state_errors[Key.string_of(name)] = errors[name].dup }
          out.state_message = errors.full_messages.join("; ")
          if out.state_stored || tool.tool_kind == :delete
            out.state_id = value.id.to_s
            out.state_param = value.to_param.to_s
          end
          names = ["id"]
          Arguments.body_names(tool, members).each { |name| names << name }
          out.state_json = value.to_json(only: names) if out.state_stored
        end
        out
      end

      # The action's own refusal: its JSON as it is, else its status with a
      # plain text as the message. A page is not repeated.
      def refused_by_action(response)
        status = response.status
        type = response.header("Content-Type").to_s
        body = response.body
        if json_type?(type) && !body.empty?
          out = Result.new(status, :error, body)
          out.result_content_type = type
          out.result_headers = own_headers(response)
          out.result_message = Response.status_text(status)
        else
          plain = type.empty? || type.start_with?("text/plain")
          text = plain ? body.strip : ""
          out = Result.failure(status, text.empty? ? Response.status_text(status) : text)
        end
        out.result_retry_after = Params.parse_int(response.header("Retry-After").to_s, 0)
        out
      end

      def read_answer(response)
        status = response.status
        if status >= 300
          target = response.header("Location").to_s
          out = Result.failure(status, "Redirected to #{target}")
          out.result_location = target
          return out
        end
        return Result.failure(406, "The action streams its answer") if response.streaming?

        answer_of(response)
      end

      # A success in the action's own words.
      def answer_of(response)
        type = response.header("Content-Type").to_s
        kind = json_type?(type) ? :json : :html
        kind = :empty if response.body.empty?
        out = Result.new(response.status, kind, response.body)
        out.result_content_type = type unless type.empty?
        out.result_headers = own_headers(response)
        out
      end

      def written(tool, ctx, state)
        response = ctx.response
        return Result.new(204, :empty, "") if tool.tool_kind == :delete

        type = response.header("Content-Type").to_s
        if response.status < 300 && json_type?(type) && !response.body.empty?
          out = answer_of(response)
          out.result_location = response.header("Location").to_s
          return out
        end
        out = Result.new(tool.tool_kind == :create ? 201 : 200, :json, state.state_json)
        if tool.tool_kind == :create && !state.state_param.empty?
          out.result_location = record_path(tool, ctx.route_params, state.state_param)
        end
        out
      end

      # Where a created record is read: the pattern of the tool that gets it,
      # filled with the create's own segments and the record.
      def record_path(tool, captured, param)
        pattern = reading_pattern(tool, captured)
        out = +""
        segments = pattern.split("/")
        i = 0
        while i < segments.size
          segment = segments[i].to_s
          out << "/" if i > 0
          if !segment.start_with?(":")
            out << segment
          else
            name = segment[1, segment.size - 1].to_s
            value = i == segments.size - 1 ? param : captured[name].to_s
            out << Router.escape_segment(value)
          end
          i += 1
        end
        out.to_s
      end

      # The get tool of the same path (a singular resource) or right below it,
      # else one of the same record whose parents the create names (a shallow
      # route), else the record below the collection.
      def reading_pattern(tool, captured)
        below = "#{tool.tool_pattern}/:"
        elsewhere = "#{tool.tool_pattern}/:id"
        tools = Agent.tools
        i = tools.size - 1
        while i >= 0
          other = tools[i]
          i -= 1
          next unless other.tool_kind == :get

          pattern = other.tool_pattern
          return pattern if pattern == tool.tool_pattern || pattern.start_with?(below)

          names = other.tool_path_names
          parents = names.first(names.empty? ? 0 : names.size - 1)
          same = other.tool_record_name == tool.tool_record_name
          elsewhere = pattern if same && parents.all? { |name| captured.key?(name) }
        end
        elsewhere
      end

      def own_headers(response)
        out = Result.no_headers
        response.headers.each_key do |name|
          out[name] = response.headers[name].to_s unless DROPPED_ANSWER_HEADERS.include?(name.downcase)
        end
        out
      end

      def json_type?(type)
        media = type.split(";")[0].to_s.strip.downcase
        media == "application/json" || media.end_with?("+json")
      end
    end
  end
end
