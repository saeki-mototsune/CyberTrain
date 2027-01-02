require "tmpdir"
require "cybertrain/test"
require "cybertrain/generator"
require_relative "support/file_tree"

# The validation of controllers, concerns and assets ahead of their
# emitters (docs/design.md D218): Gen::ControllerValidation and
# Gen::ConcernValidation on their own, then Gen::Runner over an
# application on disk, where a refusal leaves every file as it was. Text
# only (no database): CRuby-portable.

# cybertrain-test: bundle gen_bare -- it runs gen, which writes files for every model the program defines (D143)
ROOT = Dir.mktmpdir("cybertrain-gen-controller-validation")
at_exit { FileTree.remove(ROOT) }

APPLICATION = "class ApplicationController < Cybertrain::Controller\nend\n"

def write_app(rel, source)
  FileTree.make_dirs(File.dirname("#{ROOT}/#{rel}"))
  File.write("#{ROOT}/#{rel}", source)
end

# "path bytes" for every file below ROOT, sorted.
def tree_text(dir)
  out = +""
  Dir.children(dir).sort.each do |entry|
    path = "#{dir}/#{entry}"
    out << (File.directory?(path) ? tree_text(path) : "#{path}\n#{File.binread(path)}\n")
  end
  out
end

# The message Runner.run stops with once +files+ (path => source) are
# added to the application, which a clean run has already generated. An
# asset is edited too, so a run that wrote public/assets first would show.
# Asserts that no file changed; the added files are removed.
def refusal(files)
  files.each { |rel, source| write_app(rel, source) }
  write_app("app/javascript/application.js", "// edited\n")
  before = tree_text(ROOT)
  msg = assert_raises("ArgumentError") { Cybertrain::Gen::Runner.run(ROOT, []) }
  assert_equal before, tree_text(ROOT)
  files.each { |rel, _source| File.delete("#{ROOT}/#{rel}") }
  write_app("app/javascript/application.js", "// first\n")
  msg
end

def scanned(file, source)
  Cybertrain::Gen::ControllerScan.scan_source(file, source)
end

test "validate_controllers answers one validated controller per class, parents first, resolved" do
  gate = Cybertrain::Gen::ConcernScan.scan_source("app/controllers/concerns/gate.rb", <<~'RUBY')
    module Gate
      included do
        helper_method :admin?
        rate_limit to: 1, within: 60, by: :tenant, unless: :admin?
      end

      def admin?(strict = false) = strict
      def tenant = "t"
    end
  RUBY
  posts = scanned("app/controllers/posts_controller.rb",
                  "class PostsController < ApplicationController\n  include Gate\n  helper_method :title\n\n  def title = \"x\"\nend\n")
  app = scanned("app/controllers/application_controller.rb", APPLICATION)
  validated = Cybertrain::Gen::ControllerValidation.validate_controllers([posts, app], [gate], Cybertrain::Gen::HelperScan.no_helper_modules)
  assert_equal ["ApplicationController", "PostsController"], validated.map { |v| v.controller_info.class_name }
  assert_equal 0, validated[0].helper_method_defs.size
  assert_equal ["title", "admin?"], validated[1].helper_method_defs.map { |d| d.name }
  assert_equal ["strict"], validated[1].helper_method_defs[1].optional
  assert_equal ["tenant"], validated[1].rate_limit_key_methods
  assert_equal ["admin?"], validated[1].rate_limit_condition_methods
  # The emitter writes the same file from them as from the scans.
  page = Cybertrain::Gen::JobsPageSpec.new("", "")
  assert_equal Cybertrain::Gen::ControllersEmitter.emit([posts, app], page, [gate]),
               Cybertrain::Gen::ControllersEmitter.emit_validated(validated, page, [gate])
end

test "each name of a helper_method line is placed where it is first declared" do
  info = scanned("app/controllers/posts_controller.rb",
                 "class PostsController < ApplicationController\n  helper_method :a, :b\n  # helper_method :z\n  helper_method :b, :c\nend\n")
  assert_equal ["a", "b", "c"], info.helper_methods
  assert_equal [2, 2, 4], info.helper_method_lines
end

test "a clean application generates" do
  write_app("app/controllers/application_controller.rb", APPLICATION)
  write_app("app/helpers/prices_helper.rb", "module PricesHelper\n  def price(value) = value\nend\n")
  write_app("app/javascript/application.js", "// first\n")
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  assert File.exist?("#{ROOT}/public/assets/.manifest")
end

test "a route named like an asset's address is known to the helpers gen writes" do
  Cybertrain::Routes.draw { get "/pictures", to: "pictures#index", as: "image" }
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  helpers = File.read("#{ROOT}/gen/helpers.rb")
  Cybertrain::Routes.reset!
  assert_includes helpers, "def asset_route__routes?(name) = [\"image_path\", \"image_url\"].include?(name)"
  assert_equal 0, Cybertrain::Gen::Runner.run(ROOT, [])
  refute File.read("#{ROOT}/gen/helpers.rb").include?("asset_route__routes?")
end

test "a helper_method gen cannot dispatch stops it at its line, nothing written" do
  file = "app/controllers/posts_controller.rb"
  head = "class PostsController < ApplicationController\n\n  helper_method "
  assert_equal "#{file}:3: helper_method :admin? in PostsController: no def admin? in the controller, its parents or its concerns",
               refusal({ file => "#{head}:admin?\nend\n" })
  assert_equal "#{file}:3: helper_method :link_to: link_to is a framework helper", refusal({ file => "#{head}:link_to\nend\n" })
  assert_equal "#{file}:3: helper_method :home_path: names ending in _path or _url are reserved for route helpers",
               refusal({ file => "#{head}:home_path\nend\n" })
  assert_equal "#{file}:3: helper_method :price: price is defined in PricesHelper", refusal({ file => "#{head}:price\nend\n" })
  assert_equal "#{file}:3: helper_method :f in PostsController: #{file}:4: helper parameters must be named; " \
               "templates pass values by position or keyword", refusal({ file => "#{head}:f\n  def f(*rest) = rest.size\nend\n" })
end

test "a concern's helper_method is refused at the concern's line, after an earlier included block too" do
  concern = "module Gate\n  extend ActiveSupport::Concern\n\n  included do\n    before_action :check\n  end\n\n" \
            "  included do\n    # helper_method :x\n    helper_method :admin?\n  end\n\n  def check = nil\nend\n"
  assert_equal "app/controllers/concerns/gate.rb:10: helper_method :admin? in PostsController: " \
               "no def admin? in the controller, its parents or its concerns",
               refusal({ "app/controllers/concerns/gate.rb" => concern,
                         "app/controllers/posts_controller.rb" => "class PostsController < ApplicationController\n  include Gate\nend\n" })
end

test "a rate_limit naming an undefined method stops gen at its line, nothing written" do
  file = "app/controllers/posts_controller.rb"
  ["by", "with", "if", "unless"].each do |option|
    assert_equal "#{file}:2: rate_limit #{option}: :missing in PostsController: no def missing in the controller, its parents or its concerns",
                 refusal({ file => "class PostsController < ApplicationController\n  rate_limit to: 1, within: 60, #{option}: :missing\nend\n" })
  end
end

test "a layout or an allow_browser block: naming an undefined method stops gen at its line" do
  file = "app/controllers/posts_controller.rb"
  tail = " :zebra in PostsController: no def zebra in the controller, its parents or its concerns"
  head = "class PostsController < ApplicationController\n"
  assert_equal "#{file}:2: layout#{tail}", refusal({ file => "#{head}  layout :zebra\nend\n" })
  named = scanned(file, "class PostsController < Cybertrain::Controller\n  layout :action_name\nend\n")
  concerns = Cybertrain::Gen::ConcernScan.no_concern_infos
  assert_nil Cybertrain::Gen::ControllerValidation.check_named_methods(named, [named], concerns)
  assert_equal "#{file}:3: allow_browser block:#{tail}",
               refusal({ file => "#{head}\n  allow_browser versions: :modern, block: :zebra\nend\n" })
  concern = "module Gate\n  extend ActiveSupport::Concern\n\n  included do\n    layout :zebra\n  end\nend\n"
  assert_equal "app/controllers/concerns/gate.rb:5: layout#{tail}",
               refusal({ "app/controllers/concerns/gate.rb" => concern, file => "#{head}  include Gate\nend\n" })
end

test "a layout or a block: method that comes from where gen has not looked is not refused" do
  file = "app/controllers/posts_controller.rb"
  validation = Cybertrain::Gen::ControllerValidation
  no_concerns = Cybertrain::Gen::ConcernScan.no_concern_infos
  ["  include Lay\n", "  attr_reader :other, :zebra\n", "  alias zebra plain\n", "  alias_method :zebra, :plain\n",
   "  alias_method \"zebra\", \"plain\"\n", "  attr_accessor :zebra\n", "  private attr_reader :zebra\n",
   "  attr_reader :other,\n              :zebra\n"].each do |from|
    ["  layout :zebra\n", "  allow_browser versions: :modern, block: :zebra\n"].each do |line|
      named = scanned(file, "class PostsController < Cybertrain::Controller\n#{from}#{line}end\n")
      assert_nil validation.check_named_methods(named, [named], no_concerns)
      app = scanned("app/controllers/application_controller.rb",
                    "class ApplicationController < Cybertrain::Controller\n#{from}end\n")
      child = scanned(file, "class PostsController < ApplicationController\n#{line}end\n")
      assert_nil validation.check_named_methods(child, [app, child], no_concerns)
    end
  end
  # Another method's, and a comment's, are none of its name.
  ["  attr_reader :zebra_two\n", "  # alias zebra plain\n", "  attr_writer :zebra\n",
   "  alias plain zebra\n"].each do |from|
    named = scanned(file, "class PostsController < Cybertrain::Controller\n#{from}  layout :zebra\nend\n")
    msg = assert_raises("ArgumentError") { validation.check_named_methods(named, [named], no_concerns) }
    assert_includes msg, "no def zebra"
  end
end

test "a cycle of concerns stops gen at the include that closes it, one no class includes too" do
  a = "module A\n  extend ActiveSupport::Concern\n  include B\nend\n"
  b = "module B\n  extend ActiveSupport::Concern\n\n  include A\nend\n"
  assert_equal "app/controllers/concerns/b.rb:4: concern cycle: A includes B includes A",
               refusal({ "app/controllers/concerns/a.rb" => a, "app/controllers/concerns/b.rb" => b })
  assert_equal "app/models/concerns/b.rb:4: concern cycle: A includes B includes A",
               refusal({ "app/models/concerns/a.rb" => a, "app/models/concerns/b.rb" => b })
end

test "a model concern's class method the model already has stops gen at its line, nothing written" do
  concern = "module Paged\n  extend ActiveSupport::Concern\n\n  class_methods do\n    def recent = 1\n  end\nend\n"
  assert_equal "app/models/concerns/paged.rb:5: class_methods def recent: Doc, which includes Paged, has scope :recent " \
               "(app/models/doc.rb:3), and both would define Doc.recent; rename one",
               refusal({ "app/models/concerns/paged.rb" => concern,
                         "app/models/doc.rb" => "class Doc < Cybertrain::Model\n  include Paged\n  scope :recent, -> { limit(1) }\nend\n" })
  assert_equal "app/models/concerns/paged.rb:5: class_methods def where: every model and Relation already has where " \
               "(Cybertrain::Model, Cybertrain::Relation); a forwarder would replace it in Doc, so rename it",
               refusal({ "app/models/concerns/paged.rb" => concern.sub("recent", "where"),
                         "app/models/doc.rb" => "class Doc < Cybertrain::Model\n  include Paged\nend\n" })
end

test "an asset name public/assets cannot hold stops gen, nothing written" do
  assert_equal "asset app/javascript/a b.js: a name with a space or a control character cannot be served; rename it",
               refusal({ "app/javascript/a b.js" => "// x\n" })
end

Cybertrain::Test.run!
