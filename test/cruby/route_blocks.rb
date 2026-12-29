require "cybertrain/test"
require "cybertrain/generator"
require "tmpdir"

# What of config/routes.rb only gen under CRuby can take, for it reads the
# source: lambdas, blocks with arguments, Method objects and what a
# constraint's object was given (docs/design.md D272); and where a refusal
# says the line is.

FIXTURE = "test/fixtures/drawn_routes"

test "gen/routes.rb of the fixture is what gen writes" do
  Cybertrain::Routes.reset!
  load File.expand_path("#{FIXTURE}/config/routes.rb")
  source = Cybertrain::Gen::RoutesEmitter.emit(Cybertrain::Routes.specs)
  path = "#{FIXTURE}/gen/routes.rb"
  unless File.read(path) == source
    File.write(path, source)
    flunk("fixture stale: #{path} (rewritten; rerun)")
  end
end

# Draws this body as the config/routes.rb of an application: the lines that
# have something besides a controller, with the methods of the blocks, or the
# refusal.
def drawn(body)
  Cybertrain::Routes.reset!
  Dir.mktmpdir do |root|
    Dir.mkdir("#{root}/config")
    File.write("#{root}/config/routes.rb", "Rails.application.routes.draw do\n#{body}\nend\n")
    begin
      # Ruby warns of a constant given again, and 3.3 of `it`.
      verbose, $VERBOSE = $VERBOSE, nil
      load "#{root}/config/routes.rb"
    rescue ArgumentError => e
      return puts(e.message.gsub("#{root}/", ""))
    ensure
      $VERBOSE = verbose
    end
  end
  begin
    lines = Cybertrain::Gen::RoutesEmitter.emit(Cybertrain::Routes.specs).lines.map(&:strip)
  rescue ArgumentError => e
    return puts(e.message.sub(%r{\A/\S*/(?=config/)}, ""))
  end
  shown = lines.select { |line| line.match?(/check_request|redirect_|def self\.(route_block|direct)/) }
  shown.each { |line| puts line.sub(/\{ \|ctx\| \w+Controller.*?\}\s\}/, "") }
  lines.each_cons(2) { |line, after| puts "  #{after}" if line.match?(/def self\.(route_block|direct)/) }
  Cybertrain::Routes.notices.each { |text| puts "note: #{text}" }
end

class Tenant
  def initialize(name, version: 1) = (@name, @version = name, version)
  def matches?(request) = request.host == @name
  HOSTS = %w[a].freeze
  def self.ours?(request) = request.host == "ours"
end

test "lambdas, methods and objects that constrain" do
  drawn 'constraints(->(req) { req.host == "a" }) { get "/x", to: "x#y" }'
  drawn 'get "/x/:id", to: "x#y", constraints: lambda { |params, req| params[:id] == req.host }'
  drawn "get \"/x\", to: \"x#y\", constraints: (proc do |req|\n  req.ssl?\nend)"
  drawn 'constraints(Tenant.new("a", version: 2)) { get "/x", to: "x#y" }'
  drawn 'constraints(Tenant.method(:ours?)) { get "/x", to: "x#y" }'
  drawn 'constraints(Tenant) { get "/x", to: "x#y" }'
end

test "a constraint on the verb takes HEAD with GET" do
  ['"GET"', '"POST"', '%w[GET PUT]', '/GET|PUT/', '/HEAD|GET/', '"HEAD"'].each do |given|
    drawn "match \"/x\", to: \"x#y\", via: :all, constraints: { request_method: #{given} }"
  end
end

# What a Rack server would ask, one object to a call and nothing taken for it.
class Level
  def initialize(low: 0, tags: []) = (@low, @tags = low, tags)
  def matches?(request) = request.port >= @low
end

Pair = Struct.new(:low, :high) { def matches?(request) = (low..high).cover?(request.port) }
LEVEL = Level.new(low: 9)
LOW = 4

test "a constraint's object is written as its own call gives it" do
  drawn 'constraints(Level.new(low: 1)) { get "/a", to: "x#y", constraints: Level.new(low: 9) }'
  drawn "get \"/a\",\n  to: \"x#y\",\n  constraints: Level.new(\n    low: LOW, # why\n    tags: %w[a b],\n  )"
  drawn 'resources(:a, only: :show, constraints: Level.new) { get "/b", to: "x#y", constraints: Pair.new(-1, 2.5) }'
  drawn 'scope("/a", :constraints => Level.new(tags: [:a, "b", /c d/i, nil])) { get "/b", to: "x#y" }'
end

test "an object that may be another is refused" do
  drawn "strict = Level.new(low: 9)\nconstraints(strict) { get \"/a\", to: \"x#y\" }\n" \
        "constraints(Level.new(low: 1)) { get \"/b\", to: \"x#y\" }"
  drawn 'get "/a", to: "x#y", constraints: LEVEL'
  drawn 'get "/a", to: "x#y", constraints: Level.new(low: 2); get "/b", to: "x#y", constraints: Level.new(low: 3)'
  drawn '[1, 2].each { |n| constraints(Level.new(low: n)) { get "/a#{n}", to: "x#y" } }'
  drawn '[1].each { |low| constraints(Level.new(low:)) { get "/a", to: "x#y" } }'
  drawn "HERE = 3\nconstraints(Level.new(low: HERE)) { get \"/a\", to: \"x#y\" }"
  drawn "constraints Pair.new 1, 2 do\n  get \"/a\", to: \"x#y\"\nend"
  ['[LEVEL].first', 'Level.new(low: 1).dup', 'true ? Level.new(low: 1) : Level.new(low: 2)', 'Level.new(low: "1".to_i)',
   'Level.new(low: LOW + 1)', 'Level.new(tags: ["#{LOW}"])', 'Level.new(low: ENV.size)', 'Level.new(**{ low: 1 })'].each do |given|
    drawn "constraints(#{given}) { get \"/a\", to: \"x#y\" }"
  end
end

# Neither has something in an instance variable or asks for an argument.
class Listed < Array
  def matches?(request) = include?(request.host)
end

module Shut
  def matches?(_request) = false
end

class Open
  def matches?(_request) = true
end

class Single < Open
  private_class_method :new
  def self.instance = new
end

test "what an object is besides what it was given" do
  drawn 'constraints(Listed["a"]) { get "/a", to: "x#y" }'
  drawn 'constraints(Open.new.extend(Shut)) { get "/a", to: "x#y" }'
  drawn "guard = Open.new\ndef guard.matches?(_request) = false\nconstraints(guard) { get \"/a\", to: \"x#y\" }"
  drawn 'constraints(Class.new { def matches?(_request) = true }.new) { get "/a", to: "x#y" }'
  drawn 'get "/a", to: redirect(Class.new { def call(_params, _request) = "/b" }.new)'
  drawn 'constraints(Single.instance) { get "/a", to: "x#y" }'
  drawn 'constraints(Open.new) { get "/a", to: "x#y" }'
end

test "blocks of redirect, direct and resolve" do
  drawn 'get "/a/:id", to: redirect { |params, req| "/b/#{params[:id]}" }'
  drawn 'get "/a/:id", to: redirect(status: 302) { |params| "/b/#{params[:id]}" }'
  drawn "get \"/a\", to: \"a#b\"\ndirect(:b) { |thing, options| a_path(options.merge(id: thing.id)) }"
  drawn "get \"/a\", to: \"a#b\"\nresolve(\"Thing\") { |thing, options| a_path(options) }"
  # A helper no route has is no path_for of Gen::Routes'.
  drawn "get \"/a\", to: \"a#b\"\nresolve(\"Thing\") { |thing, options| polymorphic_url(thing.owner, options) }"
  drawn "get \"/a\", to: \"a#b\"\ndirect(:b) { |thing| route_for(:c, thing) }"
end

# Rails' redirect takes what answers `call`.
class Mover
  def initialize(name) = (@name = name)
  def call(params, _request) = "/#{@name}/#{params[:id]}"
  def self.call(params, _request) = "/moved/#{params[:id]}"
end

test "a redirect to what an object answers" do
  drawn 'get "/a/:id", to: redirect(Mover.new("b"), status: 302)'
  drawn 'get "/a/:id", to: redirect(Mover)'
  drawn 'get "/a/:id", to: redirect(Mover.method(:call))'
  drawn 'get "/a/:id", to: redirect(->(params, _) { "/b/#{params[:id]}" })'
  drawn "mover = Mover.new(\"b\")\nget \"/a/:id\", to: redirect(mover)"
  drawn 'get "/a/:id", to: redirect(Level.new)'
  drawn 'get "/a/:id", to: redirect(:b)'
  drawn 'get "/a/:id", to: redirect(nil)'
end

test "what a block cannot be, with its line" do
  drawn "outer = 1\nconstraints(->(req) { outer == 1 }) { get \"/x\", to: \"x#y\" }"
  drawn "\n\nconstraints(->(a, b, c) { a }) { get \"/x\", to: \"x#y\" }"
  drawn "direct(:b) { |a|\n  x = a\n  x.to_s\n}"
end

# Copied as it is, `!@locked` would be true in the server.
test "what a block has from the lines around it and the server has not" do
  route = '{ get "/x", to: "x#y" }'
  ["@locked = true", "$locked = true", "def locked? = true"].each do |line|
    name = line[/@\w+|\$\w+|locked\?/]
    drawn "#{line}\nconstraints(->(request) { !#{name} }) #{route}"
  end
  drawn "constraints(->(request) { !@@locked }) #{route}"
  drawn "constraints(->(request) { \"\#@name\" == request.host }) #{route}"
  drawn "constraints(->(request) { @hits ||= 0 }) #{route}"
  drawn "def open?(request) = false\nconstraints(->(request) { self.open?(request) }) #{route}"
  drawn "def open?(request) = false\nconstraints(->(request) { [request].any?(&method(:open?)) }) #{route}"
  drawn "def open?(request) = false\nconstraints(->(request) { open? request }) #{route}"
  drawn "constraints(->(request) { later?(request) }) #{route}\ndef later?(request) = false"
  drawn "define_singleton_method(:made?) { true }\nconstraints(->(request) { !made? }) #{route}"
  drawn "names = %w[a]\nconstraints(->(request) do\n  <<~TEXT.include?(request.host)\n    \#{names}\n  TEXT\nend) #{route}"
  drawn "@locked = true\nconstraints(->(request) { !instance_variable_get(:@locked) }) #{route}"
  ["HOSTS.none?(request.host)", "!defined?(HOSTS)", "!defined?(::HOSTS)", "HOSTS.any? { |host| host == request.host }"].each do |asked|
    drawn "HOSTS = %w[a]\nconstraints(->(request) { #{asked} }) #{route}"
  end
  drawn "class Doors; SHUT = true; end\nconstraints(->(request) { !Doors::SHUT }) #{route}"
  drawn "constraints(->(request) { !defined?(LATER) }) #{route}\nend\nLATER = true\nbegin"
  drawn "NEWS = \"/b\"\nget \"/a\", to: redirect { |params| NEWS }"
  drawn "@to = \"/b\"\nget \"/a\", to: redirect { |params| @to }"
  drawn "@to = \"/b\"\nget \"/a\", to: \"a#b\"\ndirect(:b) { |thing| a_path(to: @to) }"
end

test "a block has to name its parameters" do
  ["lambda { it.ssl? }", "lambda { _1.ssl? }", "lambda { !_2.ssl? && _1 }", "-> { [it].any? { |one| one.ssl? } }"].each do |given|
    drawn "constraints(#{given}) { get \"/x\", to: \"x#y\" }"
  end
  drawn 'constraints(->(request) { %w[a].any? { _1 == request.host } }) { get "/x", to: "x#y" }'
  drawn 'constraints(->(it) { it.ssl? }) { get "/x", to: "x#y" }'
  drawn 'constraints(-> { %w[a].none? { _1 == "a" } }) { get "/x", to: "x#y" }'
end

test "what only looks like it" do
  route = '{ get "/x", to: "x#y" }'
  drawn "constraints(->(request) { request.host == Tenant.name && Tenant::HOSTS.include?(request.host) }) #{route}"
  drawn "def host = \"a\"\nconstraints(->(request) { host = request.host; host == \"b\" }) #{route}"
  drawn "def host = \"a\"\nconstraints(->(request) { request.host.match(/(b)/) && $1 == \"b\" && $~ && $stdout }) #{route}"
  drawn "class Guard; def self.host = \"a\"; end\nconstraints(->(request) { request.host == '@x $y host' }) #{route}"
  drawn "constraints(->(host) { [host].any? { |request| request.host == \"b\" } }) #{route}"
end

test "what is not available, with its line and what to do" do
  drawn "\nmount Tenant, at: \"/sidekiq\""
  drawn "\nmount Sidekiq::Web => \"/sidekiq\""
  drawn "active_admin_routes"
  drawn "mount Tenant => \"/rack\""
  drawn "devise_for :users"
  drawn "authenticate(:user) { get \"/x\", to: \"x#y\" }"
  drawn "authenticated(:user) { get \"/x\", to: \"x#y\" }"
  drawn "get \"/x\", to: ->(env) { [200, {}, []] }"
  drawn "get \"/x\", to: Class.new"
  drawn "get \"/manifest\" => \"rails/pwa#manifest\""
  drawn "get \"/:controller/:action\""
  drawn "get \"/x\", to: \"x#y\", anchor: false"
  drawn "get \"/x\""
  drawn "match \"/x\", to: \"x#y\""
  drawn "match \"/x\", to: \"x#y\", via: :head"
  drawn "get \"/x\", to: \"x#merged?\""
  drawn "resources :posts, only: [:indx]"
end

test "what is told, for it differs from CyberTrain 0.6" do
  drawn 'get "/x", to: "x#y", tone: "warm"'
  drawn 'get "/x", to: "x#y", format: true'
  drawn 'get "/x/:id", to: "x#y", id: /[a-z.]+/'
  ['/[^.]+/', '/[!-~]+/', '/\p{Print}{5,}/', '%r{[^/]+}', '%r{[^/.]+}', '/[^\s\/.]+/', '/\d+/', '/(?<n>\d+)-z/', '/(\w)\1+/',
   '/(?<!x)(?:a|b)\d/'].each do |given|
    puts given
    drawn "get \"/x/:id\", to: \"x#y\", constraints: { id: #{given} }"
  end
  drawn 'get "/x/*id", to: "x#y", constraints: { id: /.+/ }, format: false'
  drawn 'get "/x/:id/y/:id", to: "x#y", constraints: { id: /\d+/ }'
  drawn 'get "/x", to: "x#y", via: :post'
  drawn 'get "/a/:id", to: redirect("b/%{id}")'
end

test "an extension asked for inside another" do
  show = lambda do
    puts Cybertrain::Routes.specs.map { |spec| "#{spec.pattern} #{spec.takes_format} #{spec.format_source} #{spec.constraint_source}#{spec.defaults_source}" }
  end
  [
    'scope(format: "html") { get "/x", to: "x#y", format: /json|csv/ }',
    'scope(format: false) { get "/x", to: "x#y", format: /json|csv/ }',
    'scope(format: true) { get "/x", to: "x#y", format: /json|csv/ }',
    'scope(format: /xml/) { get "/x", to: "x#y", constraints: { format: /json|csv/ } }',
    'defaults(format: "html") { get "/x", to: "x#y", format: /json|csv/ }',
    # Unlike in Rails, false and true are not those of the block.
    "resources(:posts, format: false, only: :show) { resources :comments, only: :index }"
  ].each do |body|
    drawn(body)
    show.call
  end
end

Cybertrain::Test.run!
