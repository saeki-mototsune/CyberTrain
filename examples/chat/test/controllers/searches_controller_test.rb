require "test_helper"

class SearchesControllerTest < ActionDispatch::IntegrationTest
  test "finds messages in the user's own rooms only" do
    sign_in_as users(:two)
    get search_path(q: "plan")
    assert_select ".result", count: 0
    get search_path(q: "hello")
    assert_select ".result", count: 1
    assert_select ".result__room", text: "general"

    sign_out
    sign_in_as users(:one)
    get search_path(q: "plan")
    assert_select ".result", count: 1
  end
end
