require_relative "support/check_app"

# The rules route-unloaded-class and route-encoded-pattern of
# `cybertrain check` (cybertrain/check/rules/route_constraints.rb).

CheckApp.leave_out "template-unassigned-ivar"

ROUTES = "config/routes.rb"
LAST = File.read("#{CheckApp::REPO}/examples/blog/config/routes.rb").lines.size
LEVEL = "class Level\n  def initialize(least = 0) = @least = least\n  def matches?(request) = request.port > @least\nend\n"
ASKED = 'constraints(Level.new(3)) { get "/level", to: "articles#index" }'
UNLOADED = "error route-unloaded-class:"

# The blog with these lines at the end of its routes, and lib/level.rb, which
# config/routes.rb alone requires.
def blog(lines, files = {})
  routes = ->(text) { "require_relative \"../lib/level\"\n#{text.sub(/^end\s*\z/, "#{lines}\nend\n")}" }
  CheckApp.of("blog", { ROUTES => routes, "lib/level.rb" => LEVEL }.merge(files))
end

# What check finds; the class of an application before it is gone, as
# another process would not have it.
def found(app)
  Object.send(:remove_const, :Level) if Object.const_defined?(:Level)
  app.findings
end

def config(line) = { "config/app.rb" => ->(text) { "#{line}\n#{text}" } }

test "a constraint's class that only config/routes.rb requires" do
  app = blog(ASKED)
  assert_equal ["#{ROUTES}:#{LAST + 1} #{UNLOADED} GET /level needs Level, which lib/level.rb defines and no file of the " \
                "server requires: it is answered 500"], found(app)
  assert_equal ['require_relative "../lib/level" in config/app.rb'], app.report.findings[0].fixes.map(&:description)
end

test "a class, a method, a lambda, a redirect's block and a helper's: once for each class" do
  needed = lambda do |lines|
    app = blog(lines, "lib/level.rb" => "#{LEVEL}class Level\n  def self.matches?(r) = true\n  def self.name_of(x) = x.to_s\nend\n")
    found(app).map { |line| line[/config.*Level,/] }
  end
  assert_equal ["#{ROUTES}:#{LAST + 1} #{UNLOADED} GET /a needs Level,"],
               needed.call(%(constraints(Level) { get "/a", to: "articles#index" }\n#{ASKED}))
  assert_equal ["#{ROUTES}:#{LAST + 1} #{UNLOADED} GET /a needs Level,"],
               needed.call('constraints(Level.method(:matches?)) { get "/a", to: "articles#index" }')
  assert_equal ["#{ROUTES}:#{LAST + 1} #{UNLOADED} GET /a needs Level,"],
               needed.call('get "/a", to: "articles#index", constraints: ->(request) { Level.matches?(request) }')
  assert_equal ["#{ROUTES}:#{LAST + 1} #{UNLOADED} GET /a/:x needs Level,"],
               needed.call('get "/a/:x", to: redirect { |params, _request| "/#{Level.name_of(params[:x])}" }')
  assert_equal ["#{ROUTES}:#{LAST + 1} #{UNLOADED} level_path needs Level,"],
               needed.call('direct(:level) { |x| "/#{Level.name_of(x)}" }')
end

test "a class of config/routes.rb itself, and one of a directory gen/app.rb does not load" do
  app = CheckApp.of("blog", ROUTES => ->(text) { "#{LEVEL}#{text.sub(/^end\s*\z/, "#{ASKED.sub("(3)", "")}\nend\n")}" })
  assert_equal ["#{UNLOADED} GET /level needs Level, which #{ROUTES} defines, which gen alone runs: it is answered 500"],
               found(app).map { |line| line[/error.*/] }
  app = CheckApp.of("blog", "app/constraints/level.rb" => LEVEL,
                            ROUTES => ->(text) { "require_relative \"../app/constraints/level\"\n#{text.sub(/^end\s*\z/, "#{ASKED}\nend\n")}" })
  found(app)
  assert_equal ['require_relative "../app/constraints/level" in config/app.rb'],
               app.report.findings.flat_map { |finding| finding.fixes.map(&:description) }
end

test "silent: a class the server requires, wherever it does" do
  { "config/app.rb" => blog(ASKED, config('require_relative "../lib/level"')),
    "by way of another file" => blog(ASKED, config('require_relative "../lib/all"').merge("lib/all.rb" => "require_relative \"level\"\n")),
    "by the load path" => blog(ASKED, config('require "level"')),
    "autoload" => blog(ASKED, config("autoload :Level, \"./lib/level\"")),
    "Kernel's" => blog(ASKED, config("::Kernel.require \"./lib/level\"")),
    "a controller" => blog(ASKED, "app/controllers/application_controller.rb" => ->(text) { "require_relative \"../../lib/level\"\n#{text}" }),
    "the program" => blog(ASKED, "bin/blog.rb" => ->(text) { text.sub("require_relative", "require_relative \"../lib/level\"\nrequire_relative") }),
    "a model" => blog('get "/a", to: "articles#index", constraints: ->(request) { Article.count > request.port }'),
    "Ruby's own, opened in lib" => blog('get "/a", to: "articles#index", constraints: ->(request) { String(request.port) == "1" && String.new.empty? }',
                                        "lib/level.rb" => "#{LEVEL}class String\n  def loud = upcase\nend\n") }.each do |what, app|
    assert_equal [what, []], [what, found(app)]
  end
end

test "silent, and counted: files required by names that are not written, constants made by code" do
  { "computed" => blog(ASKED, config("Dir[\"./lib/*.rb\"].each { |file| require file }")),
    "by the method" => blog(ASKED, config("Dir[\"./lib/*.rb\"].each(&method(:require))")),
    "by the method's name" => blog(ASKED, config("Kernel.send(:require_relative, \"../lib/level\")")),
    "as text" => blog(ASKED, config("eval(File.read(\"lib/level.rb\"))")),
    "const_set" => blog(ASKED, config("Object.const_set(:Level, Class.new)")),
    "a package" => blog(ASKED, "spin.toml" => ->(text) { "#{text}links = \"1.0\"\n" }) }.each do |what, app|
    assert_equal [what, [], true], [what, found(app), app.unjudged.positive?]
  end
end

test "silent: code that may do without the class" do
  ["defined?(Level) ? Level.new.matches?(request) : true",
   "!Object.const_defined?(:Level) || Level.new.matches?(request)"].each do |code|
    assert_equal [], found(blog("get \"/a\", to: \"articles#index\", constraints: ->(request) { #{code} }"))
  end
end

test "a pattern of an encoded path: a warning" do
  app = blog('get "/*rest", to: "articles#index", constraints: { rest: /%40.*/ }')
  assert_equal ["#{ROUTES}:#{LAST + 1} warning route-encoded-pattern: GET /*rest asks :rest for %40, and is compared with " \
                "the decoded path, in which that is @: it answers no such request"], app.findings
  assert_equal ["write @ in place of %40"], app.report.findings[0].fixes.map(&:description)
  assert_equal ["#{ROUTES}:#{LAST + 1} warning route-encoded-pattern: GET /a%20b has %20 in its path, and is compared with " \
                "the decoded path, in which that is  : it answers no such request"],
               blog('get "/a%20b", to: "articles#index"').findings
end

test "silent: a pattern that also takes the decoded text, or asks for a percent sign" do
  ["/(?:%40|@).*/", "/%40|@.*/", "/(%40)?[a-z]+/", "/%40?x/", "/[%40]+/", "/\\d+%/", "/%[a-z]+/"].each do |pattern|
    app = blog("get \"/x/:rest\", to: \"articles#index\", constraints: { rest: #{pattern} }")
    assert_equal [pattern, []], [pattern, app.findings]
  end
  # Asked of the request, whose fullpath is as the client wrote it.
  assert_equal [], blog('constraints(fullpath: /%40/) { get "/a", to: "articles#index" }').findings
end

Cybertrain::Test.run!
