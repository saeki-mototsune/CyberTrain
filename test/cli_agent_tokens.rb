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
USER_MODEL = "app/models/user.rb"
ACCOUNTS = "app/controllers/accounts_controller.rb"
PASSWORDS = "app/controllers/passwords_controller.rb"
USER_TASKS = "lib/tasks/user.rake"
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
      get "/account/agent_tokens", to: "agent_tokens#index", as: "account_agent_tokens"
      post "/account/agent_tokens", to: "agent_tokens#create"
      delete "/account/agent_tokens/:id", to: "agent_tokens#destroy", as: "account_agent_token"
      resource :session, only: [:new, :create, :destroy]
      resources :passwords, param: :token, only: [:new, :create, :edit, :update]
      resource :account, only: [:edit, :update, :destroy]
      get "/sign_up", to: "registrations#new", as: "sign_up"
      post "/sign_up", to: "registrations#create"
      jobs_page "/admin/jobs", before_action: :require_admin, skip_before_action: :require_authentication
    end
  RUBY
  ["bin/shop.rb", "bin/db.rb"].each { |f| assert_includes read("shop/#{f}"), "\nrequire \"cybertrain/agent\" " }
end

test "it adds its lines to the authentication's files" do
  concern = read("shop/#{CONCERN}")
  assert_includes concern, "    @current_session = nil\n    @current_user = nil\n    return resume_agent if agent_request?\n    id = session[:session_id].to_s\n"
  assert_includes concern, "    @current_user = user\n    nil\n  end\n\n  # A program's request with a user's token"
  assert_includes concern, "  def resume_agent\n    user = User.find_by(id: agent_user_id)\n    if user.nil?\n      head :forbidden\n    else\n" \
                           "      @current_user = user\n    end\n    nil\n  end\n\n  # Sends a visitor to the sign-in page"
  user = read("shop/#{USER_MODEL}")
  assert_includes user, "\n  before_update { |user| user.revoke_agent_tokens_on_new_password }\n"
  assert_includes user, "\n  after_rollback { |user| nil }\n\n  MIN_PASSWORD_LENGTH = 8\n"
  assert user.end_with?("    AgentToken.where(user_id: id).delete_all if replaced == 1\n    nil\n  end\nend\n")
  assert_includes read("shop/#{ACCOUNT_VIEW}"), "<p><%= link_to t(\".agent_tokens\"), account_agent_tokens_path %></p>\n\n<h2><%= t(\".delete_title\") %></h2>\n"
end

test "the token rows are deleted by the user's hook alone, and the comments say what ends" do
  [ACCOUNTS, PASSWORDS, USER_TASKS].each { |f| assert(read("shop/#{f}").index("AgentToken").nil?, f) }
  assert_includes read("shop/#{ACCOUNTS}"), "  # A new password ends every other session and every agent token of the user\n"
  assert_includes read("shop/#{PASSWORDS}"), "  # password. The user's agent tokens end too (app/models/user.rb).\n"
  assert_includes read("shop/#{USER_TASKS}"), "ends their agent tokens"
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

test "the concern's comment is no wider than the file's" do
  ["signup", "confirm"].each do |name|
    concern = read("#{name}/#{CONCERN}")
    start = concern.index("  # A program's request with a user's token").to_i
    comment = concern[start, concern.index("  def resume_agent\n").to_i - start].to_s
    comment.each_line { |line| assert(line.size <= 81, line) }
  end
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
  concern = read("gone/#{CONCERN}").sub("    @current_user = nil\n", "    forget_user\n")
  model = read("gone/#{USER_MODEL}").sub("class User\n", "class Person\n")
  File.write("gone/#{CONCERN}", concern)
  File.write("gone/#{USER_MODEL}", model)
  outcome = generate("gone")
  assert_equal [USER_MODEL, CONCERN], outcome.blocked
  assert_equal concern, read("gone/#{CONCERN}")
  assert_equal model, read("gone/#{USER_MODEL}")
  assert_equal 2, outcome.files.manual.size
  assert outcome.files.manual[0].start_with?("manual  #{USER_MODEL}: the place for these lines is gone")
  assert_includes outcome.files.manual[0], "\n+  before_update { |user| user.revoke_agent_tokens_on_new_password }\n"
  assert_includes outcome.files.manual[0], "\n+  def revoke_agent_tokens_on_new_password\n"
  assert_includes outcome.files.manual[1], "\n+    return resume_agent if agent_request?\n"
  assert_includes outcome.files.manual[1], "\n+  def resume_agent\n"
  # The rest is written, and the command says it is not finished.
  assert File.exist?("gone/app/models/agent_token.rb")
  assert_equal 1, command_status("gone", ["agent_tokens"])
  # Added by hand, in the method and the class they belong to: done.
  edits = Cybertrain::CLI::AgentTokenEdits
  File.write("gone/#{USER_MODEL}", edits.edit(USER_MODEL, model.sub("class Person\n", "class User\n")))
  File.write("gone/#{CONCERN}", concern.sub("    id = session[:session_id].to_s\n", "    return resume_agent if agent_request? # agents\n    id = session[:session_id].to_s\n"))
  assert_equal [], generate("gone").blocked
  assert_equal 0, command_status("gone", ["agent_tokens"])
end

test "a missing user model or concern blocks; a missing link is only noted" do
  [USER_MODEL, CONCERN].each_with_index do |path, i|
    name = "missing#{i}"
    authenticated_app(name, false, true)
    File.rename("#{name}/#{path}", "#{name}/#{path}.old")
    outcome = generate(name)
    assert_equal [path], outcome.blocked
    assert_equal 1, outcome.files.manual.size
    assert outcome.files.manual[0].start_with?("manual  #{path}: there is no such file")
    assert_includes outcome.files.manual[0], "\n+  "
    refute File.exist?("#{name}/#{path}")
    # The mode is known without the user model.
    assert_includes read("#{name}/app/models/agent_token.rb"), "!user.confirmed?"
    assert_equal 1, command_status(name, ["agent_tokens"])
  end
  authenticated_app("unlinked", false, false)
  File.write("unlinked/#{ACCOUNT_VIEW}", "<h1>Mine</h1>\n")
  assert_equal [], generate("unlinked").blocked
  assert_equal "<h1>Mine</h1>\n", read("unlinked/#{ACCOUNT_VIEW}")
  [ACCOUNT_VIEW, ACCOUNTS, PASSWORDS, USER_TASKS].each { |path| File.delete("unlinked/#{path}") }
  assert_equal 0, command_status("unlinked", ["agent_tokens"])
end

test "lines go into the module, class and method they belong to, wherever else their text is" do
  edits = Cybertrain::CLI::AgentTokenEdits
  source = Cybertrain::CLI::Authentication.authentication_concern("shop", false)
  # Another module with a resume_session and a resume_agent, and another
  # method of the concern with the hook's line.
  other = "module Kiosk\n  def resume_session\n    @current_user = nil\n    nil\n  end\n\n  def resume_agent\n    nil\n  end\nend\n\n"
  method = "  def resume_kiosk\n    return resume_agent if agent_request?\n    nil\n  end\n\n"
  mine = other + source.sub("  # Sends a visitor to the sign-in page", "#{method}  # Sends a visitor to the sign-in page")
  refute mine == other + source
  edited = edits.edit(CONCERN, mine)
  assert edited.start_with?(other)
  assert_includes edited, "    @current_session = nil\n    @current_user = nil\n    return resume_agent if agent_request?\n    id = session[:session_id].to_s\n"
  assert_equal 2, edited.split("  def resume_agent\n").size - 1
  assert_equal edited, edits.edit(CONCERN, edited)

  model = "class User\n  validates :name\nend\n"
  # The same text in another class, and in a comment of this one.
  before = edits.edit(USER_MODEL, model).sub("class User\n", "class UserImport\n") + "\n"
  hooked = edits.edit(USER_MODEL, before + model)
  assert_equal before + edits.edit(USER_MODEL, model), hooked
  commented = "class User\n  # before_update { |user| user.revoke_agent_tokens_on_new_password }\nend\n"
  assert_includes edits.edit(USER_MODEL, commented), "\n  before_update { |user| user.revoke_agent_tokens_on_new_password }\n"
  assert_includes edits.edit(USER_MODEL, "class User < Cybertrain::Model\nend\n"), "\n  def revoke_agent_tokens_on_new_password\n"
  assert_equal "", edits.edit(USER_MODEL, "module Shop\n  class User\n  end\nend\n")
end

test "the routes go right after the draw line, however the account's route is written" do
  authenticated_app("block", false, false)
  routes = read("block/config/routes.rb")
  resource = "  resource :account, only: [:edit, :update, :destroy]\n"
  forms = [
    "  resource :account do |a|\n    a.resource :avatar\n  end # the account\n",
    "  resource :account,\n           only: [:edit, :update] do |a|\n    a.resource :avatar\n  end\n",
    "  resource :account, only: [\n    :edit, :update\n  ]\n",
    "  scope \"/me\", as: \"me\" do |me|\n    me.resource :account, only: [:edit]\n  end\n",
    "  # resource :account and /account/agent_tokens\n"
  ]
  drawn = Cybertrain::CLI::SourceEdit.indent(Cybertrain::CLI::AgentTokens::ROUTES)
  forms.each do |form|
    mine = routes.sub(resource, form)
    File.write("block/config/routes.rb", mine)
    generate("block")
    expected = mine.sub("Cybertrain::Routes.draw do\n", "Cybertrain::Routes.draw do\n#{drawn}")
    assert_equal expected, read("block/config/routes.rb")
    generate("block")
    assert_equal expected, read("block/config/routes.rb")
  end
end

test "a controller's own agent_request? or agent_user_id stops it before writing" do
  authenticated_app("taken", false, false)
  concern = "taken/app/controllers/concerns/support_desk.rb"
  [
    ["def agent_request?", "agent_request?"],
    ["private def agent_user_id = 1", "agent_user_id"],
    ["attr_reader :desk, :agent_user_id", "agent_user_id"],
    ["attr_reader(:agent_user_id)", "agent_user_id"],
    ["attr_reader( :agent_user_id, :desk )", "agent_user_id"],
    ["attr_accessor :agent_user_id # who asked", "agent_user_id"]
  ].each do |form|
    File.write(concern, "module SupportDesk\n  # a desk\n  #{form[0]}\n  end\nend\n")
    before = tree_text("taken")
    error = assert_raises(Cybertrain::CLI::InvalidArgument) { generate("taken") }
    assert_equal "#{concern}:3 defines #{form[1]}, which the framework's controllers have for requests with an access token: " \
                 "rename it, then run this again", error
    assert before == tree_text("taken")
  end
  File.write(concern, "module SupportDesk\n  # def agent_request?\n  attr_reader :desk # not :agent_user_id\n  def agent_user_ids\n    self.agent_user_id = 1\n  end\n\n  def agent_user_id=(id)\n    agent_request?\n  end\nend\n")
  assert_equal [], generate("taken").blocked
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
