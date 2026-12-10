require "test_helper"

class HealthTest < ActionDispatch::IntegrationTest
  test "the health check answers" do
    get "/up"
    assert_response :success
  end
end
