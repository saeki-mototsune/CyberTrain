require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require "cybertrain/locales/bundled"
require_relative "support/file_tree"

# `cybertrain generate agent_tokens` on the trees `generate authentication`
# writes in each of its modes: the files, the lines it adds to the
# authentication's, that a second run of either generator changes nothing,
# and what it does where a line has no place. What the generated
# application does is script/auth-e2e's (the leg auth-agent-tokens).
TMP = Dir.mktmpdir("cybertrain-cli-agent-tokens")
Dir.chdir(TMP)

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

ENV["CYBERTRAIN_TIMESTAMP"] = "20261225120000"

TOKEN_FILES = [
  "db/migrate/20261225120002_create_agent_tokens.rb",
  "db/migrate/20261225120003_create_agent_events.rb",
  "app/models/agent_token.rb",
  "app/models/agent_event.rb",
  "app/controllers/agent_tokens_controller.rb",
  "app/views/agent_tokens/index.html.erb",
  "lib/tasks/agent_token.rake",
  "test/models/agent_token_test.rb",
  "test/models/agent_event_test.rb",
  "test/controllers/agent_tokens_controller_test.rb",
  "test/integration/agent_identity_test.rb",
  "test/tasks/agent_token_test.rb"
]
CONCERN = Cybertrain::CLI::AgentTokenEdits::CONCERN
ACCOUNTS = Cybertrain::CLI::AgentTokenEdits::ACCOUNTS_CONTROLLER
PASSWORDS = Cybertrain::CLI::AgentTokenEdits::PASSWORDS_CONTROLLER
USER_TASKS = Cybertrain::CLI::AgentTokenEdits::USER_TASKS
ACCOUNT_VIEW = Cybertrain::CLI::AgentTokenEdits::ACCOUNT_VIEW

def read(path)
  File.read(path)
end

# An application with authentication in one of its modes.
def authenticated_app(name, invite_only, confirmable, database = "sqlite")
  Cybertrain::CLI::NewApp.create(name, "{ path = \"../cybertrain\" }", database)
  Cybertrain::CLI::Authentication.generate(name, invite_only, confirmable)
  nil
end

# "path\ncontent" of every file under root, sorted.
def tree_text(root)
  out = +""
  Dir.glob("#{root}/**/*").sort.each do |path|
    out << path << "\n" << read(path) unless File.directory?(path)
  end
  out
end

def generate(name, force = false)
  Cybertrain::CLI::AgentTokens.generate_agent_tokens(name, force)
end

# What `cybertrain generate ...` exits with inside the application.
def command_status(name, args)
  Dir.chdir(name)
  status = Cybertrain::CLI.run(["generate"] + args)
  Dir.chdir("..")
  status
end

test "generate agent_tokens writes the tables, models, page, commands and tests" do
  authenticated_app("shop", false, false)
  outcome = generate("shop")
  assert_equal TOKEN_FILES, outcome.files.created
  assert_equal [], outcome.files.manual
  assert_equal [], outcome.blocked
  TOKEN_FILES.each { |f| assert(File.exist?("shop/#{f}"), "missing #{f}") }
  tokens = read("shop/db/migrate/20261225120002_create_agent_tokens.rb")
  assert_includes tokens, "t.references :user, on_delete: :cascade\n"
  assert_includes tokens, "add_index \"agent_tokens\", [\"token_digest\"], unique: true\n"
  assert read("shop/db/migrate/20261225120003_create_agent_events.rb").index("references").nil?
end

test "it draws the page's routes and requires the subsystem" do
  assert_equal <<~RUBY, read("shop/config/routes.rb")
    Cybertrain::Routes.draw do
      resource :session, only: [:new, :create, :destroy]
      resources :passwords, param: :token, only: [:new, :create, :edit, :update]
      resource :account, only: [:edit, :update, :destroy]
      get "/account/agent_tokens", to: "agent_tokens#index", as: "account_agent_tokens"
      post "/account/agent_tokens", to: "agent_tokens#create"
      delete "/account/agent_tokens/:id", to: "agent_tokens#destroy", as: "account_agent_token"
      get "/sign_up", to: "registrations#new", as: "sign_up"
      post "/sign_up", to: "registrations#create"
      jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
    end
  RUBY
  ["bin/shop.rb", "bin/db.rb"].each { |f| assert_includes read("shop/#{f}"), "\nrequire \"cybertrain/agent\" " }
end

test "it adds its lines to the authentication's files" do
  concern = read("shop/#{CONCERN}")
  assert_includes concern, "    @current_session = nil\n    @current_user = nil\n    return resume_agent if agent_request?\n    id = session[:session_id]\n"
  assert_includes concern, "    @current_user = user\n    nil\n  end\n\n  # A program's request with a user's token"
  assert_includes concern, "  def resume_agent\n    user = User.find_by(id: agent_user_id)\n    if user.nil?\n      head :forbidden\n    else\n" \
                           "      @current_user = user\n    end\n    nil\n  end\n\n  # Sends a visitor to the sign-in page"
  assert_includes read("shop/#{ACCOUNTS}"), "    Session.where(user_id: @user.id).delete_all\n    AgentToken.where(user_id: @user.id).delete_all\n"
  assert_includes read("shop/#{PASSWORDS}"), "        Session.where(user_id: user.id).delete_all\n        AgentToken.where(user_id: user.id).delete_all\n"
  assert_includes read("shop/#{USER_TASKS}"), "    user.clear_failed_attempts!\n    AgentToken.where(user_id: user.id).delete_all\n"
  assert_includes read("shop/#{ACCOUNT_VIEW}"), "<p><%= link_to t(\".agent_tokens\"), account_agent_tokens_path %></p>\n\n<h2><%= t(\".delete_title\") %></h2>\n"
end

test "the page answers the form with the token and lets nothing keep it" do
  controller = read("shop/app/controllers/agent_tokens_controller.rb")
  assert_includes controller, "    response.set_header(\"Cache-Control\", \"no-store\")\n"
  assert_includes controller, "        render :index, status: :created\n"
  assert_includes read("shop/app/views/agent_tokens/index.html.erb"), "url: account_agent_tokens_path, data: { turbo: false }) do |f| %>"
end

test "a second run, and generate authentication again, change nothing in any mode" do
  [["signup", false, false], ["invite", true, false], ["confirm", false, true], ["both", true, true]].each do |mode|
    name = mode[0].to_s
    invite_only = mode[1] == true
    confirmable = mode[2] == true
    authenticated_app(name, invite_only, confirmable)
    assert_equal [], generate(name).blocked
    before = tree_text(name)
    again = generate(name)
    assert_equal [], again.files.created
    assert_equal [], again.files.manual
    assert before == tree_text(name), "#{name}: agent_tokens"
    [false, true].each do |force|
      auth = Cybertrain::CLI::Authentication.generate_with_result(name, invite_only, confirmable, force)
      assert_equal [], auth.manual
      assert_equal [], auth.forced
      assert before == tree_text(name), "#{name}: authentication, force #{force}"
    end
  end
end

test "generate authentication --force puts an edited file back with the lines" do
  authenticated_app("forced", false, false)
  generate("forced")
  whole = read("forced/#{CONCERN}")
  File.write("forced/#{CONCERN}", "# edited\n#{whole}")
  Cybertrain::CLI::Authentication.generate_with_result("forced", false, false, true)
  assert_equal whole, read("forced/#{CONCERN}")
end

test "--confirmable refuses a user whose address is not confirmed, in the model and the concern" do
  assert_includes read("confirm/app/models/agent_token.rb"), "    return nil if user.nil? || !user.confirmed?\n"
  assert_includes read("confirm/#{CONCERN}"), "    if user.nil? || !user.confirmed?\n      head :forbidden\n"
  assert_includes read("confirm/test/models/agent_token_test.rb"), "  test \"a user whose address is not confirmed has no working token\" do\n"
  assert_includes read("confirm/test/integration/agent_identity_test.rb"), "  test \"a user whose address is not confirmed is refused\" do\n"
  assert read("signup/app/models/agent_token.rb").index("confirmed").nil?
  assert read("signup/#{CONCERN}").index("confirmed?").nil?
  TOKEN_FILES.each { |f| assert(read("confirm/#{f}").index("@UNCONFIRMED").nil?, f) }
end

test "an edited concern gets the hook after the lines that reset it" do
  authenticated_app("edited", false, false)
  source = read("edited/#{CONCERN}")
  File.write("edited/#{CONCERN}", source.sub("    @current_user = nil\n", "    @current_user = nil\n    @current_team = nil\n"))
  assert_equal [], generate("edited").blocked
  assert_includes read("edited/#{CONCERN}"), "    @current_team = nil\n    return resume_agent if agent_request?\n    id = "
end

test "a file whose place is gone is left alone, its diff printed and the command failed" do
  authenticated_app("gone", false, false)
  source = read("gone/#{CONCERN}")
  mine = source.sub("  def resume_session\n", "  def resume_session(strict = true)\n")
  File.write("gone/#{CONCERN}", mine)
  File.write("gone/#{PASSWORDS}", read("gone/#{PASSWORDS}").sub("Session.where(user_id: user.id).delete_all", "user.sign_out_everywhere"))
  outcome = generate("gone")
  assert_equal [CONCERN, PASSWORDS], outcome.blocked
  assert_equal mine, read("gone/#{CONCERN}")
  assert_equal 2, outcome.files.manual.size
  assert outcome.files.manual[0].start_with?("manual  #{CONCERN}: the place for these lines is gone")
  assert_includes outcome.files.manual[0], "\n+    return resume_agent if agent_request?\n"
  assert_includes outcome.files.manual[0], "\n+  def resume_agent\n"
  assert_includes outcome.files.manual[1], "\n+        AgentToken.where(user_id: user.id).delete_all\n"
  # The rest is written, and the command says it is not finished.
  assert_includes read("gone/#{ACCOUNTS}"), "AgentToken.where"
  assert_equal 1, command_status("gone", ["agent_tokens"])
  # Added by hand, wherever: done.
  File.write("gone/#{CONCERN}", mine.sub("    id = session[:session_id]\n", "    return resume_agent if agent_request? # agents\n    id = session[:session_id]\n") +
                                "\ndef resume_agent\nend\n")
  File.write("gone/#{PASSWORDS}", "#{read("gone/#{PASSWORDS}")}\nAgentToken.where(user_id: user.id).delete_all\n")
  assert_equal [], generate("gone").blocked
  assert_equal 0, command_status("gone", ["agent_tokens"])
end

test "a line in a comment does not count as added" do
  edits = Cybertrain::CLI::AgentTokenEdits
  assert_equal "x\nuser.clear_failed_attempts!\nAgentToken.where(user_id: user.id).delete_all\n# AgentToken.where(user_id: user.id).delete_all\n",
               edits.edit(USER_TASKS, "x\nuser.clear_failed_attempts!\n# AgentToken.where(user_id: user.id).delete_all\n")
  assert_equal "", edits.edit(USER_TASKS, "x\n")
end

test "a file it wrote that was edited is left alone, or overwritten with --force" do
  File.write("shop/app/models/agent_event.rb", "class AgentEvent\nend\n")
  outcome = generate("shop")
  assert_equal 1, outcome.files.manual.size
  assert_equal [], outcome.blocked
  assert_equal "class AgentEvent\nend\n", read("shop/app/models/agent_event.rb")
  assert_equal ["app/models/agent_event.rb"], generate("shop", true).files.forced
end

test "it refuses an application without the authentication, before writing" do
  Cybertrain::CLI::NewApp.create("bare", "{ path = \"../cybertrain\" }")
  before = tree_text("bare")
  error = assert_raises(Cybertrain::CLI::InvalidArgument) { generate("bare") }
  assert_includes error, "run cybertrain generate authentication first"
  assert before == tree_text("bare")
  # The files are there, but ApplicationController does not include them.
  authenticated_app("apart", false, false)
  path = "apart/app/controllers/application_controller.rb"
  File.write(path, read(path).sub("  include Authentication\n", ""))
  error = assert_raises(Cybertrain::CLI::InvalidArgument) { generate("apart") }
  assert_includes error, "has no `include Authentication` line"
  refute File.exist?("apart/app/models/agent_token.rb")
end

test "an application on MySQL gets the same files" do
  authenticated_app("fleet", false, false, "mysql")
  assert_equal [], generate("fleet").blocked
  before = tree_text("fleet")
  Cybertrain::CLI::Authentication.generate_with_result("fleet", false, false, true)
  assert before == tree_text("fleet")
end

test "every text of the page is in the en and ja dictionaries" do
  view = read("signup/app/views/agent_tokens/index.html.erb")
  names = Array.new(0) { "" }
  view.split("t(\".").each_with_index { |part, i| names << "agent_tokens.index.#{part[0, part.index("\"").to_i]}" if i > 0 }
  assert_equal 19, names.size
  names.concat(["agent_tokens.create.rate_limited", "agent_tokens.create.wrong_password", "agent_tokens.destroy.revoked",
                "accounts.edit.agent_tokens", "activerecord.attributes.agent_token.name"])
  names.each do |key|
    ["en", "ja"].each { |locale| refute(Cybertrain::BundledLocales.lookup("#{locale}.#{key}").nil?, "#{locale}.#{key}") }
  end
end

Cybertrain::Test.run!
