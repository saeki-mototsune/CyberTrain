# Retries.
module NetRetries
  extend ActiveSupport::Concern

  included do
    attr_reader :seen
    retry_on IOError,
             wait: :polynomially_longer
    around_perform do |job, block|
      ApplicationJob::LOG << "a< #{job.executions}"
      block.call
      ApplicationJob::LOG << "a>"
    end
  end

  class_methods do
    def hello = "hello #{name}"
  end
end
