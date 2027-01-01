class AllJob < ApplicationJob
  include NetRetries
  WAIT = 7
  class Two < StandardError; end
  class Three < Two; end

  queue_as { arguments.first == 1 ? :one : :other }
  queue_with_priority 5
  retry_on Two, KeyError, wait: WAIT * 2, attempts: 2, queue: :slow, priority: 9 do |job, error|
    LOG << "gave up #{job.arguments.inspect} #{error.message}"
  end
  retry_on Three, wait: ->(executions) { executions * 10 }, attempts: 3
  discard_on(ArgumentError) { |job| LOG << "dropped #{job.queue_name}" }
  rescue_from TypeError, with: :typed
  limits_concurrency key: ->(n, *) { "k#{n}" }, group: "G", on_conflict: :discard
  before_enqueue :check, if: -> { arguments.size > 1 }
  after_perform { LOG << "after" }

  def perform(n, what = :ok, tag: nil)
    LOG << "perform #{n} #{what} #{tag.inspect}"
    case what
    when :two then raise Two, "two"
    when :three then raise Three, "three"
    when :arg then raise ArgumentError, "arg"
    when :type then raise TypeError, "type"
    when :boom then raise Boom, "boom"
    when :again then raise Boom, "again"
    when :io then raise IOError, "io"
    when :wrapped
      begin
        raise TypeError, "inner"
      rescue TypeError
        raise "outer"
      end
    end
    n * 2
  end

  private

  def check = (throw :abort if arguments[1] == :stop)
  def typed = LOG << "typed"
end
