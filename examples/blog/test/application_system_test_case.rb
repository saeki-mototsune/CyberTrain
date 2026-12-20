require "test_helper"

# The base of the system tests (test/system/), run in headless Chrome by
# `cybertrain test test/system`.
class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]

  # Signs in through the page, as a reader would.
  def sign_in_through_page(user)
    visit new_session_path
    fill_in "Email address", with: user.email_address
    fill_in "Password", with: "password"
    click_button "Sign in"
  end
end
