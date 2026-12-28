require "cybertrain/test"
require "cybertrain/generator"
require "tmpdir"

# What of config/routes.rb only gen under CRuby can take, for it reads the
# source: lambdas, blocks with arguments, Method objects and what a
# constraint's object was given (docs/design.md D271); and where a refusal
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
      load "#{root}/config/routes.rb"
    rescue ArgumentError => e
      return puts(e.message.gsub("#{root}/", ""))
    end
  end
  lines = Cybertrain::Gen::RoutesEmitter.emit(Cybertrain::Routes.specs).lines.map(&:strip)
  shown = lines.select { |line| line.match?(/check_request|redirect_|def self\.(route_block|direct)/) }
  shown.each { |line| puts line.sub(/\{ \|ctx\| \w+Controller.*?\}\s\}/, "") }
  lines.each_cons(2) { |line, after| puts "  #{after}" if line.match?(/def self\.(route_block|direct)/) }
  Cybertrain::Routes.notices.each { |text| puts "note: #{text}" }
end

class Tenant
  def initialize(name, version: 1) = (@name, @version = name, version)
  def matches?(request) = request.host == @name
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

test "blocks of redirect, direct and resolve" do
  drawn 'get "/a/:id", to: redirect { |params, req| "/b/#{params[:id]}" }'
  drawn 'get "/a/:id", to: redirect(status: 302) { |params| "/b/#{params[:id]}" }'
  drawn "get \"/a\", to: \"a#b\"\ndirect(:b) { |thing, options| a_path(options.merge(id: thing.id)) }"
  drawn "get \"/a\", to: \"a#b\"\nresolve(\"Thing\") { |thing, options| a_path(options) }"
end

test "what a block cannot be, with its line" do
  drawn "outer = 1\nconstraints(->(req) { outer == 1 }) { get \"/x\", to: \"x#y\" }"
  drawn "\n\nconstraints(->(a, b, c) { a }) { get \"/x\", to: \"x#y\" }"
  drawn "direct(:b) { |a|\n  x = a\n  x.to_s\n}"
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
    'defaults(format: "html") { get "/x", to: "x#y", format: /json|csv/ }'
  ].each do |body|
    drawn(body)
    show.call
  end
end

Cybertrain::Test.run!
