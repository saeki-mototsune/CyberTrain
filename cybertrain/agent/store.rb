module Cybertrain
  module Agent
    # Whom a verified access token acts for. The application's
    # `AgentToken.grant_for` makes one.
    # @api public
    class Grant
      # @return [Integer]
      # @api public
      attr_reader :agent_token_id
      # @return [Integer]
      # @api public
      attr_reader :agent_user_id
      # @return [String] the name the user gave the token
      # @api public
      attr_reader :agent_token_name

      # @param token_id [Integer]
      # @param user_id [Integer]
      # @param token_name [String]
      # @api public
      def initialize(token_id, user_id, token_name)
        @agent_token_id = token_id
        @agent_user_id = user_id
        @agent_token_name = token_name
      end
    end

    # One line of the audit log, handed to the application's `AgentEvent`
    # before the action runs and, with what became of it, after. It holds the
    # names of the arguments, never their values.
    # @api public
    class Entry
      # @return [Integer]
      # @api public
      attr_reader :agent_token_id
      # @return [Integer]
      # @api public
      attr_reader :agent_user_id
      # @return [String]
      # @api public
      attr_reader :agent_token_name
      # @return [String] "articles_update"
      # @api public
      attr_accessor :agent_tool
      # @return [String] "PATCH /articles/:id"
      # @api public
      attr_accessor :agent_route
      # @return [String] the record's id, "" while there is none
      # @api public
      attr_accessor :agent_record_id
      # @return [String] the arguments' names, separated by spaces
      # @api public
      attr_accessor :agent_arguments
      # @return [String] what became of the call, "" before it ends
      # @api public
      attr_accessor :agent_result
      # @return [Integer] the answer's status, 0 before the call ends
      # @api public
      attr_accessor :agent_status
      # @return [String]
      # @api public
      attr_accessor :agent_request_id
      # @return [String]
      # @api public
      attr_accessor :agent_client_ip

      # @param grant [Grant]
      def initialize(grant)
        @agent_token_id = grant.agent_token_id
        @agent_user_id = grant.agent_user_id
        @agent_token_name = grant.agent_token_name
        @agent_tool = ""
        @agent_route = ""
        @agent_record_id = ""
        @agent_arguments = ""
        @agent_result = ""
        @agent_status = 0
        @agent_request_id = ""
        @agent_client_ip = ""
      end
    end

    # Where tokens are looked up and the audit log is kept. gen/agent.rb
    # defines the subclass that calls the application's AgentToken and
    # AgentEvent; this one knows no token.
    # @api private
    class Store
      # @param raw [String] the token as the program sent it
      # @return [Grant, nil] nil for one that is unknown, expired or revoked
      def verify_agent(raw)
        nil
      end

      # Writes the line of a call that is about to run.
      # @param entry [Entry]
      # @return [Integer] the line's id
      def start_agent_event(entry)
        0
      end

      # Completes the line `id`.
      # @param id [Integer]
      # @param entry [Entry]
      # @return [nil]
      def finish_agent_event(id, entry)
        nil
      end
    end
  end
end
