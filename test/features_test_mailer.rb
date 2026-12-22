require "cybertrain/core"
require "cybertrain/mailer"
require "cybertrain/test_help"
require "cybertrain/test_help/mailer"

# The mail helpers of an application on cybertrain/mailer without
# cybertrain/mailer/later (docs/design.md D219): they compile without the
# job queue, and assert_emails counts what was delivered.

Cybertrain.config.mail_delivery_method = :test
Cybertrain.config.smtp_from = "app@example.com"

def features_test_send(to)
  Cybertrain::Mailer.deliver(to: to, subject: "Hi", body: "Hello\n")
  nil
end

class FeaturesTestMailerTest < ActionMailer::TestCase
end

test "no feature of jobs is registered" do
  assert_equal 0, Cybertrain::Features.feature_count
end

test "assert_emails counts the mail delivered in the block" do
  assert_emails(2) do
    features_test_send("ann@example.com")
    features_test_send("bob@example.com")
  end
  assert_no_emails { nil }
  assert_emails 2
  assert_equal "bob@example.com", Cybertrain::Mailer.deliveries.last.mail_to
  assert_raises("AssertionFailed") { assert_emails(0) { features_test_send("cy@example.com") } }
end

test "the reset hook empties the deliveries" do
  features_test_send("ann@example.com")
  assert Cybertrain::Test.before_case(FeaturesTestMailerTest.new)
  assert_no_emails
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- checks that no feature hook is registered, and loads cybertrain/test_help
