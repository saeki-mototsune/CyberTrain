# The "Quit" button exists in a desktop build only (`cybertrain build
# --desktop`), which this test program is not. script/cross-e2e desktop in
# the framework's repository presses it in one.
require "test_helper"

class DesktopControllerTest < ActionDispatch::IntegrationTest
  test "a server has no Quit button and no page behind it" do
    get "/session/new"
    assert_response :ok
    refute response.body.include?("/quit")

    post "/quit"
    assert_response :not_found
  end
end
