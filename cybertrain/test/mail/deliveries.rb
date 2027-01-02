# cybertrain/test/mail/deliveries -- the mail assertions of an application
# on cybertrain/mailer (docs/design.md D84, D98, D219): assert_emails and
# assert_no_emails count the messages Mailer.deliveries gained, which in
# the test environment is where every delivery goes
# (Config#mail_delivery_method :test), and ActionMailer::TestCase. Names no
# job: cybertrain/test/mail/later, for an application that also has
# cybertrain/mailer/later, sets the queue whose mail is delivered before
# counting. cybertrain/test/mail loads both.
require "cybertrain/test"
require "cybertrain/action_mailer"
require "cybertrain/test/test_case"

module Cybertrain
  module Test
    # What the mail assertions ask of deliver_later's queue. This one has
    # none: the program does not load cybertrain/mailer/later. Not API.
    class MailQueue
      # Where the queue stands before a block; -1 when no mail can be
      # queued.
      # @return [Integer]
      def queued_mail_floor = -1

      # Delivers the mail queued above `floor`; answers how many ran.
      # @return [Integer]
      def deliver_queued_mail(floor, helper) = 0
    end

    # Reads behind the mail assertions. Not API.
    module Mail
      @queue = MailQueue.new

      # @return [MailQueue]
      def self.queue = @queue

      # @return [nil]
      def self.use_queue(queue)
        @queue = queue
        nil
      end
    end

    # `assert_emails`: Rails' count, in Minitest's capitalisation.
    # @return [nil]
    def self.check_emails(expected, got)
      count_assertion
      return nil if got == expected

      text = "Expected #{expected} emails, got #{got}"
      fail_with(text)
      nil
    end
  end
end

# Passes when the block delivered `count` mails: the messages
# Mailer.deliveries gained during it, after the mail queued in it with
# deliver_later was delivered (the "cybertrain mail" jobs queued in the
# block are performed first; jobs of other kinds stay queued). A mail job
# that fails (no sender, a refused address) fails the assertion with its
# error rather than counting short: `assert_emails: the job "cybertrain
# mail" (id 2) raised ArgumentError: the from address is empty (now
# discarded)`. Without a
# block, passes when Mailer.deliveries holds `count` messages (it is
# emptied before every test).
# @example
#   assert_emails 1 do
#     post "/passwords", params: { email: "ann@example.com" }
#   end
#   assert_equal "Reset your password", Cybertrain::Mailer.deliveries.last.mail_subject
# @param count [Integer]
# @yield the code that sends the mail
# @return [nil] not the block's value: one return type per method name
#   (spikes/NOTES.md rules 10, 34)
# @raise [Cybertrain::Test::AssertionFailed] "Expected 2 emails, got 1"
# @api public
def assert_emails(count)
  before = 0
  if block_given?
    before = Cybertrain::Mailer.deliveries.size
    floor = Cybertrain::Test::Mail.queue.queued_mail_floor
    yield
    Cybertrain::Test::Mail.queue.deliver_queued_mail(floor, "assert_emails")
  end
  Cybertrain::Test.check_emails(count, Cybertrain::Mailer.deliveries.size - before)
end

# Passes when the block delivered no mail: `assert_emails(0) { }`, the
# deliver_later mail queued in it included. Without a block, passes when
# Mailer.deliveries is empty.
# @example
#   assert_no_emails { post "/passwords", params: { email: "nobody@example.com" } }
# @yield the code that must send no mail
# @return [nil]
# @raise [Cybertrain::Test::AssertionFailed] "Expected 0 emails, got 1"
# @api public
def assert_no_emails
  before = 0
  if block_given?
    before = Cybertrain::Mailer.deliveries.size
    floor = Cybertrain::Test::Mail.queue.queued_mail_floor
    yield
    Cybertrain::Test::Mail.queue.deliver_queued_mail(floor, "assert_no_emails")
  end
  Cybertrain::Test.check_emails(0, Cybertrain::Mailer.deliveries.size - before)
end

# The mails the block delivers, those it queues with deliver_later included,
# oldest first.
# @example
#   mails = capture_emails { post "/passwords", params: { email: "ann@example.com" } }
#   assert_equal "Reset your password", mails.first.subject
# @yield the code that sends the mail
# @return [Array<Cybertrain::MailMessage>]
# @api public
def capture_emails
  before = Cybertrain::Mailer.deliveries.size
  floor = Cybertrain::Test::Mail.queue.queued_mail_floor
  yield
  Cybertrain::Test::Mail.queue.deliver_queued_mail(floor, "capture_emails")
  Cybertrain::Mailer.deliveries.drop(before)
end

# Rails' base class for mailer tests (ActionMailer::TestCase): every
# assertion of ActiveSupport::TestCase, the mail ones included.
# @example test/mailers/user_mailer_test.rb
#   require "test_helper"
#
#   class UserMailerTest < ActionMailer::TestCase
#     test "welcome" do
#       mail = UserMailer.welcome(users(:ann))
#       assert_equal "Welcome", mail.subject
#       assert_equal ["ann@example.com"], mail.to
#       assert_equal read_fixture("welcome").join, mail.body.to_s
#     end
#   end
# @api public
module ActionMailer
  # Rails' module of the mail assertions: every test has them, so including it
  # adds nothing.
  # @api public
  module TestHelper
  end

  # @api public
  class TestCase < ActiveSupport::TestCase
    # The lines of test/fixtures/<mailer>/<action>, the mailer's name taken
    # from the test's (UserMailerTest: test/fixtures/user_mailer/welcome).
    # @param action [String, Symbol]
    # @return [Array<String>]
    # @api public
    def read_fixture(action)
      words = self.class.name.delete_suffix("Test").gsub("::", "/")
      dir = words.gsub(/([a-z\d])([A-Z])/) { "#{$1}_#{$2}" }.downcase
      File.read("test/fixtures/#{dir}/#{action}").lines
    end
  end
end
