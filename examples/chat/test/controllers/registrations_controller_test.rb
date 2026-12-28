# Signing up (cybertrain generate authentication): the form, the
# address and password checks, and the rate limit.
require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  test "POST /sign_up creates the user and signs them in" do
    assert_difference(-> { User.count }, 1) do
      post "/sign_up", params: { user: { email_address: " Ann@Example.com ", password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" } }
    end
    assert_redirected_to "/"
    user = User.last
    assert_equal "ann@example.com", user.email_address
    assert user.password_digest.start_with?("$pbkdf2-sha256$")
    assert_equal 1, Session.count
    get "/session/new"
    assert_includes response.body, %(class="sidebar__me" title="ann@example.com")
    assert_includes response.body, "Sign out"
  end

  test "POST /sign_up with a short or mismatched password re-renders the form" do
    assert_no_difference(-> { User.count }) do
      post "/sign_up", params: { user: { email_address: "ann@example.com", password: "short", password_confirmation: "other" } }
    end
    assert_response :unprocessable_entity
    assert_includes response.body, "<li>Password is too short (minimum is 8 characters)</li>"
    assert_includes response.body, "<li>Password confirmation doesn&#39;t match Password</li>"
    post "/sign_up", params: { user: { email_address: "ann@example.com", password: "", password_confirmation: "" } }
    assert_includes response.body, "<li>Password can&#39;t be blank</li>"
  end

  # What the form never sends: `user[password][]=...`, or a file, whose to_s
  # names it and its size (a password anybody could work out).
  test "POST /sign_up with a list or a file in a field's place creates nothing" do
    list = ["s3cr3t-s3cr3t"]
    file = fixture_file_upload("test/fixtures/users.yml", "text/plain")
    assert_no_difference(-> { User.count }) do
      post "/sign_up", params: { user: { email_address: "ann@example.com", password: list, password_confirmation: list } }
      assert_response :unprocessable_entity
      assert_includes response.body, "<li>Password can&#39;t be blank</li>"
      post "/sign_up", params: { user: { email_address: "ann@example.com", password: file, password_confirmation: file } }
      assert_response :unprocessable_entity
      assert_includes response.body, "<li>Password can&#39;t be blank</li>"
      post "/sign_up", params: { user: { email_address: file, password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" } }
      assert_response :unprocessable_entity
      assert_includes response.body, "<li>Email address can&#39;t be blank</li>"
    end
  end

  # One address only: Cybertrain::Mailer reads a comma as a second
  # recipient, so the account would have two mailboxes. Nor any address
  # the mailer would refuse (Cybertrain::Mailer.address_problem: a
  # Unicode space or control character, ";", "(" and the like), which
  # could never be sent its mails.
  test "POST /sign_up refuses an address list or a malformed address" do
    assert_no_difference(-> { User.count }) do
      ["ann@example.com,eve@evil.example", "ann@example.com eve@evil.example", "<ann@example.com>", "ann", "@example.com", "ann@", "a@b@example.com",
       "ann@example.com\u00A0", "ann\u3000@example.com", "ann\u0085@example.com", "ann@exa\u2028mple.com", "ann;x@example.com", "ann(x)@example.com"].each do |address|
        Cybertrain::RateLimit.reset_all!
        post "/sign_up", params: { user: { email_address: address, password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" } }
        assert_response :unprocessable_entity
        assert_includes response.body, "<li>Email address is invalid</li>"
      end
    end
    assert_equal 0, Session.count
    # A plus-address is one address the mailer sends to.
    Cybertrain::RateLimit.reset_all!
    assert_difference(-> { User.count }, 1) do
      post "/sign_up", params: { user: { email_address: "ann+news@example.com", password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" } }
    end
    assert_equal "ann+news@example.com", User.last.email_address
  end

  # RegistrationsController's rate_limit: ten sign-ups per client
  # address, then the form again until the window closes (the clock
  # held still by travel_to, as in POST /session's test). The ten send no
  # password, so none of them costs a hash.
  test "POST /sign_up past ten requests is refused for a while" do
    travel_to(Time.at(2_000_000_000)) do
      empty = { user: { email_address: "nobody@example.com", password: "", password_confirmation: "" } }
      right = { user: { email_address: "ann@example.com", password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" } }
      10.times { post "/sign_up", params: empty }
      assert_no_difference(-> { User.count }) do
        post "/sign_up", params: right
      end
      assert_redirected_to "/sign_up"
      follow_redirect!
      assert_includes response.body, "<p class=\"alert\">Try again later.</p>"
      travel 3.minutes
      assert_difference(-> { User.count }, 1) do
        post "/sign_up", params: right
      end
    end
  end

  test "an email address can be registered once" do
    assert_no_difference(-> { User.count }) do
      post "/sign_up", params: { user: { email_address: "ONE@example.com", password: "another-one", password_confirmation: "another-one" } }
    end
    assert_response :unprocessable_entity
    assert_includes response.body, "<li>Email address has already been taken</li>"
  end
end
