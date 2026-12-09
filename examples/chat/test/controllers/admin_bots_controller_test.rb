require "test_helper"

class AdminBotsControllerTest < ActionDispatch::IntegrationTest
  test "an administrator makes and deletes bots" do
    sign_in_as users(:one)
    get admin_bots_path
    assert_select "td code", text: users(:deploy_bot).bot_token
    assert_difference(-> { User.bots.count }, 1) do
      post admin_bots_path, params: { user: { name: "Pager" } }
    end
    assert_redirected_to admin_bots_path
    bot = User.bots.find_by(name: "Pager")
    assert bot.bot_token.size >= 32
    delete admin_bot_path(bot)
    assert_nil User.find_by(id: bot.id)
  end

  test "the bots page does not exist for others" do
    sign_in_as users(:two)
    get admin_bots_path
    assert_response :not_found
  end
end
