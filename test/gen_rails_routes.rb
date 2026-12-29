require "tmpdir"
require "cybertrain/test"
require "cybertrain/generator"

# config/routes.rb as a Rails application writes it (docs/design.md D272).
# test/fixtures/rails_routes holds the forms and Rails 8.1.1's own table of
# them (script/compare-routes --table); this program compares, without Rails.
# cybertrain-test: standalone -- a bundle moves the requires of the fixture's routes above the Dir.chdir they need (D143)

# As bin/gen.rb does: the files draw names, then config/routes.rb; gen stands
# in the application's directory.
require_relative "fixtures/rails_routes/gen/route_files"
Dir.chdir("test/fixtures/rails_routes")
require_relative "fixtures/rails_routes/config/routes"
RAILS_ROUTES = Cybertrain::Routes.specs.dup
RAILS_NOTICES = Cybertrain::Routes.notices.dup
RAILS_TABLE = File.read("rails_table.txt")
Dir.chdir("../../..")

# Whether a route is one of the environment's: gen draws all in one table,
# with a check of the environment.
def drawn_in?(spec, env)
  check = spec.request_check_source
  return true unless check.include?("Cybertrain.env ")
  return check.include?("Cybertrain.env == \"#{env}\"") if check.include?("Cybertrain.env ==")

  !check.include?("Cybertrain.env != \"#{env}\"")
end

def defaults_text(spec)
  pairs = Array.new(0) { "" }
  spec.defaults_source.scan(/\.with_param\("(\w+)", "([^"]*)"\)/) { |pair| pairs << "#{pair[0]}=#{pair[1]}" }
  pairs.sort.join("&")
end

# "/\\A(?:\\d+)\\z/" as the table has it, "/\\d+/0".
def pattern_text(literal)
  close = literal.rindex("/").to_i
  source = literal[1, close - 1].to_s.gsub("\\/", "/")
  source = source[5, source.size - 8].to_s if source.start_with?("\\A(?:") && source.end_with?(")\\z")
  flags = literal[close + 1, literal.size].to_s
  options = (flags.include?("i") ? 1 : 0) + (flags.include?("x") ? 2 : 0) + (flags.include?("m") ? 4 : 0)
  "/#{source}/#{options}".gsub("|", " ")
end

# What the route asks of a request, as the table has it.
def asked_text(spec)
  asked = Array.new(0) { "" }
  spec.constraint_source.split(".constrain(").each do |call|
    next if call.empty?

    mark = call.index(", ").to_i
    asked << "#{call[1, mark - 2]}=#{pattern_text(call[mark + 2, call.size - mark - 3].to_s)}"
  end
  asked << "format=#{pattern_text(spec.format_source)}" unless spec.format_source.empty?
  spec.request_check_source.split(" && ").each do |check|
    next if check.include?("Cybertrain.env ")

    if check.start_with?("ctx.request.")
      words = check[12, check.size].to_s.split(" == ")
      asked << "#{words[0].to_s.delete_suffix(".to_s")}=#{words[1].to_s.delete("\"")}"
    elsif check.start_with?("/")
      mark = check.index(".match?(ctx.request.").to_i
      asked << "#{check[mark + 20, check.size].to_s.split(".")[0]}=#{pattern_text(check[0, mark].to_s)}"
    else
      asked << check.split(".")[0].to_s
    end
  end
  asked.sort.join("&")
end

# The rows of one environment in Rails' table.
def rails_rows(env)
  rows = Array.new(0) { [""] }
  here = false
  RAILS_TABLE.split("\n").each do |line|
    if line.start_with?("== ")
      here = line == "== #{env}"
    elsif here
      rows << line.split("|", -1)
    end
  end
  rows
end

%w[development test production].each do |env|
  test "Rails' own table in #{env}: every route, and the order of each verb's" do
    ours = RAILS_ROUTES.select { |spec| drawn_in?(spec, env) }
    rows = rails_rows(env)
    %w[GET POST PATCH PUT DELETE ANY].each do |verb|
      expected = rows.select { |row| row[0] == verb }.map { |row| row[1, 5].join("|") }
      actual = ours.select { |spec| spec.verb == verb }.map do |spec|
        target = spec.redirect_location.empty? ? "#{spec.controller}##{spec.action}" : "redirect"
        [spec.pattern, target, spec.takes_format ? "any" : "none", defaults_text(spec),
         asked_text(spec)].join("|")
      end
      assert_equal expected.join("\n"), actual.join("\n")
    end
  end

  test "Rails' helper names in #{env}" do
    paths = { "" => "" }
    RAILS_ROUTES.each do |spec|
      spec.helper_names.each { |name| paths[name] = spec.pattern if drawn_in?(spec, env) }
    end
    rails_rows(env).each do |row|
      next if row[6] == ""

      assert_equal "#{row[6]} #{row[1]}", "#{row[6]} #{paths.fetch(row[6], "none")}"
    end
  end
end

test "the generated file of all of it" do
  # A snapshot of the lines with something besides a path and an action.
  source = Cybertrain::Gen::RoutesEmitter.emit(RAILS_ROUTES)
  source.split("\n").each do |line|
    puts line.strip if line.include?("router.add_action") && (!line.end_with?(" }") || line.include?(".check_request"))
  end
  assert source.include?("def flag_post_comment_path(post, comment, options = {})"), "def flag_post_comment_path(post, comment, options = {})"
  assert source.include?("def print_article_path(article, options = {})"), "def print_article_path(article, options = {})"
  assert source.include?("def localized_guide_path(locale, guide, options = {})"), "def localized_guide_path(locale, guide, options = {})"
  # Rails' name of a route straight inside a singular resource, and the one
  # CyberTrain gave it.
  assert source.include?("def card_profile_path(options = {})"), "def card_profile_path(options = {})"
  assert source.include?("def profile_card_path(options = {})"), "def profile_card_path(options = {})"
  assert_equal 1, source.scan("def posts_path(").size
end

test "a route that is elsewhere than in CyberTrain 0.6 is told" do
  # The arguments of a constraint's object are in the source of the block,
  # which gen reads under CRuby alone (test/cruby/route_blocks.rb).
  RAILS_NOTICES.each { |text| puts text unless text.include?("the server makes its own") }
end

def draw_text(&block)
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw(&block)
  Cybertrain::Routes.specs.map { |spec| "#{spec.verb} #{spec.pattern} #{spec.controller}##{spec.action} #{spec.helper_names.join(",")}".strip }
end

test "a block with an argument and one without mix at any depth" do
  with = draw_text do |map|
    map.namespace :admin do |admin|
      admin.resources :posts, only: [:show] do |posts|
        posts.resources(:comments, only: [:index]) { |comments| comments.get :recent, on: :collection }
        posts.member { |m| m.get :preview }
      end
    end
  end
  without = draw_text do
    namespace :admin do
      resources :posts, only: [:show] do
        resources(:comments, only: [:index]) { get :recent, on: :collection }
        member { get :preview }
      end
    end
  end
  mixed = draw_text do
    namespace :admin do |admin|
      resources :posts, only: [:show] do |posts|
        admin.resources(:comments, only: [:index]) { posts.get :recent, on: :collection }
        member { |m| m.get :preview }
      end
    end
  end
  assert_equal with.join("\n"), without.join("\n")
  assert_equal with.join("\n"), mixed.join("\n")
  assert_equal 4, with.size
end

test "a name derived where Rails has none gives way to a route that asks for it" do
  # "/robots.txt" is unnamed in Rails; robots_txt is CyberTrain's.
  lines = draw_text do
    get "/robots.txt", to: "files#robots"
    get "/txt", to: "files#txt", as: "robots_txt"
    get "/post/:id", to: "files#post"
    resources :post_ids, only: [:show]
    get "/2026/report", to: "reports#show"
  end
  assert_equal "GET /robots.txt files#robots\nGET /txt files#txt robots_txt\nGET /post/:id files#post\n" \
               "GET /post_ids/:id post_ids#show post_id\nGET /2026/report reports#show", lines.join("\n")
end

test "the same resource twice: the first has the names, a second as: is refused" do
  lines = draw_text do
    resources :tags, only: [:index]
    resources :tags, only: [:index, :show]
  end
  assert_equal "GET /tags tags#index tags\nGET /tags tags#index\nGET /tags/:id tags#show tag", lines.join("\n")
  message = assert_raises("ArgumentError") do
    draw_text do
      get "/a", to: "a#a", as: :same
      get "/b", to: "b#b", as: "same"
    end
  end
  assert_equal "route name 'same' is already in use (GET /b)", message
end

test "a default is the same however it is written, and a list is refused" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    scope defaults: { a: "x", b: 1, c: true, d: false, e: nil, f: :sym } do
      get "/x", to: "x#y", defaults: { b: "in\"ner" }
    end
  end
  puts Cybertrain::Routes.specs[0].defaults_source
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { get "/x", to: "x#y", defaults: { a: ["b"] } }
  end
  assert_includes message, "defaults: a: takes a String, a Symbol, a number, true, false or nil"
end

# With the mapper by its argument: Spinel does not know the self of a block
# nested in one that is handed on inside begin or another block.
def refusal(&block)
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") { Cybertrain::Routes.draw(&block) }
  puts message
end

test "what is refused, and how" do
  refusal { resources :posts, only: [:indx] }
  refusal { resources :posts, onyl: :index }
  refusal { get "/x(/:y", to: "x#y" }
  refusal { |map| map.member { |m| m.get :x } }
  refusal { |map| map.nested { |m| m.get :x } }
  refusal { |map| map.new { |fresh| fresh.get :x } }
  refusal { concern :x }
  refusal { scope path_names: "new" }
end

# --- config/routes/*.rb, which gen has built in -----------------------------

RouteFiles = Cybertrain::Gen::RouteFiles

test "gen/route_files.rb and gen/routes of the fixture are what gen writes" do
  root = "test/fixtures/rails_routes"
  assert_equal "", RouteFiles.bring_up(root, false).join(" ")
  assert_equal RouteFiles.stamp(root), Cybertrain::Gen::Mapper.new([]).route_files_stamp
  # The second line of the file is the second of the copy.
  copy = File.read("#{root}/gen/routes/api/v1.rb").split("\n")
  assert_equal "class Cybertrain::Gen::Mapper; def draw_api__v1__file; namespace :v1 do", copy[0]
  assert_equal "  resources :widgets, only: [:index, :show], param: :key", copy[1]
end

# An application of files to draw, in build/.
FILES_ROOT = "build/rails_routes_test"

def put_file(path, text)
  RouteFiles.make_directory(File.dirname("#{FILES_ROOT}/#{path}"))
  File.write("#{FILES_ROOT}/#{path}", text)
end

test "a changed, an added and a removed file change the copies and the stamp" do
  Dir.glob("#{FILES_ROOT}/**/*.rb").each { |path| File.delete(path) }
  put_file("bin/gen.rb", "require_relative \"../config/routes\"\n")
  put_file("config/routes/part.rb", "resources :a\n")
  RouteFiles.sync(FILES_ROOT)
  assert !File.exist?("#{FILES_ROOT}/gen/route_files.rb"), "nothing without the line in bin/gen.rb"

  put_file("bin/gen.rb", "require_relative \"../gen/route_files\"\nrequire_relative \"../config/routes\"\n")
  RouteFiles.sync(FILES_ROOT)
  assert_equal "", RouteFiles.bring_up(FILES_ROOT, false).join(" ")
  first = RouteFiles.stamp(FILES_ROOT)
  puts File.read("#{FILES_ROOT}/gen/route_files.rb")

  put_file("config/routes/part.rb", "resources :b")
  put_file("config/routes/more/api.rb", "")
  assert_equal "gen/routes/more/api.rb gen/routes/part.rb gen/route_files.rb", RouteFiles.bring_up(FILES_ROOT, false).join(" ")
  assert first != RouteFiles.stamp(FILES_ROOT), "another stamp"
  RouteFiles.bring_up(FILES_ROOT, true)
  assert_equal "class Cybertrain::Gen::Mapper; def draw_part__file; resources :b\nnil; end; end\n" \
               "# Generated by `spin run gen` from config/routes/part.rb. Do not edit.\n",
               File.read("#{FILES_ROOT}/gen/routes/part.rb")

  File.delete("#{FILES_ROOT}/config/routes/part.rb")
  put_file("gen/routes/own.rb", "# the application's own\n")
  assert_equal "gen/route_files.rb gen/routes/part.rb", RouteFiles.bring_up(FILES_ROOT, true).join(" ")
  assert_equal "", RouteFiles.bring_up(FILES_ROOT, false).join(" ")
  assert File.exist?("#{FILES_ROOT}/gen/routes/own.rb"), "own.rb stays"
end

# The copies' lines and what gen/route_files.rb says of a file without one.
def draw_line(name)
  RouteFiles.bring_up(FILES_ROOT, true)
  index = File.read("#{FILES_ROOT}/gen/route_files.rb")
  index.split("\n").find { |line| line.include?("when #{name.inspect} then") }.to_s.strip
end

test "any name of a file, and two that would be one" do
  put_file("config/routes/my-part.rb", "")
  put_file("config/routes/more__api.rb", "")
  puts draw_line("my-part"), draw_line("more/api"), draw_line("more__api")
  File.delete("#{FILES_ROOT}/config/routes/my-part.rb")
  File.delete("#{FILES_ROOT}/config/routes/more__api.rb")
end

test "what a method cannot hold is refused by its line, and gen has no copy of it" do
  ["get \"/a\"\nclass Foo\nend\n", "module Foo\nend\n", "\n\nLIMIT = 3\n", "x, LIMIT = 1, 3\n"].each do |text|
    put_file("config/routes/part.rb", text)
    puts draw_line("part")
    assert !File.exist?("#{FILES_ROOT}/gen/routes/part.rb"), "no copy"
  end
  # The words differ by the parser, CRuby's or Spinel's.
  put_file("config/routes/part.rb", "get \"/a\"\nget )\n")
  assert_includes draw_line("part"), "then raise ArgumentError, \"config/routes/part.rb:2: "
  ["text = <<~TEXT\n  X = 1\nTEXT\nX == 1\n", "text = 'a\nX = 1\n'\n", "\uFEFFget \"/a\"\n"].each do |text|
    put_file("config/routes/part.rb", text)
    puts draw_line("part")
  end
end

test "a comment of =begin, __END__, and paths from the file itself" do
  put_file("config/routes/more/part.rb",
           "=begin\nclass Foo\n=end\nrequire_relative \"../x\"\nputs __FILE__, __dir__\n__END__\nLIMIT = 1\n")
  puts draw_line("more/part"), File.read("#{FILES_ROOT}/gen/routes/more/part.rb")
  File.delete("#{FILES_ROOT}/config/routes/more/part.rb")
end

test "the line for bin/gen.rb" do
  put_file("bin/gen.rb", "require \"cybertrain/generator\"\nrequire_relative \"../config/routes\"\n")
  assert_equal :inserted, RouteFiles.insert_line(FILES_ROOT)
  assert_equal :there, RouteFiles.insert_line(FILES_ROOT)
  puts File.read("#{FILES_ROOT}/bin/gen.rb")
  put_file("bin/gen.rb", "exit\n")
  assert_equal :nowhere, RouteFiles.insert_line(FILES_ROOT)
end

test "the line of a file among the frames of an error" do
  frames = ["cybertrain/generator/routes_dsl.rb:12:in 'x'", "/app/gen/routes/api/v1.rb:7:in 'draw'", "config/routes.rb:3"]
  assert_equal ":7", RouteFiles.line_in("api/v1", frames)
  assert_equal "", RouteFiles.line_in("v2", frames)
end

test "a file drawn: any Ruby, and errors that name the file" do
  lines = draw_text do
    namespace(:in) { draw "parts/ruby" }
    draw "parts/ruby"
  end
  puts lines.join("\n")
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") { Cybertrain::Routes.draw { draw "parts/wrong" } }
  # A program built without debug information knows no line.
  assert message.start_with?("config/routes/parts/wrong.rb:3: ") || message.start_with?("config/routes/parts/wrong.rb: "), message
  assert_includes message, ": resources :b: unknown option onyl:"
  refusal { draw :nowhere }
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") { Cybertrain::Routes.draw { draw "parts/again" } }
  assert message.end_with?(": draw(\"parts/again\"): config/routes/parts/again.rb is being drawn already"), message
end

# --- constraints: none is lost ----------------------------------------------

def asked_lines(&block)
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw(&block)
  Cybertrain::Routes.specs.each do |spec|
    puts "#{spec.verb} #{spec.pattern} #{asked_text(spec)}".strip
  end
  Cybertrain::Routes.notices.each { |text| puts "note: #{text}" }
end

test "a block with constraints inside member, collection and the rest keeps them" do
  # A compiled gen takes an object when the routes' files show `Name.new`,
  # twice for two.
  shown = "#{Dir.tmpdir}/cybertrain-#{Process.pid}-seen.rb"
  File.write(shown, "constraints(SeenConstraint.new) { }\n" * 2)
  Cybertrain::Gen::RouteFiles.sources = [shown]
  asked_lines do
    resources :posts, only: [] do
      member { constraints(SeenConstraint.new) { get "secret" } }
      collection { constraints(subdomain: "a") { get "list" } }
      constraints(post_id: /\d+/) { get "deep"; resources :tags, only: :show }
    end
    constraints(id: /\d+/, host: "h") do
      resources(:notes, only: :show) { resources :lines, only: :show }
      constraints(id: /[a-c]/) { get "/x/:id", to: "x#y" }
    end
    constraints(domain: /[a-z]+/) { get "/of/:domain", to: "x#y" }
    constraints(SeenConstraint.new) { jobs_page "/jobs", before_action: :require_admin }
  end
  File.delete(shown)
end

test "a constraint that no route met is told" do
  asked_lines { scope(constraints: { idd: /1/ }) { get "/x", to: "x#y" } }
end

test "constraints that cannot be held are refused" do
  refusal { |map| map.constraints(id: "1") { |m| m.get "/x/:id", to: "x#y" } }
  refusal { get "/x", to: "x#y", format: false, constraints: { format: /json/ } }
end

test "a level inside itself is refused, as Rails does" do
  refusal { |map| map.resources(:posts) { |posts| posts.member { |m| m.get "x", on: :member } } }
  refusal { |map| map.resources(:posts) { |posts| posts.member { |m| m.member { |n| n.get "x" } } } }
  refusal { |map| map.resources(:posts) { |posts| posts.collection { |m| m.member { |n| n.get "x" } } } }
  refusal { |map| map.resources(:posts) { |posts| posts.new { |m| m.get "x", on: :collection } } }
end

# --- names and paths that were an application's --------------------------------

test "a direct keeps its name before a redirect of the same word" do
  first = draw_text do
    get "/docs", to: redirect("/x")
    direct(:docs) { "https://example.com" }
  end
  second = draw_text do
    direct(:docs) { "https://example.com" }
    get "/docs", to: redirect("/x")
  end
  assert_equal "GET /docs #", first.join
  assert_equal first.join, second.join
end

test "roots, slashes, and what is told of them" do
  lines = draw_text do
    resources :posts, only: [] do
      root "home#index"
      member { root "home#member" }
      collection { root "home#all" }
    end
    resource(:session, only: []) { root "home#session" }
    namespace(:n) { get "/", to: "x#y" }
    get "/a//b/", to: "x#z"
    get "/c", to: "x#c", as: ""
    resources :empty, path: "", only: [:index, :edit]
    resource :box, only: :show, except: [:index, :show]
  end
  puts lines.join("\n")
  Cybertrain::Routes.notices.each { |text| puts "note: #{text}" }
end

test "internal: is Rails' own mark, no parameter of the action" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { get "/about", to: "pages#about", internal: true }
  assert_equal "", Cybertrain::Routes.notices.join
  assert_equal "", Cybertrain::Routes.specs.first.defaults_source
end

# --- the argument of a concern and of with_options ----------------------------

# Rails' names, and what gen says of the helpers that were others: a link of
# `avatar_path` goes elsewhere, and only gen can tell.
test "a resource in a member or collection block: every helper that changed is told" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resource(:session, only: :show) { member { resource(:avatar, only: [:show]) } }
    resource(:avatar, only: [:show])
  end
  puts Cybertrain::Routes.specs.map { |spec| "#{spec.verb} #{spec.pattern} #{spec.helper_names.join(" ")}" }
  Cybertrain::Routes.notices.each { |text| puts "note: #{text}" }
  notes = Cybertrain::Routes.notices.join("\n")
  assert notes.include?("avatar_path is /session/avatar (it was /avatar up to")
  assert notes.include?("session_avatar_path is gone (it was /session/avatar up to")
  assert notes.include?("that path has no helper now")

  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources(:posts, only: :show) { collection { resources(:comments, only: [:index]) } }
    resources(:comments, only: [:index])
  end
  puts Cybertrain::Routes.specs.map { |spec| "#{spec.verb} #{spec.pattern} #{spec.helper_names.join(" ")}" }
  Cybertrain::Routes.notices.each { |text| puts "note: #{text}" }
  notes = Cybertrain::Routes.notices.join("\n")
  assert notes.include?("comments_path is /posts/comments (it was /comments up to")
  assert notes.include?("post_comments_path is gone (it was /posts/:post_id/comments up to")
end

test "the helpers a root, an action's own path and as: \"\" change are told" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :posts, only: :show do
      root "home#index"
      get :show, on: :collection
    end
    resource :session, only: :show do
      get "x/:id", as: "", on: :member, to: "home#index"
      get "y/:id", as: "", on: :member, to: "home#index"
    end
    direct(:session_x) { "/elsewhere" }
  end
  puts Cybertrain::Routes.specs.map { |spec| "#{spec.verb} #{spec.pattern} #{spec.helper_names.join(" ")}" }
  Cybertrain::Routes.notices.each { |text| puts "note: #{text}" }
  assert Cybertrain::Routes.notices.join("\n").include?("session_path is /session/x/:id (it was /session up to")
  assert_equal ["session_x"], Cybertrain::Routes.direct_names
end

test "a block that uses up what stands outside it is drawn, and not compared" do
  Cybertrain::Routes.reset!
  names = %w[cats]
  Cybertrain::Routes.draw do
    resource(:session, only: []) { member { resources names.shift.to_sym, only: :index } }
  end
  assert_equal ["/session/cats"], Cybertrain::Routes.specs.map { |spec| spec.pattern }
  assert Cybertrain::Routes.notices.join.include?("compare them yourself")
end

test "constraints that hold for more than before are told" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources(:posts, only: [:show]) { constraints(id: /\d+/) { resources(:comments, only: [:index]) } }
    constraints(id: /\d+/) { resources(:cats, only: [:show]) { resources(:toys, only: [:index]) } }
    constraints(subdomain: "adm") { jobs_page "/jobs", before_action: :staff }
  end
  puts Cybertrain::Routes.notices
  assert_equal 2, Cybertrain::Routes.notices.size
end

test "nothing is told of routes that are as they were" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources(:posts) { member { get :preview } }
    resource(:session) { member { get :card, to: "home#index" } }
  end
  assert_equal [], Cybertrain::Routes.notices
end

test "a concern's argument is its options and its mapper" do
  lines = draw_text do
    concern(:forwarded) { |options| resources :comments, options }
    concern(:splat) { |options| resources :images, **options.merge(path: "pics") }
    concern(:mapper) { |m| m.resources :links, only: m.fetch(:only, [:show]) }
    concern(:bare) { |posts| posts.get :rating }
    concern(:asks) { |options| get :asked if options.key?(:asked) && !options.empty? && options[:none].nil? }
    concern(:parts) { |options| resources :parts, **options.slice(:only); resources :rest, **options.except(:path) }
    resources :posts, only: [], concerns: :bare do
      concerns :forwarded, :splat, only: :index
      concerns :mapper
      concerns :asks, asked: 1
      concerns :parts, only: :show, path: "p"
    end
  end
  puts lines.join("\n")
end

test "with_options: its argument alone, or all of a block without one" do
  lines = draw_text do
    with_options only: :index do |listed|
      listed.resources(:a) { resources :aa, only: :show }
      resources :b, only: :new
      listed.with_options(module: :m) { |both| both.resources :c }
    end
    with_options(only: :index) { resources(:d) { resources :dd } }
  end
  puts lines.join("\n")
end

test "Rails.env outside the draw block is refused" do
  Cybertrain::Routes.reset!
  puts assert_raises("ArgumentError") { Rails.env.production? }
end

test "one name for two paths in two environments is refused" do
  refusal do
    if Rails.env.production?
      get "/a", to: "x#a", as: :x
    else
      get "/b", to: "x#b", as: :x
    end
  end
end

Cybertrain::Routes.reset!
Cybertrain::Test.run!
