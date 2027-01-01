class ApplicationJob < ActiveJob::Base
  # A record the job was given is gone by the time it runs: nothing is left
  # to do, and a retry would change nothing.
  discard_on ActiveJob::DeserializationError
end
