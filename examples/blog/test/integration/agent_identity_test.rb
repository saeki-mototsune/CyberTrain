# Whom a program's request acts for (cybertrain generate agent_tokens): the
# Authentication concern's resume_session makes the token's user the current
# user, and the same before_actions judge them.
require "test_helper"

class AgentIdentityProbeController < ApplicationController
  # The current user's address after resume_session, "" for none.
  def probe_resumed_address
    resume_session
    user = @current_user
    user.nil? ? "" : user.email_address.to_s
  end

  def probe_agent_admin
    require_admin
  end
end

class AgentIdentityTest < ActionDispatch::IntegrationTest
  # A controller handling a program's request for the user with this id.
  def probe_for(user_id)
    ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/", {}, ""))
    ctx.session = Cybertrain::Session.new
    ctx.agent_call = Cybertrain::AgentCall.new(user_id, "")
    AgentIdentityProbeController.new(ctx)
  end

  test "the token's user is the current user" do
    probe = probe_for(users(:two).id)
    assert_equal "two@example.com", probe.probe_resumed_address
    refute probe.performed?
    assert_equal 0, Session.count
  end

  test "require_admin judges the token's user" do
    admin = probe_for(users(:one).id)
    admin.probe_resumed_address
    admin.probe_agent_admin
    refute admin.performed?
    other = probe_for(users(:two).id)
    other.probe_resumed_address
    other.probe_agent_admin
    assert_equal 404, other.response.status
  end

  test "a user who is gone is refused, not taken for a visitor" do
    probe = probe_for(0)
    assert_equal "", probe.probe_resumed_address
    assert_equal 403, probe.response.status
  end

  test "a lockout stops new sign-ins, not the user's tokens" do
    user = users(:two)
    user.update_columns(locked_until: Time.current + 3600)
    assert_equal "two@example.com", probe_for(user.id).probe_resumed_address
  end
end
