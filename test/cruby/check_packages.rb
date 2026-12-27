require "fileutils"
require "tmpdir"

# The check in an application that depends on a package that holds a subsystem
# of the framework's (FeatureCatalog::PACKAGES): it is the framework's own
# code, so the rules go on reporting what they report without it. A package of
# anyone else's is code nothing read, about which they stay silent.
#
# The packages here are stand-ins that go on the load path, under the names
# spin gives them, before anything is loaded: the names are those of
# cybertrain-hotwire, and the words are those the application gets wrong.
PACKAGES = File.realpath(Dir.mktmpdir("cybertrain-check-packages"))
at_exit { FileUtils.rm_rf(PACKAGES) }

def stand_in(dir, files)
  files.each do |file, text|
    path = File.join(PACKAGES, dir, file)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end
  File.join(PACKAGES, dir)
end

HOTWIRE = stand_in("cybertrain-hotwire-0123456789abcdef", "cybertrain/streams.rb" => <<~RUBY, "cybertrain/stream.rb" => <<~RUBY2,
  require "cybertrain/feature"

  module Cybertrain
    class Controller
      def turbo_stream
        TurboStreams.new(self)
      end
    end

    class StreamsFeature < Feature
      def feature_helper?(name)
        case name
        when "turbo_stream_from", "stream_source_path" then true
        else false
        end
      end
    end
  end
RUBY
  module Cybertrain
    module Stream
      def self.broadcast_append_to(stream, target:, html: "") = nil
      def self.stream_source_path(name) = name

      def self.prune(model)
        case model
        when Cybertrain::Model then model.old
        when Cybertrain::Controller then latest(model)
        end
      end

      def self.old = :update
      def self.latest(relation) = relation.delete
    end
  end
RUBY2
                   "cybertrain/generators/hotwire_generator.rb" => "def generated_path = 1\n",
                   "test/stream.rb" => "def tested_path = 1\n")
# The package itself, where the examples need it there.
$LOAD_PATH.reject! { |dir| File.basename(dir).start_with?("cybertrain-hotwire") }
$LOAD_PATH.unshift(HOTWIRE)

require_relative "support/check_app"

CheckApp.leave_out "n-plus-one", "form-field-dropped"

ROUTES = "config/routes.rb"
CONTROLLER = "app/controllers/articles_controller.rb"
HELPER = "app/helpers/links_helper.rb"
SHOW = "app/views/articles/show.html.erb"
UNKNOWN = "error route-unknown-helper: no route has the helper"

# Adds the lines an application on the package has, where they are not there.
DEPENDS = lambda do |name|
  ->(text) { text.include?("\n#{name} =") ? text : text.sub("[dependencies]\n") { "#{_1}#{name} = \"0.1.0\"\n" } }
end
STREAMS = ->(text) { text.include?("\nrequire \"cybertrain/streams\"") ? text : text.sub(/^require .*\n/) { "#{_1}require \"cybertrain/streams\"\n" } }

def blog(files = {}, package = "cybertrain-hotwire")
  CheckApp.of("blog", { "spin.toml" => DEPENDS.(package), "bin/blog.rb" => STREAMS }.merge(files))
end

def helper(line) = { HELPER => "module LinksHelper\n#{line}\nend\n" }

test "the application as it is: nothing" do
  assert_equal [], blog.findings
end

test "a method no model has" do
  app = blog("lib/tidy.rb" => "class Tidy\n  def self.run = Article.find(1).delete\n  def self.old = Article.old\nend\n")
  assert_equal ["lib/tidy.rb:2 error model-undefined-method", "lib/tidy.rb:3 error model-undefined-method"],
               app.findings.map { |found| found[/\A[^:]+:\d+ \w+ [\w-]+/] }
end

test "a route to an action there is not" do
  app = blog(ROUTES => ["  root \"articles#index\"\n", "  root \"articles#index\"\n  get \"/latest\", to: \"articles#latest\"\n"])
  assert_equal ["route-missing-action"], app.report.findings.map(&:rule)
end

test "a helper no route has, in a template and in Ruby" do
  assert_equal ["#{SHOW}:1 #{UNKNOWN} articels_path"], blog(SHOW => ->(text) { "<%= articels_path %>#{text}" }).findings
  assert_equal ["#{HELPER}:2 #{UNKNOWN} articels_path"], blog(helper("  def a = articels_path")).findings
end

test "silent: the methods the package defines" do
  assert_equal [], blog(helper("  def a = stream_source_path(\"x\")")).findings
  assert_equal [], blog(CONTROLLER => ["  before_action :set_article", "  after_action :turbo_stream\n  before_action :set_article"]).findings
  assert Cybertrain::Check::Elsewhere.framework_methods.include?("broadcast_append_to")
end

test "neither the package's generators nor its tests are the framework's methods" do
  assert_equal ["#{HELPER}:2 #{UNKNOWN} generated_path", "#{HELPER}:2 #{UNKNOWN} tested_path"],
               blog(helper("  def a = [generated_path, tested_path]")).findings
end

test "a package of the framework's that is not on the load path may define anything" do
  $LOAD_PATH.delete(HOTWIRE)
  assert_equal [], blog(helper("  def a = articels_path")).findings
ensure
  $LOAD_PATH.unshift(HOTWIRE)
end

test "a copy in the application's vendor/packages/ is the framework's too" do
  app = blog(helper("  def a = articels_path"))
  vendored = app.path("vendor/packages/#{File.basename(HOTWIRE)}")
  FileUtils.mkdir_p(File.dirname(vendored))
  FileUtils.cp_r(HOTWIRE, vendored)
  $LOAD_PATH[$LOAD_PATH.index(HOTWIRE)] = vendored
  assert_equal ["#{HELPER}:2 #{UNKNOWN} articels_path"], app.findings
ensure
  $LOAD_PATH[$LOAD_PATH.index(vendored)] = HOTWIRE
end

test "another package is code nothing read, whatever its name begins with" do
  %w[links cybertrain-links].each do |name|
    other = stand_in("#{name}-1.0.0", "links.rb" => "def method_missing(name, *) = name\n")
    $LOAD_PATH.unshift(other)
    app = blog(helper("  def a = articels_path").merge("spin.toml" => ->(text) { DEPENDS.(name).(DEPENDS.("cybertrain-hotwire").(text)) }))
    assert_equal [name, []], [name, app.findings]
  ensure
    $LOAD_PATH.delete(other)
  end
end

Cybertrain::Test.run!
