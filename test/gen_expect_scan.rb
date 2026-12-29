require "tmpdir"
require "fileutils"
require "cybertrain/test"
require "cybertrain/generator/expect_scan"
require "cybertrain/generator/answer_scan"
require_relative "support/file_tree"

# What gen refuses because it answers something else since D266: a value of
# params.expect used as the Hash it was (Gen::ExpectScan), and a session value
# or request.format read as what it was (Gen::AnswerScan).
ANSWERS_TMP = Dir.mktmpdir("cybertrain-gen-answers")

at_exit { FileTree.remove(ANSWERS_TMP) }

# An app/controllers directory holding the given files.
def answers_dir(files)
  dir = "#{Dir.mktmpdir("app", ANSWERS_TMP)}/app/controllers"
  files.each do |rel, source|
    path = "#{dir}/#{rel}"
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, source)
  end
  dir
end

# What ExpectScan says of one line of a controller, "" when nothing.
def expect_refusal(line)
  Cybertrain::Gen::ExpectScan.check_source("app/controllers/x.rb", "class X\n  def show\n    #{line}\n  end\nend\n",
                                               Cybertrain::Gen::ExpectArgument.new(%w[Post Account]))
  ""
rescue ArgumentError => e
  e.message
end

test "a name asked of the value params.expect answers is refused (D266)" do
  at = "app/controllers/x.rb:3: "
  assert_equal "#{at}expect(:pin) answers the value now: delete [\"pin\"]",
               expect_refusal('Account.find_by(pin_digest: params.expect(:pin)["pin"])')
  assert_equal "#{at}expect(:id) answers the value now: delete [:id]", expect_refusal("Post.find(params.expect(:id)[:id])")
  assert_equal "#{at}expect(\"id\") answers the value now: delete ['id']", expect_refusal("x = params.expect(\"id\")['id'].to_i")
  assert_equal "#{at}expect(ids: []) answers the list now: delete [\"ids\"]", expect_refusal('x = params.expect(ids: [])["ids"]')
  assert_equal "#{at}expect(:a, b: [:c]) answers a list of the values now: " \
               "take its values apart (a, b = params.expect(...)) and delete [\"a\"]",
               expect_refusal('x = params.expect(:a, b: [:c])["a"]')
  assert_equal "#{at}expect(:token) answers the value now: delete [:other]", expect_refusal("x = params.expect(:token)[:other]")
  assert_equal "#{at}expect(ids: []) answers the list now: delete [\"-\"]", expect_refusal('x = params.expect(ids: [])["-"]')
  # Over several lines, inside a String's interpolation, after a good one.
  assert_equal "#{at}expect(:pin) answers the value now: delete [\"pin\"]", expect_refusal("x = params.expect(\n :pin # it\n)[\"pin\"]")
  assert_equal "#{at}expect(:q) answers the value now: delete [:q]", expect_refusal('x = "a#{params.expect(:q)[:q]}"')
  assert_equal "#{at}expect(:b) answers the value now: delete [:b]", expect_refusal("x = params.expect(:a) + params.expect(:b)[:b]")
end

test "what params.expect may be asked for is left alone" do
  assert_equal "", expect_refusal("x = params.expect(:n)[0]")
  assert_equal "", expect_refusal("x = params.expect(:n)[0, 3]")
  assert_equal "", expect_refusal("x = params.expect(ids: [])[0]")
  assert_equal "", expect_refusal('x = params.expect(user: [:name])["name"]')
  assert_equal "", expect_refusal('x = params.expect(comments: [[:body]])["0"]')
  assert_equal "", expect_refusal('x = params.expect(*NAMES)["name"]')
  assert_equal "", expect_refusal('x = params.expect(name)["name"]')
  assert_equal "", expect_refusal('x = my_params.expect(:id)["id"]')
  assert_equal "", expect_refusal('# params.expect(:id)["id"]')
  assert_equal "", expect_refusal("x = 'params.expect(:id)[\"id\"]'")
  assert_equal "", expect_refusal("x = [params.expect(:id), [:id]]")
  # Ruby's substring test.
  assert_equal "", expect_refusal('x = params.expect(:token)["-"]')
  assert_equal "", expect_refusal('x = params.expect("token")["tok"]')
end

test "ExpectScan reads the concerns and the other code of app/" do
  app = File.dirname(answers_dir("concerns/pins.rb" => "module Pins\n  def pin = params.expect(:pin)[\"pin\"]\nend\n"))
  msg = ""
  begin
    Cybertrain::Gen::ExpectScan.check_dirs(app, %w[Post Account])
  rescue ArgumentError => e
    msg = e.message
  end
  assert_equal "#{app}/controllers/concerns/pins.rb:2: expect(:pin) answers the value now: delete [\"pin\"]", msg
end

# The same with the models Post and Account, and with other files of app/.
def taken_refusal(line, others = { "" => "" })
  facts = Cybertrain::Gen::ExpectArgument.new(%w[Post Account])
  others.each { |path, text| facts.note(path, text) unless path == "" }
  Cybertrain::Gen::ExpectScan.check_source("app/controllers/x.rb", "class X\n  def show\n    #{line}\n  end\nend\n", facts)
  ""
rescue ArgumentError => e
  e.message.delete_prefix("app/controllers/x.rb:")
end

test "the value of params.expect as a query's one condition is refused: it was a Hash, and is SQL text" do
  assert_equal "3: expect(:name) answers the value now, which find_by reads as SQL: write find_by(name: params.expect(:name))",
               taken_refusal("@post = Post.find_by(params.expect(:name))")
  %w[where rewhere find_by find_by! find_sole_by delete_by destroy_by update_all].each do |name|
    says = "expect(:name) answers the value now, which #{name} reads as SQL: write #{name}(name: params.expect(:name))"
    assert_equal "3: #{says}", taken_refusal("x = Post.#{name}(params.expect(:name))")
    assert_equal "3: #{says}", taken_refusal("x = Post.recent.where(a: \")\")&.#{name}( params.expect(:name), ).to_a")
    assert_equal "3: #{says}", taken_refusal("x = current_user.posts.#{name} params.expect(:name)")
    assert_equal "3: #{says}", taken_refusal("x = @posts.#{name} params.expect(:name) if @posts")
  end
  assert_equal "3: expect(\"name\") answers the value now, which not reads as SQL: write not(name: params.expect(\"name\"))",
               taken_refusal("Post.where.not(params.expect(\"name\"))")
  assert_equal "5: expect(:a) answers the value now, which where reads as SQL: write where(a: params.expect(:a))",
               taken_refusal("Post\n .where(\n params.expect(:a)\n )")
  assert_equal "3: expect(:a, :b) answers a list of the values now, whose first where reads as SQL: " \
               "write a, b = params.expect(:a, :b), then where(a: a, b: b)",
               taken_refusal("Post.where(params.expect(:a, :b))")
end

test "the value of params.expect as a record's attributes is refused: it was a Hash" do
  assert_equal "3: expect(:title) answers the value now, and create takes a Hash: write create(title: params.expect(:title))",
               taken_refusal("Post.create(params.expect(:title))")
  %w[find_or_create_by find_or_create_by! find_or_initialize_by create_or_find_by create_or_find_by! new create!].each do |name|
    assert_equal "3: expect(:title) answers the value now, and #{name} takes a Hash: write #{name}(title: params.expect(:title))",
                 taken_refusal("x = Post.#{name}(params.expect(:title))")
  end
  %w[update update! assign_attributes].each do |name|
    ["Post.find(params[:id])", "Post.first", "Post.where(id: 1).order(:id).last", "Post.find_by!(id: 1)", "Post.new"].each do |record|
      assert_equal "3: expect(:title) answers the value now, and #{name} takes a Hash: write #{name}(title: params.expect(:title))",
                   taken_refusal("#{record}.#{name}(params.expect(:title))")
    end
  end
  assert_equal "3: expect(:a, :b) answers a list of the values now, and create takes a Hash: " \
               "write a, b = params.expect(:a, :b), then create(a: a, b: b)", taken_refusal("Post.create(params.expect(:a, :b))")
end

test "what takes the value of params.expect is left alone" do
  [
    "Post.find(params.expect(:id))", "Post.exists?(params.expect(:id))", "Post.find_by(name: params.expect(:name))",
    "Post.where(\"name = ?\", params.expect(:name))", "Post.where(params.expect(post: [:name]))", "Post.where(params.expect(ids: []))",
    "Post.find_by(params.expect(:name) => 1)", "Post.find_by(params.expect(:name), 1)", "Post.find_by params.expect(:name), 1",
    "Post.find_by params.expect(:name) => 1", "Post.find_by(ALLOWED[params.expect(:name)])", "Post.where(params.expect(:q).to_i)",
    "Post.where params.expect(:q)\n .to_i", "Token.find_by(params.expect(:token))", "Api::Post.where(params.expect(:q))",
    "Token.create(params.expect(:token))", "Token.new(params.expect(:token))", "tokens.create(params.expect(:token))",
    "@post.update(params.expect(:title))", "Post.renderer.update(params.expect(:title))", "Post.first.author.update(params.expect(:a))",
    "find_by(params.expect(:name))", "where params.expect(:name)", "self.where(params.expect(:name))", "x.not(params.expect(:name))",
    "Post.first(params.expect(:n))", "# Post.find_by(params.expect(:name))", "x = 'Post.find_by(params.expect(:name))'",
    "x = [Post.find_by, (params.expect(:name))]", "Post.find_by(*params.expect(:name))",
    "x = !Token.find_by(params.expect(:token))"
  ].each { |line| assert_equal [line, ""], [line, taken_refusal(line)] }
end

test "a method of the application's own takes what it likes" do
  own = { "app/models/post.rb" => "class Post < ApplicationRecord\n  def self.find_by(text) = text\n  def update(text)\n  end\nend\n" }
  assert_equal "", taken_refusal("Post.find_by(params.expect(:name))", own)
  assert_equal "", taken_refusal("Post.first.update(params.expect(:name))", own)
  assert taken_refusal("Post.where(params.expect(:name))", own) != ""
  search = { "app/services/index.rb" => "class Index\n  def where(text) = text\nend\n" }
  assert_equal "", taken_refusal("@index.where(params.expect(:q))", search)
  # An action is no method of a record.
  assert taken_refusal("Post.first.update(params.expect(:name))", { "app/controllers/y.rb" => "class Y\n  def update\n  end\nend\n" }) != ""
  # Which Post the line means, Ruby alone says.
  ["module Admin\n  class Post\n  end\nend\n", "class Admin::Post\nend\n", "module Admin\n  Post = Struct.new(:a)\nend\n"].each do |other|
    assert_equal "", taken_refusal("Post.new(params.expect(:name))", { "app/services/post.rb" => other })
    assert_equal "", taken_refusal("Post.find_by(params.expect(:name))", { "app/services/post.rb" => other })
  end
end

# The method of the generated concern that stores the Session row's id.
STARTS = "  def start(user)\n    started = Session.create(user_id: user.id,\n                             ip_address: \"\")\n" \
         "    session[:session_id] = started.id\n  end\n"

# What AnswerScan says of these lines of a controller, "" when nothing.
def answer_refusal(lines, file = "app/controllers/x.rb", more = STARTS)
  source = "class X\n  def show\n    #{lines}\n  end\n#{more}end\n"
  stores = Cybertrain::Gen::SessionStores.new(%w[User Session])
  stores.note(file, source)
  Cybertrain::Gen::AnswerScan.check_source(file, source, stores)
  ""
rescue ArgumentError => e
  e.message
end

test "a request.format read as the Symbol it was is refused (D266)" do
  at = "app/controllers/x.rb:3: request.format is an object now, and"
  matched = "#{at} no `when :json` matches it: write case request.format.to_sym"
  ["case request.format\n    when :json then 1\n    end", "x = case request.format # which\n    when :json then 1\n    end",
   "case request.format when :json then 1 end", "case (request.format)\n    when :json\n    end",
   "case request.format()\n    when :json\n    end", "case request.format\n\n    # which\n    when :json then 1\n    end",
   # Any branch, and any of its values.
   "case request.format\n    when \"text/html\" then 1\n    when :json then 2\n    end",
   "case request.format\n    when \"text/html\", :json then 1\n    end", "case request.format\n    when JSON,\n         :xml then 1\n    end",
   "case request.format when \"text/html\" then 1 when :json then 2 end",
   "case request.format\n    when \"text/html\"\n      case x\n      when 1 then 2\n      end\n    when :json then 2\n    end",
   "case request.format\n    when \"text/html\" then x = if a then 1 end\n    when :json then 2\n    end",
   "case request.format\n    when \"text/html\"\n      list.each do |a|\n        next if a\n      end\n    when :json then 2\n    end",
   "case request.format\n    when \"text/html\" then case x when 1 then 2 end\n    when :json then 2\n    end"].each do |lines|
    assert_equal matched, answer_refusal(lines)
  end
  turned = "#{at} no Symbol on the left equals it: write request.format == :json"
  assert_equal turned, answer_refusal("return if :json == request.format")
  assert_equal turned, answer_refusal("x = 1 unless :html != request.format && y")
  listed = "#{at} no list of Symbols includes it: write request.format.to_sym there"
  ["head :ok if [:json, :xml].include?(request.format)", "x = %i[json xml].include? request.format",
   "x = %i[json xml].include?(request.format) && y", "i = [:json].index(request.format)", "x = [:json].member?( request.format() )",
   "x = KNOWN.include?(request.format)\n  end\n  KNOWN = %i[json].freeze\n  def y",
   "x = KNOWN.include?(request.format)\n  end\n  KNOWN = [\n    :json,\n    :xml\n  ].freeze\n  def y"].each do |line|
    assert_equal listed, answer_refusal(line)
  end
  keyed = "#{at} no key of a Hash is it: write request.format.to_sym there"
  labels = "\n  end\n  LABELS = {\n    json: 1,\n    :xml => { a: 1 }\n  }.freeze\n  def y"
  ["x = { json: 1 }[request.format]", "{ json: 1 }.fetch(request.format, 2)", "LABELS[request.format]#{labels}",
   "x = LABELS.fetch request.format#{labels}"].each { |line| assert_equal keyed, answer_refusal(line) }
  texted = "app/controllers/x.rb:3: request.format.to_s is the MIME type now (\"application/json\"): write request.format == :json"
  ["x if request.format.to_s == \"json\"", "x if request.format.to_s != 'json'", "x if \"json\" == request.format.to_s"].each do |line|
    assert_equal texted, answer_refusal(line)
  end
end

test "a Symbol given to response.content_type is refused, and what to write passes (D271)" do
  says = "app/controllers/x.rb:3: response.content_type takes text here, for Spinel's sake: write self.content_type = :json"
  assert_equal says, answer_refusal("response.content_type = :json")
  assert_equal says, answer_refusal("self.response.content_type=:json if x")
  ["client.response.content_type = :json", "@client.response.content_type = :json", "self.content_type = :json", "response.content_type = \"text/csv\"", "x if response.content_type == :json",
   "# response.content_type = :json", "x = \"response.content_type = :json\"", "render json: 1, content_type: :json"].each do |line|
    assert_equal "", answer_refusal(line)
  end
end

test "ActionController::Live is refused with the stream to write (D271)" do
  says = "app/controllers/x.rb:3: an answer is not written while the action runs here: write stream { |out| "
  assert_includes answer_refusal("response.stream.write(\"a\")"), says
  assert_includes answer_refusal("sse = SSE.new(response.stream)"), says
  live = "class XController\n  include ActionController::Live\nend\n"
  msg = assert_raises("ArgumentError") do
    Cybertrain::Gen::AnswerScan.check_source("app/controllers/x.rb", live, Cybertrain::Gen::SessionStores.new([]))
  end
  assert_includes msg, "app/controllers/x.rb:2: an answer is not written"
  ["include Paging, ActionController::Live", "include(ActionController::Live)", "include ::ActionController::Live",
   "log(response)\n    response.stream.write(1)", "a = x || response.stream"].each do |line|
    assert_includes answer_refusal(line), "an answer is not written"
  end
  ["client.response.stream.read", "stream { |out| out.write(\"a\") }", "# response.stream.write", "x = \"response.stream\"",
   "response = client.get(\"/\")\n    response.stream.read", "ask\n  rescue Refused => response\n    response.stream.read",
   "ask => response\n    response.stream.read", "case ask\n    in { body: response }\n      response.stream.read\n    end",
   "for response in list\n      response.stream.read\n    end",
   "list.each do |name,\n              response|\n      response.stream.read\n    end",
   "list.each { |(name, response)| response.stream.read }", "for response in list\n      response.content_type = :json\n    end",
   "read(name,\n      response)\n    response.stream.read", "include ActionController::Live::SSE"].each do |line|
    assert_equal "", answer_refusal(line)
  end
end

test "a request.format read as the object it is passes" do
  ["case request.format.to_sym", "case request.format&.symbol", "request.format == :json", "request.format.json?",
   "[:json].include?(request.format.to_sym)", "x = :json == request.format.to_sym", "case request.format_extension",
   "# case request.format", "x = \"case request.format\"", "case request.format\n    when \"text/html\" then 1\n    end",
   "case request.format when \"text/html\" then 1 end", "[\"text/html\"].include?(request.format)",
   "request.formats.include?(request.format)", "TYPES.include?(request.format)", "x = [request.format]",
   "request.format.to_s == \"application/json\"", "request.format.to_s == wanted", "Rails.cache.fetch(request.format)",
   "x = \"request.format.to_s == 'json'\"", "x if a == :json || request.format == :xml",
   "LABELS[request.format.to_sym]", "LABELS.fetch(request.format.to_sym, 1)"].each do |line|
    assert_equal ["", line], [answer_refusal(line), line]
  end
end

test "a request.format that may be right, whatever the rest of the application does, passes" do
  ["head :ok if params[:types].include?(request.format)", "head :ok if ALLOWED[:api].include?(request.format)",
   "head :ok if Types::JSON == request.format", "x = a ? b : [\"text/html\"].include?(request.format)",
   "render json: { a: 1 }, only: [:a] if [\"text/html\"].include?(request.format)",
   "x = @cache.fetch(request.format) { 1 }", "x = cache_store.fetch(request.format) { 1 }", "x = http.fetch(request.format)",
   "x = Registry[request.format]", "x = Registry.fetch(request.format)", "x = Other::LABELS[request.format]",
   "x = params[:labels][request.format]", "x = { \"text/html\" => 1 }[request.format]",
   "x = { json: 1, \"text/html\" => 2 }[request.format]", "x = { json: 1, **more }[request.format]",
   "x = KNOWN.include?(request.format)\n  end\n  KNOWN = [:json].map { |s| Mime[s] }\n  def y",
   "x = KNOWN.include?(request.format)\n  end\n  KNOWN = [:json, \"text/html\"].freeze\n  def y",
   "x = KNOWN[request.format]\n  end\n  KNOWN = { json: 1 }.transform_keys(&:to_s)\n  def y",
   "x = KNOWN[request.format]\n  end\n  KNOWN = Hash.new { |h, k| h[k] = 1 }\n  def y",
   # A constant that something may add to, or that may be another's.
   "x = KNOWN.include?(request.format)\n  end\n  KNOWN = [:json]\n  KNOWN << \"text/html\"\n  def y",
   "x = KNOWN[request.format]\n  end\n  KNOWN = { json: 1 }\n  KNOWN[\"text/html\"] = 2\n  def y",
   "x = KNOWN[request.format]\n  end\n  KNOWN = { json: 1 }\n  KNOWN.default = 2\n  def y",
   "x = KNOWN[request.format]\n  end\n  KNOWN = { json: 1 }\n  def y",
   "x = KNOWN.include?(request.format)\n  end\n  class Export\n    KNOWN = [:json].freeze\n  end\n  def y",
   "x = KNOWN.include?(request.format)\n  end\nend\nclass Export\n  KNOWN = [:json].freeze\n  def y",
   "x = KNOWN.include?(request.format)\n  end\nend\nKNOWN = [:json].freeze\nclass Export\n  def y",
   "x = :json == request.format\n      .to_sym", "case request.format\n      .to_sym\n    when :json then 1\n    end",
   "x if \"application/\" + \"json\" == request.format.to_s", "x if request.format.to_s == \"text\" + \"/html\"",
   "x if export.request.format.to_s == \"json\"",
   "x if \"a/\" \"b\" == request.format.to_s",
   # A `request` of the application's own.
   "request = ExportRequest.first\n    x if :pdf == request.format",
   "x\n  end\n  def y(request)\n    x if :pdf == request.format"].each do |line|
    assert_equal ["", line], [answer_refusal(line), line]
  end
  # Another case, around it, beside it or in it.
  ["case kind\nwhen :a\n  x = case request.format when JSON_T then 1 end\nwhen :b then 2\nend",
   "case kind\nwhen :a\n  case request.format\n  in \"text/html\" then 1\n  end\nwhen :b then 2\nend",
   "case kind\nwhen :a then case request.format when \"text/html\" then 1 end\nwhen :b then 2\nend",
   "case request.format\nin \"text/html\" then 1\nelse 2\nend\ncase x\nwhen :b then 2\nend",
   "case request.format in \"text/html\" then 1 end\ncase x\nwhen :b then 2\nend",
   "x = case request.format when JSON_T then 1 end\ny = case z\n    when :b then 2\n    end",
   "case kind\nwhen :a\n  case request.format\n  when \"text/html\" then if a then b end\n  end\nwhen :b then 2\nend",
   "case kind\nwhen :a\n  case request.format\n  when \"text/html\"\n    b if a\n    c while a\n  end\nwhen :b then 2\nend",
   "case kind\nwhen :a\n  case request.format\n  when \"text/html\"\n    while a do b end\n    begin\n      c\n    end\n  end\nwhen :b\nend",
   "case kind\nwhen :a\n  case request.format\n  when \"text/html\"\n    b \\\n      if a\n  end\nwhen :b then 2\nend",
   "case kind\nwhen :a\ncase request.format\nwhen \"text/html\" then 1\nend\nwhen :b then 2\nend",
   "case request.format\nwhen \"text/html\" then foo(case x when :k then 2 end)\nend",
   "case request.format\nwhen \"text/html\" then if a then case x when :k then 1 end end\nend",
   "case request.format\nwhen \"text/html\"\n  foo(case x\n      when 1 then 2\n  when :q then 1\n  end)\nend"].each do |lines|
    assert_equal ["", lines], [answer_refusal(lines), lines]
  end
  ["when JSON_TYPE then 1", "when Types::JSON then 1", "when *TYPES then 1", "when nil then 1", "when /json/ then 1",
   "when ->(f) { f == :json } then 1", "when (\"text/html\") then 1", "in \"text/html\" then 1", "when Mime[:json] then 1",
   "when \"text/html\" then :json", "when \"text/html\"\n      render(when: :json)",
   "when \"text/html\"\n      case x\n      when :json then 2\n      end"].each do |branch|
    assert_equal ["", branch], [answer_refusal("case request.format\n    #{branch}\n    end"), branch]
  end
  assert_equal "", answer_refusal("x if :pdf == request.format", "app/models/export.rb")
end

test "a session value asked what only a String has is refused" do
  says = "answers what was stored now, an Integer, which has no empty?: write"
  at = "app/controllers/x.rb:3: session[:session_id] #{says} id = session[:session_id].to_s"
  asked = "return nil if id.nil? || id.empty? || id.size > 18"
  ["id = session[:session_id]\n    #{asked}", "id = session[:session_id]\n\n    #{asked}",
   "id = session[:session_id]\n    # a comment\n    #{asked}", "id = session[:session_id]\n    puts id\n    #{asked}",
   "id = session[:session_id] || \"\"\n    #{asked}", "id = session[:session_id]\n    return if id && !id.empty?",
   "id = session[:session_id]\n    return unless id\n    return if x && id.empty?",
   "id = session[:session_id]\n    id.empty? unless id.nil?"].each do |lines|
    assert_equal at, answer_refusal(lines)
  end
  assert_equal at.gsub("[:session_id]", "[\"session_id\"]"), answer_refusal("id = session[\"session_id\"]\n    #{asked}")
  assert_equal at.gsub("[:session_id]", ".fetch(:session_id, \"\")"),
               answer_refusal("id = session.fetch(:session_id, \"\")\n    #{asked}")
  assert_equal "app/controllers/x.rb:3: session[:session_id] #{says} session[:session_id].to_s",
               answer_refusal("return if session[:session_id].nil? || session[:session_id].empty?")
  # Another name, where the application stores what is no String.
  stores = "  def y\n    @user = User.find_by(name: \"a\")\n    @user.x = 1\n    session[:user_id] = @user.id if @user\n    session[:on] = true\n" \
           "    session[:n] ||= 0 if x\n    session[:n] += 1\n    session[:n] = nil\n    session[:row] = User.create!(name: x(1)).id\n" \
           "    session[:t] = \"a\"\n    session[:sid] = session.id\n  end\n"
  assert_equal "app/controllers/x.rb:3: session[:user_id] #{says} id = session[:user_id].to_s",
               answer_refusal("id = session[:user_id]\n    #{asked}\n  end\n#{stores}  def z")
  assert_equal "app/controllers/x.rb:3: session[:row] #{says} session[:row].to_s",
               answer_refusal("session[:row].empty?\n  end\n#{stores}  def z")
  assert_equal "app/controllers/x.rb:3: session[:on] answers what was stored now, true or false, which has no upcase: " \
               "write session[:on] == true", answer_refusal("x = session[:on]&.upcase\n  end\n#{stores}  def z")
  assert_equal "app/controllers/x.rb:3: session[:n] answers what was stored now, an Integer, which has no strip: write " \
               "session[:n].to_s", answer_refusal("session[:n].strip\n  end\n#{stores}  def z")
  ["session[:t].empty?", "session[:sid].empty?", "session[:other].empty?", "id = session[:t]\n    #{asked}"].each do |lines|
    assert_equal "", answer_refusal("#{lines}\n  end\n#{stores}  def z")
  end
end

test "a session value read as what it is passes" do
  asked = "return nil if id.empty? || id.size > 18"
  ["id = session[:session_id].to_s\n    #{asked}", "id = session[:session_id]\n    find(id)",
   "id = session[:token]\n    #{asked}", "id = session[:session_id]\n    return if ids.empty?",
   "id = session[:session_id]\n    id = id.to_s\n    #{asked}", "id = session[:session_id]\n    find(id)\n  end\n  def y(id)\n    #{asked}",
   "id = session[:session_id]\n    return nil if id.nil? || id.size > 18", "id = session[:session_id]\n    ids.each { |id| id.empty? }",
   "id = session[:session_id]\n    return if id.is_a?(String) && id.empty?", "x = \"session[:session_id].empty?\"",
   "@session[:session_id].empty?", "id = session[:session_id].to_s if x\n    #{asked}"].each do |lines|
    assert_equal ["", lines], [answer_refusal(lines), lines]
  end
end

test "a session value that is guarded, or a variable given another, passes" do
  ["id = session[:session_id]\n    return unless id.is_a?(String)\n    id.empty?",
   "return unless session[:session_id].is_a?(String)\n    session[:session_id].empty?",
   "return if Integer === session[:session_id]\n    session[:session_id].empty?",
   "id = session[:session_id]\n    f = ->(id) { id.empty? }", "id = session[:session_id]\n    f = -> id { id.empty? }",
   "id = session[:session_id]\n    f = lambda do |a, id|\n      id.empty?\n    end",
   "id = session[:session_id]\n    id, x = \"a\", 2\n    id.empty?", "id = session[:session_id]\n    x, id = 2, \"a\"\n    id.empty?",
   "id = session[:session_id]\n    id += \"a\"\n    id.empty?", "id = session[:session_id]\n    for id in names\n      id.empty?\n    end",
   "id = session[:session_id]\n    case id\n    when Integer then 1\n    else id.empty?\n    end",
   "id = session[:session_id] if x\n    id.empty?", "x\n    session[:session_id].empty?\n  rescue NoMethodError\n    1",
   # By a method of the application's own, or a way out that a number takes.
   "id = session[:session_id]\n    return id.empty? if text?(id)", "id = session[:session_id]\n    return id.empty? if text? id",
   "id = session[:session_id]\n    text?(id) && id.empty?", "id = session[:session_id]\n    return unless text?(id)\n    id.empty?",
   "id = session[:session_id]\n    check!(id)\n    id.empty?", "id = session[:session_id]\n    known = text?(id)\n    id.empty? if known",
   "id = session[:session_id]\n    id.empty? unless id.integer?", "id = session[:session_id]\n    id.positive? || id.empty?",
   "id = session[:session_id]\n    return unless id.nil?\n    id.empty?",
   "return if number?(session[:session_id])\n    session[:session_id].empty?", "session[:session_id].empty? if text?(session[:session_id])",
   "return if number?(session[:session_id])\n    id = session[:session_id]\n    id.empty?",
   "session = { session_id: \"x\" }\n    session[:session_id].empty?",
   "x\n  end\n  def y(session)\n    session[:session_id].empty?"].each do |lines|
    assert_equal ["", lines], [answer_refusal(lines), lines]
  end
end

test "a session value of which the stores do not surely say what it is passes" do
  [ # What is no record, or may be another thing.
    "session[:a] = checkout.id", "checkout = Checkout.new\n    session[:a] = checkout.id", "session[:a] = SecureRandom.hex(16)",
    "user = User.first\n    session[:a] = user.id.to_s", "user = User.first\n    user = guest if x\n    session[:a] = user.id",
    "user = User.first || guest\n    session[:a] = user.id", "user = User.first\n      .token\n    session[:a] = user.id",
    "users.each { |user| session[:a] = user.id }", "session[:a] = Oauth::User.find(1).id", "session[:a] = 123.to_s",
    # Stored in two ways.
    "session[:a] = 1\n    session[:a] = [1]", "session[:a] = 1\n    session[\"a\"] = \"x\"", "session[:a] = 1\n    session[:a] = true",
    "session[:a] = 1\n    session[:a] = session[:b] = \"x\"", "session[:a] = 1\n    session[:a], x = \"x\", 1",
    "session[:a] = 1\n    session[:a] =\n      \"x\"", "session[:a] = 1\n    ctx.session[:a] = \"x\"", "session[:a] = 1\n    @session[:a] = \"x\"",
    # Stored where the name is not seen.
    "session[:a] = 1\n    session[key] = \"x\"", "session[:a] = 1\n    session.update(a: \"x\")", "session[:a] = 1\n    Cart.new(session)",
    "session[:a] = 1\n    all = session"
  ].each do |lines|
    assert_equal ["", lines], [answer_refusal("session[:a].empty?\n  end\n  def y\n    #{lines}"), lines]
  end
  # The generated name too, once the application stores its own text there.
  ["SecureRandom.hex(16)", "row.id.to_s"].each do |text|
    assert_equal "", answer_refusal("session[:session_id] = #{text}\n    return if session[:session_id].empty?")
  end
end

test "the whole application says what the session holds" do
  root = Dir.mktmpdir("answers", ANSWERS_TMP)
  app = "#{root}/app"
  FileUtils.mkdir_p("#{app}/controllers")
  FileUtils.mkdir_p("#{app}/services")
  FileUtils.mkdir_p("#{root}/lib")
  refused = lambda do
    Cybertrain::Gen::AnswerScan.check_dirs(app, %w[User])
    ""
  rescue ArgumentError => e
    e.message
  end
  File.write("#{app}/controllers/a.rb", "class A\n  def x\n    session[:user_id].empty?\n  end\nend\n")
  assert_equal "", refused.call
  File.write("#{app}/controllers/b.rb", "class B\n  def x\n    user = User.find(1)\n    session[:user_id] = user.id\n  end\nend\n")
  says = "#{app}/controllers/a.rb:3: session[:user_id] answers what was stored now, an Integer, which has no empty?: " \
         "write session[:user_id].to_s"
  assert_equal says, refused.call
  # A store that no controller has counts too, and a file gen cannot read.
  ["#{app}/services/s.rb", "#{root}/lib/l.rb"].each do |path|
    File.write(path, "class S\n  def x(session)\n    session[:user_id] = \"a\"\n  end\nend\n")
    assert_equal "", refused.call
    File.write(path, "class S\n  def x\n    session.x(<<~A)\n  end\nend\n")
    assert_equal "", refused.call
    File.delete(path)
  end
  assert_equal says, refused.call
  # A link to nothing stores nothing, and is none of these scans' to stop at.
  FileUtils.mkdir_p("#{root}/config")
  gone = ["#{app}/services/gone.rb", "#{root}/lib/gone.rb", "#{root}/config/gone.rb"]
  gone.each { |path| File.symlink("/nowhere/x.rb", path) }
  assert_equal says, refused.call
  Cybertrain::Gen::ExpectScan.check_dirs(app, %w[User])
  gone.each { |path| File.unlink(path) }
  # A class of another kind by the model's name.
  File.write("#{app}/services/s.rb", "module Oauth\n  class User\n  end\nend\n")
  assert_equal "", refused.call
end

# What AnswerScan says of an action's respond_to, "" when nothing.
def format_refusal(source, file = "app/controllers/x.rb")
  Cybertrain::Gen::AnswerScan.check_formats(file, "class X\n  def show\n#{source}\n  end\nend\n")
  ""
rescue ArgumentError => e
  e.message
end

test "a respond_to format of the application's own is refused (D271)" do
  says = "respond_to has no format api_v1: a type of the application's own (Mime::Type.register) is not to be had. " \
         "Answer format.json, or read request.headers[\"Accept\"] before respond_to"
  ["    respond_to do |format|\n      format.html\n      format.api_v1 { head :ok }\n    end",
   "    respond_to do |wants|\n      # wants.odd\n      wants.html do\n        head :ok\n      end\n\n      wants.api_v1 do\n      end\n    end",
   "    respond_to() do |format|\n      format.json\n      format.api_v1\n    end"].each do |source|
    assert_equal says, format_refusal(source).sub(/\A\S+ /, "")
  end
  assert_equal "app/controllers/x.rb:3: #{says}", format_refusal("    respond_to { |format| format.api_v1 { head :ok } }")
  assert_equal "app/controllers/x.rb:3: #{says}", format_refusal("    respond_to { |format| format.html; format.api_v1 }")
end

test "every format respond_to has, and what is none, is left alone" do
  source = File.read("cybertrain/format_collector.rb").split("  class FormatVariants")[0].to_s.split("    private\n")[0].to_s
  formats = source.scan(/^    def (?!self\.)(\w+)/).map { |found| found[0].to_s } - %w[initialize matched_format matched_without_block]
  assert_equal formats.sort, (Cybertrain::Gen::AnswerScan::FORMAT_METHODS - %w[matched_format matched_without_block]).sort
  formats.each { |name| assert_equal "", format_refusal("    respond_to do |format|\n      format.#{name} { head :ok }\n    end") }
  ["    respond_to do |format|\n      format.html.phone { }\n      x = \"format.api_v1 {\"\n      format.any(:js) { }\n    end\n    format.strip",
   "    respond_to do |format|\n      format.html\n    end\n    formats.each { |format| format.build { 1 } }",
   "    thing.respond_to { |format| format.odd { } }", "    x if thing.respond_to?(:format)",
   "    respond_to :html, :json"].each { |text| assert_equal "", format_refusal(text) }
  # What every object has is no format.
  ["tap { |f| f.html }", "then { 1 }", "inspect", "freeze"].each do |call|
    assert_equal "", format_refusal("    respond_to do |format|\n      format.#{call}\n      format.html\n    end")
  end
  # The block's end, and a block in it with a parameter of the same name.
  ["    respond_to { |f| f.html }; f.close", "    respond_to do |f| f.html end; f.close",
   "    respond_to { |f| f.html { xs.each { |f| f.flush } } }",
   "    respond_to do |f|\n      f.html do\n        File.open(p) do |f|\n          f.flush\n        end\n      end\n    end",
   "    respond_to do |f|\n      f.html\n      f = File.open(p)\n      f.flush\n    end"].each do |text|
    assert_equal "", format_refusal(text)
  end
  source = "    respond_to do |f|\n      xs.each do |f|\n        f.flush\n      end\n\n      f.api_v1\n    end"
  assert_includes format_refusal(source), "x.rb:8: respond_to has no format api_v1"
  # A class with methods of its own.
  files = { "x.rb" => "class X\n  def show\n    respond_to { |format| format.api_v1 { head :ok } }\n  end\nend\n" }
  app = File.dirname(answers_dir(files))
  assert_raises(ArgumentError) { Cybertrain::Gen::AnswerScan.check_dirs(app, %w[User]) }
  FileUtils.mkdir_p("#{File.dirname(app)}/lib")
  File.write("#{File.dirname(app)}/lib/formats.rb", "class Cybertrain::FormatCollector\n  def api_v1(&block) = nil\nend\n")
  assert_nil Cybertrain::Gen::AnswerScan.check_dirs(app, %w[User])
end

# What the scan of an application with these files under app/controllers says.
def url_options_refusal(files)
  Cybertrain::Gen::AnswerScan.check_dirs(File.dirname(answers_dir(files)), %w[User])
  ""
rescue ArgumentError => e
  e.message.sub(%r{\A.*(?=/\w+\.rb:\d)}, "")
end

test "default_url_options in a controller or a concern is refused (D271)" do
  made = "  def default_url_options\n    { host: Current.request_host }.compact_blank\n  end\n"
  says = "nothing calls default_url_options here. Take it out: a *_url starts with the request's own scheme and host " \
         "already. For one host whatever the request, write Cybertrain.url_root = \"https://example.com\" in " \
         "config/app.rb. In scope \"(:locale)\", locale: /en|fr/ the helpers keep the request's locale; give any " \
         "other parameter to the helpers that need it"
  ["set_current_request.rb", "posts_controller.rb"].each do |name|
    path = name.include?("controller") ? name : "concerns/#{name}"
    assert_equal "/#{name}:2: #{says}", url_options_refusal(path => "module X\n#{made}end\n")
  end
  endless = "class A\n  def default_url_options = { locale: \"en\" }\nend\n"
  assert_equal "/a_controller.rb:2: #{says}", url_options_refusal("a_controller.rb" => endless)
  # Another object's, a class's, a setter's: none is a call of it.
  other = "class B\n  def self.default_url_options = {}\n  X = Rails.application.routes.default_url_options[:host]\n" \
          "  def default_url_options=(value)\n    default_url_options = value\n  end\nend\n"
  assert_equal "/a_controller.rb:2: #{says}", url_options_refusal("a_controller.rb" => endless, "b_controller.rb" => other)
  assert_equal "", url_options_refusal("b_controller.rb" => other)
  assert_equal "", url_options_refusal("a_controller.rb" => endless, "b.rb" => "x = self.default_url_options\n")
  assert_equal "", url_options_refusal("a_controller.rb" => endless, "b.rb" => "x = controller.default_url_options\n")
  # A class that is no controller, a method the application calls, another
  # receiver, and text.
  assert_equal "", url_options_refusal("links.rb" => "class Links\n#{made}end\n")
  assert_equal "", url_options_refusal("a_controller.rb" => "class A\n#{made}  def x = post_url(1, default_url_options)\nend\n")
  assert_equal "", url_options_refusal("a_controller.rb" => "class A\n  # def default_url_options\n  X = \"def default_url_options\"\nend\n")
  assert_equal "", url_options_refusal("a_controller.rb" => "class A\n#{made}  helper_method :default_url_options\nend\n")
  assert_equal "", url_options_refusal("a_controller.rb" => "class A\n  def self.default_url_options = {}\nend\n")
end

Cybertrain::Test.run!
