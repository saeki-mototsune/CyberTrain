require_relative "counterparties/fetch_error"

# A lib/ adapter, required from config/app.rb: fetch raises
# Counterparties::FetchError (defined in a file of its own, reached through
# this one) while FAILURES[0] is above 0.
module Counterparties
  # Failures still to come, for test/gen_jobs_compiles.rb (a constant:
  # NOTES rule 64).
  FAILURES = [0]

  def self.fetch(name)
    if FAILURES[0] > 0
      FAILURES[0] -= 1
      raise FetchError, "#{name}: connection refused"
    end
    "trades of #{name}"
  end
end
