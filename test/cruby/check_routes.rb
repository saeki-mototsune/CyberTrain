require_relative "support/check_app"

# The rules route-unknown-helper and route-helper-arguments of
# `cybertrain check` (cybertrain/check/rules/route_helpers.rb) on broken
# copies of the examples.

CheckApp.leave_out "template-unassigned-ivar"

SHOW = "app/views/articles/show.html.erb"
CONTROLLER = "app/controllers/articles_controller.rb"
HELPER = "app/helpers/links_helper.rb"
UNKNOWN = "error route-unknown-helper: no route has the helper"

# The blog, with this line first in the article's page.
def page(line, files = {}) = CheckApp.of("blog", { SHOW => ->(text) { "#{line}\n#{text}" } }.merge(files))

# The blog with a helper module of this body, from line 2 on.
def helper(body, files = {}) = CheckApp.of("blog", { HELPER => "module LinksHelper\n#{body}\nend\n" }.merge(files))

test "a helper no route has, in a template: its place, the one meant, and the edit" do
  app = page('<%= link_to "All", articels_path %>')
  assert_equal ["#{SHOW}:1 #{UNKNOWN} articels_path"], app.findings
  finding = app.report.findings[0]
  assert_equal "articels_path", app.text(SHOW)[finding.column - 1, 13]
  assert_equal "articles_path", finding.did_you_mean.first
  assert_equal [], app.repair.findings
end

test "called with arguments, in a block, in a condition, as _url" do
  app = page("<% if true %>\n<%= form_with url: artcle_url(@article, page: 2) do |f| %>\n<% end %>\n<% end %>")
  assert_equal ["#{SHOW}:2 #{UNKNOWN} artcle_url"], app.findings
  assert_equal [], app.repair.findings
end

test "too few arguments, called or by its bare name" do
  message = "error route-helper-arguments: article_path needs 1 argument (article), 0 given"
  assert_equal ["#{SHOW}:1 #{message}"], page('<%= link_to "x", article_path %>').findings
  assert_equal ["#{SHOW}:1 #{message}"], page('<%= link_to "x", article_path(format: :json) %>').findings
  app = page('<%= link_to "x", article_comment_path(@article) %>')
  assert_equal ["#{SHOW}:1 error route-helper-arguments: article_comment_path needs 2 arguments (article, comment), 1 given"],
               app.findings
  assert_equal ["write article_comment_path(article, comment)"], app.report.findings[0].fixes.map(&:description)
end

test "a segment that may be missing needs no argument, and a block's helper has its own" do
  routes = { "config/routes.rb" => ->(text) { text.sub(/^end\s*\z/, <<~'RUBY') } }
      get "/list/:kind(/:page)", to: "articles#index", as: :list
      get "/@:nick(/:tab)", to: "articles#index", as: :nick, defaults: { nick: "me" }
      direct(:latest) { |article, options| article_path(article, options) }
      get "/secure", to: redirect(protocol: "https")
    end
  RUBY
  assert_equal [], CheckApp.of("blog", routes).findings
  assert_equal [], page('<%= list_path("a") %><%= list_path("a", 2) %><%= nick_path %><%= latest_path(@article) %>', routes).findings
  assert_equal ["#{SHOW}:1 error route-helper-arguments: list_path needs 1 argument (kind), 0 given",
                "#{SHOW}:1 error route-helper-arguments: latest_path needs 1 argument (article), 0 given"].sort,
               page("<%= list_path %><%= latest_path %>", routes).findings.sort
end

test "too few arguments in Ruby, where the helper is a method" do
  app = CheckApp.of("blog", CONTROLLER => ["  def index\n", "  def index\n    return redirect_to article_path if params[:x]\n"])
  line = app.text(CONTROLLER).lines.index { |text| text.include?("redirect_to article_path if") } + 1
  assert_equal ["#{CONTROLLER}:#{line} error route-helper-arguments: article_path needs 1 argument (article), 0 given"], app.findings
  assert_equal ["write article_path(article)"], app.report.findings[0].fixes.map(&:description)
  assert_equal ["#{HELPER}:2 error route-helper-arguments: article_comment_url needs 2 arguments (article, comment), 1 given"],
               helper("  def x(article) = self.article_comment_url(article)").findings
end

test "silent, in Ruby: enough arguments, or a number that is not known" do
  # A Hash is an argument, and a template's page: is none.
  app = helper("  def a(x) = article_path(x)\n\n  def b(x) = article_path(x, page: 2)\n\n  def c(x) = article_comment_path(*x)\n\n" \
               "  def e = article_path(id: 1)\n\n  def f = articles_path",
               CONTROLLER => ->(text) { text.sub(/^end\s*\z/, "\n  private\n\n  def d(...) = article_path(...)\nend\n") })
  assert_equal [[], 0], [app.findings, app.unjudged]
  { "rescued" => helper("  def a\n    article_path\n  rescue ArgumentError\n    \"/\"\n  end"),
    "a method of the application's" => helper("  def a = article_path", "lib/x.rb" => "module X\n  def article_path = \"/\"\nend\n"),
    "a class that is not read" => helper("  def a = article_path", "lib/x.rb" => "class X\n  include Links::Helpers\nend\n"),
    "a package" => helper("  def a = article_path", "spin.toml" => ->(text) { "#{text}links = \"1.0\"\n" }) }.each do |what, one|
    assert_equal [what, [], true], [what, one.findings, one.unjudged.positive?]
  end
end

test "in a controller, a helper, a mailer and a component" do
  app = CheckApp.of("blog", CONTROLLER => ["  def index\n", "  def index\n    return redirect_to(root_pth_path) if params[:x]\n"])
  line = app.text(CONTROLLER).lines.index { |text| text.include?("root_pth_path") } + 1
  assert_equal ["#{CONTROLLER}:#{line} #{UNKNOWN} root_pth_path"], app.findings
  app = helper("  def all_link = link_to_path(\"All\", articels_path)")
  assert_equal ["#{HELPER}:2 #{UNKNOWN} articels_path"], app.findings
  assert_equal [], app.repair.findings
  app = CheckApp.of("blog", "app/components/comment_component.rb" => ["  def initialize", "  def home = homes_path\n\n  def initialize"],
                            "app/mailers/news_mailer.rb" => "class NewsMailer < ApplicationMailer\n  def news = mail(to: homes_url)\nend\n",
                            "app/mailers/application_mailer.rb" => "class ApplicationMailer < Cybertrain::Mailer::Base\nend\n",
                            "app/views/news_mailer/news.text.erb" => "news\n")
  assert_equal ["#{UNKNOWN} homes_path", "#{UNKNOWN} homes_url"], app.findings.map { |found| found[/error.*/] }
end

test "a disable comment, in a template and in Ruby" do
  assert_equal [], page("<%# cybertrain:disable route-unknown-helper -- drawn later %>\n<%= articels_path %>").findings
  assert_equal [], page("<%= article_path %><%# cybertrain:disable route-helper-arguments -- later %>").findings
  assert_equal [], helper("  # cybertrain:disable route-unknown-helper -- later\n  def x = articels_path").findings
end

test "a template nothing renders: a warning" do
  app = CheckApp.of("blog", "app/views/articles/_forgotten.html.erb" => "<%= articels_path() %><%= maybe_local_path %>\n")
  assert_equal ["app/views/articles/_forgotten.html.erb:1 warning route-unknown-helper: no route has the helper articels_path"],
               app.findings
end

test "silent: every kind of helper a route has, extra arguments, and the framework's own names" do
  routes = ["Cybertrain::Routes.draw do\n", "Cybertrain::Routes.draw do\n  direct(:homepage) { \"https://example.com/\" }\n" \
                                            "  get \"/files/*path\", to: \"articles#index\", as: \"files\"\n" \
                                            "  namespace(:staff) { |staff| staff.resources :articles, only: [:show] }\n"]
  app = page("<%= homepage_path %><%= homepage_url %><%= files_path(\"a/b\") %><%= staff_article_path(1) %>" \
             "<%= article_path(@article, 2) %><%= articles_url(page: 2) %><%= request_path %><%= asset_path(\"logo.svg\") %>",
             "config/routes.rb" => routes, "app/controllers/staff/articles_controller.rb" => <<~RUBY)
               class Staff::ArticlesController < ApplicationController
                 def show = redirect_to(staff_article_path(1))
               end
             RUBY
  assert_equal [[], 0], [app.findings, app.unjudged]
end

test "a bare name that only an instance variable has" do
  app = page('<%= link_to "Back", back_path %>', CONTROLLER => ["  def show\n", "  def show\n    @back_path = \"/\"\n"])
  assert_equal ["#{SHOW}:1 error route-unknown-helper: no route has the helper back_path"], app.findings
  assert_equal "write @back_path", app.report.findings[0].fixes.first.description
end

test "silent: a bare name that is a local, whoever gives it" do
  bare = '<%= link_to "Back", back_path %>'
  { "assigned in the template" => page("<% back_path = \"/\" %>#{bare}"),
    "a block's parameter" => page("<% [\"/\"].each do |back_path| %>#{bare}<% end %>"),
    "locals: of a controller" => page(bare, CONTROLLER => ["  def index\n", "  def index\n    return render(:show, locals: { back_path: \"/\" }) if params[:x]\n"]),
    "a keyword of render" => CheckApp.of("blog", SHOW => ->(text) { "<%= render \"articles/back\", back_path: \"/\" %>\n#{text}" },
                                         "app/views/articles/_back.html.erb" => "#{bare}\n"),
    "strict locals" => CheckApp.of("blog", SHOW => ->(text) { "<%= render \"articles/back\", back_path: \"/\" %>\n#{text}" },
                                   "app/views/articles/_back.html.erb" => "<%# locals: (back_path:) %>\n#{bare}\n"),
    "locals: nobody can read, in Ruby" => page(bare, CONTROLLER => ["  def index\n", "  def index\n    return render(:show, locals: given) if params[:x]\n"]),
    "locals: nobody can read, in a template" => CheckApp.of("blog", SHOW => ->(text) { "<%= render partial: \"articles/back\", locals: @given %>\n#{text}" },
                                                                    "app/views/articles/_back.html.erb" => "#{bare}\n") }
    .each do |what, app|
    assert_equal [what, []], [what, app.findings]
    assert_equal [what, what.include?("nobody can read")], [what, app.unjudged.positive?]
  end
end

test "a name with arguments is no local" do
  app = page('<% back_path = "/" %><%= back_path(1) %>')
  assert_equal ["#{SHOW}:1 #{UNKNOWN} back_path"], app.findings
end

test "silent: what else answers a template's names" do
  call = '<%= link_to "Back", back_path(1) %>'
  { "a component's method" => CheckApp.of("blog", "app/components/comment_component.html.erb" => "#{call}\n",
                                                  "app/components/comment_component.rb" => ["  def initialize", "  def back_path(n) = \"/\"\n\n  def initialize"]),
    "a package" => page(call, "spin.toml" => ->(text) { "#{text}links = { git = \"https://example.com/links\" }\n" }),
    "a feature of the application's" => page(call, "lib/links.rb" => "class Links < Cybertrain::Feature\n  def feature_helper?(name) = true\nend\n"),
    "a resolver of its own" => page(call, "lib/links.rb" => "Cybertrain::Views.url_resolver = Links.new\n") }
    .each do |what, app|
    assert_equal [what, []], [what, app.findings]
    assert_equal [what, !what.include?("component")], [what, app.unjudged.positive?]
  end
end

test "silent, in Ruby: whatever else could answer the name" do
  use = "  def back = link_to_path(\"Back\", back_path)\n"
  assert_equal ["#{HELPER}:2 #{UNKNOWN} back_path"], helper(use).findings
  { "a method" => helper(use, "lib/x.rb" => "module X\n  def back_path = \"/\"\nend\n"),
    "attr_reader" => helper(use, "lib/x.rb" => "class X\n  attr_reader :back_path\nend\n"),
    "delegate" => helper(use, "lib/x.rb" => "class X\n  delegate :back_path, to: :y\nend\n"),
    "Struct" => helper(use, "lib/x.rb" => "X = Struct.new(:back_path)\n"),
    "define_method" => helper(use, "lib/x.rb" => "class X\n  %w[a].each { |n| define_method(\"\#{n}_path\") { n } }\nend\n"),
    "method_missing" => helper(use, "lib/x.rb" => "module X\n  def method_missing(name, *) = name\nend\n"),
    "class_eval" => helper(use, "lib/x.rb" => "X.class_eval(File.read(\"x\"))\n"),
    "an include nobody can read" => helper(use, "lib/x.rb" => "class X\n  include Links::Helpers\nend\n"),
    "a file of vendor/" => helper(use, "lib/x.rb" => "require_relative \"../vendor/links\"\n", "vendor/links.rb" => "class Object\n  def back_path = 1\nend\n"),
    "extend of an object" => helper(use, "lib/x.rb" => "X.extend(Y)\n"),
    "a parent nobody can read" => helper(use, "lib/x.rb" => "class X < SimpleDelegator\nend\n"),
    "a rescued NameError" => helper("  def back\n    back_path\n  rescue NameError\n    \"/\"\n  end"),
    "a package" => helper(use, "spin.toml" => ->(text) { "#{text}links = \"1.0\"\n" }) }
    .each do |what, app|
    assert_equal [what, []], [what, app.findings]
    assert_equal [what, true], [what, app.unjudged.positive?]
  end
end

test "a file that does not parse: silent, and said" do
  use = "  def back = link_to_path(\"Back\", back_path)\n"
  { "lib/x.rb" => "class X\n  def\nend\n", "app/views/articles/edit.html.erb" => "<% if %>\n" }.each do |file, text|
    report = page("<%= back_path(1) %>", HELPER => "module LinksHelper\n#{use}end\n", file => text).report
    found = report.findings.map { |finding| [finding.rule, finding.file] }
    # A template does not hide what the Ruby does.
    assert_equal file.end_with?(".rb") ? [["ruby-syntax", file]] : [["route-unknown-helper", HELPER], ["template-syntax", file]], found
    assert report.unjudged.positive?
    assert report.skipped.any? { |skip| skip.rule == "route-unknown-helper" && skip.reason == "#{file} does not parse" }
  end
end

test "silent, in Ruby: a local variable, defined?, a receiver, the framework's methods, and test/" do
  app = helper("  def a\n    back_path = \"/\"\n    back_path\n  end\n\n  def b(back_path) = back_path\n\n" \
               "  def c = defined?(other_path) ? other_path : 2\n\n  def d(x) = x.other_path\n\n  def e = blob_path",
               "app/models/shelf.rb" => "module Shelf\n  def self.x = other_path\nend\n",
               "test/x_test.rb" => "nope_path\n")
  assert_equal [[], 1], [app.findings, app.unjudged]
end

Cybertrain::Test.run!
