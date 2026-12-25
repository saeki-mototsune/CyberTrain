# The agent_token commands (cybertrain generate agent_tokens,
# lib/tasks/agent_token.rake).
require "test_helper"

class AgentTokenTaskTest < ActiveSupport::TestCase
  test "agent_token:issue issues for 90 days, or for DAYS" do
    assert_equal 0, Cybertrain::Tasks.invoke("agent_token:issue", ["One@Example.com", "nightly report"])
    assert_equal 0, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com", "short", "7"])
    assert_equal ["nightly report", "short"], AgentToken.all.order(id: :asc).to_a.map { |t| t.name.to_s }
    now = Time.current.to_i - 60
    days = AgentToken.all.order(id: :asc).to_a.map { |t| (t.expires_at.to_i - now) / 86_400 }
    assert_equal [90, 7], days
    assert_equal users(:one).id, AgentToken.first.user_id
  end

  test "agent_token:issue refuses an unknown user, a blank name and days that are no number" do
    assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["nobody@example.com", "x"])
    assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com", " "])
    ["0", "-1", "ten", "3651"].each do |days|
      assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com", "x", days])
    end
    assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com"])
    assert_equal 0, AgentToken.count
  end

  test "agent_token:list and agent_token:revoke" do
    AgentToken.issue(users(:one), "laptop", 90)
    token = AgentToken.first
    assert AgentTokenCommand.line_of(token).end_with?(", last used never: laptop")
    assert_equal 0, Cybertrain::Tasks.invoke("agent_token:list", ["one@example.com"])
    assert_equal 1, Cybertrain::Tasks.invoke("agent_token:list", ["nobody@example.com"])
    assert_equal 1, Cybertrain::Tasks.invoke("agent_token:revoke", ["0"])
    assert_equal 0, Cybertrain::Tasks.invoke("agent_token:revoke", [token.id.to_s])
    assert_equal 0, AgentToken.count
  end

  test "./app user, which sets a password, revokes the user's tokens" do
    AgentToken.issue(users(:one), "ones token", 90)
    AgentToken.issue(users(:two), "twos token", 90)
    assert_equal 0, Cybertrain::Tasks.invoke("user", ["one@example.com", "n3w-s3cr3t"])
    assert_equal 1, AgentToken.count
    assert_equal "twos token", AgentToken.first.name
  end

  test "agent_token:prune deletes old events" do
    entry = Cybertrain::Agent::Entry.new(Cybertrain::Agent::Grant.new(1, 1, "laptop"))
    travel_to(Time.current - 40 * 86_400) { AgentEvent.start(entry) }
    kept = AgentEvent.start(entry)
    assert_equal 1, Cybertrain::Tasks.invoke("agent_token:prune")
    assert_equal 1, Cybertrain::Tasks.invoke("agent_token:prune", ["0"])
    assert_equal 0, Cybertrain::Tasks.invoke("agent_token:prune", ["30"])
    assert_equal 1, AgentEvent.count
    assert_equal kept, AgentEvent.first.id
  end
end
