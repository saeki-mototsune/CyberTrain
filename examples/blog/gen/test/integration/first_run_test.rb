# The first run of an invitation-only application (cybertrain generate
# authentication --invite-only): /setup, the first user's page, only from
# this machine and with the token the boot warning prints, while no user
# exists; then `./blog user`.


class FirstRunTest < ActionDispatch::IntegrationTest; def setup; super; setup_first_run_test_1; nil; end
  # `./blog user` and the boot warning's check connect a pool of their own,
  # which would not see a test transaction's rows: these tests run on the
  # emptied database instead, as in Rails.
  self.use_transactional_tests = false

  # /setup answers only while no user exists: these tests start without
  # the fixtures' users.
  def setup_first_run_test_1; begin
    User.all.delete_all
  end; nil; end

  def test_GET__setup_with_the_token_shows_the_form_to_this_machine_while_no_user_exists; begin
    get setup_link
    assert_response :ok
    assert_includes response.body, "<h1>Set up</h1>"
    assert_includes response.body, "<form action=\"/setup\" accept-charset=\"UTF-8\" method=\"post\">"
    assert_includes response.body, "<input type=\"hidden\" name=\"token\" value=\"#{SetupController.setup_token}\">"
    assert_includes response.body, "name=\"user[password_confirmation]\""
  end; nil; end

  def test__setup_without_the_token__or_with_a_wrong_one__is_a_404; begin
    assert_equal 32, SetupController.setup_token.size
    get "/setup"
    assert_response :not_found
    get "/setup?token="
    assert_response :not_found
    get "/setup?token=0123456789abcdef0123456789abcdef"
    assert_response :not_found
    get "/setup?token=#{SetupController.setup_token}x"
    assert_response :not_found
    refute response.body.include?(SetupController.setup_token)
  end; nil; end

  def test__setup_is_a_404_to_another_machine__through_a_proxy__and_once_a_user_exists; begin
    get setup_link, headers: { "REMOTE_ADDR" => "203.0.113.7" }
    assert_response :not_found
    get setup_link, headers: { "x-forwarded-for" => "203.0.113.7" }
    assert_response :not_found
    get setup_link
    assert_response :ok
    create_user
    get setup_link
    assert_response :not_found
  end; nil; end

  def test_POST__setup_from_another_machine__or_without_the_token__creates_nothing; begin
    post "/setup", params: setup_form("s3cr3t-s3cr3t", "s3cr3t-s3cr3t"), headers: { "REMOTE_ADDR" => "203.0.113.7" }
    assert_response :not_found
    user = { email_address: " Ann@Example.com ", password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" }
    post "/setup", params: { token: "0123456789abcdef0123456789abcdef", user: user }
    assert_response :not_found
    post "/setup", params: { user: user }
    assert_response :not_found
    assert_equal 0, User.count
  end; nil; end

  def test_BLOG_SETUP_OPEN_opens__setup_to_any_address_with_the_token_until_a_user_exists; begin
    away = { "REMOTE_ADDR" => "203.0.113.7" }
    Cybertrain.config.set_bool_setting(:setup_open, true)
    with_token = get(setup_link, headers: away).status
    without = get("/setup", headers: away).status
    Cybertrain.config.set_bool_setting(:setup_open, false)
    assert_equal 200, with_token
    assert_equal 404, without
    create_user
    Cybertrain.config.set_bool_setting(:setup_open, true)
    after = get(setup_link, headers: away).status
    Cybertrain.config.set_bool_setting(:setup_open, false)
    assert_equal 404, after
  end; nil; end

  # With forgery protection on, the page's own token is accepted.
  def test_POST__setup_with_the_token_creates_the_first_user_and_signs_them_in; begin
    with_forgery_protection do
      get setup_link
      post "/setup", params: { authenticity_token: authenticity_token_in(response.body), token: SetupController.setup_token,
                               user: { email_address: " Ann@Example.com ", password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" } }
      assert_redirected_to "/"
    end
    assert_equal 1, User.count
    assert_equal "ann@example.com", User.first.email_address
    assert_equal 1, Session.count
    get "/session/new"
    assert_includes response.body, "<span>ann@example.com</span>"
    get setup_link
    assert_response :not_found
  end; nil; end

  def test_POST__setup_with_a_short_or_mismatched_password_re_renders_the_form; begin
    post "/setup", params: setup_form("short", "other")
    assert_response :unprocessable_entity
    assert_includes response.body, "<li>Password is too short (minimum is 8 characters)</li>"
    assert_includes response.body, "<li>Password confirmation doesn&#39;t match Password</li>"
    assert_includes response.body, "<input type=\"hidden\" name=\"token\" value=\"#{SetupController.setup_token}\">"
    assert_equal 0, User.count
  end; nil; end

  # What the form never sends: a file's to_s names it and its size, a
  # password anybody could work out.
  def test_POST__setup_with_a_file_in_the_password_s_place_creates_nothing; begin
    file = fixture_file_upload("test/fixtures/users.yml", "text/plain")
    post "/setup", params: { token: SetupController.setup_token,
                             user: { email_address: "ann@example.com", password: file, password_confirmation: file } }
    assert_response :unprocessable_entity
    assert_includes response.body, "<li>Password can&#39;t be blank</li>"
    assert_equal 0, User.count
  end; nil; end

  def test___blog_user_creates_a_user__then_sets_its_password; begin
    assert_equal 0, run_command(["user", "Bob@Example.com", "s3cr3t-s3cr3t"])
    assert_equal 1, User.count
    assert_equal "bob@example.com", User.first.email_address
    assert User.first.authenticate("s3cr3t-s3cr3t")
    assert_equal 0, run_command(["user", "bob@example.com", "another-s3cr3t"])
    assert_equal 1, User.count
    assert User.first.authenticate("another-s3cr3t")
    refute User.first.authenticate("s3cr3t-s3cr3t")
  end; nil; end

  def test_POST__setup_and___blog_user_refuse_an_address_list_or_a_malformed_address; begin
    post "/setup", params: { token: SetupController.setup_token,
                             user: { email_address: "ann@example.com,eve@evil.example", password: "s3cr3t-s3cr3t", password_confirmation: "s3cr3t-s3cr3t" } }
    assert_response :unprocessable_entity
    assert_includes response.body, "<li>Email address is invalid</li>"
    assert_equal 0, User.count
    assert_equal 1, run_command(["user", "ann@example.com,eve@evil.example", "s3cr3t-s3cr3t"])
    assert_equal 1, run_command(["user", "ann", "s3cr3t-s3cr3t"])
    assert_equal 0, User.count
  end; nil; end

  def test___blog_user_refuses_bad_arguments_and_an_empty_or_short_password; begin
    assert_equal 1, run_command(["user"])
    assert_equal 1, run_command(["user", "ann@example.com", "s3cr3t-s3cr3t", "extra"])
    assert_equal 1, run_command(["user", "--help"])
    assert_equal 1, run_command(["user", "ann@example.com", ""])
    assert_equal 1, run_command(["user", "ann@example.com", "short"])
    assert_equal 0, User.count
  end; nil; end

  def test_a_password_read_from_standard_input_loses_one_trailing_newline; begin
    assert_equal "s3cr3t s3cr3t", UserCommand.password_from("s3cr3t s3cr3t\n")
    assert_equal "s3cr3t", UserCommand.password_from("s3cr3t\r\n")
    assert_equal "s3cr3t\n", UserCommand.password_from("s3cr3t\n\n")
    assert_equal "", UserCommand.password_from("")
  end; nil; end

  def test_the_boot_warning_is_due_while_no_user_exists; begin
    assert UserCommand.no_user?
    reconnect
    create_user
    refute UserCommand.no_user?
    reconnect
  end; nil; end

  private

  # The form /setup posts, filled in, with the page's one-time token in
  # its hidden field.
  def setup_form(password, confirmation)
    { token: SetupController.setup_token,
      user: { email_address: " Ann@Example.com ", password: password, password_confirmation: confirmation } }
  end

  # /setup with this process's token, the link the boot warning prints.
  def setup_link
    "/setup?token=#{SetupController.setup_token}"
  end

  # The first user, made as the user command makes one.
  def create_user
    user = User.new(email_address: "ann@example.com")
    user.password = "s3cr3t-s3cr3t"
    user.save!
    nil
  end

  # `./blog ARGS...` in-process. Main.run connects a pool of one for
  # the command and disconnects it, so the tests' pool is connected
  # again afterwards (the database file is the same).
  def run_command(argv)
    status = Cybertrain::Main.run("blog", argv, router: Gen::Routes.build(Cybertrain::Router.new),
                                               url_resolver: Gen::Routes.url_resolver,
                                               views: Cybertrain::Application.no_views)
    reconnect
    status
  end

  def reconnect
    Cybertrain::DB.connect(Cybertrain.config.database_path, size: Cybertrain.config.pool_size)
    nil
  end
end
# Generated by `spin run gen` from test/integration/first_run_test.rb. Do not edit.
