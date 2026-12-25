require "json"
require "cybertrain/cast"
require "cybertrain/http/json_body"
require "cybertrain/http/query"
require "cybertrain/agent/arguments"
require "cybertrain/agent/result"
require "cybertrain/agent/schema"
require "cybertrain/agent/tool"

module Cybertrain
  module Agent
    # The tools as an MCP client lists them, and a call's Result as the model
    # reads it: the members of a JSON-RPC `result`, as text without its
    # braces, which Mcp completes with what a protocol version adds.
    # @api private
    module McpTools
      # The characters of a page or another text that a call answers at most:
      # about 10,000 tokens of markup, where clients begin to warn of a long
      # answer or put it in a file. JSON is not cut, as half of it is none.
      MAX_TEXT = 40_000

      # The characters of an action's own refusal that are repeated.
      MAX_REFUSAL = 4_000

      # @param tools [Array<Tool>]
      # @return [String] `"tools":[...]`, in the order given
      def self.list_members(tools)
        out = +"\"tools\":["
        tools.each_with_index do |tool, i|
          out << "," if i > 0
          out << JSON.generate(definition(tool))
        end
        out << "]"
        out.to_s
      end

      # @param tool [Tool]
      # @return [Hash{String => Object}]
      def self.definition(tool)
        out = Schema.empty_schema
        out["name"] = tool.tool_name
        out["title"] = title_of(tool)
        out["description"] = tool.tool_description
        out["inputSchema"] = tool.tool_input_schema
        out["annotations"] = annotations(tool)
        out
      end

      # The description's first sentence, which says what the tool does:
      # "Create one article".
      def self.title_of(tool)
        first = tool.tool_description.split(". ")[0].to_s
        first = first[0, first.size - 1].to_s if first.end_with?(".")
        first.empty? ? tool.tool_name : first
      end

      # All four are said, as a client takes what is left out for the worst.
      # The protocol calls an update that is not purely additive destructive,
      # and a column's old value is gone after one. An update repeated with
      # the same arguments changes nothing more, but for nested records: one
      # sent without an id is added each time.
      def self.annotations(tool)
        kind = tool.tool_kind
        read = kind == :list || kind == :get
        out = Schema.empty_schema
        out["readOnlyHint"] = read
        out["destructiveHint"] = kind == :update || kind == :delete
        out["idempotentHint"] = read || kind == :delete || (kind == :update && !nested?(tool))
        out["openWorldHint"] = false
        out
      end

      def self.nested?(tool)
        tool.tool_fields.any? { |field| field.field_shape == :object || field.field_shape == :object_list }
      end

      # @param tool [Tool]
      # @param result [Result]
      # @param arguments [Hash{String => Object}] what the call was made with
      # @return [String] `"content":[...],"isError":...`, with
      #   `"structuredContent":{...}` where the answer is JSON
      def self.call_members(tool, result, arguments)
        case result.result_kind
        when :error then blocks([refusal_text(tool, result)], true)
        when :json then json_members(tool, result)
        when :empty
          return structured(deleted_json(result, arguments)) if tool.tool_kind == :delete

          blocks(["The action answered with nothing."], false)
        else blocks(page_texts(result), false)
        end
      end

      def self.blocks(texts, failed)
        parts = Field.no_words
        texts.each { |text| parts << "{\"type\":\"text\",\"text\":#{JSON.generate(text)}}" }
        "\"content\":[#{parts.join(",")}],\"isError\":#{failed}"
      end

      # The same JSON for a program and, as text, for a client that reads
      # only that.
      def self.structured(json)
        "#{blocks([json], false)},\"structuredContent\":#{json}"
      end

      # structuredContent is an object in the versions before 2026-07-28, so
      # it is one for all: a list goes under the name of the collection. The
      # action's text is kept as it is, once it is known to be JSON.
      def self.json_members(tool, result)
        body = result.result_body
        case root_of(body)
        when :object then structured(body)
        when :list then structured("{#{JSON.generate(collection_name(tool))}:#{body}}")
        when :value then structured("{\"value\":#{body}}")
        else blocks(page_texts(result), false)
        end
      end

      # @return [Symbol] :object, :list, :value, or :none for what is not JSON
      def self.root_of(body)
        case JsonBody.parse(Query.utf8!(body))
        when Hash then :object
        when Array then :list
        else :value
        end
      rescue StandardError
        :none
      end

      # The last segment of the path that is not a parameter: "articles" for
      # "/admin/articles".
      def self.collection_name(tool)
        name = "items"
        tool.tool_pattern.split("/").each do |segment|
          name = segment unless segment.empty? || segment.start_with?(":") || segment.start_with?("*")
        end
        name
      end

      # A delete has no body of its own, so the answer names what is gone.
      def self.deleted_json(result, arguments)
        id = result.result_record_id
        id = Cast.str(arguments["id"]) if id.empty? && arguments.key?("id")
        return "{\"deleted\":true}" if id.empty?

        number = Params.parse_int(id, -1)
        "{\"id\":#{number.to_s == id ? id : JSON.generate(id)}}"
      end

      # What is not JSON: a page, or a type such as text/csv.
      def self.page_texts(result)
        body = result.result_body
        text = body.encoding.to_s == "UTF-8" ? body : body.dup.force_encoding("UTF-8")
        media = result.result_content_type.split(";")[0].to_s
        return text_blocks(text) if text.valid_encoding? && !text.include?("\0")

        ["The action answered #{body.bytesize} bytes of #{media}, which is not text."]
      end

      # The text, and when it is cut a block that says so.
      def self.text_blocks(text)
        size = text.size
        return [text] if size <= MAX_TEXT

        [text[0, MAX_TEXT].to_s, "The answer was cut: these are the first #{MAX_TEXT} of its #{size} characters."]
      end

      # Why the call did not succeed and what can be done about it.
      def self.refusal_text(tool, result)
        errors = result.result_errors
        return errors_text(errors) unless errors.empty?

        out = +sentence(result.result_message)
        hint = advice(tool, result)
        out << " " << hint unless hint.empty?
        own = own_refusal(result)
        out << "\nThe application answered: " << own unless own.empty?
        out.to_s
      end

      # One line for each message, under the name the argument has. Those of
      # the whole record have none.
      def self.errors_text(errors)
        lines = ["The call was refused. Correct this and call again:"]
        errors.each_key do |name|
          errors[name].each { |text| lines << (name == "base" ? text : "#{name}: #{text}") }
        end
        lines.join("\n")
      end

      def self.sentence(message)
        text = message.strip
        text.end_with?(".") || text.end_with?("!") || text.end_with?("?") ? text : "#{text}."
      end

      def self.advice(tool, result)
        status = result.result_status
        wait = result.result_retry_after
        write = tool.tool_verb != "GET"
        # Result.limited says the seconds itself.
        return "" if status == 429 && result.result_message.include?("#{wait} seconds")
        return "Wait #{wait} seconds before you call again." if wait > 0
        return "The owner of the access token may not do this: the same call will be refused again." if status == 403
        return "Check the id." if status == 404 && !tool.tool_path_names.empty?
        # The audit log's 503 has said that the action was not run.
        return "" unless write && (status == 500 || result.result_unconfirmed)

        id = result.result_record_id
        return "Read the records before you try again: it may have saved." if id.empty?

        "It may have saved the record #{id}: read that before you try again."
      end

      # The JSON an action refuses with, which may say more than its status;
      # "" when the body is the framework's own.
      def self.own_refusal(result)
        body = result.result_body
        return "" if body.start_with?("{\"error\":#{JSON.generate(result.result_message)}")
        return "" if root_of(body) == :none

        text = Query.utf8!(body)
        text.size > MAX_REFUSAL ? "#{text[0, MAX_REFUSAL]}... (cut)" : text
      end
    end
  end
end
