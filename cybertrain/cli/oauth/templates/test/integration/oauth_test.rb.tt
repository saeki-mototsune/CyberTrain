# Sign-in with a provider (cybertrain generate oauth), with a provider and a
# transport that connect nowhere (spinel-oauth/testing): no request leaves the
# test.
require "test_helper"
require "spinel-oauth/testing"

class OauthTest < ActionDispatch::IntegrationTest
  setup do
    @transport = SpinelOauth::FakeTransport.new
    OauthProviders.transport = @transport
    providers = Array.new(0) { SpinelOauth::Provider.new("", "") }
    providers << SpinelOauth::TestProvider.new("cid", "s3cret")
    OauthProviders.providers = providers
  end

  test "the sign-in page has a button that posts to the provider's route" do
    get new_session_path
    assert_select "form[action='/auth/test']", 1
    get oauth_start_path("nobody")
    assert_response :not_found
    post oauth_start_path("nobody")
    assert_redirected_to new_session_path
  end

  test "the button leads to the provider, with a state and this application's callback" do
    post oauth_start_path("test")
    assert_response :see_other
    location = response.headers["Location"].to_s
    assert location.start_with?("https://provider.example/authorize?response_type=code&client_id=cid&"), location
    assert_includes location, "%2Fauth%2Ftest%2Fcallback"
    assert_equal 43, state_in(location).size
  end

  test "a linked account signs its user in" do
    Identity.create!(user_id: users(:two).id, provider: "test", uid: "7")
    assert_no_difference -> { User.count } do
      sign_in_with_provider("7", "other@example.com", true)
    end
    assert_redirected_to "/"
    get edit_account_path
    assert_response :success
    assert_includes response.body, users(:two).email_address
  end

  test "a signed-in user links an account, and unlinks it" do
    sign_in_as users(:one)
    sign_in_with_provider("7", "other@example.com", true)
    assert_redirected_to connections_path
    identity = Identity.last
    assert_equal users(:one).id, identity.user_id
    # Again: nothing changes.
    assert_no_difference -> { Identity.count } do
      sign_in_with_provider("7", "", false)
    end
    get connections_path
    assert_select "form[action='/connections/#{identity.id}']", 1
    delete connection_path(identity.id)
    assert_equal 0, Identity.count
  end

  test "an account linked to another user is not taken over" do
    Identity.create!(user_id: users(:two).id, provider: "test", uid: "7")
    sign_in_as users(:one)
    sign_in_with_provider("7", "", false)
    assert_redirected_to connections_path
    assert_equal users(:two).id, Identity.last.user_id
  end

  test "another user's identity cannot be unlinked" do
    identity = Identity.create!(user_id: users(:two).id, provider: "test", uid: "7")
    sign_in_as users(:one)
    delete connection_path(identity.id)
    assert_equal 1, Identity.count
  end

  test "a user with linked accounts can be deleted" do
    sign_in_as users(:two)
    sign_in_with_provider("7", "", false)
    delete account_path, params: { password: "password" }
    assert_equal 0, Identity.count
    assert_nil User.find_by(email_address: "two@example.com")
  end

  test "a callback nobody started here, or another's, signs nobody in" do
    Identity.create!(user_id: users(:two).id, provider: "test", uid: "7")
    get "/auth/test/callback?code=c&state="
    assert_signed_out
    post oauth_start_path("test")
    get "/auth/test/callback?code=c&state=#{"x" * 43}"
    assert_signed_out
    # The state is spent, whatever came with it.
    post oauth_start_path("test")
    state = state_in(response.headers["Location"].to_s)
    get "/auth/test/callback?error=access_denied&state=#{state}"
    assert_signed_out
    get "/auth/test/callback?code=c&state=#{state}"
    assert_signed_out
    assert_equal 0, @transport.fake_requests.size
  end

  test "a sign-in started before signing in links nothing to the user" do
    post oauth_start_path("test")
    state = state_in(response.headers["Location"].to_s)
    sign_in_as users(:one)
    get "/auth/test/callback?code=c&state=#{state}"
    assert_equal 0, Identity.count
    assert_equal 0, @transport.fake_requests.size
  end

  test "an answer the provider refuses signs nobody in" do
    post oauth_start_path("test")
    state = state_in(response.headers["Location"].to_s)
    @transport.queue_answer(400, "{\"error\":\"invalid_grant\"}")
    get "/auth/test/callback?code=c&state=#{state}"
    assert_signed_out
  end
@IF invite_only@

  test "an account that is not linked is refused: users are invited" do
    assert_no_difference -> { User.count } do
      sign_in_with_provider("7", "new@example.com", true)
    end
    assert_signed_out
    assert_equal 0, Identity.count
  end
@END@
@IF sign_up@

  test "a verified address makes a user without a password" do
    sign_in_with_provider("7", "New@Example.com", true)
    assert_redirected_to "/"
    user = User.find_by(email_address: "new@example.com")
    assert_not_nil user
    assert_equal user.id, Identity.last.user_id
    assert_not user.authenticate("")
    assert_not user.authenticate(Identity::NO_PASSWORD_DIGEST)
    # Their only way in stays, until they set a password.
    get connections_path
    assert_response :success
    delete connection_path(Identity.last.id)
    assert_equal 1, Identity.count
    assert_emails(1) do
      post passwords_path, params: { email_address: "new@example.com" }
    end
    user.password = "a-new-passw0rd"
    assert user.save
    assert Identity.password_set?(user)
  end

  test "a verified address a user has links nothing" do
    sign_in_with_provider("7", "one@example.com", true)
    assert_signed_out
    assert_equal 0, Identity.count
  end

  test "an address that is not verified is confirmed with a mailed code" do
    sign_in_with_provider("7", "new@example.com", false)
    assert_redirected_to new_oauth_email_path
    get new_oauth_email_path
    assert_select "input[value='new@example.com']", 1
    code = mailed_code("typed@example.com")
    assert_redirected_to edit_oauth_email_path
    patch oauth_email_path, params: { code: wrong(code) }
    assert_redirected_to edit_oauth_email_path
    assert_equal 0, Identity.count
    patch oauth_email_path, params: { code: code }
    assert_redirected_to "/"
    assert_equal User.find_by(email_address: "typed@example.com").id, Identity.last.user_id
    get connections_path
    assert_response :success
  end

  test "a mailed code to an address a user has links nothing" do
    sign_in_with_provider("7", "", false)
    code = mailed_code("one@example.com")
    assert_redirected_to edit_oauth_email_path
    patch oauth_email_path, params: { code: code }
    assert_signed_out
    assert_equal 0, Identity.count
  end

  test "a code stops working after five wrong tries, and after ten minutes" do
    freeze_time
    sign_in_with_provider("7", "", false)
    code = mailed_code("new@example.com")
    5.times { patch oauth_email_path, params: { code: wrong(code) } }
    patch oauth_email_path, params: { code: code }
    assert_redirected_to new_oauth_email_path
    assert_equal 0, Identity.count
    code = mailed_code("new@example.com")
    travel 11.minutes do
      patch oauth_email_path, params: { code: code }
      assert_redirected_to new_oauth_email_path
    end
    assert_equal 0, Identity.count
  end

  test "the address form needs a sign-in that waits for one" do
    get new_oauth_email_path
    assert_redirected_to new_session_path
    post oauth_email_path, params: { email_address: "new@example.com" }
    assert_redirected_to new_session_path
    assert_equal 0, Cybertrain::Mailer.deliveries.size
  end
@END@

  # Goes through the button and the callback as the provider's account uid.
  def sign_in_with_provider(uid, email, verified)
    post oauth_start_path("test")
    state = state_in(response.headers["Location"].to_s)
    status = verified ? "verified" : "unknown"
    @transport.queue_answer(200, "{\"access_token\":\"tok\"}")
    @transport.queue_answer(200, "{\"id\":\"#{uid}\",\"name\":\"N\",\"email\":\"#{email}\",\"email_status\":\"#{status}\"}")
    get "/auth/test/callback?code=c&state=#{state}"
    nil
  end

  def state_in(location)
    at = location.index("&state=")
    return "" if at.nil?

    location[at + 7, 43].to_s
  end

  def assert_signed_out
    assert_redirected_to new_session_path
    get edit_account_path
    assert_redirected_to new_session_path
  end
@IF sign_up@

  # Asks for a code to address and reads it from the mail.
  def mailed_code(address)
    post oauth_email_path, params: { email_address: address }
    location = response
    perform_enqueued_jobs
    mail = Cybertrain::Mailer.deliveries.last
    assert_equal address, mail.mail_to
    at = mail.mail_body.index("\n\n").to_i
    assert_equal location.status, 303
    mail.mail_body[at + 2, 6].to_s
  end

  def wrong(code)
    code == "000000" ? "000001" : "000000"
  end
@END@
end
