require "json"
require "cybertrain/agent/tool"

module Cybertrain
  module Agent
    # What a program's call came to, before a door (the REST one, Access)
    # writes it to its response.
    #
    # The readers carry a prefix, as Tool's do.
    # @api private
    class Result
      # @return [Integer] the HTTP status
      attr_reader :result_status

      # @return [Symbol] :json, :html (any text that is not JSON, in
      #   #result_content_type), :empty, or :error, whose body is JSON
      attr_reader :result_kind

      # @return [String]
      attr_reader :result_body

      # @return [String] the id of the record the call was about, "" when it
      #   is not known
      attr_accessor :result_record_id

      # The messages of each argument ("title", "slots_attributes[0].id") or
      # attribute that was refused.
      # @return [Hash{String => Array<String>}]
      attr_accessor :result_errors

      # @return [String] what an :error says in a sentence, "" for another kind
      attr_accessor :result_message

      # @return [Integer] seconds to wait before another call, 0 for none
      attr_accessor :result_retry_after

      # @return [String] the Content-Type of the body
      attr_accessor :result_content_type

      # @return [String] where the record is, or where the action redirected
      #   a read; "" for neither
      attr_accessor :result_location

      # @return [Hash{String => String}] the action's own headers that go
      #   with its answer
      attr_accessor :result_headers

      # Whether nothing shows that a write took place.
      # @return [Boolean]
      attr_accessor :result_unconfirmed

      JSON_TYPE = "application/json; charset=utf-8"

      # @param status [Integer]
      # @param kind [Symbol]
      # @param body [String]
      def initialize(status, kind, body)
        @result_status = status
        @result_kind = kind
        @result_body = body
        @result_record_id = ""
        @result_errors = Result.no_errors
        @result_message = ""
        @result_retry_after = 0
        @result_content_type = JSON_TYPE
        @result_location = ""
        @result_headers = Result.no_headers
        @result_unconfirmed = false
      end

      # The text as UTF-8, with U+FFFD for each byte that is none.
      # @param text [String]
      # @return [String]
      def self.clean_text(text)
        out = text.encoding.to_s == "UTF-8" ? text : text.dup.force_encoding("UTF-8")
        out.valid_encoding? ? out : out.scrub("\uFFFD")
      end

      # An empty Hash of messages by name (typed: spikes/NOTES.md rule 9).
      def self.no_errors
        out = { "" => Field.no_words }
        out.delete("")
        out
      end

      # An empty Hash of headers.
      def self.no_headers
        out = { "" => "" }
        out.delete("")
        out
      end

      # A failure with the framework's own body:
      # `{"error":"...","errors":{"title":["..."]},"retry_after":12}`, the last
      # two when there are any.
      #
      # The texts may be an action's, so what is not UTF-8 in them is cleaned:
      # JSON cannot hold it.
      # @param status [Integer]
      # @param text [String] the message
      # @param messages [Hash{String => Array<String>}] the errors
      # @param retry_after [Integer]
      # @return [Result]
      def self.failure(status, text, messages = Result.no_errors, retry_after = 0)
        message = Result.clean_text(text)
        errors = Result.no_errors
        messages.each_key do |name|
          errors[Result.clean_text(name)] = messages[name].map { |line| Result.clean_text(line) }
        end
        body = +"{\"error\":"
        body << JSON.generate(message)
        body << ",\"errors\":" << JSON.generate(errors) unless errors.empty?
        body << ",\"retry_after\":" << retry_after.to_s if retry_after > 0
        body << "}"
        out = Result.new(status, :error, body.to_s)
        out.result_message = message
        out.result_errors = errors
        out.result_retry_after = retry_after
        out
      end

      # {.failure} for refused arguments or a record that is not valid.
      # @param errors [Hash{String => Array<String>}]
      # @return [Result]
      def self.invalid(errors)
        parts = Field.no_words
        errors.each_key { |name| errors[name].each { |text| parts << "#{name} #{text}" } }
        message = parts.join("; ")
        Result.failure(422, message, errors)
      end

      # @param seconds [Integer]
      # @return [Result]
      def self.limited(seconds)
        message = "Too many requests: try again in #{seconds} seconds"
        Result.failure(429, message, Result.no_errors, seconds)
      end

      # The word the audit log has for the result.
      # @return [String] "success", "unconfirmed" (the action finished, and
      #   nothing shows whether it saved), "redirected", "limited", "invalid",
      #   "refused" or "error"
      def result_word
        return "unconfirmed" if @result_unconfirmed
        return "error" if @result_status >= 500
        return "limited" if @result_status == 429
        return "invalid" if @result_status == 422
        return "refused" if @result_status >= 400

        @result_kind == :error ? "redirected" : "success"
      end
    end
  end
end
