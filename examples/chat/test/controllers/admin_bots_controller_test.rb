require "test_helper"

class AdminBotsControllerTest < ActionDispatch::IntegrationTest
  test "an administrator makes and deletes bots" do
    sign_in_as users(:one)
    get admin_bots_path
    assert_select "td code", text: users(:deploy_bot).bot_key
    assert_difference(-> { User.bot.count }, 1) do
      post admin_bots_path, params: { user: { name: "Pager" } }
    end
    assert_redirected_to admin_bots_path
    bot = User.bot.find_by(name: "Pager")
    assert bot.bot?
    assert_equal 12, bot.bot_token.size
    assert_equal "#{bot.id}-#{bot.bot_token}", bot.bot_key
    old = bot.bot_key
    patch key_admin_bot_path(bot)
    assert_redirected_to admin_bots_path
    assert_not_equal old, User.find(bot.id).bot_key
    assert_nil User.authenticate_bot(old)
    delete admin_bot_path(bot)
    assert_nil User.find_by(id: bot.id)
  end

  test "the bots page does not exist for others" do
    sign_in_as users(:two)
    get admin_bots_path
    assert_response :not_found
    old = users(:deploy_bot).bot_key
    patch key_admin_bot_path(users(:deploy_bot))
    assert_response :not_found
    assert_equal old, User.find(users(:deploy_bot).id).bot_key
  end

  test "an administrator gives a bot a webhook, changes it and takes it away" do
    sign_in_as users(:one)
    post admin_bots_path, params: { user: { name: "Echo", webhook_url: "https://example.com/echo" } }
    assert_redirected_to admin_bots_path
    bot = User.bot.find_by(name: "Echo")
    assert_equal "https://example.com/echo", bot.webhook_url
    get admin_bots_path
    assert_select "td code", text: "https://example.com/echo"
    get edit_admin_bot_path(bot)
    assert_response :success
    assert_select "input[name='user[webhook_url]'][value='https://example.com/echo']"
    patch admin_bot_path(bot), params: { user: { name: "Echo 2", webhook_url: "http://10.0.0.5/hook" } }
    assert_redirected_to admin_bots_path
    bot = User.find(bot.id)
    assert_equal "Echo 2", bot.name
    assert_equal "http://10.0.0.5/hook", bot.webhook_url
    patch admin_bot_path(bot), params: { user: { name: "Echo 2", webhook_url: "" } }
    assert_equal "", User.find(bot.id).webhook_url
    assert_not Webhook.where(user_id: bot.id).exists?
  end

  test "a webhook URL that is not http or https is refused" do
    sign_in_as users(:one)
    assert_no_difference(-> { User.bot.count }) do
      post admin_bots_path, params: { user: { name: "Bad", webhook_url: "ftp://example.com/x" } }
    end
    assert_response :unprocessable_entity
    bot = users(:deploy_bot)
    patch admin_bot_path(bot), params: { user: { name: "Renamed", webhook_url: "javascript:alert(1)" } }
    assert_response :unprocessable_entity
    assert_equal "Deploy Bot", User.find(bot.id).name
    assert_not Webhook.where(user_id: bot.id).exists?
  end
end
