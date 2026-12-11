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
end
