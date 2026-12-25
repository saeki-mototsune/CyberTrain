# AgentEvent (cybertrain generate agent_tokens): the line of a call, written
# before it runs and completed after it.
require "test_helper"

class AgentEventTest < ActiveSupport::TestCase
  # A call of articles_update with a token of users(:two).
  def entry
    made = Cybertrain::Agent::Entry.new(Cybertrain::Agent::Grant.new(7, users(:two).id, "laptop"))
    made.agent_tool = "articles_update"
    made.agent_route = "PATCH /articles/:id"
    made.agent_record_id = "12"
    made.agent_arguments = "title body"
    made.agent_request_id = "req-1"
    made.agent_client_ip = "203.0.113.7"
    made
  end

  test "a call is written before it runs and completed after it" do
    call = entry
    id = AgentEvent.start(call)
    line = AgentEvent.find(id)
    assert_equal 7, line.agent_token_id
    assert_equal "laptop", line.token_name
    assert_equal users(:two).id, line.user_id
    assert_equal "articles_update", line.tool_name
    assert_equal "PATCH /articles/:id", line.tool_route
    assert_equal "12", line.record_key
    assert_equal "title body", line.argument_names
    assert_equal "", line.result
    assert_equal 0, line.status
    assert_equal "req-1", line.request_id
    assert_equal "203.0.113.7", line.ip_address
    assert_nil line.finished_at
    call.agent_result = "done"
    call.agent_status = 200
    AgentEvent.finish(id, call)
    line = AgentEvent.find(id)
    assert_equal "done", line.result
    assert_equal 200, line.status
    refute line.finished_at.nil?
  end

  test "a long text is cut to what its column holds" do
    call = entry
    call.agent_record_id = "9" * 1000
    id = AgentEvent.start(call)
    assert_equal 255, AgentEvent.find(id).record_key.size
  end

  test "a line stays when its token and its user are gone" do
    user = User.new(email_address: "ann@example.com")
    user.password = "password"
    user.save!
    AgentToken.issue(user, "laptop", 90)
    grant = Cybertrain::Agent::Grant.new(AgentToken.first.id, user.id, "laptop")
    id = AgentEvent.start(Cybertrain::Agent::Entry.new(grant))
    user.destroy
    assert_equal 0, AgentToken.count
    assert_equal user.id, AgentEvent.find(id).user_id
  end
end
