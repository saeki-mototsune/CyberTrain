# AgentToken (cybertrain generate agent_tokens): what is stored of a token,
# whom it acts for, and what ends it.
require "test_helper"

class AgentTokenTest < ActiveSupport::TestCase
  # A token for user, as a program holds it.
  def token_for(user, days = 90)
    issued = AgentToken.issue(user, "laptop", days)
    issued[1].to_s
  end

  test "a token is stored as its digest" do
    raw = token_for(users(:one), 30)
    assert raw.start_with?("ctat_")
    assert_equal 37, raw.size
    record = AgentToken.first
    assert_equal Digest::SHA256.hexdigest(raw), record.token_digest
    assert_equal raw[0, 9], record.token_prefix
    assert_equal "laptop", record.name
    left = record.expires_at.to_i - Time.current.to_i
    assert left > 30 * 86_400 - 60 && left <= 30 * 86_400
    refute token_for(users(:one)) == raw
  end

  test "a token without a name, or with a long one, is not issued" do
    ["  ", "x" * 101].each do |name|
      issued = AgentToken.issue(users(:one), name, 90)
      assert_equal "", issued[1].to_s
    end
    assert_equal 0, AgentToken.count
  end

  test "grant_for names the token and its user" do
    raw = token_for(users(:two))
    grant = AgentToken.grant_for(raw)
    refute grant.nil?
    assert_equal users(:two).id, grant.agent_user_id
    assert_equal AgentToken.first.id, grant.agent_token_id
    assert_equal "laptop", grant.agent_token_name
  end

  test "grant_for knows no other token" do
    raw = token_for(users(:one))
    digest = AgentToken.first.token_digest
    ["", "ctat_", raw[0, 36].to_s, "#{raw}1", "ctat_#{"1" * 32}", digest].each do |other|
      assert AgentToken.grant_for(other).nil?, other
    end
    AgentToken.first.destroy
    assert AgentToken.grant_for(raw).nil?
  end

  test "a token ends when it expires" do
    raw = token_for(users(:one), 30)
    travel_to(Time.current + 30 * 86_400 - 60) { refute AgentToken.grant_for(raw).nil? }
    travel_to(Time.current + 30 * 86_400 + 1) { assert AgentToken.grant_for(raw).nil? }
  end

  test "the last use is written at most once a minute" do
    raw = token_for(users(:one))
    assert_nil AgentToken.first.last_used_at
    start = Time.at(Time.current.to_i)
    travel_to(start) { AgentToken.grant_for(raw) }
    assert_equal start.to_i, AgentToken.first.last_used_at.to_i
    travel_to(start + 59) { AgentToken.grant_for(raw) }
    assert_equal start.to_i, AgentToken.first.last_used_at.to_i
    travel_to(start + 60) { AgentToken.grant_for(raw) }
    assert_equal start.to_i + 60, AgentToken.first.last_used_at.to_i
  end

  test "a new password ends the user's tokens, however it is set" do
    token_for(users(:two))
    user = User.find(users(:one).id)
    token_for(user)
    user.password = "an0ther-s3cr3t"
    assert user.save
    assert_equal [users(:two).id], AgentToken.all.to_a.map { |t| t.user_id }
    # The same record saved again: the password it was given is not new.
    token_for(user)
    user.email_address = "ann@example.com"
    assert user.save
    assert_equal 2, AgentToken.count
    # A digest written as it is, as an import does.
    user = User.find(user.id)
    user.password_digest = Cybertrain::Password.hash("imp0rted-s3cr3t")
    assert user.save
    assert_equal 1, AgentToken.count
  end

  test "a password that is refused ends nothing" do
    user = User.find(users(:one).id)
    token_for(user)
    user.password = "short"
    refute user.save
    assert_equal 1, AgentToken.count
  end

  # User#authenticate saves a new hash of the same password once the
  # cost was raised.
  test "a new hash of the same password ends nothing" do
    user = User.find(users(:one).id)
    token_for(user)
    digest = user.password_digest
    begin
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS + 1
      assert user.authenticate("password")
    ensure
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS
    end
    refute user.password_digest == digest
    user.email_address = "ann@example.com"
    assert user.save
    assert_equal 1, AgentToken.count
  end

  # A user the test makes: a fixture of the application's own may point at
  # users(:one), and the database keeps a user that rows point at.
  test "deleting the user deletes the tokens" do
    user = User.new(email_address: "ann@example.com")
    user.password = "password"
    user.save!
    raw = token_for(user)
    refute AgentToken.grant_for(raw).nil?
    user.destroy
    assert_equal 0, AgentToken.count
    assert AgentToken.grant_for(raw).nil?
  end
end
