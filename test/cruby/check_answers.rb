require_relative "support/check_app"

# The rules of `cybertrain check` about what an action answers with
# (cybertrain/check/rules/answers.rb): the lines that raise are found, an
# error only where they surely do, and right code is left alone.

CheckApp.leave_out "template-unassigned-ivar", "callback-unknown-action", "gen-refused", "template-missing-partial"

ARTICLES = "app/controllers/articles_controller.rb"

# ArticlesController with these lines in an action, and the methods below.
def lines_in(lines, methods = "", files = {})
  body = "  def edit\n#{lines.gsub(/^(?=.)/, "    ")}\n"
  CheckApp.of("blog", { ARTICLES => ["  def edit\n", "#{methods.gsub(/^(?=.)/, "  ")}\n#{body}"] }.merge(files))
end

def said(app) = app.report.findings.map { |found| "#{found.severity} #{found.rule}: #{found.message}" }
def found_in(lines, methods = "", files = {}) = said(lines_in(lines, methods, files))

# What two answers in a row are found to be.
def twice(second, first, line) = "answered-twice: #{second}: #{first} has answered already (line #{line})"

test "the options of render that raise" do
  assert_equal ["error render-refused-option: render inline: raises: it is not supported"], found_in("render inline: \"<%= 1 %>\"")
  assert_equal ["error render-refused-option: render file: raises: it is not supported"],
               found_in("render file: \"public/404.html\", layout: false, status: :not_found")
  %w[variants callback nothing].each do |name|
    assert_equal [name, 1], [name, found_in("render :show, #{name}: @article.title").size]
  end
  assert_equal ["error render-refused-option: render_to_string inline: raises: it is not supported"],
               found_in("@text = render_to_string(inline: \"x\")")
end

test "silent: a render of the application's own, and the options there are" do
  [
    "render plain: \"a\", status: :ok", "render :show, formats: :html, layout: false", "render json: { file: 1, inline: 2 }",
    "render partial: \"form\", locals: { article: @article }, status: :ok", "@pdf.render(file: \"a\")", "render(**answer)"
  ].each { |lines| assert_equal [lines, []], [lines, found_in(lines, "def answer = { plain: \"a\" }")] }
  assert_equal [], found_in("render file: \"a\"", "def render(file: \"\") = head(:ok)")
  shared = "module Painted\n  def render(file: \"\") = head(:ok)\nend\n"
  assert_equal [], found_in("render file: \"a\"", "include Painted", "app/controllers/concerns/painted.rb" => shared)
  # A class elsewhere with a method of the name says nothing.
  assert_equal 1, found_in("render file: \"a\"", "", "app/models/card.rb" => "class Card\n  def render = 1\nend\n").size
end

test "a redirect to an address of another host" do
  message = "warning redirect-other-host: redirect_to raises for example.com unless the request came to that host"
  ["\"https://example.com/a\"", "\"https://Example.com\"", "\"http://example.com:8080/\#{@article.id}\"", "\"//example.com/a\"",
   "\"https://example.com?a=1\", status: :see_other", "\"https://example.com\", allow_other_host: false"].each do |given|
    assert_equal [given, [message]], [given, found_in("redirect_to #{given}")]
  end
end

test "a redirect to what is no address surely raises" do
  ["\"articles\"", "\"articles/\#{@article.id}\"", "\"example.com\"", "\"articles\", allow_other_host: true"].each do |given|
    found = found_in("redirect_to #{given}")
    assert_equal [given, 1, "error"], [given, found.size, found.first.to_s[/\A\w+/]]
  end
  assert_equal ["error redirect-other-host: redirect_to raises for mailto: without allow_other_host: true"],
               found_in("redirect_to \"mailto:a@example.com\"")
end

test "silent: a redirect inside the site, one that says it leaves, and one not to be read" do
  [
    "\"/articles\"", "\"/articles/\#{@article.id}\"", "\"?page=2\"", "\"\"", "articles_path", "@article", "@article.title",
    "\"https://example.com\", allow_other_host: true", "\"https://example.com\", allow_other_host: @open",
    "\"https://example.com\", **answer", "\"https://example.com\", answer", "\"mailto:a@example.com\", allow_other_host: true",
    "\"\#{@article.title}/a\"", "\"https://\#{@article.title}/a\"", "\"https://example.co\#{@article.title}\"",
    "\"example\#{@article.title}\"", "\"https://example.com:\#{@article.id}/\""
  ].each { |given| assert_equal [given, []], [given, found_in("redirect_to #{given}", "def answer = { status: 303 }")] }
end

test "silent: a host that config/ names" do
  config = { "config/hosts.rb" => "Cybertrain.url_root = \"https://example.com\"\n" }
  assert_equal [], found_in("redirect_to \"https://example.com/a\"", "", config)
  assert_equal 1, found_in("redirect_to \"https://example.org/a\"", "", config).size
end

test "a second answer after the first surely raises" do
  app = lines_in("render :show\nredirect_to articles_path")
  line = app.text(ARTICLES).lines.index { |text| text.strip == "render :show" } + 1
  assert_equal ["error #{twice("redirect_to raises", "render", line)}"], said(app)
  # What is always run between them, in every branch and block.
  ["render :show\nflash[:notice] = \"a\"\n@a = session[:b]\nhead :ok",
   "if @article\n  redirect_to articles_path\nend\nrender :show",
   "redirect_to articles_path if @article\nrender :show",
   "redirect_to articles_path unless @article\nrender :show",
   "if @article\n  @a = 1\nelsif @a\n  head :gone\nend\nrender :show",
   "if @article\n  if @a\n    head :gone\n  end\nend\nrender :show",
   "case params[:a]\nwhen \"b\" then head :gone\nelse @a = 1\nend\nhead :ok",
   "respond_to do |format|\n  format.html { render :show }\nend\nhead :ok",
   "respond_to do |format|\n  format.html do\n    render :show\n    head :ok\n  end\nend",
   "begin\n  send_data \"a\"\n  head :ok\nrescue ArgumentError\n  head :gone\nend"].each do |lines|
    found = found_in(lines)
    assert_equal [lines, 1, "error"], [lines, found.size, found.first.to_s[/\A\w+/]]
  end
  assert_equal 1, found_in("head :ok", "before_action do\n  head :gone\n  head :ok\nend").size
end

test "a second answer that may not be reached: a warning" do
  ["render :show\n@article.touch\nhead :ok", "redirect_to(articles_path) if stop!\nstop!\nrender :show",
   "render :show\n@articles.each { |a| a.touch }\nhead :ok"].each do |lines|
    found = found_in(lines, "def stop! = @article.nil?")
    assert_equal [lines, 1, "warning"], [lines, found.size, found.first.to_s[/\A\w+/]]
  end
end

test "silent: one answer, whatever the way" do
  [
    "return render(:show) if @article\nhead :ok", "render(:show) && return\nhead :ok",
    "redirect_to(articles_path) and return if @article\nrender :show",
    "if @article\n  redirect_to articles_path\n  return\nend\nrender :show",
    "if @article\n  redirect_to articles_path\nelse\n  render :show\nend",
    "redirect_to articles_path if @article\nrender :show unless performed?",
    "redirect_to articles_path if @article\nreturn if performed?\nrender :show",
    "redirect_to articles_path if @article\nrender :show unless @article",
    "render :show\nself.response_body = nil\nhead :ok", "render :show\nreturn\nhead :ok",
    "render :show\nraise \"no\"\nhead :ok", "@text = render_to_string(:show)\nrender plain: @text",
    "case params[:a]\nwhen \"b\" then head :gone\nelse head :ok\nend",
    "respond_to do |format|\n  format.html { render :show }\n  format.json { head :ok }\nend",
    "respond_to do |format|\n  format.html { return render :show }\n  format.json { @a = 1 }\nend\nhead :ok",
    "@articles.each do |a|\n  render plain: a.title\n  break\nend\nhead :ok", "@other.draw do\n  head 200\n  head 201\nend\nhead :ok",
    "@page.render(1)\n@page.render(2)", "begin\n  head :ok\nrescue ArgumentError\n  head :gone\nend",
    "@article.touch ? head(:ok) : head(:gone)"
  ].each { |lines| assert_equal [lines, []], [lines, found_in(lines)] }
  assert_equal [], found_in("head\nhead", "def head = @article")
end

test "as_json(only: []) writes every column" do
  message = "warning json-empty-only: as_json(only: []) writes every column, not none"
  assert_equal [message], found_in("render json: { a: @article.as_json(only: [], methods: [:x]) }")
  assert_equal 1, found_in("@a = @article.to_json(only: [])\nhead :ok").size
  ["render json: @article, only: [], methods: [:title]", "render json: @article.as_json(only: [:id])",
   "render json: { a: 1 }.as_json(only: [])", "render json: @article.as_json(only: @names)",
   "render json: @article.as_json(except: [])"].each do |lines|
    assert_equal [lines, []], [lines, found_in(lines)]
  end
end

test "return unless a method that ends in an answer" do
  message = "warning answer-is-true: admin answers true once it has rendered or redirected, so the action goes on"
  admin = "def admin\n  return true if @article\n\n  redirect_to articles_path\nend"
  ["return unless admin\nrender :show", "return if !admin\nrender :show", "return if not admin\nrender :show",
   "admin or return\nrender :show", "admin || return\nrender :show", "unless admin\n  return\nend\nrender :show",
   "return unless self.admin\nrender :show", "return nil unless (admin)\nrender :show"].each do |lines|
    assert_equal [lines, [message]], [lines, found_in(lines, admin)]
  end
  ["def admin\n  return redirect_to(articles_path) unless @article\n\n  true\nend",
   "def admin = @article ? true : head(:forbidden)",
   "def admin\n  if @article\n    true\n  else\n    render plain: \"no\", status: :forbidden\n  end\nend",
   "def admin\n  case @article\n  when nil then head :forbidden\n  else true\n  end\nend",
   "def admin\n  unless @article\n    head :forbidden\n  else\n    true\n  end\nend",
   "def admin\n  if @article\n    head :ok\n  else\n    head :gone\n  end\nrescue KeyError\n  head :forbidden\nend"].each do |method|
    assert_equal [method, [message]], [method, found_in("return unless admin\nrender :show", method)]
  end
end

test "silent: a guard that says itself what it answers, and lines that mean what it answers now" do
  admin = "def admin\n  return true if @article\n\n  redirect_to articles_path\nend"
  ["return if admin\nrender :show", "admin and return\nrender :show", "admin\nreturn if performed?\nrender :show",
   "render :show unless admin", "return unless @page.admin\nrender :show",
   "unless admin\n  render :show\nend"].each { |lines| assert_equal [lines, []], [lines, found_in(lines, admin)] }
  ["def admin\n  return true if @article\n\n  redirect_to articles_path\n  false\nend",
   "def admin\n  redirect_to(articles_path) && return unless @article\n\n  true\nend",
   "def admin\n  head :forbidden unless @article\n  !performed?\nend",
   "def admin\n  @articles.each { |a| return head(:gone) if a }\n  true\nend",
   "def admin = !@article.nil?",
   # One way out says false or nil, or what is not known.
   "def admin\n  return false unless @article\n\n  render plain: \"cached\"\nend",
   "def admin\n  return if @article\n\n  redirect_to articles_path\nend",
   "def admin\n  return @article if @article\n\n  redirect_to articles_path\nend",
   "def admin\n  redirect_to articles_path unless @article\nend",
   "def admin\n  case @article\n  when nil then head :forbidden\n  end\nend",
   "def admin\n  [1].each { return nil }\n  head :forbidden\nend",
   "def admin\n  head :forbidden\nrescue KeyError\n  false\nend",
   "def admin\n  return true\nend"].each do |method|
    assert_equal [method, []], [method, found_in("return unless admin\nrender :show", method)]
  end
  # Another definition of the name may be the one that runs.
  other = { "app/controllers/concerns/guarded.rb" => "module Guarded\n  def admin = false\nend\n" }
  assert_equal [], found_in("return unless admin\nrender :show", admin, other)
  # So may one that nothing here shows.
  assert_equal [], found_in("return unless admin\nrender :show", "include Gated\n#{admin}")
  assert_equal [], found_in("return unless admin\nrender :show", "%w[admin].each { |name| define_method(name) { false } }\n#{admin}")
  # A definition in a class that is no controller is not the controller's.
  card = { "lib/card.rb" => "class Card\n#{admin}\nend\n" }
  assert_equal [], found_in("return unless admin\nrender :show", "", card).grep(/answer-is-true/)
  card = { "app/models/card.rb" => "class Card\n  def admin = false\nend\n" }
  assert_equal 1, found_in("return unless admin\nrender :show", admin, card).size
  assert_equal [], found_in("return unless admin\nrender :show", "def head(_status) = false\ndef admin = head(:gone)")
end

test "a disable comment, and what each finding says to write" do
  assert_equal [], found_in("# cybertrain:disable redirect-other-host -- the shop's own second name\nredirect_to \"https://example.com\"")
  { "render inline: \"x\"" => "put the template in a file under app/views and name it",
    "redirect_to \"articles\"" => "start the path with /, or use the path helper",
    "render :show\nhead :ok" => "end the action there: render ... and return, or a return on its own line" }.each do |lines, hint|
    assert_equal [lines, hint], [lines, lines_in(lines).report.findings.first.fixes.first.description]
  end
end

Cybertrain::Test.run!
