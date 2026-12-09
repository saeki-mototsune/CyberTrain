require "test_helper"

# MessageFormat: a message's text as HTML.
class MessageFormatTest < ActiveSupport::TestCase
  def none = Array.new(0) { "" }

  test "escapes everything and keeps line breaks" do
    assert_equal "&lt;b&gt;hi&lt;/b&gt;<br>there", MessageFormat.html("<b>hi</b>\nthere", none)
  end

  test "links http and https URLs" do
    html = MessageFormat.html("see https://example.com/a?b=1&c=2 now", none)
    assert_includes html, '<a href="https://example.com/a?b=1&amp;c=2" rel="noopener noreferrer nofollow" target="_blank">https://example.com/a?b=1&amp;c=2</a>'
    assert_includes html, " now"
    assert_equal "javascript:alert(1)", MessageFormat.html("javascript:alert(1)", none)
  end

  test "marks a mention of a member's whole name, or else one word" do
    assert_equal 'Hi <span class="mention">@Ann Lee</span>!', MessageFormat.html("Hi @Ann Lee!", ["Ann Lee", "Ann"])
    assert_equal 'Hi <span class="mention">@ann lee</span>', MessageFormat.html("Hi @ann lee", ["Ann Lee"])
    assert_equal '<span class="mention">@Zed</span> Smith', MessageFormat.html("@Zed Smith", ["Ann Lee"])
    assert_equal "mail@example.com", MessageFormat.html("mail@example.com", none)
  end
end
