# What config/routes.rb opens to programs (`agent:` on the articles and on
# the admin list), called over HTTP with a user's token as a program calls
# it: the controllers are the ones browsers use, with nothing written for
# programs. users(:one) is an admin, users(:two) is not.


class AgentAccessTest < ActionDispatch::IntegrationTest
  BODY = "Written by a program, on Rails."

  def test_the_list_and_one_article_are_the_JSON_the_site_already_has; begin
    token = token_for(users(:two))
    get "/articles", headers: bearer(token)
    assert_response :ok
    assert_equal ["Second article", "Hello Rails"], response.parsed_body.map { |article| article["title"] }
    get "/articles?order=old", headers: bearer(token)
    assert_equal ["Hello Rails", "Second article"], response.parsed_body.map { |article| article["title"] }
    assert_equal "articles_list | GET /articles |  | order | success | 200", last_line

    first = articles(:one)
    get "/articles/#{first.id}", headers: bearer(token)
    assert_response :ok
    assert_equal "Hello Rails", response.parsed_body["title"]
    assert_equal "", response.parsed_body["cover_url"]
    assert_equal "articles_get | GET /articles/:id | #{first.id} | id | success | 200", last_line
    get "/articles/0", headers: bearer(token)
    assert_response :not_found
  end; nil; end

  def test_a_create_answers_201_with_the_record_and_where_it_is; begin
    token = token_for(users(:two))
    post "/articles", params: { article: { title: "By a program", body: BODY } }, headers: bearer(token), as: :json
    assert_response :created
    made = Article.find_by(title: "By a program")
    refute made.nil?
    assert_equal made.id, response.parsed_body["id"]
    assert_equal "By a program", response.parsed_body["title"]
    assert_equal BODY, response.parsed_body["body"]
    assert_equal "/articles/#{made.id}", response.header("Location")
    assert_equal "articles_create | POST /articles | #{made.id} | title body | success | 201", last_line
    get response.header("Location").to_s, headers: bearer(token)
    assert_equal "By a program", response.parsed_body["title"]
  end; nil; end

  def test_an_update_changes_what_is_sent_and_nothing_else; begin
    token = token_for(users(:two))
    first = articles(:one)
    patch "/articles/#{first.id}", params: { article: { title: "Hello agents" } }, headers: bearer(token), as: :json
    assert_response :ok
    assert_equal "Hello agents", response.parsed_body["title"]
    stored = Article.find(first.id)
    assert_equal "Hello agents", stored.title
    assert_equal first.body, stored.body
    assert_equal "articles_update | PATCH /articles/:id | #{first.id} | id title | success | 200", last_line
  end; nil; end

  def test_what_the_model_refuses_is_a_422_with_its_messages_by_field; begin
    token = token_for(users(:two))
    post "/articles", params: { article: { title: "Hello Rails", body: "short" } }, headers: bearer(token), as: :json
    assert_response :unprocessable_entity
    errors = response.parsed_body["errors"]
    assert_equal ["has already been taken"], errors["title"]
    assert_equal ["is too short (minimum is 10 characters)"], errors["body"]
    assert_equal "articles_create | POST /articles |  | title body | invalid | 422", last_line

    first = articles(:one)
    patch "/articles/#{first.id}", params: { article: { title: "" } }, headers: bearer(token), as: :json
    assert_response :unprocessable_entity
    assert_equal ["can't be blank"], response.parsed_body["errors"]["title"]
    assert_equal 2, Article.count
    assert_equal "Hello Rails", Article.find(first.id).title
  end; nil; end

  def test_an_argument_the_action_does_not_take_is_a_422__and_nothing_is_saved; begin
    token = token_for(users(:two))
    fields = { title: "By a program", body: BODY, cover_key: "stolen-key" }
    post "/articles", params: { article: fields }, headers: bearer(token), as: :json
    assert_response :unprocessable_entity
    assert_equal ["is not an argument of this tool"], response.parsed_body["errors"]["cover_key"]
    assert_equal 2, Article.count
    get "/articles?author=ann", headers: bearer(token)
    assert_response :unprocessable_entity
  end; nil; end

  def test_a_token_that_is_made_up__expired_or_revoked_is_a_401; begin
    assert_unauthorized "ctat_#{"1" * 32}"
    assert_unauthorized "ctat_"

    expired = token_for(users(:one), 30)
    travel_to(Time.current + 31 * 86_400) { assert_unauthorized expired }

    revoked = token_for(users(:one))
    get "/articles", headers: bearer(revoked)
    assert_response :ok
    AgentToken.all.order(id: :desc).first.destroy
    assert_unauthorized revoked
    assert_equal 2, Article.count
    # Only the call that was let in has a line.
    assert_equal 1, AgentEvent.count
  end; nil; end

  def test_a_token_that_is_not_valid_does_not_fall_back_to_the_browser_s_user; begin
    sign_in_as users(:one)
    get "/admin/articles"
    assert_response :ok
    get "/admin/articles", headers: bearer("ctat_#{"1" * 32}")
    assert_response :unauthorized
    # A valid one acts for its own user, whoever is signed in.
    get "/admin/articles", headers: bearer(token_for(users(:two)))
    assert_response :not_found
  end; nil; end

  # A request without a token is a browser's, and the site answers it as
  # ever: nothing marks it as a program's. The document of the API alone
  # has no page to fall back to.
  def test_a_write_without_a_token_is_refused_as_a_visitor_s; begin
    post "/articles", params: { article: { title: "By nobody", body: BODY } }, as: :json
    assert_redirected_to "/session/new"
    with_forgery_protection do
      post "/articles", params: { article: { title: "By nobody", body: BODY } }, as: :json
      assert_response :forbidden
    end
    assert_equal 2, Article.count
    assert_equal 0, AgentEvent.count
  end; nil; end

  def test_the_admin_list_is_open_to_an_admin_s_token__and_a_404_to_another_user_s; begin
    get "/admin/articles", headers: bearer(token_for(users(:one)))
    assert_response :ok
    assert_includes response.body, "<h1>Admin: articles</h1>"
    assert_includes response.body, "Hello Rails"
    assert_equal "admin_articles_list | GET /admin/articles |  |  | success | 200", last_line

    get "/admin/articles", headers: bearer(token_for(users(:two)))
    assert_response :not_found
    refute response.body.include?("Hello Rails")
    assert_equal "admin_articles_list | GET /admin/articles |  |  | refused | 404", last_line
  end; nil; end

  def test_what_no_route_opens_is_a_404__for_an_admin_too; begin
    token = token_for(users(:one))
    first = articles(:one)
    ["/articles/#{first.id}", "/admin/articles/#{first.id}"].each do |path|
      delete path, headers: bearer(token)
      assert_response :not_found
    end
    get "/articles/#{first.id}/edit", headers: bearer(token)
    assert_response :not_found
    get "/admin/jobs", headers: bearer(token)
    assert_response :not_found
    assert_equal 2, Article.count
    assert_equal " | GET /admin/jobs |  |  | refused | 404", last_line
  end; nil; end

  def test_the_log_names_the_token__its_user_and_the_request__and_holds_no_value; begin
    token = token_for(users(:two))
    post "/articles", params: { article: { title: "Secret title", body: BODY } }, headers: bearer(token), as: :json
    post "/articles", params: { article: { title: "Secret title", body: "tiny" } }, headers: bearer(token), as: :json
    assert_equal 2, AgentEvent.count
    line = AgentEvent.all.order(id: :desc).first
    assert_equal "laptop", line.token_name
    assert_equal AgentToken.first.id, line.agent_token_id
    assert_equal users(:two).id, line.user_id
    assert_equal response.header("X-Request-Id"), line.request_id
    refute line.finished_at.nil?
    AgentEvent.all.to_a.each do |event|
      text = event.to_json
      ["Secret", "program", "tiny", token].each { |value| refute text.include?(value), value }
    end
  end; nil; end

  def test_a_browser_s_create__update_and_delete_are_as_they_were; begin
    sign_in_as users(:two)
    post "/articles", params: { article: { title: "By a writer", body: BODY } }
    made = Article.find_by(title: "By a writer")
    assert_redirected_to "/articles/#{made.id}"
    assert_response :see_other
    follow_redirect!
    assert_includes response.body, "<p class=\"notice\">Article was successfully created.</p>"
    patch "/articles/#{made.id}", params: { article: { title: "" } }
    assert_response :unprocessable_entity
    assert_includes response.body, "<form"
    delete "/articles/#{made.id}"
    assert_redirected_to "/articles"
    assert_equal 2, Article.count
    assert_equal 0, AgentEvent.count
  end; nil; end

  def test__openapi_json_lists_the_open_actions_to_a_token__and_to_nobody_else; begin
    get "/openapi.json"
    assert_response :unauthorized
    assert response.header("WWW-Authenticate").to_s.start_with?("Bearer realm=")

    get "/openapi.json", headers: bearer(token_for(users(:two)))
    assert_response :ok
    paths = response.parsed_body["paths"]
    assert_equal ["/admin/articles", "/articles", "/articles/{id}"], paths.keys.sort
    assert_equal ["get", "post"], paths["/articles"].keys.sort
    assert_equal ["get", "patch"], paths["/articles/{id}"].keys.sort
    assert_equal ["get"], paths["/admin/articles"].keys
  end; nil; end

  private

  # A token of user's, as a program holds it.
  def token_for(user, days = 90)
    issued = AgentToken.issue(user, "laptop", days)
    issued[1].to_s
  end

  def bearer(token) = { "Authorization" => "Bearer #{token}" }

  def assert_unauthorized(token)
    get "/articles", headers: bearer(token)
    assert_response :unauthorized
    assert response.header("WWW-Authenticate").to_s.start_with?("Bearer realm=")
    post "/articles", params: { article: { title: "By nobody", body: BODY } }, headers: bearer(token), as: :json
    assert_response :unauthorized
    nil
  end

  # The newest line of the audit log:
  # tool | route | record | argument names | result | status.
  def last_line
    line = AgentEvent.all.order(id: :desc).first
    [line.tool_name, line.tool_route, line.record_key, line.argument_names, line.result, line.status.to_s].join(" | ")
  end
end
# Generated by `spin run gen` from test/integration/agent_access_test.rb. Do not edit.
