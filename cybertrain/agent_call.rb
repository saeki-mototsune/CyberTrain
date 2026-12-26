module Cybertrain
  # A program's call of one of the application's actions on a user's behalf,
  # on the request's Context (Context#agent_call; nil for a browser). Whoever
  # sends the request to the router names the user and the tool; the router
  # and the controller record what became of it, so the sender does not have
  # to guess from the status code: a redirect may be a success, a refusal or
  # a rate limit.
  #
  # The names carry the prefix because a method name has one return type
  # across a program (spikes/NOTES.md rules 10 and 34), and an application's
  # columns are methods too: a session's `user_id` may be nil, an `outcome`
  # is text, a `limited` is a flag.
  # @api private
  class AgentCall
    # The user the call acts for.
    # @return [Integer]
    attr_reader :agent_user_id

    # The tool the call is for (Route#agent_tool); `""` takes any route that
    # has one.
    # @return [String]
    attr_reader :agent_tool

    # What became of the call:
    # - `:none`: no action was reached, or what ended it is not recorded:
    #   an exception outside StandardError
    # - `:refused`: the before callbacks finished without asking for the
    #   user (Controller#agent_user_id), so the action did not run
    # - `:halted`: a before callback answered, or an around callback did not
    #   run the action
    # - `:limited`: a rate limit was reached (#agent_retry_after has the seconds)
    # - `:raised`: a StandardError, whether or not a rescue_from handler (or
    #   an around callback) answered it; but `:limited` stays when a rate limit's `with:` method
    #   raised what a handler answered
    # - `:done`: the action finished
    # @return [Symbol]
    attr_reader :agent_outcome

    # Seconds until the rate limit's window closes; 0 when none was reached.
    # @return [Integer]
    attr_reader :agent_retry_after

    # The controller's instance variables as its templates see them
    # (Controller#view_assigns); empty when the call was refused or reached
    # no action.
    # @return [Hash{String => Object}]
    attr_reader :agent_assigns

    # @param user_id [Integer]
    # @param tool [String]
    def initialize(user_id, tool)
      @agent_user_id = user_id
      @agent_tool = tool
      @resumed = false
      @agent_outcome = :none
      @agent_retry_after = 0
      # Seeded with a boxed value and emptied (spikes/NOTES.md rule 9).
      @agent_assigns = { "" => [nil, "", 0][0] }
      @agent_assigns.delete("")
    end

    # Whether the application has asked who the call acts for.
    # @return [Boolean]
    def resumed?
      @resumed
    end

    # @return [nil]
    def agent_resume!
      @resumed = true
      nil
    end

    # @param outcome [Symbol] one of #agent_outcome's
    # @return [nil]
    def agent_finish(outcome)
      @agent_outcome = outcome
      nil
    end

    # Records a rate limit that was reached.
    # @param seconds [Integer] until its window closes
    # @return [nil]
    def agent_limited(seconds)
      @agent_outcome = :limited
      @agent_retry_after = seconds
      nil
    end

    # @param hash [Hash{String => Object}]
    # @return [nil]
    def keep_assigns(hash)
      @agent_assigns = hash
      nil
    end
  end
end
