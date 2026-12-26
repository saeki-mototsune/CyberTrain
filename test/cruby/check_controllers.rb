require_relative "support/check_app"

# The rules of `cybertrain check` about what routes and callbacks name
# (cybertrain/check/rules/actions.rb), and the reading of the application's
# classes under them (cybertrain/check/classes.rb), on copies of the
# examples: each mistake is found once, at its place, and nothing that only
# looks like one is found.

CheckApp.leave_out "template-unassigned-ivar", "callback-unknown-action"

ROUTES = "config/routes.rb"
ARTICLES = "app/controllers/articles_controller.rb"
APPLICATION = "app/controllers/application_controller.rb"
ROOT_ROUTE = "  root \"articles#index\"\n"
DRAWN = File.readlines(File.join(CheckApp::REPO, "examples/blog", ROUTES)).index(ROOT_ROUTE) + 1

# The blog with a route drawn before its root, on line DRAWN.
def routed(line, files = {})
  CheckApp.of("blog", { ROUTES => [ROOT_ROUTE, "  #{line}\n#{ROOT_ROUTE}"] }.merge(files))
end

# ArticlesController with these lines first in its body.
def articles(body, files = {})
  CheckApp.of("blog", { ARTICLES => ["ApplicationController\n", "ApplicationController\n#{body.gsub(/^(?=.)/, "  ")}\n"] }.merge(files))
end

def one(app)
  found = app.report.findings
  assert_equal 1, found.size
  found[0]
end

# Nothing is found; more: the least number of references it leaves alone (a
# class that was not read has the routes' helpers and the translations of its
# Ruby among them).
def assert_silent(app, more = nil)
  assert_equal [], app.findings
  assert app.unjudged - UNJUDGED >= more unless more.nil?
end
UNJUDGED = CheckApp.of("blog").unjudged

# --- route-missing-action -------------------------------------------------------

test "a route to an action there is not" do
  app = routed('get "/latest", to: "articles#latest"')
  assert_equal ["#{ROUTES}:#{DRAWN} error route-missing-action: GET /latest leads to ArticlesController#latest, " \
                "which is not defined"], app.findings
  assert_equal ["define latest in ArticlesController, or draw the route without it (only:, except:)"],
               one(app).fixes.map(&:description)
  assert_equal [], app.change(ARTICLES, ["  def edit\n", "  def latest\n    head :ok\n  end\n\n  def edit\n"]).findings
end

test "one a resources line draws, misspelled in the controller" do
  app = CheckApp.of("blog", ARTICLES => ["  def update\n", "  def updaet\n"])
  line = app.text(ROUTES).lines.index { |text| text.include?("resources :articles") } + 1
  assert_equal ["#{ROUTES}:#{line} error route-missing-action: PATCH /articles/:id leads to ArticlesController#update, " \
                "which is not defined"], app.findings
  assert_equal ["updaet"], one(app).did_you_mean
end

test "def new, which routes call new_action" do
  app = CheckApp.of("blog", ARTICLES => ["def new_action", "def new"])
  assert_equal "GET /articles/new leads to ArticlesController#new_action, which is not defined", one(app).message
  assert_equal [], app.repair.findings
end

test "a template alone is no action" do
  assert_equal ["route-missing-action"],
               routed('get "/about", to: "articles#about"', "app/views/articles/about.html.erb" => "x\n").report.findings.map(&:rule)
end

test "a route to a controller there is not" do
  app = routed("resources :artikles")
  assert_equal ["#{ROUTES}:#{DRAWN} error route-missing-action: GET /artikles leads to ArtiklesController, " \
                "which does not exist"], app.findings
  assert_equal ["articles"], one(app).did_you_mean.first(1)
end

test "a disable comment above the route" do
  app = routed("# cybertrain:disable route-missing-action -- next week\n  get \"/latest\", to: \"articles#latest\"")
  assert_equal [], app.findings
  assert_equal 1, app.report.disabled
end

test "actions from a parent, a concern, a module of lib/, and by other names" do
  assert_silent routed(<<~RUBY.gsub(/\n(?=.)/, "\n  ").chomp, {
    get "/a", to: "articles#listed"
    get "/b", to: "articles#counted"
    get "/c", to: "articles#dated"
    get "/d", to: "articles#other"
    get "/e", to: "articles#second"
    get "/f", to: "articles#third"
    get "/g", to: redirect("/articles")
  RUBY
    APPLICATION => ["  private\n", "  def listed\n    head :ok\n  end\n\n  private\n"],
    "app/controllers/concerns/counted.rb" => "module Counted\n  extend ActiveSupport::Concern\n\n  def counted\n    head :ok\n  end\nend\n",
    "lib/tools/dated.rb" => "module Tools\n  module Dated\n    def dated = head(:ok)\n  end\nend\n",
    ARTICLES => ->(text) {
      text.sub("ApplicationController\n", "ApplicationController\n  include Counted\n  include Tools::Dated\n")
          .sub("  private\n", "  alias_method :other, :index\n  alias second index\n  define_method(:third) { head :ok }\n\n  private\n")
    }
  })
end

test "a controller not read to its end is left alone" do
  latest = 'get "/latest", to: "articles#latest"'
  [
    "include Some::Package",
    "include Object.const_get(\"Counted\")",
    "def method_missing(name) = head(:ok)",
    "%w[latest].each { |name| define_method(name) { head :ok } }",
    "make_actions :latest",
    "class_eval \"def latest = 1\""
  ].each do |body|
    app = CheckApp.of("blog", ROUTES => [ROOT_ROUTE, "  #{latest}\n#{ROOT_ROUTE}"],
                              ARTICLES => ["ApplicationController\n", "ApplicationController\n  #{body}\n"])
    assert_equal [body, []], [body, app.findings.grep_v(/gen-refused/)]
  end
  assert_silent routed(latest, "lib/patch.rb" => "ArticlesController.class_eval do\n  def latest = head(:ok)\nend\n"), 1
  assert_silent routed(latest, "lib/patch.rb" => "[ArticlesController].each { |one| one.include(Some) }\n")
  assert_silent routed(latest, "vendor/zoo/latest.rb" => "class ArticlesController\n  def latest = 1\nend\n"), 1
  assert_silent routed('get "/zoo", to: "zoo#index"', "vendor/zoo/zoo.rb" => "class ZooController\nend\n"), 1
  assert_silent routed('get "/zoo", to: "zoo#index"', "lib/zoo.rb" => "ZooController = Struct.new(:ctx)\n")
end

test "a private method, and one of every object, are not called missing" do
  assert_silent routed('get "/a", to: "articles#set_article"'), 1
  assert_silent routed('get "/a", to: "articles#test"'), 1
end

test "a class reopened in another file" do
  assert_silent routed('get "/latest", to: "articles#latest"',
                       "lib/more.rb" => "class ArticlesController\n  def latest\n    head :ok\n  end\nend\n")
end

# --- callback-undefined-method ------------------------------------------------------

test "a callback naming a method there is not, and its edit" do
  app = CheckApp.of("blog", ARTICLES => ["before_action :set_article", "before_action :set_artcle"])
  line = app.text(ARTICLES).lines.index { |text| text.include?("set_artcle") } + 1
  assert_equal ["#{ARTICLES}:#{line} error callback-undefined-method: before_action names set_artcle, " \
                "which ArticlesController does not define"], app.findings
  assert_equal "set_article", one(app).did_you_mean.first
  assert_equal [], app.repair.findings
end

test "after_action, rescue_from, and a concern's" do
  assert_equal ["#{ARTICLES}:4 error callback-undefined-method: after_action names zebra, " \
                "which ArticlesController does not define"], articles("after_action :zebra").findings
  assert_equal ["#{ARTICLES}:4 error callback-undefined-method: rescue_from names zebra, " \
                "which ArticlesController does not define"], articles("rescue_from ArgumentError, with: :zebra").findings
  gate = "app/controllers/concerns/admin_gate.rb"
  app = CheckApp.of("blog", gate => ["before_action :require_admin", "before_action :require_boss"])
  finding = one(app)
  assert_equal [gate, "before_action names require_boss, which Admin::ArticlesController does not define"],
               [finding.file, finding.message]
end

test "an option a callback does not take" do
  assert_equal ["#{ARTICLES}:4 error callback-undefined-method: before_action takes only: and except:, not if: it raises " \
                "as the class is read"], articles("before_action :set_article, if: :local?").findings
  assert_equal 1, articles("skip_before_action :resume_session, unless: :local?, only: [:show]").findings.size
  # What the message says.
  said = CheckApp.of("blog").run("-r", "cybertrain/preview", "-e", <<~RUBY)
    require "cybertrain"
    Class.new(Cybertrain::Controller) { before_action :x, if: :y } rescue puts($!.class)
  RUBY
  assert_equal "ArgumentError\n", said
  # A method of the application's own by that name.
  assert_silent articles("before_action :set_article, if: :local?\n",
                         APPLICATION => ["  before_action :set_locale\n",
                                         "  def self.before_action(name = nil, only: [], except: [], if: nil) = super(name, only:, except:)\n" \
                                         "  before_action :set_locale\n"])
end

test "one line in a parent of every controller is one finding" do
  app = CheckApp.of("blog", APPLICATION => ["before_action :set_locale", "before_action :set_lcale"])
  assert_equal [[APPLICATION, "callback-undefined-method"]], app.report.findings.map { |found| [found.file, found.rule] }
  assert_equal [], app.repair.findings
end

test "a disable comment beside the callback" do
  app = articles("before_action :zebra # cybertrain:disable callback-undefined-method -- in the next change")
  assert_equal [], app.findings
  assert_equal 1, app.report.disabled
end

test "callbacks that are right, or never run" do
  assert_silent articles(<<~RUBY)
    before_action :zebra, only: [:gone]
    before_action :lion, except: [:index, :show, :new, :edit, :create, :update, :destroy, :cover]
    before_action { head :ok if params[:x] }
    before_action :tiger
    skip_before_action :tiger
    before_action :head
    before_action :binding
    before_action :second_name
    attr_reader :second_name
  RUBY
end

test "a controller of a module whose parent has its own name" do
  admin = "app/controllers/admin/articles_controller.rb"
  app = CheckApp.of("blog", admin => "module Admin\n  class ArticlesController < ArticlesController\n" \
                                     "    before_action :set_article, only: [:destroy]\n  end\nend\n")
  assert_silent app
end

test "a parent's callback that only its children define" do
  assert_silent CheckApp.of("blog", {
    "app/controllers/pages_controller.rb" => "class PagesController < ApplicationController\n  before_action :load_page\nend\n",
    "app/controllers/helps_controller.rb" => <<~RUBY,
      class HelpsController < PagesController
        def show
          render plain: "help"
        end

        private

        def load_page = nil
      end
    RUBY
    ROUTES => [ROOT_ROUTE, "  resource :help, only: [:show]\n#{ROOT_ROUTE}"]
  })
end

test "a callback of a controller not read to its end is left alone" do
  assert_silent articles("before_action :zebra\n", "lib/patch.rb" => "ArticlesController.include(Zoo)\n"), 1
  assert_silent articles("before_action :zebra, only: ACTIONS\n"), 1
  assert_silent articles("before_action :zebra\n", "lib/top.rb" => "def zebra = nil\n")
  assert_silent articles("before_action :zebra\n", "vendor/zoo/zebra.rb" => "module Zoo\n  def zebra = 1\nend\n",
                                                "vendor/zoo/all.rb" => "ApplicationController.include(Zoo)\n"), 1
end

# --- the facts they share -------------------------------------------------------------

test "what a controller is made of" do
  app = CheckApp.of("chat")
  Dir.chdir(app.dir) do
    facts = Cybertrain::Check::App.new(app.dir)
    routed = facts.routed_controllers
    bots = routed.all.find { |controller| controller.name == "Messages::ByBotsController" }
    assert_equal ["messages/by_bots", nil], [bots.path, bots.unread]
    assert_equal %w[index create update destroy], bots.actions
    assert_equal "Messages::ByBotsController", bots.chain.owners.first.name
    assert_equal "Cybertrain::Controller", bots.chain.owners.last.name
    assert bots.chain.owners.map(&:name).include?("Authentication")
    assert_equal ["app/controllers/messages/by_bots_controller.rb", :public],
                 [bots.chain.method("create").source.file, bots.chain.method("create").visibility]
    assert_equal nil, bots.chain.method("zebra")
  end
end

test "what a template is rendered with" do
  app = CheckApp.of("blog")
  Dir.chdir(app.dir) do
    sites = Cybertrain::Check::App.new(app.dir).render_sites
    form = sites.context("comments/_form.html.erb")
    assert_equal %w[ArticlesController CommentsController], form.controllers.to_a.sort
    assert_equal [["articles", ""], ["comments", ""]], form.dirs.to_a.sort
    assert_equal [false, true, true], [form.detached, form.names_read, form.certain]
    site = sites.sites.find { |found| found.from == "articles/show.html.erb" && found.way == :partial }
    assert_equal ["comments/form", ["comment"], true, false], [site.name, site.locals.keys, site.locals_read, site.ruby?]
    mail = sites.context("mail/_password_reset.html.erb")
    assert_equal [true, [], %w[url user]], [mail.detached, mail.controllers.to_a, mail.names.to_a.sort]
  end
end

# --- code of another object inside a controller -------------------------------------

test "silent: a method a block gives another class, or one object, is not the controller's" do
  assert_silent articles(<<~'RUBY'), 1
    Row = Struct.new(:id) do
      def cover = id
      def html = render("row")
      def card = render(partial: "nowhere")
      def article_card_path = id
      def link = article_card_path
    end

    def labelled
      row = Object.new
      def row.text = t("no.such.key")
      def row.html = render("nowhere")
      row
    end

    class << Article
      def html = render("list")
    end
  RUBY
end

test "silent: an action that is defined twice, or under a class made in a block" do
  report = <<~'RUBY'
    class ReportsController < ApplicationController
      allow_unauthenticated_access

      if ENV["PLAIN"].nil?
        def index = render(plain: "ok")
      else
        def index = nil
      end

      def show
        head 404
      end

      Row = Struct.new(:id) do
        def show = nil
      end
    end
  RUBY
  assert_silent routed('get "/reports", to: "reports#index"', "app/controllers/reports_controller.rb" => report)
  assert_silent routed('get "/reports/:id", to: "reports#show"', "app/controllers/reports_controller.rb" => report)
end

test "a class method defined by the class's name is its own" do
  found = articles("def ArticlesController.kind\n  no_such_path\nend\n").findings
  assert_equal ["#{ARTICLES}:5 error route-unknown-helper: no route has the helper no_such_path"], found
end

Cybertrain::Test.run!
