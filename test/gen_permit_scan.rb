require "tmpdir"
require "fileutils"
require "cybertrain/test"
require "cybertrain/generator/permit_scan"
require "cybertrain/generator/expect_scan"
require "cybertrain/generator/answer_scan"
require_relative "support/file_tree"

# What gen reads of an action's strong parameters (Gen::PermitScan): each
# shape it accepts, each one it refuses with its line, and the controllers of
# the example applications.
PERMITS_TMP = Dir.mktmpdir("cybertrain-gen-permits")

at_exit { FileTree.remove(PERMITS_TMP) }

# An app/controllers directory holding the given files.
def permits_dir(files)
  dir = "#{Dir.mktmpdir("app", PERMITS_TMP)}/app/controllers"
  files.each do |rel, source|
    path = "#{dir}/#{rel}"
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, source)
  end
  dir
end

def permits_shape(fields)
  words = fields.map do |f|
    if f.shape == :scalar
      f.name
    elsif f.shape == :list
      "#{f.name}[]"
    else
      "#{f.name}(#{permits_shape(f.children)})"
    end
  end
  words.join(" ")
end

# "article: title tags[] @app/controllers/x.rb:3" for an action's set.
def permits_read(dir, class_name, action)
  controllers = Cybertrain::Gen::ControllerScan.scan_dir(dir)
  concerns = Cybertrain::Gen::ConcernScan.scan_dir(dir)
  set = Cybertrain::Gen::PermitScan.read(controllers, concerns, class_name, action)
  "#{set.key}: #{permits_shape(set.fields)} @#{set.path}:#{set.line}"
end

def permits_queries(dir, class_name, action, segments = [""])
  controllers = Cybertrain::Gen::ControllerScan.scan_dir(dir)
  concerns = Cybertrain::Gen::ConcernScan.scan_dir(dir)
  Cybertrain::Gen::PermitScan.query_names(controllers, concerns, class_name, action, segments)
end

def permits_refusal(dir, class_name, action)
  msg = ""
  begin
    permits_read(dir, class_name, action)
  rescue ArgumentError => e
    msg = e.message
  end
  msg
end

def posts_dir(body)
  permits_dir({ "posts_controller.rb" => "class PostsController < ApplicationController\n#{body}\nend\n" })
end

# The set of `create` in a controller whose create calls post_params, whose
# body (line 7 on) is `code`; without the file's name.
def params_body(code)
  posts_dir("  def create\n    @post = Post.new(post_params)\n  end\n\n  def post_params\n    #{code}\n  end")
end

def params_of(code) = permits_read(params_body(code), "PostsController", "create").delete_suffix(" @app/controllers/posts_controller.rb:7")

def refusal_of(code)
  permits_refusal(params_body(code), "PostsController", "create").delete_prefix("app/controllers/posts_controller.rb:")
end

# The same for the body (line 3 on) of create itself.
def action_of(code)
  permits_read(posts_dir("  def create\n    #{code}\n  end"), "PostsController", "create")
    .split(" @")[0].to_s
end

def action_refusal(code)
  permits_refusal(posts_dir("  def create\n    #{code}\n  end"), "PostsController", "create")
    .delete_prefix("app/controllers/posts_controller.rb:")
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
  app = File.dirname(permits_dir("concerns/pins.rb" => "module Pins\n  def pin = params.expect(:pin)[\"pin\"]\nend\n"))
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
  root = Dir.mktmpdir("answers", PERMITS_TMP)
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
  # A class of another kind by the model's name.
  File.write("#{app}/services/s.rb", "module Oauth\n  class User\n  end\nend\n")
  assert_equal "", refused.call
end

test "require, expect and permit alone are read, with lists and nested levels" do
  assert_equal "post: title body", params_of("params.require(:post).permit(:title, :body)")
  assert_equal "post: title body", params_of("params.expect(post: [:title, :body])")
  assert_equal ": title body", params_of("params.permit(:title, :body)")
  assert_equal "post: title tags[] meta(source at[])",
               params_of("params.require(:post).permit(:title, tags: [], meta: [:source, at: []])")
  assert_equal "post: comments_attributes(id _destroy)",
               params_of("params.expect(post: [comments_attributes: [:id, :_destroy]])")
  assert_equal ": post(title)", params_of("params.permit(post: [:title])")
  assert_equal "post: ", params_of("params.require(:post).permit()")
  assert_equal "post: title", params_of("params.require(:post).permit(:title, :title,)")
end

test "names may be Strings or %i[...], and the level may be nested(:key)" do
  assert_equal "post: ", params_of("params.nested(:post).permit()")
  assert_equal "post: title tags[]", params_of("params.nested(\"post\").permit(\"title\", 'tags': [])")
  assert_equal "post: title meta(a) tags[]", params_of("params.require('post').permit(:title, :meta => [:a], \"tags\" => [])")
  assert_equal "post: title body", params_of("params.expect(post: %i[title body])")
  assert_equal "post: title tags[] meta(a b)", params_of("params.expect(\"post\" => [\"title\", tags: %w[], meta: %w[a b]])")
end

test "expect(key: []) is a list at the top level, as Params#expect answers it" do
  assert_equal ": tags[]", params_of("params.expect(tags: [])")
end

test "a permit may run over several lines, with comments between them" do
  code = "params\n      .require(:post) # the form\n      # .permit(:admin)\n      .permit(\n        :title, # :body\n" \
         "        tags:\n          [],\n      )"
  assert_equal "post: title tags[]", params_of(code)
  assert_equal "post: title", params_of("params.expect(\n      post: [\n        :title,\n      ],\n    )")
end

test "strings, comments and heredocs are not code" do
  code = "logger.info \"params.permit!\" # params.permit!\n    note = <<~TEXT\n      params.permit(:x)\n    TEXT\n    " \
         "params.require(:post).permit(:title)"
  assert_equal "post: title @app/controllers/posts_controller.rb:11", params_of(code)
end

test "every way to write the method's def is read" do
  one = "  def create = @post = Post.new(post_params)\n"
  dir = posts_dir("#{one}  private def post_params =\n    params.expect(\n      post: [:title]\n    )")
  assert_equal "post: title @app/controllers/posts_controller.rb:4", permits_read(dir, "PostsController", "create")
  dir = posts_dir("#{one}  private\n\n    def post_params; params.expect(post: [:title]); end")
  assert_equal "post: title @app/controllers/posts_controller.rb:5", permits_read(dir, "PostsController", "create")
  dir = posts_dir("#{one}  class Form\n    def post_params = params.permit(:x)\n  end\n  def post_params() = params.permit(:y)")
  assert_equal ": y @app/controllers/posts_controller.rb:6", permits_read(dir, "PostsController", "create")
end

test "a permit in the action's own body is read, in a call, a condition or a block" do
  assert_equal "post: body", action_of("@post = Post.new(id: 1, body: params.expect(post: [:body])[\"body\"].to_s)")
  assert_equal "post: title", action_of("if @post.update(params.expect(post: [:title]))\n      head :ok\n    end")
  assert_equal "post: title", action_of("Post.transaction { @post.update(params.expect(post: [:title])) }")
  assert_equal "post: title", action_of("kind = params.expect(post: [:title])[\"title\"] == \"a\" ? 1 : 2")
  assert_equal "post: title", action_of("Post.new(params.expect(post: [:title]).merge(user_id: 1))")
  assert_equal "post: title", action_of("respond_to do |format|\n      format.json do\n        log(end: 1, if: 2)\n" \
                                        "      end\n    end\n    x = 1 if admin?\n    3.times do |i|\n" \
                                        "      Post.new(params.expect(post: [:title]))\n    end")
end

test "the method is found in a parent, a concern and a concern's parent class, nearest first" do
  dir = permits_dir({
    "application_controller.rb" => "class ApplicationController < Cybertrain::Controller\n" \
                                   "  def post_params = params.permit(:far)\nend\n",
    "concerns/posting.rb" => "module Posting\n  extend ActiveSupport::Concern\n\n  def create\n" \
                             "    Post.create(post_params)\n  end\n\n  private\n\n  def post_params\n" \
                             "    params.expect(post: [:near])\n  end\nend\n",
    "admin/posts_controller.rb" => "module Admin\n  class PostsController < ApplicationController\n    include Posting\n" \
                                   "  end\nend\n",
    "posts_controller.rb" => "class PostsController < ApplicationController\n  def create\n    Post.create(self.post_params)\n" \
                             "  end\nend\n",
    "notes_controller.rb" => "class NotesController < PostsController\n  def create = super\nend\n"
  })
  assert_equal "post: near @app/controllers/concerns/posting.rb:11", permits_read(dir, "Admin::PostsController", "create")
  assert_equal ": far @app/controllers/application_controller.rb:2", permits_read(dir, "PostsController", "create")
  assert_equal "app/controllers/application_controller.rb:2: create of NotesController reaches this permit through " \
               "create and post_params; gen reads one in the action or in a method it calls itself",
               permits_refusal(dir, "NotesController", "create")
end

test "no permit gives an empty set at the action; no such action or controller is refused" do
  dir = posts_dir("  def create\n    Post.create(body: request.body)\n  end\n\n  def other = params.permit(:x)")
  assert_equal ":  @app/controllers/posts_controller.rb:2", permits_read(dir, "PostsController", "create")
  assert_equal "app/controllers/posts_controller.rb:1: no def update in PostsController, its parents or its concerns",
               permits_refusal(dir, "PostsController", "update")
  assert_equal "app/controllers: no controller NopeController", permits_refusal(dir, "NopeController", "create")
  dir = posts_dir("  alias post_params other\n  def create = Post.create(post_params)\n  def other = params.permit(:x)")
  assert_equal "app/controllers/posts_controller.rb:3: post_params comes to a permit gen does not follow; call other " \
               "by its name", permits_refusal(dir, "PostsController", "create")
  dir = posts_dir("  include Elsewhere\n  def create = Post.create(post_params)")
  assert_equal "app/controllers/posts_controller.rb:3: create calls post_params, and gen finds no def post_params in the " \
               "controller, its parents or its concerns", permits_refusal(dir, "PostsController", "create")
  dir = posts_dir("  def create = 1\n  def create = 2")
  assert_equal "app/controllers/posts_controller.rb:3: create is defined twice here (also on line 2); gen cannot tell " \
               "which one runs", permits_refusal(dir, "PostsController", "create")
end

test "a local variable, a Symbol, a label and another object's method are not calls" do
  dir = posts_dir("  def create\n    post_params = 1\n    list.post_params(post_params, post_params: 2)\n    head :post_params\n" \
                  "  end\n\n  def post_params = params.permit(:x)")
  assert_equal ":  @app/controllers/posts_controller.rb:2", permits_read(dir, "PostsController", "create")
  dir = posts_dir("  def create\n    Post.make(post_params:)\n  end\n\n  def post_params = params.permit(:x)")
  assert_equal ": x @app/controllers/posts_controller.rb:6", permits_read(dir, "PostsController", "create")
end

TAKES = "gen reads literal names, key: :name, key: [] and key: [...]"

test "an argument that is no literal is refused at its own line" do
  assert_equal "7: permit is given a splat (*NAMES); #{TAKES}", refusal_of("params.require(:post).permit(*NAMES)")
  assert_equal "8: permit is given a constant (NAMES); #{TAKES}", refusal_of("params.require(:post).permit(:title,\n      NAMES)")
  assert_equal "7: permit is given a conditional ((admin? ? :a : :b)); #{TAKES}",
               refusal_of("params.require(:post).permit(:title, (admin? ? :a : :b))")
  assert_equal "7: permit is given a variable or a call (names); #{TAKES}", refusal_of("params.permit(names)")
  assert_equal "7: permit is given a String (\"a b\"); #{TAKES}", refusal_of("params.permit(\"a b\")")
  assert_equal "7: permit is given a Hash in braces ({ tags: [] }); #{TAKES}", refusal_of("params.permit({ tags: [] })")
  assert_equal "7: permit is given a constant (KEY => []); #{TAKES}", refusal_of("params.permit(KEY => [])")
  assert_equal "7: permit is given a splat (*%i[a b]); #{TAKES}", refusal_of("params.permit(*%i[a b])")
  assert_equal "7: expect is given another expression (%i[a \#{b}]); #{TAKES}", refusal_of("params.expect(post: %i[a \#{b}])")
  assert_equal "7: expect is given a constant (NAMES); #{TAKES}", refusal_of("params.expect(post: NAMES)")
  assert_equal "7: expect is given another expression ([:a] + [:b]); #{TAKES}", refusal_of("params.expect(post: [:a] + [:b])")
  assert_equal "9: expect is given a splat (*NAMES); #{TAKES}",
               refusal_of("params.expect(post: [\n      meta: [\n        *NAMES]])")
  assert_equal "7: permit names tags twice, in two shapes", refusal_of("params.permit(:tags, tags: [])")
end

test "a list of records, a name without its Array and an Array among the names are read" do
  assert_equal "post: title comments_attributes(id body)",
               params_of("params.expect(post: [:title, comments_attributes: [[:id, :body]]])")
  assert_equal "post: comments(title)", params_of("params.require(:post).permit(comments: [[:title]])")
  assert_equal "post: title", params_of("params.expect(post: :title)")
  assert_equal "post: meta(source)", params_of("params.require(:post).permit(meta: :source)")
  assert_equal ": title body tags[]", params_of("params.permit([:title, :body], tags: [])")
  assert_equal "post: title body", params_of("params.require(:post).permit(%i[title body])")
  assert_equal "7: gen reads expect only as params.expect(key: [...]), and this one asks for a list of records " \
               "(posts: [[:title, tags: []]]); gen reads one below a level: params.expect(key: [items_attributes: [[:name]]])",
               refusal_of("params.expect(posts: [[:title, tags: []]])")
  assert_equal "7: permit is given a Hash in braces ({}); #{TAKES}", refusal_of("params.permit(settings: {})")
end

test "a level is read by require, required, nested, fetch and [], before its permit" do
  ["require(:post)", "required(:post)", "nested(:post)", "fetch(:post)", "fetch(:post, {})", "fetch(\"post\", { })"].each do |level|
    assert_equal "post: title", params_of("params.#{level}.permit(:title)")
  end
  assert_equal "post: title", params_of("params[:post].permit(:title)")
  assert_equal "post: title", params_of("params[\"post\"].permit(:title)")
  ["fetch(:post, other)", "fetch(KEY, {})", "slice(:post)", "dig(:post)"].each do |level|
    assert_includes refusal_of("params.#{level}.permit(:title)"), "7: gen reads permit only as"
  end
  assert_includes refusal_of("params[key].permit(:title)"), "7: gen reads permit only as"
  assert_includes refusal_of("params[:post][:meta].permit(:title)"), "7: gen reads permit only as"
  assert_includes refusal_of("other[:post].permit(:title)"), "7: gen reads permit only as"
end

test "expect of bare names reads values, as params[:id] does: no permit" do
  dir = posts_dir("  before_action :set_post, only: :update\n" \
                  "  def update = @post.update(post_params)\n  def set_post\n    @post = Post.find(params.expect(:id))\n  end\n" \
                  "  def post_params = params.expect(post: [:title])\n" \
                  "  def index\n    a, b = params.expect(:from, :to)\n    c = params.fetch(:page, 1)\n" \
                  "    d = params.expect(:q)\n    e = params[:action] + params[:controller]\n  end")
  assert_equal "post: title @app/controllers/posts_controller.rb:7", permits_read(dir, "PostsController", "update")
  assert_equal ["from", "to", "page", "q"], permits_queries(dir, "PostsController", "index")
  assert_equal "", action_refusal("post = Post.find(params.expect(:post_id))\n    post.comments.create(params.expect(c: [:body]))")
end

test "another receiver, permit!, expect of anything but one list and a require alone are refused" do
  assert_equal "8: gen reads permit only as params.require(:key).permit(...) or params.permit(...), and this one is " \
               "called on something else", refusal_of("fields = params\n    fields.permit(:title)")
  assert_includes refusal_of("other.params.permit(:title)"), "7: gen reads permit only as"
  assert_equal "7: permit! takes whatever is sent; name the attributes: params.require(:key).permit(:name)",
               refusal_of("params.require(:post).permit!")
  assert_equal "7: gen reads expect only as params.expect(key: [...]), and this one is called on something else",
               refusal_of("params.nested(:post).expect(meta: [:a])")
  assert_equal "7: gen reads expect only as params.expect(key: [...]), with one key", refusal_of("params.expect(a: [:b], c: [:d])")
  assert_equal "7: gen reads expect only as params.expect(key: [...]), with one key", refusal_of("params.expect(:id, a: [:b])")
  assert_includes refusal_of("fields = params.require(:post)\n    fields.permit(:title)"), "8: gen reads permit only as"
  assert_equal "7: gen reads require only as params.require(:key).permit(...), with a literal Symbol",
               refusal_of("params.require(:post)[:title]")
  assert_includes refusal_of("params.require(KEY).permit(:title)"), "7: gen reads permit only as"
  assert_equal "7: gen reads permit with its names in parentheses: permit(:name, ...)",
               refusal_of("params.require(:post).permit :title")
  assert_equal "7: except after permit drops some of the names gen would list; permit only what the action takes",
               refusal_of("params.require(:post).permit(:title, :admin).except(\"admin\")")
end

test "a permit that a condition may skip is refused" do
  why = "this permit runs only on a condition; gen cannot tell what the action takes"
  assert_equal "8: #{why}", refusal_of("if admin?\n      params.permit(:a)\n    else\n      params.permit(:b)\n    end")
  assert_equal "7: #{why}", refusal_of("params.permit(:a) if admin?")
  assert_equal "7: #{why}", refusal_of("admin? ? params.permit(:a) : {}")
  assert_equal "7: #{why}", refusal_of("admin? && params.permit(:a)")
  assert_equal "3: #{why}", action_refusal("Post.new(params.permit(:a)) unless params[:a].nil?")
  assert_equal "5: #{why}", action_refusal("case params[:kind]\n    when \"a\"\n      Post.new(params.permit(:a))\n    end")
  assert_equal "6: #{why}", action_refusal("begin\n      go\n    rescue Gone\n      Post.new(params.permit(:a))\n    end")
  assert_equal ": a", action_of("return if params[:x]\n    return head(:no) unless ready? && admin?\n\n" \
                                "    Post.new(params.permit(:a))")
  assert_equal ": a", action_of("(admin? && ready?) ; Post.new(params.permit(:a))")
end

test "two different permits are refused, the same one twice is not" do
  dir = posts_dir("  def create\n    attrs = admin? ? admin_params : post_params\n  end\n\n" \
                  "  def admin_params = params.permit(:title, :admin)\n  def post_params = params.permit(:title)")
  assert_equal "app/controllers/posts_controller.rb:7: create of PostsController has another permit at " \
               "app/controllers/posts_controller.rb:6, and the two differ; gen reads one list an action",
               permits_refusal(dir, "PostsController", "create")
  dir = posts_dir("  def create\n    a(kind)\n    b(post_params)\n  end\n\n  def kind = post_params[\"kind\"]\n" \
                  "  def post_params = params.permit(:title, :kind)\n  def again = params.permit(:kind, :title)")
  assert_equal ": title kind @app/controllers/posts_controller.rb:8", permits_read(dir, "PostsController", "create")
end

test "a permit a before_action reads for the action is refused, unless it is the action's own" do
  tail = "\n\n  def create = Post.create(post_params)\n  def update = head(:ok)\n  def post_params = params.permit(:title)\n" \
         "  def check = params.permit(:password)"
  why = "app/controllers/posts_controller.rb:7: create of PostsController has another permit at " \
        "app/controllers/posts_controller.rb:6, and the two differ; gen reads one list an action"
  assert_equal why, permits_refusal(posts_dir("  before_action :check#{tail}"), "PostsController", "create")
  assert_equal why, permits_refusal(posts_dir("  before_action :check, only: ACTIONS#{tail}"), "PostsController", "create")
  ok = ": title @app/controllers/posts_controller.rb:6"
  assert_equal ok, permits_read(posts_dir("  before_action :check, only: [:update]#{tail}"), "PostsController", "create")
  assert_equal ok, permits_read(posts_dir("  before_action :check, except: %i[create]#{tail}"), "PostsController", "create")
  assert_equal ok, permits_read(posts_dir("  before_action :post_params#{tail}"), "PostsController", "create")
  assert_equal "app/controllers/posts_controller.rb:7: update of PostsController reads this permit in a callback; gen " \
               "reads one in the action or in a method it calls itself",
               permits_refusal(posts_dir("  before_action :check, only: :update#{tail}"), "PostsController", "update")
  assert_equal "app/controllers/posts_controller.rb:2: update of PostsController reads this permit in a callback; gen " \
               "reads one in the action or in a method it calls itself",
               permits_refusal(posts_dir("  before_action { |c| @a = c.id; params.permit(:a) }#{tail}"), "PostsController", "update")
end

test "a callback a parent declares counts, and one the class skips does not" do
  dir = permits_dir({
    "application_controller.rb" => "class ApplicationController < Cybertrain::Controller\n  before_action :check\n\n" \
                                   "  def check = params.permit(:token)\nend\n",
    "posts_controller.rb" => "class PostsController < ApplicationController\n  skip_before_action :check, only: [:create]\n" \
                             "  def create = 1\n  def update = 1\nend\n"
  })
  assert_equal ":  @app/controllers/posts_controller.rb:3", permits_read(dir, "PostsController", "create")
  assert_includes permits_refusal(dir, "PostsController", "update"), "application_controller.rb:4: update of PostsController reads"
end

test "query names are the literal params[:x] of the action, in order, each once" do
  dir = posts_dir("  def index\n    # params[:no]\n    a = params[:from] || params[:to] || \"\#{params[:order]} params[:text]\"\n" \
                  "    b = params[:from]\n    c = page(params.page_number)\n    d = params[key]\n    e = other.params[:no]\n" \
                  "    params[:set] = 1 if params[:post_id] == \"1\"\n    helper\n  end\n\n  def helper = params[:hidden]")
  assert_equal ["from", "to", "order", "page", "post_id"], permits_queries(dir, "PostsController", "index")
  assert_equal ["from", "to", "order", "page"], permits_queries(dir, "PostsController", "index", ["post_id"])
end

test "the example applications' controllers" do
  blog = "examples/blog/app/controllers"
  assert_equal "article: title body @app/controllers/articles_controller.rb:112", permits_read(blog, "ArticlesController", "create")
  assert_equal "article: title body @app/controllers/articles_controller.rb:112", permits_read(blog, "ArticlesController", "update")
  assert_equal ["from", "to", "order"], permits_queries(blog, "ArticlesController", "index")
  assert_equal "comment: commenter body @app/controllers/comments_controller.rb:58", permits_read(blog, "CommentsController", "create")
  assert_equal ":  @app/controllers/comments_controller.rb:39", permits_read(blog, "CommentsController", "destroy")
  msg = permits_refusal(blog, "SetupController", "create")
  assert_includes msg, "app/controllers/setup_controller.rb:40: slice after permit drops some of the names"
  chat = "examples/chat/app/controllers"
  assert_equal "room: name kind user_ids[] @app/controllers/rooms_controller.rb:99", permits_read(chat, "RoomsController", "create")
  assert_equal "room: name kind user_ids[] @app/controllers/rooms_controller.rb:99", permits_read(chat, "RoomsController", "update")
  assert_equal ":  @app/controllers/rooms_controller.rb:81", permits_read(chat, "RoomsController", "destroy")
  assert_equal "message: body @app/controllers/messages_controller.rb:21", permits_read(chat, "MessagesController", "create")
  assert_equal "user: name webhook_url @app/controllers/admin/bots_controller.rb:14",
               permits_read(chat, "Admin::BotsController", "create")
end

# What create says when post_params, on line 6, permits title and admin and
# its own body (line 3 on) is `code`.
def used_params(code)
  dir = posts_dir("  def create\n    #{code}\n  end\n  def post_params = params.expect(post: [:title, :admin])")
  msg = permits_refusal(dir, "PostsController", "create")
  msg == "" ? permits_read(dir, "PostsController", "create").split(" @")[0].to_s : msg.delete_prefix("app/controllers/posts_controller.rb:")
end

test "a method that takes names from the permitted attributes is refused wherever they went" do
  %w[except slice select filter reject delete delete_if keep_if except! slice! select! filter! reject! compact_blank].each do |name|
    why = "3: #{name} after permit drops some of the names gen would list; permit only what the action takes"
    assert_equal why, used_params("Post.create(post_params.#{name}(\"admin\"))")
    assert_equal why, action_refusal("Post.create(params.expect(post: [:title]).to_h.#{name}(\"admin\"))")
  end
  drops = "after permit drops some"
  # What was only made from the attributes, a Hash they went into say.
  unsure = "here takes names from the permitted attributes"
  assert_includes used_params("attrs = post_params\n    attrs.delete(\"admin\") unless admin?\n    Post.create(attrs)"), "4: delete #{drops}"
  assert_includes used_params("@attrs ||= post_params\n    @attrs.delete(\"admin\")"), "4: delete #{drops}"
  assert_includes used_params("a = b = (post_params || {})\n    c = a.merge(x: 1)\n    c&.except(\"admin\")"), "5: except #{drops}"
  assert_includes used_params("attrs = if admin?\n      post_params\n    else\n      {}\n    end\n    attrs.slice(\"title\")"), "8: slice #{drops}"
  assert_includes used_params("a, b = 1, post_params\n    b.reject { |k, _| k == \"admin\" }"), "4: gen cannot tell whether reject #{unsure}"
  assert_includes used_params("Post.create({ x: 1 }.merge(post_params).except(\"admin\"))"), "3: gen cannot tell whether except #{unsure}"
  assert_includes used_params("begin\n      post_params\n    end.except(\"admin\")"), "5: gen cannot tell whether except #{unsure}"
  assert_includes used_params("Post.create(self.post_params().except(\"admin\"))"), "3: except #{drops}"
  assert_includes action_refusal("attrs = params.expect(post: [:title])\n    Post.create(attrs.except(\"admin\"))"), "4: except #{drops}"
  assert_includes action_refusal("params.expect(post: [:title]).merge(\"a\" => 1).except(\"admin\")"), "3: except #{drops}"
  assert_includes used_params("h = {}\n    h.merge!(post_params)\n    h.delete(\"admin\")"), "5: gen cannot tell whether delete #{unsure}"
  assert_includes used_params("h = {}\n    h[:a] = post_params\n    h[:a].delete(\"admin\")"), "5: gen cannot tell whether delete #{unsure}"
  assert_includes used_params("[post_params].each { |a| a.delete(\"admin\") }"), "3: gen cannot tell whether delete #{unsure}"
  assert_includes used_params("post_params.tap { |a| a.delete(\"admin\") }"), "3: gen cannot tell which names tap after permit leaves"
end

test "attributes a helper method cuts down are refused, across a parameter and an instance variable" do
  tail = "\n  def post_params = params.expect(post: [:title, :admin])"
  dir = posts_dir("  def create = Post.create(clean(post_params))\n  def clean(attrs) = attrs.except(\"admin\")#{tail}")
  assert_includes permits_refusal(dir, "PostsController", "create"), "rb:3: gen cannot tell whether except"
  dir = posts_dir("  def create\n    strip\n    load\n    strip\n  end\n  def strip = @attrs&.delete(\"admin\")\n" \
                  "  def load\n    @attrs = post_params\n  end#{tail}")
  assert_includes permits_refusal(dir, "PostsController", "create"), "rb:7: delete after permit drops"
end

test "what ordinary actions do with the permitted attributes passes" do
  ok = "post: title admin"
  assert_equal ok, used_params("@post = current_user.posts.build(post_params)\n    @post.tag!\n    @post.save && @post.reload")
  assert_equal ok, used_params("@post = Post.new post_params\n    @post.save")
  assert_equal ok, used_params("Post.create!(**post_params.merge(user: current_user))")
  assert_equal ok, used_params("attrs = post_params\n    attrs[\"user_id\"] = 1\n    @post.update(attrs)\n    attrs[\"title\"].to_s.strip")
  assert_equal ok, used_params("@post = Post.new(title: post_params[\"title\"], admin: post_params.fetch(\"admin\", nil))")
  assert_equal ok, used_params("if post_params.key?(\"title\") && @post.update(post_params)\n      head :ok\n    end")
  assert_equal ok, used_params("@post = Post.transaction do\n      attrs = post_params\n      Post.create(attrs)\n    end\n    @post.save")
end

test "a default argument is read as code, and its names are the method's" do
  why = "this permit runs only on a condition; gen cannot tell what the action takes"
  dir = posts_dir("  def create = save_post\n  def save_post(attrs = params.expect(post: [:title])) = Post.create(attrs)")
  assert_equal "app/controllers/posts_controller.rb:3: #{why}", permits_refusal(dir, "PostsController", "create")
  dir = posts_dir("  def create = save_post\n  def save_post(attrs = post_params, other: [post_params])\n    Post.create(attrs)\n" \
                  "  end\n  def post_params = params.expect(post: [:title])")
  assert_equal "app/controllers/posts_controller.rb:6: create of PostsController reaches this permit through save_post and " \
               "post_params; gen reads one in the action or in a method it calls itself",
               permits_refusal(dir, "PostsController", "create")
  dir = posts_dir("  def create(kind = other(post_params))\n    Post.create(post_params)\n  end\n" \
                  "  def post_params = params.expect(post: [:title])")
  assert_equal "post: title @app/controllers/posts_controller.rb:5", permits_read(dir, "PostsController", "create")
end

test "a permit in a block, or after a rescue, that a condition may skip is refused" do
  why = "this permit runs only on a condition; gen cannot tell what the action takes"
  assert_equal "4: #{why}", action_refusal("cached || begin\n      params.permit(:a)\n    end")
  assert_equal "4: #{why}", action_refusal("ok && Post.transaction do\n      params.permit(:a)\n    end")
  assert_equal "4: #{why}", action_refusal("Post.transaction do\n      Post.create(params.permit(:a))\n    end if admin?")
  assert_equal "4: #{why}", action_refusal("begin\n      Post.create(params.permit(:a))\n    end if admin?")
  assert_equal "4: #{why}", action_refusal("Post.transaction {\n      Post.create(params.permit(:a))\n    } unless admin?")
  assert_equal "3: #{why}", action_refusal("x = (go rescue params.permit(:x))")
  assert_equal "3: #{why}", action_refusal("go rescue Post.create(params.permit(:x))")
  assert_equal ": a", action_of("x = begin\n      go || stop\n      params.permit(:a)\n    end\n    head :ok if x")
end

test "a permit reached by send, method or an alias is refused" do
  assert_equal "3: send(:post_params) comes to a permit gen does not follow; call post_params by its name",
               used_params("Post.create(send(:post_params))")
  assert_includes used_params("Post.create(self.public_send :post_params)"), "3: public_send(:post_params) comes to"
  assert_includes used_params("run(&method(:post_params))"), "3: method(:post_params) comes to"
  dir = posts_dir("  def create = Post.create(attrs)\n  def post_params = params.permit(:x)\n  alias_method :attrs, :post_params")
  assert_equal "app/controllers/posts_controller.rb:2: attrs comes to a permit gen does not follow; call post_params by its " \
               "name", permits_refusal(dir, "PostsController", "create")
  assert_equal ": ", action_of("send(:head, :ok)")
end

test "names are told apart as Ruby does: block parameters, x ? y :z, character literals" do
  ok = "post: title admin"
  assert_equal ok, used_params("list.each { |post_params| go(post_params) }\n    Post.create(post_params)")
  assert_equal ok, used_params("list.each do |post_params|\n      go(post_params)\n    end\n    Post.create(post_params)")
  assert_equal ok, used_params("Post.create(blank? ? {} :post_params)")
  assert_equal ok, used_params("Post.create(blank? ? post_params: {})")
  assert_equal ": a", action_of("x = pick(?', ?a, 1); Post.create(params.permit(:a))")
  assert_equal ": a", action_of("x = ?'; Post.create(params.permit(:a))")
end

test "params that is a variable of the method is refused" do
  why = "params is a variable of this method here; gen reads a permit of the request's own"
  assert_equal "4: #{why}", action_refusal("params = other\n    Post.create(params.permit(:a))")
  dir = posts_dir("  def create = build(params)\n  def build(params) = params.require(:post).permit(:a)")
  assert_equal "app/controllers/posts_controller.rb:3: #{why}", permits_refusal(dir, "PostsController", "create")
end

test "create or update without a permit may not hand params on whole or read a nested level by hand" do
  why = "create of PostsController hands params on whole, or reads a nested level by hand, and gen finds no permit; name " \
        "what it takes with params.require(:key).permit(:name), params.expect(key: [:name]) or params.permit(:name)"
  assert_equal "3: #{why}", action_refusal("PostForm.new(params).save")
  assert_equal "4: #{why}", action_refusal("head :ok\n    @post = Post.from params")
  assert_equal "3: #{why}", action_refusal("Post.create(title: params.nested(:post)[:title])")
  ["params[:post][:title]", "params.fetch(:post)[:title]", "params.dig(:post, :title)", "params[\"post\"][\"title\"]"].each do |read|
    assert_equal "3: #{why}", action_refusal("Post.create(title: #{read})")
  end
  assert_equal "3: #{why}", action_refusal("Post.create(params.to_unsafe_h)")
  assert_equal "", action_refusal("Post.create(title: params[:title][0], body: params.fetch(:body), at: params.dig(:at))")
  assert_equal "3: #{why}", action_refusal("p = params\n    Post.create(title: p[:title])")
  dir = posts_dir("  def create = build\n  def build = Post.from(params)\n  def show = Post.from(params)")
  assert_equal "app/controllers/posts_controller.rb:3: #{why}", permits_refusal(dir, "PostsController", "create")
  assert_equal ":  @app/controllers/posts_controller.rb:4", permits_read(dir, "PostsController", "show")
  assert_equal ": ", action_of("Post.create(title: params[:title], file: params.nested(:post).upload(:cover))")
end

test "a permit's value handed to a keyword parameter is followed" do
  tail = "\n  def clean(attrs:, x: 1) = attrs.except(\"admin\")\n  def cut(attrs:)\n    attrs.slice(\"title\")\n  end\n" \
         "  def post_params = params.expect(post: [:title, :admin])"
  { "Post.create(clean(attrs: post_params))" => "3: gen cannot tell whether except",
    "Post.create(clean(x: 2, attrs: self.post_params))" => "3: gen cannot tell whether except",
    "Post.create(cut(attrs: post_params))" => "5: gen cannot tell whether slice",
    "Post.create(cut attrs: post_params)" => "5: gen cannot tell whether slice",
    "Post.create(cut(attrs: x ? {} :post_params))" => "5: gen cannot tell whether slice",
    "Post.create(cut(attrs:\n post_params))" => "6: gen cannot tell whether slice",
    "Post.create(\n cut(\n x: 1,\n attrs: post_params\n ))" => "9: gen cannot tell whether slice" }.each do |code, why|
    dir = posts_dir("  def create = #{code}#{tail}")
    assert_includes permits_refusal(dir, "PostsController", "create"), "posts_controller.rb:#{why}"
  end
  dir = posts_dir("  def create = Post.create(post_params, cut(attrs: :post_params))#{tail}")
  assert_equal "post: title admin @app/controllers/posts_controller.rb:7", permits_read(dir, "PostsController", "create")
end

test "a call inside a default's brackets is a call" do
  ["[1, post_params]", "{ a: 1, b: [2, post_params] }", "f(1, post_params)"].each do |default|
    dir = posts_dir("  def create = go\n  def go(a = #{default}, b = 1) = Post.create(b)\n" \
                    "  def post_params = params.expect(post: [:title])")
    assert_includes permits_refusal(dir, "PostsController", "create"), "rb:4: create of PostsController reaches this permit through go"
  end
end

test "a callback that hands params on whole is refused for create and update without a permit" do
  body = "  before_action :build, only: [:create, :show]\n  def create = @post.save\n  def show = 1\n  def update = 1\n" \
         "  def build\n    @post = Post.from(params)\n  end"
  assert_includes permits_refusal(posts_dir(body), "PostsController", "create"),
                  "rb:7: create of PostsController hands params on whole"
  assert_equal ":  @app/controllers/posts_controller.rb:4", permits_read(posts_dir(body), "PostsController", "show")
  assert_equal ":  @app/controllers/posts_controller.rb:5", permits_read(posts_dir(body), "PostsController", "update")
end

test "send and alias_method with Strings are refused as with Symbols" do
  why = "comes to a permit gen does not follow; call post_params by its name"
  assert_equal "3: send(:post_params) #{why}", used_params("Post.create(send(\"post_params\"))")
  assert_equal "3: method(:post_params) #{why}", used_params("run(&method('post_params'))")
  ["alias_method \"attrs\", \"post_params\"", "alias_method('attrs',\n               :post_params)"].each do |line|
    dir = posts_dir("  def create = Post.create(attrs)\n  def post_params = params.permit(:x)\n  #{line}")
    assert_equal "app/controllers/posts_controller.rb:2: attrs #{why}", permits_refusal(dir, "PostsController", "create")
  end
end

test "a value read by its key is no longer the permitted attributes" do
  ok = "post: title admin"
  assert_equal ok, used_params("ids = post_params[\"tag_ids\"].reject { |v| v == \"\" }")
  assert_equal ok, used_params("attrs = post_params\n    attrs[\"title\"].slice(0, 5)\n    attrs.fetch(\"title\").delete(\" \")")
  dir = posts_dir("  def create = Post.create(ids: clean(post_params[\"tag_ids\"]))\n  def clean(ids) = ids.reject { |v| v == \"\" }\n" \
                  "  def post_params = params.expect(post: [tag_ids: []])")
  assert_equal "post: tag_ids[] @app/controllers/posts_controller.rb:4", permits_read(dir, "PostsController", "create")
  assert_equal "4: gen cannot tell whether select here takes names from the permitted attributes this value was given; " \
               "call it on a value they did not go into",
               used_params("tags = Tag.build(post_params)\n    tags.select { |t| t }")
end

# The refusal of create, whose own line 3 on is `code`, when post_params
# permits meta: [:a, inner: [:b]], tags: [] and title. "" when it is read.
def nested_params(code)
  dir = posts_dir("  def create\n    #{code}\n  end\n" \
                  "  def post_params = params.expect(post: [:title, tags: [], meta: [:a, inner: [:b]]])")
  permits_refusal(dir, "PostsController", "create").delete_prefix("app/controllers/posts_controller.rb:")
end

test "a method that takes names from a permitted nested level is refused, one on a scalar or a list is not" do
  why = "after permit drops some of the names gen would list; permit only what the action takes"
  assert_equal "3: except #{why}", nested_params("Meta.new(post_params[\"meta\"].except(\"a\"))")
  assert_equal "3: except #{why}", nested_params("Meta.new(post_params.fetch(\"meta\", {}).except(\"a\"))")
  assert_equal "3: delete #{why}", nested_params("post_params.dig(\"meta\", \"inner\").delete(\"b\")")
  assert_equal "3: slice #{why}", nested_params("post_params[key].slice(\"a\")")
  assert_equal "3: except #{why}", action_refusal("params.permit(post: [:title])[\"post\"].except(\"title\")")
  unsure = "gen cannot tell whether"
  assert_includes nested_params("post_params[\"meta\"][\"inner\"].delete(\"b\")"), "3: #{unsure} delete"
  assert_includes nested_params("meta = post_params[\"meta\"]\n    meta.delete(\"a\")"), "4: #{unsure} delete"
  assert_includes nested_params("post_params[\"meta\"].values.each { |m| m.delete(\"a\") }"), "3: #{unsure} delete"
  assert_includes nested_params("clean(post_params[\"meta\"])\n  end\n  def clean(meta)\n    meta.slice(\"a\")"), "6: #{unsure} slice"
  assert_equal "", nested_params("Meta.new(post_params[\"meta\"].merge(x: 1))\n    post_params[\"meta\"].each { |k, v| log(k, v) }")
  assert_equal "", nested_params("post_params[\"tags\"].reject { |t| t }\n    post_params.fetch(\"title\").delete(\" \")")
  assert_equal "", nested_params("post_params.dig(\"meta\", \"a\").slice(0, 5)\n    post_params[\"meta\"][\"a\"].slice(0, 5)")
  assert_includes nested_params("post_params[\"meta\"][\"0\"].delete(\"a\")"), "3: #{unsure} delete"
end

Cybertrain::Test.run!
