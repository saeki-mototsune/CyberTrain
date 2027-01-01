# cybertrain/active_job: the class a Rails application's jobs inherit from,
# and the exceptions of their arguments, by Rails' names (docs/design.md
# D290). gen/app.rb requires it when a file of the application names one of
# them.
require "cybertrain/exception_lineage"
require "cybertrain/job"
require "cybertrain/rails_error_names"

Cybertrain::RailsErrorNames::OWN.each { |name, own| Cybertrain::ExceptionLineage::OTHER_NAMES[name] = own }

# Rails' namespace of the jobs, as far as CyberTrain has it.
# @api public
module ActiveJob
  # Another name of {Cybertrain::Job::Base} to inherit from:
  # `class ApplicationJob < ActiveJob::Base`. A class of its own, not an
  # alias, as ActiveRecord::Base is.
  # @api public
  class Base < Cybertrain::Job::Base
  end

  # Queues jobs in one transaction, without their enqueue callbacks.
  # @example
  #   ActiveJob.perform_all_later(users.map { |user| WelcomeJob.new(user) })
  # @param jobs [Array<Cybertrain::Job::Base>] jobs, or Arrays of them
  # @return [nil]
  # @api public
  def self.perform_all_later(*jobs)
    Cybertrain::Job.enqueue_all(jobs)
  end

  # @api public
  DeserializationError = Cybertrain::Job::DeserializationError
  # @api public
  SerializationError = Cybertrain::Job::SerializationError
end
