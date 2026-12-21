require "application_system_test_case"

class ArticlesTest < ApplicationSystemTestCase
  test "visiting the index" do
    visit articles_path
    assert_selector "h1", text: "Articles"
    assert_text "Hello Rails"
    assert has_link?("New article")
    assert_equal "Articles", find("h1").text
    assert_equal "Hello Rails", find("tbody tr", text: "Hello Rails").all("td")[0].text
  end

  test "writing an article" do
    sign_in_through_page users(:one)
    visit articles_path
    click_on "New article"
    fill_in "Title", with: "Written in Chrome"
    assert_field "Title", with: "Written in Chrome"
    fill_in "Body", with: "A body typed into the page by a system test."
    click_on "Create Article"
    assert_text "Article was successfully created."
    assert_text "Written in Chrome"
  end
end
