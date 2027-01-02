# cybertrain/test/mail/later -- the assertions on mail queued with
# deliver_later (docs/design.md D84, D98, D219), for an application on
# cybertrain/mailer/later: assert_enqueued_emails and its kin, and the
# queue assert_emails delivers before it counts. As in Rails, mail queued
# with deliver_later in the block is delivered (its "cybertrain mail" jobs
# are performed) first.
require "json"
require "cybertrain/test/jobs"
require "cybertrain/db/base"
require "cybertrain/mail_message"
require "cybertrain/test/mail/deliveries"

module Cybertrain
  module Test
    # The queue of deliver_later: the "cybertrain mail" jobs. Not API.
    class JobMailQueue < MailQueue
      # The largest job id before a block, or -1 with no database
      # connected (no deliver_later can have been queued then).
      # @return [Integer]
      def queued_mail_floor
        return -1 unless DB.connected?

        Jobs.max_id
      end

      # Performs the "cybertrain mail" jobs queued above `floor` (none when
      # it is -1); answers how many ran. A mail job that does not end
      # `done` (a refused address, no sender) fails the test, naming
      # `helper` and the error ({Jobs.perform_all}).
      # @return [Integer]
      def deliver_queued_mail(floor, helper)
        return 0 if floor < 0

        Jobs.perform_all(JobFilter.new(Mailer::JOB_KIND, nil, nil, nil, floor), helper)
      end
    end

    # `assert_enqueued_emails`: Rails' wording.
    # @return [nil]
    def self.check_enqueued_emails(expected, got)
      count_assertion
      return nil if got == expected

      fail_with("Expected #{expected} enqueued emails, got #{got}")
      nil
    end

    # The queued mail above the job id `floor`. Not API.
    # @return [Array<JobRow>]
    def self.queued_mail(floor)
      Jobs.rows(JobFilter.new(Mailer::JOB_KIND, nil, nil, nil, floor))
    end

    # `assert_enqueued_email_with`. What was given is compared as it is stored.
    # @return [nil]
    def self.check_queued_mail(rows, mailer, action, params, args, queue)
      count_assertion
      list = Job::Arguments.list
      if args.is_a?(Array)
        args.each { |value| list << value }
      elsif !args.nil?
        list << args
      end
      wanted = Cast.json_hash(Mailer.delivery_payload(mailer, action, params.nil? ? Job::Arguments.keys : params, list))
      rows.each do |row|
        next unless queue.nil? || row.job_row_queue == queue.to_s

        found = Cast.json_hash(row.job_row_payload)
        same = %w[mailer action params arguments].all? do |key|
          JSON.generate(found[key]) == JSON.generate(wanted[key])
        end
        return nil if same
      end

      queued = rows.map { |row| describe_mail(Cast.json_hash(row.job_row_payload)) }
      text = "No enqueued email found with #{describe_mail(wanted)}\n\n" \
             "#{queued.empty? ? "No emails were enqueued" : "Potential matches: #{queued.join("\n")}"}"
      fail_with(text)
      nil
    end

    # "UserMailer.with({\"user\":\"User/1\"}).welcome(2)"
    # @return [String]
    def self.describe_mail(fields)
      name = Cast.str(fields["mailer"])
      return "a mail to #{Cast.str(fields["to"])}" unless fields.key?("arguments")

      params = JSON.generate(Job::Arguments.plain(fields["params"]))
      given = Cast.array(fields["arguments"]).map { |value| JSON.generate(Job::Arguments.plain(value)) }
      name = "#{name}.with(#{params})" unless params == "{}"
      "#{name}.#{Cast.str(fields["action"])}(#{given.join(", ")})"
    end
  end
end

Cybertrain::Test::Mail.use_queue(Cybertrain::Test::JobMailQueue.new)

# Passes when the block queued `count` mails with deliver_later (the
# "cybertrain mail" jobs it added; none is delivered). Without a block,
# passes when `count` such jobs are queued. Rails' assertion, which counts
# ActionMailer::MailDeliveryJob.
# @example
#   assert_enqueued_emails 1 do
#     UserMailer.with(user: user).welcome.deliver_later
#   end
# @param count [Integer]
# @yield the code that queues the mail
# @return [nil]
# @raise [Cybertrain::Test::AssertionFailed] "Expected 1 enqueued emails, got 0"
# @api public
def assert_enqueued_emails(count)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  Cybertrain::Test.check_enqueued_emails(count, Cybertrain::Test.queued_mail(floor).size)
end

# Passes when the block queued no mail (`assert_enqueued_emails(0) { }`);
# without a block, when none is queued.
# @example
#   assert_no_enqueued_emails { post "/passwords", params: { email: "nobody@example.com" } }
# @yield the code that must queue no mail
# @return [nil]
# @api public
def assert_no_enqueued_emails
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  Cybertrain::Test.check_enqueued_emails(0, Cybertrain::Test.queued_mail(floor).size)
end

# Passes when `mailer`'s `action` is queued with deliver_later, with these
# arguments; with a block, when the block queued it.
# @example
#   assert_enqueued_email_with UserMailer, :welcome, args: [user] do
#     UserMailer.welcome(user).deliver_later
#   end
# @example What `with` is given
#   assert_enqueued_email_with UserMailer, :welcome, params: { user: user }
#   assert_enqueued_email_with UserMailer.with(user: user), :welcome
# @param mailer [Class, String, Mailer::Parameterized] the mailer class, its
#   name, or what its `with` answers
# @param action [Symbol, String]
# @param params [Hash, nil] what `with` was given; nil for a mail without
# @param args [Array, Object, nil] the action's arguments, its keywords as a
#   Hash at the end; nil for none
# @param queue [String, Symbol, nil]
# @return [void]
# @raise [Cybertrain::Test::AssertionFailed] naming the queued mails
# @api public
def assert_enqueued_email_with(mailer, action, params: nil, args: nil, queue: nil)
  floor = 0
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
  end
  given = mailer.is_a?(Cybertrain::Mailer::Parameterized) ? mailer.mailer_params : params
  Cybertrain::Test.check_queued_mail(Cybertrain::Test.queued_mail(floor), mailer.to_s, action.to_s, given, args, queue)
end

# Delivers the mail queued with deliver_later: in the block, or without one
# all that is queued now. Other jobs stay queued.
# @example
#   deliver_enqueued_emails { UserMailer.welcome(user).deliver_later }
#   assert_equal ["ann@example.com"], ActionMailer::Base.deliveries.last.to
# @param queue [String, Symbol, nil]
# @param at [Time, nil] only the mail due by then
# @return [Integer] how many were delivered
# @api public
def deliver_enqueued_emails(queue: nil, at: nil)
  kind = Cybertrain::Mailer::JOB_KIND
  if block_given?
    floor = Cybertrain::Test::Jobs.max_id
    yield
    filter = Cybertrain::Test::JobFilter.new(kind, nil, queue, at, floor)
    return Cybertrain::Test::Jobs.perform_all(filter, "deliver_enqueued_emails")
  end

  filter = Cybertrain::Test::JobFilter.new(kind, nil, queue, at, 0)
  Cybertrain::Test::Jobs.perform_queued(filter, "deliver_enqueued_emails")
end
