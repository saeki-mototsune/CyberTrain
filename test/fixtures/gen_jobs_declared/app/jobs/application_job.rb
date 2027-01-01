class ApplicationJob < ActiveJob::Base
  LOG = []
  class Boom < StandardError; end

  before_perform { LOG << "app before" }
  rescue_from(Boom) do |error|
    LOG << "app rescue #{error.message}"
    raise if error.message == "again"
  end
  after_discard { |job, error| LOG << "discarded #{job.class.name} #{error.message}" }
end
