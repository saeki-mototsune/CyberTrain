require_relative "support/check_app"

# The rules of `cybertrain check` about lines written for what
# request.format and the session answered before D266
# (cybertrain/check/rules/old_answers.rb): each is found, and what is right
# for the format object and for a typed session value is not.

CheckApp.leave_out "template-unassigned-ivar", "callback-unknown-action", "gen-refused"

ARTICLES = "app/controllers/articles_controller.rb"

# ArticlesController with these lines in an action, and the methods below.
def lines_in(lines, methods = "")
  body = "  def edit\n#{lines.gsub(/^(?=.)/, "    ")}\n"
  CheckApp.of("blog", ARTICLES => ["  def edit\n", "#{methods.gsub(/^(?=.)/, "  ")}\n#{body}"])
end

def found_in(lines, methods = "")
  lines_in(lines, methods).report.findings.map { |found| "#{found.rule}: #{found.message} | #{found.fixes.map(&:description).join}" }
end

def rules_in(lines, methods = "") = lines_in(lines, methods).report.findings.map(&:rule)

test "request.format through a local variable, used as the Symbol it was" do
  assert_equal ["request-format-symbol: kind is request.format, an object now: no `when :json` matches it | write case kind.to_sym"],
               found_in("kind = request.format\ncase kind\nwhen :json then head :ok\nend")
  assert_equal ["request-format-symbol: no Symbol on the left equals request.format, an object now | write kind == :json"],
               found_in("kind = request.format\nhead :ok if :json == kind")
  assert_equal ["request-format-symbol: kind.to_s is the MIME type now, \"application/json\" | write kind == :json"],
               found_in("kind = request.format\nhead :ok if kind.to_s == \"json\"")
  assert_equal ["request-format-symbol: kind is an object now, which no Symbol of the list equals | write kind.to_sym"],
               found_in("kind = request.format\nhead :ok if %i[json xml].include?(kind)")
  # A constant of another file.
  app = lines_in("head :ok if Formats::KNOWN.nil? || KNOWN_FORMATS.include?(request.format)")
        .change("app/models/formats.rb", "KNOWN_FORMATS = %i[json xml].freeze\nmodule Formats\n  KNOWN = [].freeze\nend\n")
  assert_equal ["request.format is an object now, which no Symbol of KNOWN_FORMATS equals"], app.report.findings.map(&:message)
  ["x = LABELS[kind]", "x = LABELS.fetch(kind, 1)", "x = { json: 1 }[kind]"].each do |line|
    assert_equal [line, ["request-format-symbol"]],
                 [line, rules_in("kind = request.format\n#{line}\nhead x", "LABELS = { json: 1 }.freeze")]
  end
end

test "request.format in a String" do
  assert_equal ["request-format-symbol: \#{request.format} is the MIME type now, \"application/json\", not \"json\" | " \
                "write \#{request.format.to_sym}, or \#{request.format.to_s} for the MIME type"],
               found_in("send_data \"x\", filename: \"export-\#{request.format}\"")
  assert_equal ["request-format-symbol"], rules_in("kind = request.format\n@name = \"export-\#{kind}\"")
  ["head :ok if \"\#{request.format}\" == \"json\"", "render \"show_\#{request.format}\"",
   "render plain: \"\#{request.format}\", content_type: \"text/plain\"",
   "Rails.cache.fetch(\"k\") { \"\#{request.format}\" }\nhead :ok"].each do |line|
    assert_equal [line, ["request-format-symbol"]], [line, rules_in(line)]
  end
end

test "silent: request.format as the object it is" do
  [
    "kind = request.format\nhead :ok if kind == :json || kind.json?",
    "kind = request.format\ncase kind.to_sym\nwhen :json then head :ok\nend",
    "kind = request.format\ncase kind\nwhen \"application/json\" then head :ok\nend",
    "kind = request.format\nhead :ok if [\"application/json\"].include?(kind)",
    "kind = request.format\nhead :ok if kind.to_s == \"application/json\"",
    "kind = request.format.to_sym\nhead :ok if :json == kind",
    "kind = :json\nkind = request.format if params[:x]\nhead :ok if :json == kind",
    "@name = \"export-\#{request.format.to_sym}\"",
    "@name = \"export-\#{request.format.to_s}\"",
    "logger.info(\"answers \#{request.format}\")", "Cybertrain.logger.info { \"f \#{request.format}\" }",
    # Where a MIME type is what is meant, or a person reads it.
    "render plain: \"a\", content_type: \"\#{request.format}; charset=utf-8\"", "send_data \"x\", type: \"\#{request.format}\"",
    "response.headers[\"X-A\"] = \"\#{request.format}\"", "response.header(\"X-A\", \"\#{request.format}\")",
    "headers[\"X-A\"] = \"\#{request.format}; q=1\"", "response.content_type = \"\#{request.format}\"",
    "raise ArgumentError, \"bad \#{request.format}\"", "raise ArgumentError.new(\"bad \#{request.format}\")",
    "kind = request.format\nraise \"bad \#{kind}\"",
    "head :ok if \"\#{request.format}\" == \"application/json\"", "head :ok if \"text/html\" != \"\#{request.format}\"",
    "head :ok if [\"text/html\"].include?(\"\#{request.format}\")",
    "case \"\#{request.format}\"\nwhen \"text/html\" then head :ok\nend",
    "head :ok if \"\#{request.format}\".start_with?(\"text/\")", "head :ok if \"\#{request.format}\".match?(%r{application/})",
    "head :ok if \"\#{request.format}\".end_with?(\"json\") || \"\#{request.format}\" =~ /json/",
    "Rails.cache.fetch(\"k/\#{request.format}\") { 1 }\nhead :ok", "Cybertrain::Cache.fetch([\"k\", \"\#{request.format}\"]) { 1 }\nhead :ok",
    "kind = request.format\nRails.cache.write(\"k/\#{kind}\", 1)\nhead :ok",
    "fresh_when(etag: \"a-\#{request.format}\")", "head :ok if stale?(etag: [@article, \"\#{request.format}\"])",
    "response.etag = \"a-\#{request.format}\"\nhead :ok",
    "head :ok if request.formats.include?(request.format)",
    "kind = params[:format]\nhead :ok if %w[json].include?(kind)"
  ].each { |lines| assert_equal [lines, []], [lines, rules_in(lines)] }
end

STORE = "def store\n  session[:admin] = @article.title.empty?\n  session[:n] = 1\n  session[:user_id] = @article.id\n  " \
        "session[:step] = params[:step]\n  session[:state] = SecureRandom.hex(16)\n  session[:seen] = \"true\"\nend\n"

test "a session value compared with the text it was" do
  assert_equal ["session-value-text: session[:admin] keeps the type it was stored with now, and true is not \"true\" | write " \
                "session[:admin] == true, or .to_s after it where an old session still holds the text"],
               found_in("head :ok if session[:admin] == \"true\"", STORE)
  assert_equal ["session-value-text: session[:user_id] keeps the type it was stored with now, and this is text, as every " \
                "parameter is | write session[:user_id].to_s == params[:id]"],
               found_in("head :ok if session[:user_id] == params[:id]", STORE)
  [
    "head :ok if session[:admin] != \"false\"", "head :ok if \"1\" == session[:n]", "head :ok if session.fetch(:n, \"\") == \"0\"",
    "head :ok if params[:id] == session[\"user_id\"]", "on = session[:admin]\nhead :ok if on == \"true\"",
    "head :ok if session[:nowhere] == \"true\""
  ].each { |lines| assert_equal [lines, ["session-value-text"]], [lines, rules_in(lines, STORE)] }
end

test "a session value looked up among texts, or matched by when" do
  assert_equal ["session-value-text: session[:admin] keeps the type it was stored with now, and true is not \"true\" | write " \
                "session[:admin].to_s where the texts are compared"],
               found_in("head :ok if [\"true\", \"1\"].include?(session[:admin])", STORE)
  [
    "head :ok if %w[1 2].include?(session[:n])", "head :ok if [\"true\", \"1\"].include?(session.fetch(:admin, nil))",
    "on = session[:admin]\nhead :ok if [\"true\"].include?(on)", "case session[:admin]\nwhen \"true\" then head :ok\nend",
    "on = session[:nowhere]\ncase on\nwhen \"yes\", \"true\" then head :ok\nend", "case session[:n]\nwhen \"1\" then head :ok\nend"
  ].each { |lines| assert_equal [lines, ["session-value-text"]], [lines, rules_in(lines, STORE)] }
  [
    "head :ok if [\"true\", \"1\"].include?(session[:seen])", "head :ok if [\"true\"].include?(session[:admin].to_s)",
    "head :ok if [true, \"true\"].include?(session[:admin])", "head :ok if %w[a b].include?(session[:admin])",
    "head :ok if [\"1\", 1].include?(session[:n])", "case session[:admin]\nwhen true, \"true\" then head :ok\nend",
    "case session[:admin]\nwhen true then head :ok\nwhen \"true\" then head :ok\nend",
    "case session[:admin].to_s\nwhen \"true\" then head :ok\nend", "case session[:seen]\nwhen \"true\" then head :ok\nend",
    "case session[:step]\nwhen \"2\" then head :ok\nend", "case session[:admin]\nwhen \"yes\" then head :ok\nend",
    "case session[:n]\nwhen Integer, \"1\" then head :ok\nend", "case params[:admin]\nwhen \"true\" then head :ok\nend"
  ].each { |lines| assert_equal [lines, []], [lines, rules_in(lines, STORE)] }
end

test "silent: a session value that is text, or compared as what it is" do
  [
    "head :ok if session[:admin] == true", "head :ok if session[:admin].to_s == \"true\"", "head :ok if session[:n] == 1",
    "head :ok if session[:user_id].to_s == params[:id]", "head :ok if session[:user_id] == params[:id].to_i",
    "head :ok if session[:state] == params[:state]", "head :ok if session[:nowhere] == params[:state]",
    "head :ok if session[:step] == \"2\"", "head :ok if session[:seen] == \"true\"", "head :ok if session[:admin] == \"yes\"",
    "session = { admin: \"true\" }\nhead :ok if session[:admin] == \"true\"", "head :ok if @article.title == \"true\""
  ].each { |lines| assert_equal [lines, []], [lines, rules_in(lines, STORE)] }
  # An `id` of what is no record of the application, for all the check knows.
  ["checkout = Checkout.new\n  session[:checkout] = checkout.id", "session[:checkout] = params[:x].checkout.id",
   "checkout = Article.first\n  checkout = guest if checkout.nil?\n  session[:checkout] = checkout.id"].each do |store|
    assert_equal [store, []], [store, rules_in("head :ok if session[:checkout] == params[:checkout]", "def store\n  #{store}\nend\n")]
  end
end

test "an id is a number where the variable surely holds a record" do
  ["article = Article.create(title: \"a\")\n  session[:a] = article.id", "session[:a] = Article.find(1).id"].each do |store|
    assert_equal [store, ["session-value-text"]],
                 [store, rules_in("head :ok if session[:a] == params[:a]", "def store\n  #{store}\nend\n")]
  end
end

test "truncate_bytes without an omission, which was none" do
  assert_equal ["truncate-bytes-omission: a text that is cut ends with \"…\" now, 3 of the bytes, as in Rails | write " \
                "omission: \"…\", or omission: \"\" for a cut without a mark"],
               found_in("head :ok if @article.title.truncate_bytes(20) == \"\"")
  ["@article.title.truncate_bytes(20, omission: \"\")", "@article.title.truncate(20)", "truncate_bytes(20)"].each do |line|
    assert_equal [line, []], [line, rules_in("head :ok if #{line} == \"\"") - ["model-undefined-method"]]
  end
  assert_equal [], rules_in("head :ok if @article.title.truncate_bytes(20) == \"\"", "def truncate_bytes(n) = n")
end

Cybertrain::Test.run!
