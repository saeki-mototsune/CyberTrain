# The page of a user's agent tokens (cybertrain generate agent_tokens): the
# token shown once, only for the current password, whose tokens may be
# revoked, and what a new password does to them.
require "test_helper"

class AgentTokensControllerTest < ActionDispatch::IntegrationTest
  def ask_for_token(name, days, password)
    fields = { name: name, days: days, current_password: password }
    post "/account/agent_tokens", params: { agent_token: fields }
  end

  # The token a page shows, "" when it shows none.
  def shown_token(body)
    at = body.index("<code>ctat_")
    return "" if at.nil?

    text = body[at + 6, 37].to_s
    text.include?(".") ? "" : text
  end

  test "a visitor is sent to sign in" do
    get "/account/agent_tokens"
    assert_redirected_to "/session/new"
    ask_for_token("laptop", "90", "password")
    assert_redirected_to "/session/new"
    assert_equal 0, AgentToken.count
  end

  test "a new token is shown once, in the answer to the form" do
    sign_in_as users(:one)
    get "/account/edit"
    assert_includes response.body, "<a href=\"/account/agent_tokens\">"
    get "/account/agent_tokens"
    assert_response :success
    assert_equal "", shown_token(response.body)
    ask_for_token("laptop", "30", "password")
    assert_response :created
    assert_equal "no-store", response.header("Cache-Control")
    raw = shown_token(response.body)
    grant = AgentToken.grant_for(raw)
    refute grant.nil?
    assert_equal users(:one).id, grant.agent_user_id
    days = (AgentToken.first.expires_at.to_i - Time.current.to_i + 60) / 86_400
    assert_equal 30, days
    get "/account/agent_tokens"
    assert_includes response.body, "laptop"
    refute response.body.include?(raw)
  end

  test "a wrong password, or no name, issues nothing" do
    sign_in_as users(:one)
    ask_for_token("laptop", "90", "wrong-password")
    assert_response :unprocessable_entity
    assert_includes response.body, "<p class=\"alert\">That is not your current password.</p>"
    assert_includes response.body, "value=\"laptop\""
    ask_for_token(" ", "90", "password")
    assert_response :unprocessable_entity
    assert_includes response.body, "Name can&#39;t be blank"
    assert_equal 0, AgentToken.count
  end

  test "days the form does not offer are the default" do
    sign_in_as users(:one)
    ask_for_token("laptop", "36500", "password")
    days = (AgentToken.first.expires_at.to_i - Time.current.to_i + 60) / 86_400
    assert_equal 90, days
  end

  # The clock held still, so that the attempts share one window.
  test "the eleventh attempt is refused for a while" do
    travel_to(Time.at(2_000_000_000)) do
      sign_in_as users(:one)
      10.times { ask_for_token("laptop", "90", "wrong-password") }
      ask_for_token("laptop", "90", "password")
      assert_redirected_to "/account/agent_tokens"
      assert_equal 0, AgentToken.count
      travel 3.minutes
      ask_for_token("laptop", "90", "password")
      assert_equal 1, AgentToken.count
    end
  end

  # A browser left open guesses the password no more often on two pages
  # than on one.
  test "guesses here and on the account page count together" do
    travel_to(Time.at(2_000_000_000)) do
      sign_in_as users(:one)
      5.times { patch "/account", params: { user: { current_password: "wrong-password" } } }
      5.times { ask_for_token("laptop", "90", "wrong-password") }
      assert_response :unprocessable_entity
      ask_for_token("laptop", "90", "password")
      assert_redirected_to "/account/agent_tokens"
      assert_equal 0, AgentToken.count
      patch "/account", params: { user: { current_password: "wrong-password" } }
      assert_redirected_to "/account/edit"
    end
  end

  test "a user sees and revokes only their own tokens" do
    AgentToken.issue(users(:one), "ones token", 90)
    AgentToken.issue(users(:two), "twos token", 90)
    ones = AgentToken.find_by(name: "ones token")
    twos = AgentToken.find_by(name: "twos token")
    sign_in_as users(:one)
    get "/account/agent_tokens"
    assert_includes response.body, "ones token"
    refute response.body.include?("twos token")
    delete "/account/agent_tokens/#{twos.id}"
    assert_response :not_found
    delete "/account/agent_tokens/#{ones.id}"
    assert_redirected_to "/account/agent_tokens"
    assert_equal 1, AgentToken.count
    assert_equal twos.id, AgentToken.first.id
  end

  test "a new password on the account page revokes the user's tokens" do
    AgentToken.issue(users(:one), "ones token", 90)
    AgentToken.issue(users(:two), "twos token", 90)
    sign_in_as users(:one)
    fields = { current_password: "password", password: "n3w-s3cr3t", password_confirmation: "n3w-s3cr3t" }
    patch "/account", params: { user: fields }
    assert_equal 1, AgentToken.count
    assert_equal "twos token", AgentToken.first.name
  end

  # Also when the page's check saved a new hash of the password (the cost
  # raised: User#authenticate).
  test "a new address alone keeps the user's tokens" do
    AgentToken.issue(users(:one), "ones token", 90)
    sign_in_as users(:one)
    patch "/account", params: { user: { current_password: "password", email_address: "ann@example.com" } }
    assert_redirected_to "/account/edit"
    begin
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS + 1
      patch "/account", params: { user: { current_password: "password", email_address: "bea@example.com" } }
    ensure
      Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS
    end
    assert_redirected_to "/account/edit"
    assert_equal 1, AgentToken.count
  end

  test "a password reset revokes the user's tokens" do
    AgentToken.issue(users(:one), "ones token", 90)
    AgentToken.issue(users(:two), "twos token", 90)
    reset = users(:one).password_reset_token
    put "/passwords/#{reset}", params: { password: "n3w-s3cr3t", password_confirmation: "n3w-s3cr3t" }
    assert_redirected_to "/session/new"
    assert_equal 1, AgentToken.count
    assert_equal "twos token", AgentToken.first.name
  end
end
