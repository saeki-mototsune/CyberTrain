require "test_helper"

# A form Turbo submits is answered with create.turbo_stream.erb, which
# appends the new article's title. (Broadcasts and the turbo_stream builder
# are the package cybertrain-hotwire's.)
class ArticleStreamsTest < ActionDispatch::IntegrationTest
  test "a new article answers with a Turbo Stream" do
    post articles_path, params: { article: { title: "Streamed", body: "A body.", author_id: users(:alice).id } },
                        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_includes response.header("Content-Type").to_s, "text/vnd.turbo-stream.html"
    assert_select "turbo-stream[action=append][target=articles] > template", text: "Streamed"
  end
end
