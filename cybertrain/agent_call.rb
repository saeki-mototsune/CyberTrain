module Cybertrain
  # A program's call of one of the application's actions on a user's behalf,
  # on the request's Context (Context#agent_call; nil for a browser). Whoever
  # sends the request to the router names the user and the tool; the router
  # and the controller record what became of it, so the sender does not have
  # to guess from the status code: a redirect may be a success, a refusal or
  # a rate limit.
  # @api private
  class AgentCall
    # The user the call acts for.
    # @return [Integer]
    attr_reader :user_id

    # The tool the call is for (Route#agent_tool); `""` takes any route that
    # has one.
    # @return [String]
    attr_reader :tool

    # What became of the call:
    # - `:none`: no action was reached
    # - `:refused`: the before callbacks finished without asking for the
    #   user (Controller#agent_user_id), so the action did not run
    # - `:halted`: a before callback answered
    # - `:limited`: a rate limit was reached (#retry_after has the seconds)
    # - `:raised`: an exception, whether or not a rescue_from handler
    #   answered it
    # - `:done`: the action finished
    # @return [Symbol]
    attr_reader :outcome

    # Seconds until the rate limit's window closes; 0 when none was reached.
    # @return [Integer]
    attr_reader :retry_after

    # The controller's instance variables as its templates see them
    # (Controller#view_assigns); empty when the call was refused or reached
    # no action.
    # @return [Hash{String => Object}]
    attr_reader :assigns

    # @param user_id [Integer]
    # @param tool [String]
    def initialize(user_id, tool)
      @user_id = user_id
      @tool = tool
      @resumed = false
      @outcome = :none
      @retry_after = 0
      # Seeded with a boxed value and emptied (spikes/NOTES.md rule 9).
      @assigns = { "" => [nil, "", 0][0] }
      @assigns.delete("")
    end

    # Whether the application has asked who the call acts for.
    # @return [Boolean]
    def resumed?
      @resumed
    end

    # @return [nil]
    def resume!
      @resumed = true
      nil
    end

    # @param outcome [Symbol] one of #outcome's
    # @return [nil]
    def finish(outcome)
      @outcome = outcome
      nil
    end

    # Records a rate limit that was reached.
    # @param seconds [Integer] until its window closes
    # @return [nil]
    def limited(seconds)
      @outcome = :limited
      @retry_after = seconds
      nil
    end

    # @param hash [Hash{String => Object}]
    # @return [nil]
    def keep_assigns(hash)
      @assigns = hash
      nil
    end
  end
end
