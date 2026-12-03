# What PullTradesJob did, for test/gen_jobs_compiles.rb (a constant: NOTES
# rule 64).
PULL_LOG = Array.new(0) { "" }

# A job whose retry_on names an error class of lib/ (config/app.rb requires
# it) rather than one of app/: no wrapping of the error in a class of the
# job's own.
class PullTradesJob < Cybertrain::Job::Base
  retry_on Counterparties::FetchError, wait: 60, attempts: 3

  def perform(args)
    PULL_LOG << Counterparties.fetch(Cybertrain::Cast.str(args["name"]))
    nil
  end
end
