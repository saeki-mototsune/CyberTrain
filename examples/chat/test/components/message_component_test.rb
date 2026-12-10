require "test_helper"

class MessageComponentTest < ViewComponent::TestCase
  test "renders the author, the text and the boosts" do
    render_inline(MessageComponent.new(message: messages(:hello)))
    assert_select "article.message[data-user-id=\"#{users(:one).id}\"] .message__author", text: "Ann Lee"
    assert_select ".message__body", text: "Hello everyone"
    assert_select ".boosts button.boost[value=\"🎉\"] .boost__count", text: "1"
    assert_select "form[action=\"/rooms/#{rooms(:general).id}/messages/#{messages(:hello).id}\"]"
  end
end
