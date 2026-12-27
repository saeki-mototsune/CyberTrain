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

test "def new and def new_action are both the action new" do
  assert_silent CheckApp.of("blog", ARTICLES => ["def new", "def new_action"])
  # Of a class above, of a concern, and one that calls the other.
  above = "  def new\n    head :ok\n  end\n\n  private\n"
  assert_silent CheckApp.of("blog", APPLICATION => ["  private\n", above], ARTICLES => ["def new", "def fresh"])
  assert_silent articles("include Opened\n", "app/controllers/concerns/opened.rb" =>
                                               "module Opened\n  extend ActiveSupport::Concern\n\n  def new = head(:ok)\nend\n")
                  .change(ARTICLES, ["def new", "def fresh"])
  app = CheckApp.of("blog", ARTICLES => ["def new", "def neww"])
  assert_equal "GET /articles/new leads to ArticlesController#new, which is not defined", one(app).message
  assert_equal [["neww"], "define new in ArticlesController, or draw the route without it (only:, except:)"],
               [one(app).did_you_mean, one(app).fixes.last.description]
end

test "what def new runs is the action's as well" do
  ["def new", "def new_action"].each do |line|
    app = CheckApp.of("blog", ARTICLES => ["def new\n", "#{line}\n    render \"nowhere\"\n    return\n"])
    assert_equal [%w[error render-missing-template]], app.report.findings.map { |found| [found.severity, found.rule] }
  end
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

test "every callback of a line, of each kind, and the methods it asks first" do
  lines = <<~RUBY
    before_action :set_article, :zebra, only: :show
    around_action :lion
    prepend_before_action :tiger
    append_after_action :panda, :koala
    skip_after_action :koala, if: :bear?
    before_action :koala, if: [:local?, :puma?]
    allow_unauthenticated_access only: :new, unless: :lynx?

    private

    def local? = true
    def koala = nil
  RUBY
  names = articles(lines).report.findings.map(&:message)
  assert_equal ["before_action names zebra, which ArticlesController does not define",
                "around_action names lion, which ArticlesController does not define",
                "prepend_before_action names tiger, which ArticlesController does not define",
                "append_after_action names panda, which ArticlesController does not define",
                "skip_after_action asks bear?, which ArticlesController does not define",
                "before_action asks puma?, which ArticlesController does not define",
                "allow_unauthenticated_access asks lynx?, which ArticlesController does not define"], names
end

test "an option a callback does not take" do
  taken = "it takes only:, except:, if:, unless:, raise: and prepend:"
  assert_equal ["#{ARTICLES}:4 error callback-undefined-method: before_action takes no onyl:, and raises as the class is " \
                "read: #{taken}"], articles("before_action :admin?, onyl: [:show]").findings
  assert_equal ["only"], one(articles("before_action :admin?, onyl: [:show]")).did_you_mean
  assert_silent articles("before_action :admin?, onyl: [:show]").repair
  assert_equal ["skip_before_action takes no prepend:, and raises as the class is read: it takes only:, except:, if:, " \
                "unless: and raise:"],
               articles("skip_before_action :resume_session, prepend: true, only: [:show]").report.findings.map(&:message)
  # What the message says.
  said = CheckApp.of("blog").run("-r", "cybertrain/preview", "-e", <<~RUBY)
    require "cybertrain"
    Class.new(Cybertrain::Controller) { before_action :x, onyl: :y } rescue puts($!.message)
  RUBY
  assert_equal "unknown keyword: :onyl\n", said
  # A method of the application's own by that name.
  assert_silent articles("before_action :admin?, onyl: :local?\n",
                         APPLICATION => ["  before_action :set_locale\n",
                                         "  def self.before_action(name = nil, only: [], except: [], onyl: nil) = super(name, only:, except:)\n" \
                                         "  before_action :set_locale\n"])
end

test "silent: the declarations as Rails writes them" do
  assert_silent articles(<<~RUBY)
    protect_from_forgery with: :exception, prepend: true, unless: :local?
    before_action :set_article, :local?, only: :destroy, if: :local?, raise: false
    before_action -> { head :ok if params[:x] }, only: "show", unless: -> { local? }
    before_action { head :ok if params[:x] }
    around_action :within, except: %w[show edit]
    around_action { |controller, action| action.call }
    append_after_action :noted, if: [:local?, -> { local? }]
    prepend_around_action :outside, only: nil
    skip_around_action :outside, only: :index, if: :local?
    skip_before_action :verify_authenticity_token, only: %i[update]
    with_options only: :show do
      before_action :seen, unless: :local?
    end
    with_options if: :local? do |on|
      on.before_action :heard, only: :edit
    end
    rescue_from ArgumentError, "KeyError", with: :noted
    rescue_from(IOError) { |error| head :bad_request }
    helper :all
    wrap_parameters false

    private

    def local? = true
    def noted = nil
    def seen = nil
    def heard = nil
    def within = yield
    def outside(&block) = block.call
  RUBY
end

test "with_options: its options are those of the lines in it" do
  assert_silent articles("with_options only: [:gone] do\n  before_action :zebra\nend\n")
  assert_equal ["before_action asks puma?, which ArticlesController does not define",
                "before_action names zebra, which ArticlesController does not define",
                "before_action names lion, which ArticlesController does not define"],
               articles("with_options only: [:show], if: :puma? do |on|\n  on.before_action :zebra\n  " \
                        "on.before_action :lion, only: :edit\nend\n").report.findings.map(&:message)
end

# --- callback-declared-again --------------------------------------------------------

AGAIN = "\n\nprivate\n\ndef guard = nil\ndef guard_more = nil\ndef local? = true\n"

test "a callback declared twice in one class, whose first line is lost for some action" do
  app = articles("before_action :guard, only: [:edit, :update]\nbefore_action :guard, only: :destroy#{AGAIN}")
  assert_equal ["#{ARTICLES}:5 warning callback-declared-again: before_action :guard takes the place of line 4's, which " \
                "no longer runs: nothing calls guard before edit, update"], app.findings
  assert_equal ["write one line with every action, or give the second a method of another name"], one(app).fixes.map(&:description)
  assert_silent app.change(ARTICLES, ["  before_action :guard, only: [:edit, :update]\n  before_action :guard, only: :destroy\n",
                                      "  before_action :guard, only: [:edit, :update, :destroy]\n"])
  # What the message says.
  said = CheckApp.of("blog").run("-r", "cybertrain/preview", "-e", <<~RUBY)
    require "cybertrain"
    kind = Class.new(Cybertrain::Controller) { before_action :guard, only: [:edit]; before_action :guard, only: :destroy }
    chain = Cybertrain::Controller.chain_for(kind).select { |callback| callback.name == :guard }
    puts chain.size, chain.first.applies?(:edit), chain.first.applies?(:destroy)
  RUBY
  assert_equal "1\nfalse\ntrue\n", said
end

test "one that is lost by a condition, in a concern, and by a line with several names" do
  gate = "app/controllers/concerns/admin_gate.rb"
  assert_equal ["before_action :guard takes the place of line 4's, which no longer runs: nothing calls guard where the " \
                "if: or unless: of line 5 does not hold"],
               articles("before_action :guard\nbefore_action :guard, if: :local?#{AGAIN}").report.findings.map(&:message)
  assert_equal ["after_action :guard takes the place of line 4's, which no longer runs: nothing calls guard after show"],
               articles("after_action :guard, only: :show\nafter_action :guard_more, :guard, except: :show#{AGAIN}")
                 .report.findings.map(&:message)
  app = CheckApp.of("blog", gate => ["before_action :require_admin", "before_action :require_admin, only: :index\n    " \
                                                                     "before_action :require_admin, except: :index"])
  assert_equal [[gate, "callback-declared-again"]], app.report.findings.map { |found| [found.file, found.rule] }
end

test "protect_from_forgery declared again: its first line is gone" do
  fix = "write one line with every action"
  app = articles("protect_from_forgery only: :create\nprotect_from_forgery only: :update\n")
  assert_equal ["#{ARTICLES}:5 warning callback-declared-again: protect_from_forgery takes the place of line 4's, " \
                "which no longer runs: nothing calls verify_authenticity_token before create"], app.findings
  assert_equal [fix], one(app).fixes.map(&:description)
  assert_equal ["protect_from_forgery takes the place of line 4's, which no longer runs: nothing calls " \
                "verify_authenticity_token where the if: or unless: of line 5 does not hold"],
               articles("protect_from_forgery with: :exception\nprotect_from_forgery if: :local?\n" \
                        "def local? = true\n").report.findings.map(&:message)
  # One way or the other of naming the check.
  assert_equal ["callback-declared-again"],
               articles("protect_from_forgery only: :create\nbefore_action :verify_authenticity_token, only: :update\n")
                 .report.findings.map(&:rule)
  ["protect_from_forgery only: :create\nprotect_from_forgery", "protect_from_forgery with: :exception",
   "protect_from_forgery\nskip_forgery_protection\nprotect_from_forgery only: :create",
   "protect_from_forgery with: :exception\nprotect_from_forgery with: :null_session"].each do |lines|
    assert_equal [lines, []], [lines, articles("#{lines}\n").findings]
  end
end

test "a skip with if: nil skips nothing: what stands below is declared again" do
  app = articles("before_action :guard\nskip_before_action :guard, if: nil\nbefore_action :guard, only: :edit#{AGAIN}")
  assert_equal ["#{ARTICLES}:6 warning callback-declared-again: before_action :guard takes the place of line 4's, " \
                "which no longer runs: nothing calls guard before cover, index, create, new, show, update, destroy"],
               app.findings
end

test "0.4's allow_unauthenticated_access is not refused, another method with its default is" do
  opened = lambda do |name|
    "def self.#{name}(only: [], except: [])\n  skip_before_action(:require_authentication, only: only, except: except)\nend\n"
  end
  assert_silent articles(opened.call("allow_unauthenticated_access"))
  assert_equal ["gen-refused"], articles(opened.call("open_all")).report.findings.map(&:rule)
end

test "silent: a callback declared again that loses nothing, or not surely" do
  [
    "before_action :guard, only: :show\nbefore_action :guard",
    "before_action :guard, only: :show\nbefore_action :guard, only: [:edit, :show]",
    "before_action :guard, only: :show, if: :local?\nbefore_action :guard, only: :show, if: :local?",
    "before_action :guard, :guard",
    "before_action :guard, if: :local?\nbefore_action :guard, if: [:local?]",
    "before_action :guard, if: [:local?, :guard_more]\nbefore_action :guard, if: :local?",
    "before_action :guard\nskip_before_action :guard, if: :local?\nbefore_action :guard, only: :edit",
    "before_action :guard, only: :gone\nbefore_action :guard, only: :show",
    "before_action :guard, only: :show\nafter_action :guard, only: :edit",
    "before_action :guard, only: :show\nskip_before_action :guard\nbefore_action :guard, only: :edit",
    "if ENV[\"PLAIN\"]\n  before_action :guard, only: :show\nelse\n  before_action :guard, only: :edit\nend",
    "before_action(-> { guard }, only: :show)\nbefore_action(-> { guard }, only: :edit)",
    "before_action(only: :show) { guard }\nbefore_action(only: :edit) { guard }",
    "before_action :guard, only: ENV.fetch(\"A\").split.map(&:to_sym)\nbefore_action :guard, only: :edit"
  ].each do |lines|
    found = articles("#{lines}#{AGAIN}", {}).findings.grep_v(/gen-refused|callback-unknown-action/)
    assert_equal [lines, []], [lines, found]
  end
  # The class above's, replaced on purpose.
  assert_silent articles("before_action :set_locale, only: :show")
end

test "one declared again after a skip for some actions, in a concern, and with a condition written another way" do
  gone = "takes the place of line 4's, which no longer runs: nothing calls guard before"
  app = articles("before_action :guard\nskip_before_action :guard, only: :show\nbefore_action :guard, only: :edit#{AGAIN}")
  assert_equal ["#{ARTICLES}:6 warning callback-declared-again: before_action :guard #{gone} cover, index, create, new, update, " \
                "destroy"], app.findings
  # The first line did not reach show either.
  assert_silent articles("before_action :guard, only: :show\nskip_before_action :guard, only: :show\n" \
                         "before_action :guard, only: :edit#{AGAIN}")
  # What the message says.
  said = CheckApp.of("blog").run("-r", "cybertrain/preview", "-e", <<~RUBY)
    require "cybertrain"
    kind = Class.new(Cybertrain::Controller) do
      before_action :guard
      skip_before_action :guard, only: :show
      before_action :guard, only: :edit
    end
    chain = Cybertrain::Controller.chain_for(kind).select { |callback| callback.name == :guard }
    puts chain.size, chain.first.applies?(:index), chain.first.applies?(:edit)
  RUBY
  assert_equal "1\nfalse\ntrue\n", said
  gate = "app/controllers/concerns/gate.rb"
  concern = "module Gate\n  extend ActiveSupport::Concern\n\n  included do\n    before_action :guard, only: [:show, :edit]\n" \
            "  end\n\n  private\n\n  def guard = nil\nend\n"
  app = articles("include Gate\nbefore_action :guard, only: :edit\n", gate => concern)
  assert_equal ["#{ARTICLES}:5 warning callback-declared-again: before_action :guard takes the place of line 5's of " \
                "#{gate}, which no longer runs: nothing calls guard before show"], app.findings
  # The parent's concern is replaced on purpose, as the parent's own line.
  assert_silent articles("before_action :guard, only: :edit\n", gate => concern, APPLICATION =>
                         ["  before_action :set_locale\n", "  include Gate\n  before_action :set_locale\n"])
end

# --- callback-after-order -------------------------------------------------------------

test "two after_action that touch the same thing run in reverse" do
  body = "after_action :count, :stamp, only: :show\n\nprivate\n\ndef count = @seen = 1\ndef stamp = response.set_header(\"x-seen\", @seen.to_s)\n"
  app = articles(body)
  assert_equal ["#{ARTICLES}:4 warning callback-after-order: stamp runs before count: the last after_action declared runs " \
                "first, and both use @seen"], app.findings
  assert_equal ["name stamp above count if count has to run first"], one(app).fixes.map(&:description)
  lines = "after_action { |c| c.response.drop_header(\"Vary\") }\nafter_action :stamp, only: :show\n\nprivate\n\n" \
          "def stamp = response.set_header(\"vary\", \"cookie\")\n"
  assert_equal ["stamp runs before the block of line 4: the last after_action declared runs first, and both use response (vary)"],
               articles(lines).report.findings.map(&:message)
  assert_silent articles("# cybertrain:disable callback-after-order -- meant so\n#{body}")
  assert_equal ["again runs before count: the last after_action declared runs first, and both use @seen"],
               articles("after_action :count, :again\n\nprivate\n\ndef count = @seen = 1\ndef again = @seen ||= 2\n")
                 .report.findings.map(&:message)
end

test "silent: after_action lines whose order shows nowhere" do
  rest = "\n\nprivate\n\ndef count = @seen = 1\ndef stamp = response.set_header(\"x-seen\", @seen.to_s)\n" \
         "def read = Cybertrain.logger.info(@seen.to_s)\ndef note = Cybertrain.logger.info(\"x\")\n"
  ["after_action :count\nafter_action :note", "after_action :read\nafter_action :read_more", "after_action :count, only: :show\n" \
   "after_action :stamp, except: :show", "after_action :count\nafter_action :stamp\nskip_after_action :stamp",
   "before_action :count\nafter_action :stamp", "after_action :count, :recount", "after_action :count, :tally",
   "after_action :count, :stamp, only: :show\nskip_after_action :stamp, only: :show"].each do |lines|
    more = "def read_more = read\ndef recount = @seen = 2\ndef tally = (@seen = 3) && Cybertrain.logger.info(@seen.to_s)\n"
    assert_equal [lines, []], [lines, articles("#{lines}#{rest}#{more}").findings]
  end
  # Both only read the session, whichever way.
  ["session.dig(:a, :b)", "session.fetch(:a, 1)", "session.values", "flash.notice", "cookies.fetch(:a, \"\")"].each do |read|
    both = "after_action :one\nafter_action :two\n\nprivate\n\ndef one = Cybertrain.logger.info(#{read}.to_s)\n" \
           "def two = Cybertrain.logger.info([session[:a], flash[:a], cookies[:a]].to_s)\n"
    assert_equal [read, []], [read, articles(both).findings]
  end
end

# --- csrf-unprotected-session -------------------------------------------------------

API = "app/controllers/api/notes_controller.rb"
API_ROUTE = "namespace :api do |api|\n    api.resources :notes, only: [:index, :create]\n  end"

# An API controller whose requests are signed in as `who` says.
def api(who, line: "", parent: "ActionController::API", route: API_ROUTE, files: {})
  routed(route, { API => <<~RUBY }.merge(files))
    module Api
      class NotesController < #{parent}
        before_action :find_reader
        #{line}

        def index = render(json: [])
        def create = render(json: {})

        private

        def find_reader
          #{who}
        end
      end
    end
  RUBY
end

test "an API controller that signs its writes in by the session" do
  who = "@reader = User.find_by(id: session[:user_id])"
  app = api(who)
  line = app.text(API).lines.index { |text| text.include?("session[") } + 1
  assert_equal ["#{API}:#{line} warning csrf-unprotected-session: Api::NotesController#create looks up a record by the " \
                "session, and ActionController::API checks no CSRF token: only the cookie's SameSite keeps another site's page out"], app.findings
  assert_equal ["declare protect_from_forgery with: :exception in Api::NotesController, or read a credential the browser " \
                "does not send by itself"], one(app).fixes.map(&:description)
  assert_equal 1, api("id = session[:user_id]\n@reader = User.find(id) unless id.nil?").findings.size
  assert_equal 1, api("id = session[:user_id].to_s\n@reader = User.find_by(id: id.to_i) unless id.empty?").findings.size
  assert_equal 1, api("@reader = User.find_by(id: cookies.signed[:user_id])").findings.size
  assert_equal 1, api("@reader = User.find_by(id: session.fetch(:user_id))").findings.size
  assert_equal 1, api("@reader = User.find_by(id: session.dig(:user, \"id\"))").findings.size
  # In the callback's own block.
  ["before_action { @reader = User.find_by(id: session[:user_id]) }", "before_action -> { User.find(session[:user_id]) }",
   "before_action(only: :create) do\n      id = cookies.signed[:user_id]\n      User.find(id)\n    end"].each do |line|
    assert_equal [line, ["csrf-unprotected-session"]], [line, api("nil", line:).report.findings.map(&:rule)]
  end
  # The generated sign-in, included below ActionController::API.
  assert_equal ["csrf-unprotected-session"],
               api("nil", line: "include Authentication\n    def record_not_found = nil").report.findings.map(&:rule)
end

test "silent: an API controller with the check, without a session, or that only reads" do
  who = "@reader = User.find_by(id: session[:user_id])"
  assert_silent api(who, line: "protect_from_forgery with: :exception")
  assert_silent api(who, parent: "ApplicationController")
  assert_silent api(who, parent: "ActionController::Base")
  assert_silent api(who, route: API_ROUTE.sub(", :create", ""))
  assert_silent api(who, line: "skip_before_action :find_reader, only: :create")
  assert_silent api("nil", line: "before_action(only: :index) { User.find(session[:user_id]) }")
  assert_silent api("@reader = User.find_by(email_address: request.header(\"x-email\"))")
  assert_silent api("I18n.locale = session[:locale].to_s if session[:locale]")
  assert_silent api("session[:seen] = \"1\"")
  assert_silent api(who, files: { "config/app.rb" => ->(now) { now.sub(/^(\s*)c\.\w/) { "#{$1}c.csrf = false\n#{_1}" } } })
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
