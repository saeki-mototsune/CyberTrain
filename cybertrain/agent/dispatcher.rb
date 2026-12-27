require "json"
require "securerandom"
require "cybertrain/context"
require "cybertrain/session"
require "cybertrain/flash"
require "cybertrain/cookie_jar"
require "cybertrain/router"
require "cybertrain/http/json_body"
require "cybertrain/dirty"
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
      # @return [Boolean] whether the controller made the record known
      attr_accessor :state_found
      # @return [String] the id and the to_param; "" when no stored record was
      #   found
      attr_accessor :state_id, :state_param
      # @return [Hash{String => Array<String>}] its messages by attribute
      attr_accessor :state_errors
      # @return [String] the messages as sentences
      attr_accessor :state_message
      # @return [Boolean] whether the database holds it
      attr_accessor :state_stored
      # @return [Boolean] whether the record itself shows that the write did
      #   not take place: a create's is not stored, an update's waits to be,
      #   a delete's row is there and no save of it is seen
      attr_accessor :state_unsaved
      # @return [Boolean] whether the record itself shows that the write took
      #   place, whatever the action answered
      attr_accessor :state_proven
      # @return [String] its id and the columns that were sent, as JSON
      attr_accessor :state_json

      def initialize
        @state_found = false
        @state_id = ""
        @state_param = ""
        @state_errors = Result.no_errors
        @state_message = ""
        @state_stored = false
        @state_unsaved = false
        @state_proven = false
        @state_json = "{}"
      end
    end

    # A call made ready for its action, or refused.
    # @api private
    class Preparation
      # @return [String] the only tool that may answer; "" leaves it to the
      #   route
      attr_accessor :ready_name
      # @return [Hash{String => String}] what the segments of the path have to
      #   be read as; empty when only the path is known
      attr_accessor :ready_captures
      # @return [String] the path, with its query string
      attr_accessor :ready_path
      # @return [Tool, nil]
      attr_accessor :ready_tool
      # @return [Hash{String => Object}] the body, parsed
      attr_accessor :ready_members
      # @return [String] the body the action gets
      attr_accessor :ready_body
      # @return [Result, nil] why the action does not run
      attr_accessor :ready_refusal

      # @param name [String]
      # @param path [String]
      def initialize(name, path)
        @ready_name = name
        @ready_captures = Result.no_headers
        @ready_path = path
        @ready_tool = nil
        @ready_members = Cast.empty_hash
        @ready_body = ""
        @ready_refusal = nil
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

      # The longest name of an unknown tool that the audit log keeps.
      MAX_TOOL_NAME = 64

      UNREAD_RECORD = "The action finished, but its record could not be read: nothing confirms that it was saved."
      NO_FORMAT = "The action has no answer in a format a program reads; it may have saved its changes"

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
        entry = entry_for(verb, grant, outer_request)
        perform(entry, Preparation.new(tool_name, path), verb, json_body, grant, outer_request)
      end

      # Runs the tool `name` with its arguments side by side. Whatever refuses
      # the call, an unknown name included, leaves a line in the audit log.
      # @param name [String] as the client sent it
      # @param members [Hash{String => Object}] the arguments, parsed JSON
      # @param grant [Grant]
      # @param request [Request] the client's, whose address, id and headers
      #   the action sees
      # @return [Result]
      def run_tool(name, members, grant, request)
        entry = entry_for("", grant, request)
        tool = Agent.tool_named(name)
        if tool.nil?
          entry.agent_tool = Dispatcher.loggable_name(name)
          return record_refusal(entry, Result.failure(404, "There is no such tool"))
        end

        name_tool(entry, tool)
        ready = Preparation.new(tool.tool_name, "")
        failure = arguments_fault(ready, entry, tool, members)
        problem = failure.nil? ? ready.ready_refusal : failure
        return record_refusal(entry, problem) unless problem.nil?

        perform(entry, ready, tool.tool_verb, ready.ready_body, grant, request)
      end

      # Writes the line of a call to `tool` that a door refuses itself, as
      # what came with it cannot be arguments.
      # @param tool [Tool]
      # @param message [String] without anything the client sent
      # @param grant [Grant]
      # @param request [Request]
      # @return [Result]
      def refuse_tool(tool, message, grant, request)
        entry = entry_for("", grant, request)
        name_tool(entry, tool)
        record_refusal(entry, Result.failure(400, message))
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
        entry = entry_for(request.method, grant, request)
        ready = Preparation.new("", path)
        ready.ready_refusal = refusal
        perform(entry, ready, request.method, text, grant, request)
      end

      # An unknown tool's name as the audit log keeps it: a client may send
      # anything as one, its access token included, so "" for what does not
      # look like a name, is too long for one or holds the prefix of a token. Read
      # by bytes: it may not be UTF-8.
      # @param name [String]
      # @return [String]
      def self.loggable_name(name)
        text = name.to_s # a fresh local for the byte scan (spikes/NOTES.md rule 62)
        return "" if text.bytesize > MAX_TOOL_NAME

        i = 0
        while i < text.bytesize
          byte = text.getbyte(i).to_i
          letter = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)
          return "" unless letter || (byte >= 48 && byte <= 57) || byte == 95
          return "" if TokenGate.prefix_at?(text, i)

          i += 1
        end
        text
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

      # The line of a call, as far as it is known before its route. `verb` is
      # "" where the request's says nothing of the action.
      def entry_for(verb, grant, outer)
        entry = Entry.new(grant)
        entry.agent_route = verb if VERBS.include?(verb)
        entry.agent_request_id = outer.request_id
        entry.agent_client_ip = outer.client_ip
        entry
      end

      def name_tool(entry, tool)
        entry.agent_tool = tool.tool_name
        entry.agent_route = "#{tool.tool_verb} #{tool.tool_pattern}"
        nil
      end

      # Turns the arguments of run_tool into a path and a body; the answer to
      # what that raised (text that is not UTF-8), nil when nothing did.
      def arguments_fault(ready, entry, tool, members)
        place_arguments(ready, entry, tool, members)
        nil
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
      end

      def place_arguments(ready, entry, tool, members)
        entry.agent_arguments = Arguments.flat_names(tool, members).join(" ")
        captures = ready.ready_captures
        tool.tool_path_names.each do |name|
          value = members[name]
          captures[name] = Cast.str(value) if Arguments.path_problem(value).empty?
        end
        entry.agent_record_id = captures["id"].to_s[0, MAX_RECORD_ID].to_s
        errors = Arguments.check_flat(tool, members)
        unless errors.empty?
          ready.ready_refusal = Result.invalid(errors)
          return nil
        end

        query = Result.no_headers
        tool.tool_query_names.each { |name| query[name] = Cast.str(members[name]) if members.key?(name) }
        path = filled_path(tool.tool_pattern, captures, "")
        ready.ready_path = query.empty? ? path : "#{path}?#{Query.encode(query)}"
        return nil unless tool.tool_body?

        body = Arguments.wrapped_body(tool, members)
        if Arguments.nothing_to_write?(tool, body)
          names = tool.tool_fields.map { |field| field.field_name }
          way = names.empty? ? "this tool has no arguments that are written" : "give at least one of #{names.join(", ")}"
          ready.ready_refusal = Result.failure(422, "There is nothing to write: #{way}")
          return nil
        end
        ready.ready_body = JSON.generate(body)
        nil
      end

      # The entry has what the caller knows of the call. A refusal in `ready`
      # is what it found wrong with the request already; a path no tool has is
      # reported before it.
      def perform(entry, ready, verb, text, grant, outer)
        tool_name = ready.ready_name
        path = ready.ready_path
        probe = new_context(verb, path, "", grant, tool_name, outer)
        failure = preparation_fault(ready, entry, probe, text)
        problem = failure.nil? ? ready.ready_refusal : failure
        return record_refusal(entry, problem) unless problem.nil?

        tool = ready.ready_tool
        return record_refusal(entry, Result.failure(404, "Not found")) if tool.nil?

        event = start_event(entry)
        # A write that would leave no trace is not made.
        if event < 1 && !read_verb?(verb)
          return Result.failure(503, "The audit log cannot be written, so the action was not run")
        end

        ctx = new_context(verb, path, ready.ready_body, grant, tool.tool_name, outer)
        run_recorded(event, entry, tool, ctx, ready.ready_members)
      end

      # Prepares the call; the answer to what a step raised (a path, a query
      # or a body that cannot be read), nil when none did. The entry has what
      # was known by then, so that such a call leaves its line too.
      def preparation_fault(ready, entry, probe, text)
        prepare(ready, entry, probe, text)
        nil
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
      end

      def prepare(ready, entry, probe, text)
        query = probe.request.query_string
        route = @router.matched_route(probe)
        entry.agent_route = "#{probe.request.method} #{route.path_pattern}" unless route.nil?
        tool = tool_of(route, probe, ready.ready_captures)
        if tool.nil?
          ready.ready_refusal = Result.failure(404, "Not found")
          return nil
        end
        ready.ready_tool = tool
        entry.agent_tool = tool.tool_name
        id = probe.route_params["id"].to_s
        entry.agent_record_id = id[0, MAX_RECORD_ID].to_s
        return nil unless ready.ready_refusal.nil?

        problem = query_refusal(tool, query)
        problem = take_document(ready, text) if problem.nil? && !text.strip.empty?
        ready.ready_refusal = problem
        return nil unless problem.nil?

        members = ready.ready_members
        entry.agent_arguments = argument_names(tool, query, members)
        if tool.tool_body? || !members.empty?
          errors = Arguments.check_body(tool, members)
          unless errors.empty?
            ready.ready_refusal = Result.invalid(errors)
            return nil
          end
        end
        ready.ready_body = JSON.generate(Arguments.action_body(tool, members)) if tool.tool_body?
        nil
      end

      # The tool of the route that takes the request, nil when a program may
      # not have it. The router would answer the same; asked here, the
      # arguments are checked before the action runs.
      def tool_of(route, probe, captures)
        call = probe.agent_call
        return nil if route.nil? || call.nil? || !route.takes_agent?(call)

        extension = route.matched_extension(probe.request.path_segments)
        return nil unless extension.empty? || extension == "json"
        # An id with a dot ("3.json") is not the record before the dot.
        return nil unless captures.keys.all? { |name| probe.route_params[name].to_s == captures[name] }

        Agent.tool_named(route.agent_tool)
      end

      def new_context(verb, path, body, grant, tool_name, outer)
        headers = Result.no_headers
        outer.headers.each do |name, value|
          headers[name] = value unless DROPPED_REQUEST_HEADERS.include?(name.downcase)
        end
        headers["accept"] = ACCEPT
        headers["content-type"] = "application/json" unless body.empty?
        request = Request.new(verb, path, headers, body, outer.remote_addr, outer.http_version)
        request.request_id = outer.request_id
        request.log_context = outer.log_context
        ctx = Context.new(request)
        ctx.session = Session.new
        ctx.flash = Flash.new
        ctx.cookie_jar = CookieJar.new(Result.no_headers, ctx.response, signed_key: @jar_key, encrypted_key: @jar_key,
                                                                      host: request.host)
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
      end

      # Parses the body into `ready`; why it cannot be one, nil when it can.
      def take_document(ready, text)
        doc = JsonBody.parse(text)
        case doc
        when Hash
          ready.ready_members = Cast.hash(doc)
          nil
        else Result.failure(400, "The body must be a JSON object")
        end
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
        fault.nil? ? result_of(tool, ctx, members) : with_record(fault, tool, ctx)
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

      # What a write that raised answers, with the id of its record: it may
      # have saved before that.
      def with_record(fault, tool, ctx)
        call = ctx.agent_call
        return fault if call.nil? || tool.tool_verb == "GET"

        fault.result_record_id = stored_id(call.agent_assigns[tool.tool_record_name])
        fault
      end

      def stored_id(value)
        case value
        when Cybertrain::Model then value.persisted? ? value.id.to_s : ""
        else ""
        end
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
        # The action has no format to answer in. It has saved by then, or it
        # has not: only the record tells.
        no_format = write && status == 406
        if state.state_unsaved && (status < 400 || no_format) && !own_json?(response)
          deleting = tool.tool_kind == :delete
          return Result.failure(422, deleting ? "The record is still there" : "The record was not saved")
        end
        return written(tool, ctx, state) if no_format && state.state_proven
        if no_format && !json_body?(response)
          out = Result.failure(status, NO_FORMAT)
          out.result_unconfirmed = true
          return out
        end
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
          out.state_found = true
          out.state_stored = value.persisted?
          errors = value.errors
          errors.keys.each { |name| out.state_errors[Key.string_of(name)] = errors[name].dup }
          out.state_message = errors.full_messages.join("; ")
          if out.state_stored || tool.tool_kind == :delete
            out.state_id = value.id.to_s
            out.state_param = value.to_param.to_s
          end
          sent = Arguments.body_names(tool, members)
          names = ["id"]
          sent.each { |name| names << name }
          out.state_json = value.to_json(only: names) if out.state_stored
          case tool.tool_kind
          when :create
            out.state_unsaved = !out.state_stored
            out.state_proven = out.state_stored
          when :delete
            # A record that is kept and marked as deleted was saved. One that
            # was deleted by a query or as another object still says that it
            # is stored: its row tells.
            out.state_unsaved = out.state_stored && !value.saved_changes? && row_there?(value)
            out.state_proven = !out.state_unsaved
          else
            out.state_unsaved = value.changed?
            out.state_proven = out.state_stored && update_saved?(value, tool, members, sent)
          end
        end
        out
      end

      # Whether the database has the record's row. A lookup that fails tells
      # nothing: the row is then taken to be there.
      def row_there?(record)
        record.reload
        true
      rescue RecordNotFound
        false
      rescue StandardError => e
        Dispatcher.fault(e, "agent")
        true
      end

      # Whether an update's record shows that it was saved: nothing in it
      # waits to be written, and the last save changed it or it holds what
      # was sent. A model that does not track its changes shows nothing.
      def update_saved?(record, tool, members, sent)
        return false if record.changed_names__dirty(false).equal?(Dirty::UNTRACKED) || record.changed?
        return true if record.saved_changes?

        level = tool.tool_key.empty? ? members : Cast.hash(members[tool.tool_key])
        columns = record.attributes
        return false unless sent.all? { |name| columns.key?(name) }

        # Written once more, a value the record holds changes nothing; the
        # record is read by nobody after this.
        sent.each { |name| record.write_attribute(name.to_sym, level[name]) }
        !record.changed?
      end

      # The action's own refusal: its JSON as it is, else its status with a
      # plain text as the message. A page is not repeated.
      def refused_by_action(response)
        status = response.status
        type = response.header("Content-Type").to_s
        body = response.body
        if json_body?(response)
          out = Result.new(status, :error, body)
          out.result_content_type = type
          out.result_headers = own_headers(response)
          out.result_message = Response.status_text(status)
        else
          plain = type.empty? || type.start_with?("text/plain")
          text = plain ? Result.clean_text(body).strip : ""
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
        # The JSON of a delete that did not take place (yet) says why.
        return Result.new(204, :empty, "") if tool.tool_kind == :delete && !state.state_unsaved

        if own_json?(response)
          out = answer_of(response)
          out.result_location = response.header("Location").to_s
          return out
        end
        unless state.state_found
          out = Result.new(200, :json, "{\"message\":#{JSON.generate(UNREAD_RECORD)}}")
          out.result_unconfirmed = true
          return out
        end
        out = Result.new(tool.tool_kind == :create ? 201 : 200, :json, state.state_json)
        if tool.tool_kind == :create && !state.state_param.empty?
          path = record_path(tool, ctx.route_params, state.state_param)
          out.result_location = path if readable?(ctx, path)
        end
        out
      end

      # Whether the action answered a success in JSON of its own.
      def own_json?(response)
        response.status < 300 && json_body?(response)
      end

      def json_body?(response)
        json_type?(response.header("Content-Type").to_s) && !response.body.empty?
      end

      # Whether some GET route takes the path, a browser's page included.
      def readable?(ctx, path)
        asked = ctx.request
        request = Request.new("GET", path, asked.headers.to_h, "", asked.remote_addr, asked.http_version)
        probe = Context.new(request)
        probe.session = ctx.session
        probe.flash = ctx.flash
        probe.cookie_jar = ctx.cookie_jar
        !@router.matched_route(probe).nil?
      end

      # Where a created record is read: the pattern of the tool that gets it,
      # filled with the create's own segments and the record.
      def record_path(tool, captured, param)
        filled_path(reading_pattern(tool, captured), captured, param)
      end

      # The pattern with the values of its segments, each escaped so that it
      # stays one segment. `param` is the last one's, "" when `captured` has
      # that one too.
      def filled_path(pattern, captured, param)
        out = +""
        segments = pattern.split("/")
        i = 0
        while i < segments.size
          segment = segments[i].to_s
          out << "/" if i > 0
          if segment.start_with?(":") || segment.start_with?("*")
            name = segment[1, segment.size - 1].to_s
            value = i == segments.size - 1 && !param.empty? ? param : captured[name].to_s
            out << Router.escape_segment(value)
          else
            out << segment
          end
          i += 1
        end
        out.to_s
      end

      # The get tool of the same record at the same path (a singular resource)
      # or one segment below it, else one whose parents the create names (a
      # shallow route), else a guess: the record below the collection.
      def reading_pattern(tool, captured)
        depth = tool.tool_pattern.split("/").size
        elsewhere = "#{tool.tool_pattern}/:id"
        tools = Agent.tools
        i = tools.size - 1
        while i >= 0
          other = tools[i]
          i -= 1
          next unless other.tool_kind == :get && other.tool_record_name == tool.tool_record_name

          pattern = other.tool_pattern
          return pattern if pattern == tool.tool_pattern

          segments = pattern.split("/")
          next unless segments.last.to_s.start_with?(":")
          return pattern if segments.size == depth + 1 && pattern.start_with?("#{tool.tool_pattern}/")

          names = other.tool_path_names
          parents = names.first(names.size - 1)
          elsewhere = pattern if parents.all? { |name| captured.key?(name) }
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
