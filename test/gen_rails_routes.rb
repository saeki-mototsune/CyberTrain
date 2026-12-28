require "cybertrain/test"
require "cybertrain/generator"

# config/routes.rb as a Rails application writes it (docs/design.md D271).
# test/fixtures/rails_routes holds the forms and Rails 8.1.1's own table of
# them (script/compare-routes --table); this program compares, without Rails.

# The fixture draws its config/routes/*.rb from the application's directory.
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
    %w[GET POST PATCH PUT DELETE].each do |verb|
      expected = rows.select { |row| row[0] == verb }.map { |row| row[1, 4].join("|") }
      actual = ours.select { |spec| spec.verb == verb }.map do |spec|
        [spec.pattern, "#{spec.controller}##{spec.action}", spec.takes_format ? "any" : "none", defaults_text(spec)].join("|")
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
      next if row[5] == ""

      assert_equal "#{row[5]} #{row[1]}", "#{row[5]} #{paths.fetch(row[5], "none")}"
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
  RAILS_NOTICES.each { |text| puts text }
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

def refusal(&block)
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") { Cybertrain::Routes.draw(&block) }
  puts message
end

test "what is refused, and how" do
  refusal { resources :posts, only: [:indx] }
  refusal { resource :post, except: :index }
  refusal { resources :posts, onyl: :index }
  refusal { get "/x", to: "x#y", acts: "z" }
  refusal { get "/x(/:y)", to: "x#y" }
  refusal { |map| map.member { |m| m.get :x } }
  refusal { |map| map.nested { |m| m.get :x } }
  refusal { |map| map.new { |fresh| fresh.get :x } }
  refusal { concern :x }
  refusal { scope path_names: "new" }
  refusal { draw :nowhere }
end

# --- config/routes/*.rb, which gen reads ------------------------------------

def draw_file(text)
  Dir.mkdir("build") unless Dir.exist?("build")
  root = "build/rails_routes_test"
  ["#{root}", "#{root}/config", "#{root}/config/routes"].each { |dir| Dir.mkdir(dir) unless Dir.exist?(dir) }
  File.write("#{root}/config/routes/part.rb", text)
  before = Dir.pwd
  Dir.chdir(root)
  message = ""
  begin
    lines = draw_text { draw :part }
  rescue ArgumentError => e
    lines = Array.new(0) { "" }
    message = e.message
  end
  Dir.chdir(before)
  message == "" ? lines.join("\n") : message
end

test "a file of config/routes is refused by its line, never drawn in part" do
  puts draw_file("resources :a\nmount Engine => '/x'\n")
  puts draw_file("resources :a, constraints: { id: Tag::FORMAT }\n")
  puts draw_file("\n\nresources :a do\n  if Setting.on?\n    get :x\n  end\nend\n")
  puts draw_file("names.each { |x| resources x }\n")
  puts draw_file("get \"/x\#{y}\", to: \"x#y\"\n")
  puts draw_file("def helper\nend\n")
  puts draw_file("get '/x', to: ->(env) { [200, {}, []] }\n")
  puts draw_file("resources :a do\n  get :b, as: 'B C'\nend\n")
  puts draw_file("resources :a do\n")
  puts draw_file("draw :part\n")
  puts draw_file("get :a, :b, to: 'x#y'\n")
  puts draw_file("get '/x', to: 'x#y' rescue nil\n")
end

test "a file of config/routes: a trailing comma, a heredoc's absence, words and escapes" do
  puts draw_file("resources(\n  :a,\n  :b,\n  only: [\n    :show,\n  ],\n)\nget('/it\\'s', to: \"x#y\", as: :it)\n")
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
