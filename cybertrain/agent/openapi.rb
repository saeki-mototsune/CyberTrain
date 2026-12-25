require "json"
require "cybertrain/agent/result"
require "cybertrain/agent/schema"
require "cybertrain/agent/tool"

module Cybertrain
  module Agent
    # The OpenAPI 3.1 document of the REST door (Config#openapi_path): one
    # operation per tool, with the schemas the tool has. Access serves it to
    # a request with a valid access token, as it lists the routes of an admin
    # area too.
    #
    # It says of the answers what the Dispatcher makes sure of, and no more:
    # an action may answer JSON of its own in any shape, or only a page.
    # @api private
    class OpenApi
      # What a document says for its version when the application names no
      # release (Config#release).
      NO_RELEASE = "unversioned".freeze

      # The parts that are the same for every application. JSON as text, since
      # none of it is computed.
      COMPONENTS = <<~'JSON'.strip.freeze
        {
          "securitySchemes": {
            "bearerAuth": {
              "type": "http",
              "scheme": "bearer",
              "description": "An access token of the application (ctat_...). An operation runs as the token's owner."
            }
          },
          "schemas": {
            "OwnJson": {
              "description": "JSON of the action's own, in the shape the application gives it."
            },
            "Written": {
              "type": "object",
              "description": "The record's id and the columns that were sent, as they are stored.",
              "properties": { "id": { "type": "integer" } }
            },
            "Unconfirmed": {
              "type": "object",
              "description": "The action finished, and nothing shows whether it saved: read the record before trying again.",
              "properties": { "message": { "type": "string" } },
              "required": ["message"]
            },
            "Error": {
              "type": "object",
              "properties": {
                "error": { "type": "string", "description": "What went wrong, in a sentence." },
                "errors": {
                  "type": "object",
                  "description": "The messages of each argument or attribute that was refused.",
                  "additionalProperties": { "type": "array", "items": { "type": "string" } }
                },
                "retry_after": { "type": "integer", "description": "Seconds to wait before another call." }
              },
              "required": ["error"]
            },
            "Refusal": {
              "anyOf": [{ "$ref": "#/components/schemas/Error" }, { "$ref": "#/components/schemas/OwnJson" }]
            }
          },
          "responses": {
            "Read": {
              "description": "What the action answers: its JSON when it has some, else the page a browser is shown, without the layout. An action may also answer another type, such as text/csv.",
              "content": {
                "application/json": { "schema": { "$ref": "#/components/schemas/OwnJson" } },
                "text/html": { "schema": { "type": "string" } },
                "*/*": {}
              }
            },
            "Created": {
              "description": "The record was created.",
              "headers": {
                "Location": { "description": "The record's path, when it is known.", "schema": { "type": "string" } }
              },
              "content": {
                "application/json": {
                  "schema": {
                    "anyOf": [{ "$ref": "#/components/schemas/Written" }, { "$ref": "#/components/schemas/OwnJson" }]
                  }
                }
              }
            },
            "Updated": {
              "description": "The record was updated, or, with a message, the action finished without making its record known: nothing confirms that it was saved.",
              "content": {
                "application/json": {
                  "schema": {
                    "anyOf": [
                      { "$ref": "#/components/schemas/Written" },
                      { "$ref": "#/components/schemas/Unconfirmed" },
                      { "$ref": "#/components/schemas/OwnJson" }
                    ]
                  }
                }
              }
            },
            "CreateFinished": {
              "description": "The action answered JSON of its own with this status, or, with a message, it finished without making its record known: nothing confirms that it was saved.",
              "content": {
                "application/json": {
                  "schema": {
                    "anyOf": [
                      { "$ref": "#/components/schemas/Unconfirmed" },
                      { "$ref": "#/components/schemas/OwnJson" }
                    ]
                  }
                }
              }
            },
            "Deleted": {
              "description": "The record was deleted."
            },
            "Unauthorized": {
              "description": "There is no access token, it is wrong, expired or revoked, or the action answers 401 itself.",
              "headers": {
                "WWW-Authenticate": {
                  "description": "Bearer, with the application's name as the realm, when the token is refused.",
                  "schema": { "type": "string" }
                }
              },
              "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Refusal" } } }
            },
            "Forbidden": {
              "description": "The token's owner may not do this.",
              "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Refusal" } } }
            },
            "NotFound": {
              "description": "There is no such record or path.",
              "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Refusal" } } }
            },
            "Invalid": {
              "description": "The arguments, or the record they would make, are not valid, the record was not saved, or is still there after a delete, or the action refused with a message; errors has the messages by name when they are known.",
              "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Refusal" } } }
            },
            "TooManyRequests": {
              "description": "A limit is reached, the token's or the action's own.",
              "headers": {
                "Retry-After": {
                  "description": "Seconds to wait before another call.",
                  "schema": { "type": "integer" }
                }
              },
              "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Refusal" } } }
            },
            "Other": {
              "description": "Any other answer: 400 for a request that cannot be read, 406 for an action that has no answer in a format a program reads and may have saved its changes, 415 for a body that is not application/json, 500 for a failure of the application, 503 for a write the audit log cannot take, a redirect with its Location, or a status of the action's own.",
              "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Refusal" } } }
            }
          }
        }
      JSON

      # @param path [String] Config#openapi_path; "" serves nothing
      # @param title [String] the application's name
      # @param release [String] Config#release
      # @param router [Router] the application's
      # @param files [Static, nil] what serves its public/ files; nil when it
      #   serves none
      def initialize(path, title, release, router, files)
        @document_path = path
        @title = title
        @release = release.empty? ? NO_RELEASE : release
        @document = ""
        @router = router
        @files = files
      end

      # Why the application must not boot with the document at `path`: it
      # would hide the tool that answers there. "" when none does.
      # @param path [String] Config#openapi_path
      # @return [String]
      def self.path_problem(path)
        return "" if path.empty?

        # The Router takes "/articles.json" for "/articles".
        plain = path.end_with?(".json") ? path[0, path.size - 5].to_s : path
        Agent.tools.each do |tool|
          pattern = tool.tool_pattern
          next unless pattern == path || pattern == plain

          both = pattern == path ? "both are #{path.inspect}" : "#{path.inspect} is #{pattern.inspect}"
          return "openapi_path must differ from the path of the tool #{tool.tool_name} (#{both})"
        end
        ""
      end

      # Whether the application answers the request itself, with a route or a
      # file: a visitor's is then not refused for want of an access token. A
      # route's request constraints are left to the Router, which has the
      # session they may read.
      # @param request [Request]
      # @return [Boolean]
      def own_answer?(request)
        files = @files
        return true if !files.nil? && files.serves?(request)

        segments = request.path_segments
        routes = @router.routes
        i = 0
        while i < routes.size
          return true unless routes[i].match(request.method, segments).nil?

          i += 1
        end
        false
      end

      # Whether the request, of any method, is for the document.
      # @param request [Request]
      # @return [Boolean]
      def document_at?(request)
        !@document_path.empty? && request.path == @document_path
      end

      # @param verb [String]
      # @return [Result]
      def document_result(verb)
        return Result.new(200, :json, document_text) if verb == "GET" || verb == "HEAD"

        out = Result.failure(405, "Method not allowed")
        out.result_headers["Allow"] = "GET, HEAD"
        out
      end

      private

      # The document, built on the first call: the models' rules are there
      # once the application has loaded. Two threads that both build it make
      # the same text.
      def document_text
        @document = build_document if @document.empty?
        @document
      end

      # The host is left to the client, which has just asked it: a server
      # behind a proxy does not know its own address.
      def build_document
        out = +"{\"openapi\":\"3.1.0\",\"info\":{\"title\":"
        out << JSON.generate(@title) << ",\"version\":" << JSON.generate(@release)
        out << "},\"servers\":[{\"url\":\"/\"}],\"security\":[{\"bearerAuth\":[]}],\"paths\":"
        out << JSON.generate(path_items) << ",\"components\":" << COMPONENTS << "}"
        out.to_s
      end

      # The operations by path and method. Two routes that differ only in a
      # constraint (a subdomain) share a method and a path, which the
      # document can hold once: the first stands.
      def path_items
        out = Schema.empty_schema
        paths = Field.no_words
        Agent.tools.each do |tool|
          path = OpenApi.template_of(tool.tool_pattern)
          paths << path unless paths.include?(path)
        end
        paths.each { |path| out[path] = path_item(path) }
        out
      end

      def path_item(path)
        out = Schema.empty_schema
        Agent.tools.each do |tool|
          next unless OpenApi.template_of(tool.tool_pattern) == path

          verb = tool.tool_verb.downcase
          out[verb] = operation(tool) unless out.key?(verb)
        end
        out
      end

      def operation(tool)
        out = Schema.empty_schema
        out["operationId"] = tool.tool_name
        out["description"] = tool.tool_description
        parameters = []
        tool.tool_path_names.each { |name| parameters << parameter(name, "path") }
        tool.tool_query_names.each { |name| parameters << parameter(name, "query") }
        out["parameters"] = parameters unless parameters.empty?
        out["requestBody"] = request_body(tool) if tool.tool_body?
        out["responses"] = responses(tool.tool_kind)
        out
      end

      def parameter(name, place)
        out = Schema.empty_schema
        out["name"] = name
        out["in"] = place
        out["required"] = true if place == "path"
        out["schema"] = Schema.typed(:string)
        out
      end

      def request_body(tool)
        media = Schema.empty_schema
        media["schema"] = tool.tool_body_schema
        content = Schema.empty_schema
        content["application/json"] = media
        out = Schema.empty_schema
        out["required"] = true
        out["content"] = content
        out
      end

      def responses(kind)
        out = Schema.empty_schema
        case kind
        when :create
          out["200"] = response_ref("CreateFinished")
          out["201"] = response_ref("Created")
        when :update then out["200"] = response_ref("Updated")
        when :delete then out["204"] = response_ref("Deleted")
        else out["200"] = response_ref("Read")
        end
        out["401"] = response_ref("Unauthorized")
        out["403"] = response_ref("Forbidden")
        out["404"] = response_ref("NotFound")
        out["422"] = response_ref("Invalid")
        out["429"] = response_ref("TooManyRequests")
        out["default"] = response_ref("Other")
        out
      end

      def response_ref(name)
        out = Schema.empty_schema
        out["$ref"] = "#/components/responses/#{name}"
        out
      end

      # "/articles/:id" as OpenAPI writes it, "/articles/{id}".
      def self.template_of(pattern)
        parts = Field.no_words
        pattern.split("/").each do |segment|
          named = segment.start_with?(":") || segment.start_with?("*")
          parts << (named ? "{#{segment[1, segment.size - 1]}}" : segment)
        end
        parts.join("/")
      end
    end
  end
end
