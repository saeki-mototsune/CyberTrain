# The administrator role (User's `enum :role`): User#administrator?,
# require_admin (the Authentication concern's before_action, which the
# jobs page in config/routes.rb names) and `./chat user:admin EMAIL`.
require "test_helper"

# require_admin is private (the Authentication concern's): a controller
# made for this test calls it, as a before_action would.
class AdminProbeController < ApplicationController
  def probe_require_admin
    require_admin
  end
end

class AdminTest < ActionDispatch::IntegrationTest
  test "a new user is a member" do
    user = User.new(email_address: "new@example.com")
    user.password = "s3cr3t-s3cr3t"
    user.save!
    assert user.member?
    assert_equal "member", User.find(user.id).role
    user.administrator!
    assert User.find(user.id).administrator?
  end

  test "require_admin answers 404 to a visitor and a non-admin and 200 to an admin" do
    # A visitor (no @current_user): require_admin itself answers 404.
    ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/admin/jobs", {}, ""))
    ctx.session = Cybertrain::Session.new
    probe = AdminProbeController.new(ctx)
    probe.probe_require_admin
    assert probe.performed?
    assert_equal 404, ctx.response.status
    assert_equal "Not Found", ctx.response.body
    # Through the full stack the same: the jobs page runs require_admin
    # alone (no redirect to sign in, which would show the page exists).
    get "/admin/jobs"
    assert_response :not_found
    assert_equal "Not Found", response.body
    # Signed in, not an admin: 404, as if there were no such page; the
    # same body and type as a path no route has.
    user = users(:two)
    sign_in_as user
    get "/admin/jobs"
    assert_response :not_found
    assert_equal "Not Found", response.body
    refute response.body.include?("<h1>Jobs</h1>")
    jobs = response
    get "/admin/no-such-page"
    assert_response :not_found
    assert_equal response.body, jobs.body
    assert_equal response.header("content-type"), jobs.header("content-type")
    # Made an admin, the same browser sees the page.
    user.administrator!
    get "/admin/jobs"
    assert_response :ok
    assert_includes response.body, "<h1>Jobs</h1>"
    # And no more once that is taken back.
    user.member!
    get "/admin/jobs"
    assert_response :not_found
  end

  # users(:two) is not an admin; users(:one) is, and stays so.
  test "./chat user:admin and user:unadmin print what they did" do
    two = users(:two)
    assert_equal "admin two@example.com", UserCommand.admin_change("Two@Example.com", true)
    assert_equal true, User.find(two.id).administrator?
    assert_equal "unadmin two@example.com", UserCommand.admin_change("two@example.com", false)
    assert_equal false, User.find(two.id).administrator?
    assert_equal "error: no user bob@example.com", UserCommand.admin_change("bob@example.com", true)
    assert_equal 2, User.not_bot.count
  end

  test "./chat user:admin and user:unadmin set the role of an existing user, not a bot's" do
    two = users(:two)
    assert_equal 0, Cybertrain::Tasks.invoke("user:admin", ["Two@Example.com"])
    assert_equal true, User.find(two.id).administrator?
    assert_equal 0, Cybertrain::Tasks.invoke("user:unadmin", ["two@example.com"])
    assert_equal false, User.find(two.id).administrator?
    assert_equal 1, Cybertrain::Tasks.invoke("user:admin", ["bob@example.com"])
    assert_equal 1, Cybertrain::Tasks.invoke("user:admin")
    assert_equal 1, Cybertrain::Tasks.invoke("user:unadmin", ["two@example.com", "extra"])
    assert_equal 2, User.not_bot.count
    assert_equal false, User.find(two.id).administrator?
    assert_equal 1, Cybertrain::Tasks.invoke("user:admin", [users(:deploy_bot).email_address])
    assert User.find(users(:deploy_bot).id).bot?
  end
end
