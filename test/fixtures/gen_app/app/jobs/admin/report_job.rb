module Admin
  # A namespaced job: polynomially longer waits, 20 attempts, no
  # concurrency limit. Its `retry_on StandardError` comes after the
  # `discard_on ArgumentError`, so an ArgumentError is retried: of two
  # policies that match, the last declared one counts, as in Rails.
  class ReportJob < Cybertrain::Job::Base
    discard_on ArgumentError
    retry_on StandardError, wait: :polynomially_longer, attempts: 20

    def perform(args)
      raise ArgumentError, "bad report #{Cybertrain::Cast.str(args["name"])}" if Cybertrain::Cast.str(args["fail"]) == "argument"

      nil
    end
  end
end
