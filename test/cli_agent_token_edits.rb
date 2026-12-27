require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require "cybertrain/locales/bundled"
require_relative "support/file_tree"

# The lines with which an application's authentication knows a program's
# token and a new password ends the tokens (CLI::AgentTokenEdits): that
# `generate authentication`, with --force too, keeps them in an application
# that has app/models/agent_token.rb, and where each is put. The package
# cybertrain-agent writes them with `generate agent_tokens`, and its tests
# hold that generator; none of its files is needed here.
AGENT_EDITS_TMP = Dir.mktmpdir("cybertrain-cli-agent-token-edits")
Dir.chdir(AGENT_EDITS_TMP)

at_exit do
  Dir.chdir("/")
  FileTree.remove(AGENT_EDITS_TMP)
end

ENV["CYBERTRAIN_TIMESTAMP"] = "20261225120000"

AGENT_EDITS_CONCERN = Cybertrain::CLI::AgentTokenEdits::CONCERN
AGENT_EDITS_USER = Cybertrain::CLI::AgentTokenEdits::USER_MODEL
AGENT_EDITS_VIEW = Cybertrain::CLI::AgentTokenEdits::ACCOUNT_VIEW

def read(path)
  File.read(path)
end

# An application with authentication in one of its modes, and nothing of the
# tokens.
def authenticated_app(name, invite_only, confirmable, database = "sqlite")
  Cybertrain::CLI::NewApp.create(name, "{ path = \"../cybertrain\" }", database)
  Cybertrain::CLI::Authentication.generate(name, invite_only, confirmable)
  nil
end

# What `generate agent_tokens` leaves that matters here: the tokens' model,
# and the lines in the authentication's files.
def add_tokens(name)
  File.write("#{name}/#{Cybertrain::CLI::AgentTokenEdits::TOKEN_MODEL}", "class AgentToken < ApplicationRecord\nend\n")
  Cybertrain::CLI::AgentTokenEdits::EDITED_FILES.each do |path|
    before = read("#{name}/#{path}")
    edited = Cybertrain::CLI::AgentTokenEdits.edit(path, before)
    refute edited.empty?, path
    refute edited == before, path
    File.write("#{name}/#{path}", edited)
  end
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

test "generate authentication, with --force too, keeps every line in any mode" do
  [["signup", false, false], ["invite", true, false], ["confirm", false, true], ["both", true, true]].each do |mode|
    name = mode[0].to_s
    invite_only = mode[1] == true
    confirmable = mode[2] == true
    authenticated_app(name, invite_only, confirmable)
    add_tokens(name)
    before = tree_text(name)
    [false, true].each do |force|
      auth = Cybertrain::CLI::Authentication.generate_with_result(name, invite_only, confirmable, force)
      assert_equal [], auth.created
      assert_equal [], auth.manual
      assert_equal [], auth.forced
      assert before == tree_text(name), "#{name}, force #{force}"
    end
  end
end

test "the command keeps them: generate authentication --force, without the package" do
  before = tree_text("signup")
  Dir.chdir("signup")
  status = Cybertrain::CLI.run(["generate", "authentication", "--force"])
  Dir.chdir("..")
  assert_equal 0, status
  assert before == tree_text("signup")
end

test "--force puts an edited file back with the lines" do
  Cybertrain::CLI::AgentTokenEdits::EDITED_FILES.each do |path|
    whole = read("signup/#{path}")
    File.write("signup/#{path}", "# edited\n#{whole}")
    Cybertrain::CLI::Authentication.generate_with_result("signup", false, false, true)
    assert_equal whole, read("signup/#{path}")
  end
end

test "a new password ends the tokens, and a program's request has its user" do
  user = read("signup/#{AGENT_EDITS_USER}")
  assert_includes user, "\n  before_update { |user| user.revoke_agent_tokens_on_new_password }\n"
  assert_includes user, "\n  after_rollback { |user| nil }\n\n  MIN_PASSWORD_LENGTH = 8\n"
  assert user.end_with?("    AgentToken.where(user_id: id).delete_all if replaced == 1\n    nil\n  end\nend\n")
  concern = read("signup/#{AGENT_EDITS_CONCERN}")
  assert_includes concern, "    @current_session = nil\n    @current_user = nil\n    return resume_agent if agent_request?\n    id = session[:session_id].to_s\n"
  assert_includes concern, "  def resume_agent\n    user = User.find_by(id: agent_user_id)\n    if user.nil?\n      head :forbidden\n    else\n" \
                           "      @current_user = user\n    end\n    nil\n  end\n\n  # Sends a visitor to the sign-in page"
  assert_includes read("confirm/#{AGENT_EDITS_CONCERN}"), "    if user.nil? || !user.confirmed?\n      head :forbidden\n"
  assert_includes read("signup/#{AGENT_EDITS_VIEW}"),
                  "<p><%= link_to t(\".agent_tokens\"), account_agent_tokens_path %></p>\n\n<h2><%= t(\".delete_title\") %></h2>\n"
end

test "an application without the tokens' model gets none of them" do
  authenticated_app("bare", false, false)
  Cybertrain::CLI::Authentication.generate_with_result("bare", false, false, true)
  Cybertrain::CLI::AgentTokenEdits::EDITED_FILES.each do |path|
    text = read("bare/#{path}").downcase
    refute text.include?("agent_token") || text.include?("agent token"), path
  end
end

test "an application on MySQL keeps them too" do
  authenticated_app("fleet", false, false, "mysql")
  add_tokens("fleet")
  before = tree_text("fleet")
  auth = Cybertrain::CLI::Authentication.generate_with_result("fleet", false, false, true)
  assert_equal [], auth.forced
  assert before == tree_text("fleet")
end

test "an edited concern gets the hook after the lines that reset it" do
  source = read("bare/#{AGENT_EDITS_CONCERN}")
  mine = source.sub("    @current_user = nil\n", "    @current_user = nil\n    @current_team = nil\n")
  assert_includes Cybertrain::CLI::AgentTokenEdits.edit(AGENT_EDITS_CONCERN, mine),
                  "    @current_team = nil\n    return resume_agent if agent_request?\n    id = "
  # Without them there is no place for it.
  gone = source.sub("    @current_user = nil\n", "    forget_user\n")
  assert_equal "", Cybertrain::CLI::AgentTokenEdits.edit(AGENT_EDITS_CONCERN, gone)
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
  edited = edits.edit(AGENT_EDITS_CONCERN, mine)
  assert edited.start_with?(other)
  assert_includes edited, "    @current_session = nil\n    @current_user = nil\n    return resume_agent if agent_request?\n    id = session[:session_id].to_s\n"
  assert_equal 2, edited.split("  def resume_agent\n").size - 1
  assert_equal edited, edits.edit(AGENT_EDITS_CONCERN, edited)

  model = "class User\n  validates :name\nend\n"
  # The same text in another class, and in a comment of this one.
  before = edits.edit(AGENT_EDITS_USER, model).sub("class User\n", "class UserImport\n") + "\n"
  hooked = edits.edit(AGENT_EDITS_USER, before + model)
  assert_equal before + edits.edit(AGENT_EDITS_USER, model), hooked
  commented = "class User\n  # before_update { |user| user.revoke_agent_tokens_on_new_password }\nend\n"
  assert_includes edits.edit(AGENT_EDITS_USER, commented), "\n  before_update { |user| user.revoke_agent_tokens_on_new_password }\n"
  assert_includes edits.edit(AGENT_EDITS_USER, "class User < Cybertrain::Model\nend\n"), "\n  def revoke_agent_tokens_on_new_password\n"
  assert_equal "", edits.edit(AGENT_EDITS_USER, "module Shop\n  class User\n  end\nend\n")
end

test "the texts of the tokens' page are in the en and ja dictionaries" do
  names = ["back", "days", "days_30", "days_90", "days_365", "expired", "expires_at", "intro", "last_used_at", "model",
           "name_hint", "never", "new", "none", "revoke", "shown_once", "submit", "title", "token"].map { |name| "agent_tokens.index.#{name}" }
  names.concat(["agent_tokens.create.rate_limited", "agent_tokens.create.wrong_password", "agent_tokens.destroy.revoked",
                "accounts.edit.agent_tokens", "activerecord.attributes.agent_token.name"])
  names.each do |key|
    ["en", "ja"].each { |locale| refute(Cybertrain::BundledLocales.lookup("#{locale}.#{key}").nil?, "#{locale}.#{key}") }
  end
end

Cybertrain::Test.run!
