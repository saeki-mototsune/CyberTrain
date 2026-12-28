require "cybertrain/middleware"
require "cybertrain/html"
require "cybertrain/logger"
require "json"
require "cybertrain/dev/rebuilder"
require "cybertrain/dev/build_status"
require "cybertrain/http/client_error"
require "cybertrain/http/error_headers"
require "cybertrain/http/response"
require "cybertrain/http/parameter_filter"
require "cybertrain/cast"

module Cybertrain
  module Dev
    # Development-only diagnostics, outermost in the stack. An exception
    # from the app becomes a 500 page naming its class, message, where it
    # was raised (its backtrace: the raise point's frame alone in a Spinel
    # release build, every frame under CRuby and in a `--debug` build), the
    # request line and, for template errors ("posts/show.html.erb:12: ..."),
    # the template and line, and the request's parameters (the params tree the
    # Router built, and a JSON body), with the values of filtered names
    # (Config#filter_parameters) shown as "[FILTERED]". While the last
    # rebuild failed, every HTML response also carries a banner with the
    # compiler output (not a download, not an encoded body). The answer
    # comes from the Rebuilder in the loop the binary runs itself, or from a
    # BuildStatus (the supervisor's state file) under `cybertrain server`;
    # either slot may be nil. Two slots, not one status object that both
    # loops fill: the Rebuilder's path through this class was left as it
    # was when the supervisor arrived, so that the loop the binary runs
    # itself kept its output and snapshots. A choice to change little, not
    # a constraint.
    class ErrorPage < Middleware
      BANNER_ID = "cybertrain-build-failed"

      # Nesting a JSON body is dumped to; deeper levels show as "...". A
      # parsed document can be 200 levels deep and thread stacks are small
      # (spikes/NOTES.md rule 46).
      MAX_DUMP_DEPTH = 32

      # The largest JSON body the page parses for its dump, 1 MiB.
      MAX_DUMP_BODY_BYTES = 1_048_576

      # Frames of the backtrace the page shows; a CRuby backtrace through
      # the middleware stack runs to dozens.
      MAX_BACKTRACE_LINES = 20

      def initialize(app, rebuilder = nil, status = nil)
        super(app)
        @rebuilder = rebuilder
        @status = status
      end

      def call(ctx)
        begin
          nxt = @app
          nxt.call(ctx) unless nxt.nil?
        rescue StandardError => e
          # A bad JSON body deserves the diagnostics page too: StandardError
          # includes JSON::ParserError and JSON::NestingError. A client fault
          # (ClientError: parameters past Query's limits) gets a plain 4xx
          # naming the limit instead, as ErrorPages does.
          status = ClientError.classify(e, Cybertrain.logger)
          if status >= 500
            render_exception(ctx, e)
          else
            ErrorHeaders.start_over(ctx.response, status, "#{Response.status_text(status)}: #{e.message}")
          end
          # The answer above replaced the response and its headers: the
          # request's id (a RequestId inside the stack set it) is echoed
          # again.
          id = ctx.request.request_id
          ctx.response.set_header("X-Request-Id", id) unless id.empty?
        end
        inject_banner(ctx.response)
        nil
      end

      # What the client sent: the parameters without the route's `controller`
      # and `action`, secrets filtered.
      def self.params_text(params) = params.except("controller", "action").filtered_inspect

      # "posts/show.html.erb:12" from "posts/show.html.erb:12: message", or
      # "" when the message does not start with a template location: the
      # text before the first ".erb:<digits>:" must be a bare template name
      # (no space, no colon), so "undefined thing in x.html.erb:3: ..." is
      # not taken for one.
      def self.template_location(message)
        marker = message.index(".erb:")
        return "" if marker.nil?
        return "" unless message[0, marker].index(" ").nil? && message[0, marker].index(":").nil?

        i = marker + 5
        digits_start = i
        i += 1 while i < message.size && message[i] >= "0" && message[i] <= "9"
        return "" if i == digits_start || message[i] != ":"

        message[0, i]
      end

      # Redirects (3xx) and the statuses that never carry a body (1xx, 204,
      # 304: a client reads no body there, so on a keep-alive connection the
      # bytes would prefix the next response) get no banner. Dev::Indicator
      # touches a response under the same rule.
      def self.banner_status?(status)
        status >= 200 && status < 300 && status != 204 || status >= 400
      end

      # Whether the response is HTML (or says nothing of its type).
      def self.html_response?(response)
        type = response.header("Content-Type")
        type.nil? || type.downcase.start_with?("text/html")
      end

      # Whether the response is served for saving (Content-Disposition:
      # attachment, the type case-insensitive as RFC 6266 has it; the header
      # name is matched case-insensitively by Response#header). The file is
      # the application's: neither the banner nor Dev::Indicator's markup
      # may end up in what the developer saves.
      # @return [Boolean]
      def self.attachment_disposition?(response)
        value = response.header("Content-Disposition")
        return false if value.nil?

        value.to_s.lstrip.downcase.start_with?("attachment") # NOTES rule 62
      end

      # Whether the application encoded the body (Content-Encoding present
      # and, stripped and lowercased, other than "identity", which names no
      # coding; the header name is matched case-insensitively by
      # Response#header). Markup written into gzip or br bytes would leave
      # a body the browser cannot decode.
      # @return [Boolean]
      def self.encoded_body?(response)
        value = response.header("Content-Encoding")
        return false if value.nil?

        value.to_s.strip.downcase != "identity" # NOTES rule 62
      end

      private

      # ErrorHeaders.start_over drops the failed action's headers and cookies as
      # production does; the diagnostics page then replaces the plain-text
      # body.
      def render_exception(ctx, error)
        response = ctx.response
        ErrorHeaders.start_over(response, 500)
        response.content_type = "text/html; charset=utf-8"
        response.body = error_html(ctx, error.class.name, error.message, ErrorPage.backtrace_lines(error))
        nil
      end

      def error_html(ctx, class_name, message, trace)
        request = ctx.request
        path = ParameterFilter.filter_path(request.path)
        target = request.query_string.empty? ? path : "#{path}?#{ParameterFilter.filter_query(request.query_string)}"
        html = +"<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n"
        html << "<title>" << Html.escape(class_name) << "</title>\n"
        html << "<style>body { font-family: sans-serif; margin: 0; } main { padding: 1rem 2rem; } " \
                "h1 { color: #b91c1c; } pre { background: #f4f4f5; padding: 1rem; white-space: pre-wrap; }</style>\n"
        html << "</head>\n<body>\n<main>\n"
        html << "<h1>" << Html.escape(class_name) << "</h1>\n"
        html << "<pre class=\"message\">" << Html.escape(message) << "</pre>\n"
        html << "<pre class=\"backtrace\">" << Html.escape(trace.join("\n")) << "</pre>\n" unless trace.empty?
        html << "<p class=\"request\">" << Html.escape("#{request.method} #{target} #{request.http_version}") << "</p>\n"
        location = ErrorPage.template_location(message)
        unless location.empty?
          colon = location.rindex(":").to_i
          name = location[0, colon]
          line = location[colon + 1, location.size - colon - 1]
          html << "<p class=\"template\">Template: " << Html.escape(name) << ", line " << line << "</p>\n"
        end
        html << "<pre class=\"params\">Parameters: " << Html.escape(ErrorPage.params_text(ctx.params)) << "</pre>\n"
        json = ErrorPage.json_dump(request)
        html << "<pre class=\"json\">JSON body: " << Html.escape(json) << "</pre>\n" unless json.empty?
        html << "</main>\n</body>\n</html>\n"
        html
      end

      # The first MAX_BACKTRACE_LINES lines of error's backtrace; empty when
      # it has none (an exception a builtin method raised in a Spinel
      # release build, whose backtrace is `[]`).
      # @param error [StandardError]
      # @return [Array<String>]
      def self.backtrace_lines(error)
        lines = Array.new(0) { "" }
        trace = error.backtrace
        return lines if trace.nil?

        trace.each { |line| lines << line.to_s if lines.size < MAX_BACKTRACE_LINES }
        lines
      end

      # The request's JSON body, parsed and dumped with filtered values
      # replaced, or "" when it is not a JSON request, is encoded, larger
      # than MAX_DUMP_BODY_BYTES, or does not parse (it may be what failed).
      # The rescue sits in this non-yielding method (spikes/NOTES.md rule
      # 32).
      def self.json_dump(request)
        return "" unless request.json?
        return "" unless request.content_encoding.empty?

        body = request.body
        return "" if body.bytesize > MAX_DUMP_BODY_BYTES

        begin
          ErrorPage.filtered_json(JSON.parse(body), 0)
        rescue StandardError
          ""
        end
      end

      # A parsed JSON value as Ruby's inspect would show it, each object
      # member whose name ParameterFilter.filter? names shown as
      # "[FILTERED]", recursively. Every piece is appended directly to a
      # +"" local (spikes/NOTES.md rule 66); typed copies through Cast.hash
      # / Cast.array (rule 71), `when Time` first (the order rule 8 asks
      # for; status 8 has its probe on the pinned build).
      def self.filtered_json(value, depth)
        return "..." if depth >= MAX_DUMP_DEPTH

        out = +""
        case value
        when Time
          out << value.to_s
        when Hash
          members = Cast.hash(value)
          out << "{"
          first = true
          members.each_key do |k|
            out << ", " unless first
            first = false
            piece = if ParameterFilter.filter?(k)
                      ParameterFilter::FILTERED.inspect
                    else
                      ErrorPage.filtered_json(members[k], depth + 1)
                    end
            out << k.inspect << "=>" << piece
          end
          out << "}"
        when Array
          items = Cast.array(value)
          out << "["
          i = 0
          while i < items.size
            out << ", " if i > 0
            out << ErrorPage.filtered_json(items[i], depth + 1)
            i += 1
          end
          out << "]"
        else
          out << value.inspect
        end
        out
      end

      def inject_banner(response)
        rebuilder = @rebuilder
        status = @status
        failed = (!rebuilder.nil? && rebuilder.last_failed) || (!status.nil? && status.failed)
        return nil unless failed
        return nil unless ErrorPage.banner_status?(response.status)
        return nil if response.body.empty? # `head :ok` and friends stay bodyless
        return nil unless ErrorPage.html_response?(response)
        return nil if ErrorPage.attachment_disposition?(response)
        return nil if ErrorPage.encoded_body?(response)

        output = ""
        supervised = false
        if !rebuilder.nil? && rebuilder.last_failed
          output = rebuilder.last_output
        elsif !status.nil?
          output = status.output
          supervised = true
        end
        body = response.body
        at = banner_offset(body)
        response.body = "#{body[0, at]}#{banner(output, supervised)}#{body[at, body.size - at]}"
        nil
      end

      # Just after the <body ...> tag, or the very start without one.
      def banner_offset(body)
        tag = body.index("<body")
        return 0 if tag.nil?

        close = body.index(">", tag)
        close.nil? ? 0 : close + 1
      end

      # What a failed build means differs by loop. The binary's own loop
      # (a Rebuilder) keeps running the previous build. Under `cybertrain
      # server` (a BuildStatus) the page comes from the CRuby preview of the
      # current source, and the compiled binary of that source either did
      # not build or did not start: it serves nothing until a build
      # succeeds.
      def banner(output, supervised)
        html = +"<div id=\"#{BANNER_ID}\" style=\"background: #b91c1c; color: #fff; padding: 1rem; font-family: monospace;\">"
        if supervised
          html << "<strong>Build failed</strong>: the compiled binary of the current source could not be built or did not start; " \
                  "until a build succeeds, pages come from the CRuby preview."
        else
          html << "<strong>Build failed</strong>: the server keeps running the previous build until the next successful one."
        end
        html << "<pre style=\"white-space: pre-wrap; margin: 0.5rem 0 0;\">" << Html.escape(output) << "</pre></div>\n"
        html
      end
    end
  end
end
