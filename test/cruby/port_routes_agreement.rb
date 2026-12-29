require "cybertrain/test"
require "cybertrain/cli/port/scan/controllers"
require "cybertrain/generator"
require_relative "support/port_marks"

# The report of `cybertrain port` and gen on the same lines of
# config/routes.rb: what gen draws is not reported, and what it refuses is,
# under a rule that says what to write.
module RoutesAgreement
  # Each is the body of the routes' block, `\n` a new line. `#>` names the
  # rule of a form that gen refuses, `#~` that of one it draws and which has
  # to be looked at all the same.
  FORMS = <<~'RUBY'.lines(chomp: true).freeze
    root "a#b"
    root to: "a#b"
    get "up" => "rails/health#show", as: :rails_health_check
    get "manifest" => "rails/pwa#manifest", as: :pwa_manifest #> pwa
    resources :posts, only: :show
    resources :posts, except: ["show", "index"]
    resources(:posts) { resources :comments }
    get "a" => "a#b"
    get "a" => "a#b", "c" => "a#c" #> hash_rocket
    get "a", to: "a#b", as: :c
    get "a", to: "a#b", as: nil
    resources :posts, :comments\n  get :a, :b, controller: :posts
    get "photos/my-search"
    resources(:posts) { get :preview, on: :member }
    get "a", controller: "posts", action: :a
    match "a", to: "a#b", via: [:get, :post]
    match "a", to: "a#b", via: :all
    get "a", to: "a#b", format: "json"
    resources :posts, format: :json
    get "a", to: "a#b", format: /json|html/
    resources :posts, module: :admin
    resources(:posts) { scope(module: :posts) { resource :pin } }
    resources(:posts) { namespace(:admin) { resources :notes } }
    resources(:posts) { nested { scope("x") { resources :notes } } }
    resources :posts, path: "p", path_names: { new: "make" }
    resources :posts, as: :articles
    defaults(format: :json) { get "a", to: "a#b" }
    get "a", to: "a#b", defaults: { x: 1, y: nil }
    get "a", to: "a#b", kind: "x"
    get "a", to: "a#b", defaults: { x: { y: 1 } } #> defaults
    get "a", to: "a#b", defaults: { x: [1] } #> defaults
    get "a", to: "a#b", x: ["1"] #> defaults
    scope(defaults: { x: [1] }) { get "a", to: "a#b" } #> defaults
    defaults(x: [1]) { get "a", to: "a#b" } #> defaults
    resources(:posts, shallow: true) { resources :comments }
    shallow { resources(:posts) { resources :comments } }
    controller(:posts) { get "a", action: :a }
    scope(controller: :posts) { get "a", action: :a }
    resources(:posts) { new { get :preview }; get :x, on: :new }
    get "a(/:page)", to: "a#b"
    get "/@:id", to: "a#b"
    get "/:id.png", to: "a#b"
    constraints(->(r) { r.host == "a" }) { get "a", to: "a#b" }
    constraints(->(params, r) { params[:id] == r.host }) { get "a", to: "a#b" }
    constraints(lambda { |r| r.host == "a" }) { get "a", to: "a#b" }
    constraints(proc { |r| r.host == "a" }) { get "a", to: "a#b" } #> constraint_lambda
    get "a", to: "a#b", constraints: proc { |r| r.host == "a" }
    constraints(method(:puts)) { get "a", to: "a#b" } #> constraint_lambda
    constraints(File.method(:exist?)) { get "a", to: "a#b" }
    hosts = ["a"]\n  constraints(->(r) { hosts.include?(r.host) }) { get "a", to: "a#b" } #> closure
    hosts = ["a"]\n  ours = lambda { |r| hosts.include?(r.host) }\n  get "a", to: "a#b", constraints: ours #> closure
    HOSTS = %w[a]\n  constraints(->(r) { HOSTS.include?(r.host) }) { get "a", to: "a#b" } #> closure
    HOSTS = %w[a]\n  constraints(->(r) { !defined?(::HOSTS) }) { get "a", to: "a#b" } #> closure
    HOSTS = %w[a]\n  hosts = HOSTS\n  constraints(host: HOSTS.first) { get "a", to: "a#b" }
    HOSTS = %w[a]\n  constraints(->(r) { r.host == "HOSTS" || r.host == Level::HOSTS }) { get "a", to: "a#b" }
    NEWS = "/b"\n  get "a", to: redirect { |p, _r| NEWS } #> closure
    constraints(lambda { it.ssl? }) { get "a", to: "a#b" } #> closure
    constraints(lambda { _1.ssl? }) { get "a", to: "a#b" } #> closure
    constraints(->(r) { %w[a].any? { _1 == r.host } }) { get "a", to: "a#b" }
    constraints(->(it) { it.ssl? }) { get "a", to: "a#b" }
    @open = false\n  constraints(->(r) { !@open }) { get "a", to: "a#b" } #> closure
    $open = false\n  constraints(->(r) { !$open }) { get "a", to: "a#b" } #> closure
    constraints(->(r) { @hits ||= 1 }) { get "a", to: "a#b" } #> closure
    constraints(->(r) { !instance_variable_get(:@open) }) { get "a", to: "a#b" } #> closure
    constraints(->(r) { "#@open" == r.host }) { get "a", to: "a#b" } #> closure
    constraints(->(r) { r.host =~ /(a)/ && $1 && $~ && $stdout }) { get "a", to: "a#b" }
    def open?(r) = false\n  constraints(->(r) { open?(r) }) { get "a", to: "a#b" } #> closure
    def open?(r) = false\n  constraints(->(r) { !self.open?(r) }) { get "a", to: "a#b" } #> closure
    def open?(r) = false\n  constraints(->(r) { [r].any?(&method(:open?)) }) { get "a", to: "a#b" } #> closure
    def host = "a"\n  constraints(->(r) { host = r.host; host == "a" }) { get "a", to: "a#b" }
    @to = "/b"\n  get "a", to: redirect { |p, _r| @to } #> closure
    get "a/:id", to: "a#b", as: :a\n  @kind = 1\n  direct(:p) { |post| a_path(post, kind: @kind) } #> direct
    ours = ->(r) { r.host == "a" }\n  get "a", to: "a#b", constraints: ours
    constraints(->(r, *) { r }) { get "a", to: "a#b" } #> closure
    get "a", to: "a#b", constraints: ->(r) { [r].any? { |one| one.host == r.host } }
    constraints(Strict.new) { get "a", to: "a#b" } #~ constraint_class
    get "a", to: "a#b", constraints: Strict #~ constraint_class
    get "a/:id", to: "a#b", id: /\d+/
    get "a/:id", to: "a#b", constraints: { id: /%40.*/ } #~ encoded_pattern
    get "a/:id", to: "a#b", id: /%40.*/ #~ encoded_pattern
    scope(constraints: { id: /%40.*/ }) { get "a/:id", to: "a#b" } #~ encoded_pattern
    get "a/:id", to: "a#b", id: /(?:%40|@).*/
    get "%40:id", to: "a#b" #~ encoded_pattern
    constraints(ip: /1/, protocol: "https", port: 80, method: "GET", user_agent: /x/, remote_ip: "1") { get "a", to: "a#b" }
    constraints(fullpath: /%40/) { get "a", to: "a#b" }
    constraints(params: { a: 1 }) { get "a", to: "a#b" } #> constraint_request
    constraints(session: true) { get "a", to: "a#b" } #> constraint_request
    constraints(subdomains: ["a"]) { get "a", to: "a#b" } #> constraint_request
    constraints(subdomain: ->(s) { s == "a" }) { get "a", to: "a#b" } #> constraint_request
    constraints(format: :json) { get "a", to: "a#b" }
    get "a/:session", to: "a#b", constraints: { session: /\d+/ }
    get "a", to: redirect(path: "/b", status: 302)
    get "a/:x", to: redirect { |p, r| "/#{p[:x]}" }
    get "a/:x", to: redirect(status: 302) { |p, _r| "/#{p[:x]}" }
    b = "/b"\n  get "a", to: redirect(b)
    b = "/b"\n  get "a", to: redirect { |p, _r| b } #> closure
    get "a", to: redirect(Strict.new) #~ constraint_class
    direct(:home) { "https://x.example/" }
    get "a/:id", to: "a#b", as: :a\n  direct(:p) { |post, options| a_path(post, options) }
    get "a/:id", to: "a#b", as: :a\n  direct(:p) { |post| route_for(:a, post) }
    direct(:p) { |post| "https://x.example/" }
    direct(:p) { |post, **options| "/x" } #> direct
    direct(:p, host: "x.example") { |options| "/x" } #> direct
    direct(:p) { |post| [:edit, post] } #> direct
    direct(:p) { { controller: "posts", action: "index" } } #> direct
    resource :basket\n  resolve("Basket") { [:basket] }
    resource :basket\n  resolve("Basket") { |basket, options| [:basket, options] }
    resource :basket\n  resolve("Basket") { |b| [:basket, b] } #> resolve
    get "a/:id", to: "a#b", as: :a\n  resolve("C") { |c, options| route_for(:a, c.a, options) }
    resolve("C") { |c, options| polymorphic_url(c.a, options) } #> resolve
    get "a/:id", to: "a#b", as: :a\n  resolve("C") { |c, options| options[:x] = 1; route_for(:a, c.a, options) } #> resolve
    resource :a\n  resolve("A", "B") { [:a] } #> resolve
    constraints(Level.new(3)) { get "a", to: "a#b" }
    get "a", to: "a#b", constraints: Level.new(low: -3, "x" => [1.5, :b, nil], y: %w[a b], z: /x/i, k: Float::INFINITY)
    constraints(::Level.new(Strict)) { get "a", to: "a#b" }
    strict = Level.new(3)\n  constraints(strict) { get "a", to: "a#b" } #> constraint_object
    strict = Level.new(3)\n  get "a", to: "a#b", constraints: strict #> constraint_object
    get "a", to: "a#b", constraints: Level::STRICT #> constraint_object
    constraints(Level.strict) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new(3).freeze) { get "a", to: "a#b" } #> constraint_object
    constraints((Level.new(3))) { get "a", to: "a#b" } #> constraint_object
    constraints Level.new 3 do\n    get "a", to: "a#b"\n  end #> constraint_object
    constraints(Level.new(ENV["X"])) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new(1 + 2)) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new("#{1}")) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new(1..2)) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new(*[3])) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new { 3 }) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new(Level.new(3))) { get "a", to: "a#b" } #> constraint_object
    n = 3\n  constraints(Level.new(n)) { get "a", to: "a#b" } #> constraint_object
    constraints(Class.new { def matches?(request) = true }.new) { get "a", to: "a#b" } #> constraint_object
    constraints(Level.new(3).method(:matches?)) { get "a", to: "a#b" } #> constraint_lambda
    strict = Strict\n  constraints(strict) { get "a", to: "a#b" }
    constraints(lambda(&:ssl?)) { get "a", to: "a#b" } #> closure
    get "a", to: "a#b", constraints: :ssl?.to_proc #> closure
    get "a", to: redirect(Level.new(3), status: 302)
    level = Level.new(3)\n  get "a", to: redirect(level) #> constraint_object
    get "a", to: redirect(Level::STRICT) #> constraint_object
    get "a", to: redirect(Level.strict) #> constraint_object
    get "a", to: redirect(Level.new(ENV["X"])) #> constraint_object
    get "a", to: redirect(ENV["X"] || "/b")
    get "a", to: redirect(path: "/x", host: "h.example", protocol: "https", port: 1, status: 302)
    get "a", to: redirect(subdomain: "x") #> redirect_option
    get "a", to: redirect("/b", params: { x: 1 }) #> redirect_option
    get "a", to: "a#merged?" #> name
    resources(:posts) { get :merged?, on: :member } #> name
    get "a", to: "a#showAll" #> name
    get "a", to: "Admin::A#b" #> name
    resources "my-posts" #> name
    get "a/:controller" #> computed_action
    get ":controller(/:action(/:id))" #> computed_action
    scope("/:action") { get "a", to: "a#b" } #> computed_action
    get "a/:postId", to: "a#b" #> segment_name
    resources :posts, param: :Slug #> segment_name
    resources :posts, only: [:index, :foo] #> only
    resource :post, only: :index #> only
    resources :posts, except: :foo
    scope(only: :foo) { resources :posts }
    concern :c, Strict.new\n  resources(:posts) { concerns :c } #> concern
    scope(anchor: false) { get "a", to: "a#b" } #> anchor
    resources :posts, anchor: false #> anchor
    get "a", to: "a#b", anchor: true
    direct(:p) { |x| nope_path(x) } #> direct
    direct(:p) { route_for(:nope) } #> direct
    root "a#b"\n  direct(:p) { |x| root_path(x) }
    resources :people\n  direct(:p) { |x| person_path(x) }
    get "a", to: "a#b", as: :a\n  direct(:p) { a_path }
    draw(:extra)
    resources :posts\n  resources :posts
    mount Rack::App => "/x" #> mount
    get "a", to: ->(env) { [200, {}, []] } #> rack_app
    devise_for :users #> devise
    authenticate(:user) { get "a", to: "a#b" } #> signed_in_scope
    authenticated(:user) { get "a", to: "a#b" } #> signed_in_scope
    get "a", to: "a#b", anchor: false #> anchor
    use_doorkeeper #>
    use_doorkeeper(1) #> unread
    if Rails.env.development?\n    get "a", to: "a#b"\n  end
    if 1 > 0\n    get "a", to: "a#b"\n  end #~ condition
    with_options(only: :index) { |all| all.resources :posts }
    %w[a b].each { |word| get word, to: "a#b" } #~ unread
    concern(:c) { |options| resources :comments, options }\n  resources(:posts) { concerns :c } #~ unread
  RUBY

  FILES = { "config/routes/extra.rb" => "get \"/extra\", to: \"a#b\"\n",
            "app/constraints/strict.rb" => "class Strict\n  def matches?(request) = true\n  def call(params, request) = \"/\"\n" \
                                           "  def self.matches?(request) = true\nend\n",
            "app/models/level.rb" => "class Level\n  def initialize(*given, **named) = (@given = given; @named = named)\n" \
                                     "  def matches?(request) = true\n  def call(params, request) = \"/\"\n" \
                                     "  def self.strict = new(3)\n  STRICT ||= new(3)\nend\n" }.freeze

  # Whether gen draws them, and the rules the report has for them.
  def self.answers(lines)
    source = "require_relative \"../app/constraints/strict\"\nrequire_relative \"../app/models/level\"\nRails.application.routes.draw do\n  #{lines}\nend\n"
    PortMarks.with_application(FILES.merge("config/routes.rb" => source)) do |application|
      rules = []
      Cybertrain::CLI::Port::RouteMap.new(application) { |id, *| rules << id }.expand
      [Dir.chdir(application.root) { gen_draws? }, rules.uniq]
    end
  end

  def self.gen_draws?
    Cybertrain::Routes.reset!
    verbose, $VERBOSE = $VERBOSE, nil
    load File.expand_path("config/routes.rb")
    Cybertrain::Gen::RoutesEmitter.emit(Cybertrain::Routes.specs)
    true
  rescue ArgumentError
    false
  ensure
    $VERBOSE = verbose
  end
end

test "routes that gen refuses are reported under their rule, and those it draws are not" do
  # As cybertrain/check has it: the file itself, not gen's copy of one.
  Cybertrain::Gen::Mapper.class_eval do
    def draw_route_file(name)
      instance_eval(File.read("config/routes/#{name}.rb"), "config/routes/#{name}.rb", 1)
      true
    end
  end
  RoutesAgreement::FORMS.each do |form|
    lines, kind, rule = form.gsub('\n', "\n").match(/\A(.*?)(?: #([>~]) ?(\w*))?\z/m).captures
    expected = [kind != ">", rule.to_s.empty? ? [] : ["routes.#{rule}"]]
    assert_equal [form, *expected], [form, *RoutesAgreement.answers(lines)]
  end
end

test "the report's lists of what a constraint asks are gen's" do
  map = Cybertrain::CLI::Port::RouteMap
  mapper = Cybertrain::Gen::Mapper
  assert_equal (mapper::REQUEST_CONSTRAINTS + mapper::REQUEST_VALUES).sort, map::REQUEST_VALUES.sort
  assert_equal (mapper::REQUEST_READERS - map::REQUEST_VALUES).sort, map::REFUSED_VALUES.sort
end

Cybertrain::Test.run!
