require_relative "support/check_app"

# The rules i18n-missing-key and i18n-missing-argument of `cybertrain check`
# (cybertrain/check/rules/translations.rb) on broken copies of the examples.

CheckApp.leave_out "i18n-locale-gap", "i18n-argument-mismatch"

SHOW = "app/views/articles/show.html.erb"
CONTROLLER = "app/controllers/articles_controller.rb"
CONFIG = "config/app.rb"
LOCALES = "  c.i18n_available_locales = [:en, :ja]\n"
MISSING = "error i18n-missing-key: no dictionary has the translation"
ARGUMENT = "error i18n-missing-argument: the translation"
# One text with a name, one with plural forms, a list, and what only one of
# the locales has.
WORDS = {
  "config/locales/words.en.yml" => <<~YAML,
    en:
      words:
        hello: "Hello, %{name}"
        both: "%{first} %{last}"
        percent: "100%% of %%{name}"
        days: [a, b]
        only_en: "English"
        half: "Hello, %{name}"
        items:
          one: "one item"
          other: "%{count} items"
        owned:
          one: "one of %{owner}"
          other: "%{count} of %{owner}"
        partly:
          one: "one"
          other: "%{count} of %{owner}"
  YAML
  "config/locales/words.ja.yml" => <<~YAML
    ja:
      words:
        hello: "こんにちは、%{name}"
        half: "こんにちは"
        items:
          other: "%{count}個"
  YAML
}.freeze

# The blog with those words and this line first in the article's page.
def page(line, files = {}) = CheckApp.of("blog", { SHOW => ->(text) { "#{line}\n#{text}" } }.merge(WORDS, files))

# The blog with those words and this line first in ArticlesController#create.
def create(line, files = {})
  CheckApp.of("blog", { CONTROLLER => ["  def create\n", "  def create\n    #{line}\n"] }.merge(WORDS, files))
end
# AdminGate with a method that translates key.
GATE = ->(key) { ->(text) { text.sub(/^end\s*\z/, "\n  def gate_text = t(\"#{key}\")\nend\n") } }
CREATE = File.readlines(File.join(CheckApp::REPO, "examples/blog", CONTROLLER)).index("  def create\n") + 2

test "a missing key in a template: its place, the one meant, and the edit" do
  app = page('<%= t("words.helo", name: "Ann") %>')
  assert_equal ["#{SHOW}:1 #{MISSING} words.helo (en, ja)"], app.findings
  finding = app.report.findings[0]
  assert_equal "words.helo", app.text(SHOW)[finding.column - 1, 10]
  assert_equal "words.hello", finding.did_you_mean.first
  assert_equal [], app.repair.findings
end

test "a lazy key: by the template's own name, partials and components too" do
  app = page('<%= t(".writen") %>')
  assert_equal ["#{SHOW}:1 #{MISSING} articles.show.writen (en, ja)"], app.findings
  assert_equal ".written", app.report.findings[0].did_you_mean.first
  assert_equal [], app.repair.findings
  app = CheckApp.of("blog", "app/views/articles/_form.html.erb" => ->(text) { "#{text}<%= t(\".nope_at_all\") %>\n" },
                            "app/components/comment_component.html.erb" => "<%= translate \".nope_at_all\" %>\n")
  assert_equal ["#{MISSING} articles.form.nope_at_all (en, ja)", "#{MISSING} comment_component.nope_at_all (en, ja)"].sort,
               app.findings.map { |found| found[/error.*/] }.sort
end

test "a key only a little like others: no name suggested, no edit; like two alike: both, no edit" do
  finding = page('<%= t("words.hat") %>').report.findings[0]
  assert_equal [[], []], [finding.did_you_mean, finding.fixes.flat_map(&:edits)]
  words = { "config/locales/more.en.yml" => "en:\n  words:\n    card_a: \"1\"\n    card_b: \"2\"\n" }
  finding = page('<%= t("words.card_c") %>', words).report.findings[0]
  assert_equal [%w[words.card_a words.card_b], []], [finding.did_you_mean, finding.fixes.flat_map(&:edits)]
end

test "a key that is no text: plural forms without count:, a group, a list" do
  message = "#{SHOW}:1 error i18n-missing-key: "
  assert_equal ["#{message}words.items holds plural forms, and the call gives no count:"], page('<%= t("words.items") %>').findings
  assert_equal ["#{message}words.items holds plural forms, and the call gives no count:"],
               page('<%= t("words.items", count_text: "2") %>').findings
  assert_equal ["#{message}words is a group of translations, not one"], page('<%= t("words") %>').findings
  assert_equal ["#{message}words.days is a list, not a text"], page('<%= t("words.days") %>').findings
end

test "a missing argument, and a misspelled one with its edit" do
  assert_equal ["#{SHOW}:1 #{ARGUMENT} words.hello needs %{name}, which the call does not give"], page('<%= t("words.hello") %>').findings
  assert_equal ["#{SHOW}:1 #{ARGUMENT} words.both needs %{first}, %{last}, which the call does not give"],
               page('<%= t("words.both") %>').findings
  app = page('<%= t("words.hello", nmae: "Ann") %>')
  assert_equal ["#{SHOW}:1 #{ARGUMENT} words.hello needs %{name}, which the call does not give"], app.findings
  assert_equal ["name"], app.report.findings[0].did_you_mean
  assert_equal [], app.repair.findings
end

test "a missing argument in every plural form, and, as a warning, in some forms or locales" do
  assert_equal ["#{SHOW}:1 #{ARGUMENT} words.owned needs %{owner}, which the call does not give"],
               page('<%= t("words.owned", count: @article.comments.size) %>').findings
  some = "which the call does not give, in some locales or plural forms"
  assert_equal ["#{SHOW}:1 warning i18n-missing-argument: the translation words.partly needs %{owner}, #{some}"],
               page('<%= t("words.partly", count: @article.comments.size) %>').findings
  assert_equal ["#{SHOW}:1 #{ARGUMENT} words.partly needs %{owner}, which the call does not give"],
               page('<%= t("words.partly", count: 2) %>').findings
  assert_equal [], page('<%= t("words.partly", count: 1) %>').findings
  assert_equal ["#{SHOW}:1 warning i18n-missing-argument: the translation words.half needs %{name}, #{some}"],
               page('<%= t("words.half") %>').findings
end

test "in Ruby: t in an action, lazy and in full, and I18n.t anywhere" do
  app = create('flash[:notice] = t(".creatd")')
  assert_equal ["#{CONTROLLER}:#{CREATE} #{MISSING} articles.create.creatd (en, ja)"], app.findings
  assert_equal [], app.repair.findings
  app = create('flash[:notice] = t("words.hello", nmae: "Ann")')
  assert_equal ["#{CONTROLLER}:#{CREATE} #{ARGUMENT} words.hello needs %{name}, which the call does not give"], app.findings
  assert_equal [], app.repair.findings
  app = CheckApp.of("blog", WORDS.merge("lib/greeting.rb" => "module Greeting\n  def self.text = ::I18n.t(:\"words.helo\", name: 1)\nend\n"))
  assert_equal ["lib/greeting.rb:2 #{MISSING} words.helo (en, ja)"], app.findings
end

test "in a concern of the controllers, a key in full" do
  app = CheckApp.of("blog", "app/controllers/concerns/admin_gate.rb" => GATE.call("nope.gone"))
  assert_equal ["#{MISSING} nope.gone (en, ja)"], app.findings.map { |found| found[/error.*/] }
end

test "a disable comment" do
  assert_equal [], page("<%# cybertrain:disable i18n-missing-key -- soon %>\n<%= t(\"nope.gone\") %>").findings
  assert_equal [], create("t(\"words.hello\") # cybertrain:disable i18n-missing-argument -- soon").findings
end

test "a template nothing renders: a warning" do
  app = CheckApp.of("blog", "app/views/articles/_forgotten.html.erb" => "<%= t(\"nope.gone\") %>\n")
  assert_equal ["app/views/articles/_forgotten.html.erb:1 warning i18n-missing-key: no dictionary has the translation nope.gone (en, ja)"],
               app.findings
end

test "silent: texts the dictionaries have, the framework's own, and one only some locales have" do
  app = page('<%= t("words.percent") %><%= t("words.only_en") %><%= t("errors.messages.blank") %>' \
             '<%= t("words.items", count: 0) %><%= t("words.hello", name: nil) %><%= t("errors.messages.too_short", count: 3) %>' \
             '<%= t("words.items", count: 2, other: 1) %><%= t("date.formats.long") %>')
  assert_equal [[], 0], [app.findings, app.unjudged]
end

test "silent, and counted: what the call does not say, in a template" do
  ['<%= t("gone", scope: "nope") %>', '<%= t("nope.gone", default: "x") %>', '<%= t("words.hello", default: "x") %>', '<%= t("nope.gone", locale: :en) %>',
   '<%= t(@article.title) %>', "<%= t(\"nope.\#{@article.id}\") %>"].each do |line|
    app = page(line)
    assert_equal [line, [], 1], [line, app.findings, app.unjudged]
  end
end

test "silent, and counted: what the call does not say, in Ruby" do
  ['t("gone", scope: :nope)', 't("nope.gone", default: "x")', 'I18n.t("nope.gone", locale: :ja)', 't("nope.gone", **options)', 't("nope.gone", options)',
   't("nope.gone", { "name" => 1 })', "t(\"nope.\#{action_name}\")", "t(key)", 't(*keys)',
   'I18n.with_locale(:ja) { I18n.t("nope.gone") }', 'I18n.with_locale(:ja) { t("words.hello") }'].each do |line|
    app = create(line)
    assert_equal [line, [], 1], [line, app.findings, app.unjudged]
  end
end

# ArticlesController with this method, private, and these texts changed.
def noted(body, changes = {}, files = {})
  CheckApp.of("blog", { CONTROLLER => ->(text) {
    changes.each { |from, to| text = text.sub(from) { to } }
    text.sub(/^end\s*\z/, "\n  private\n\n  def note = #{body}\nend\n")
  } }.merge(files))
end
CALLED = { "  def create\n" => "  def create\n    note\n" }.freeze
UPDATED = { "  def update\n" => "  def update\n    [1].each { self.note }\n" }.freeze
# A parent without a route, whose action runs for two children.
PAGES = {
  "app/controllers/pages_controller.rb" => "class PagesController < ApplicationController\n  def show\n    @title = t(\".title\")\n    render plain: @title\n  end\nend\n",
  "app/controllers/helps_controller.rb" => "class HelpsController < PagesController\nend\n",
  "app/controllers/abouts_controller.rb" => "class AboutsController < PagesController\nend\n",
  "config/routes.rb" => ["  root ", "  resource :help, only: [:show], controller: \"helps\"\n  resource :about, only: [:show], controller: \"abouts\"\n  root "]
}.freeze

def keys_of(app) = app.report.findings.map { |found| [found.severity, found.message[/translation (.*) \(/, 1]] }

test "a lazy key of a method: by every action that runs it" do
  assert_equal [["error", "articles.create.nope"]], keys_of(noted('t(".nope")', CALLED))
  assert_equal [["error", "articles.create.nope or articles.update.nope"]], keys_of(noted('t(".nope")', CALLED.merge(UPDATED)))
  assert_equal [["error", "articles.edit.nope or articles.destroy.nope"]],
               keys_of(noted('t(".nope")', "ApplicationController\n" => "ApplicationController\n  before_action :note, only: [:edit, :destroy]\n"))
  # Through a method of its own, and in a concern.
  assert_equal [["error", "articles.create.nope"]],
               keys_of(noted('t(".nope")', { "  private\n" => "  private\n\n  def told = note\n" }.merge("  def create\n" => "  def create\n    told\n")))
  assert_equal [["error", "admin.articles.index.nope or admin.articles.destroy.nope"]],
               keys_of(CheckApp.of("blog", "app/controllers/concerns/admin_gate.rb" => ->(text) {
                 text.sub("before_action :require_admin", "before_action :gate_text\n    before_action :require_admin")
                     .sub(/^end\s*\z/, "\n  def gate_text = t(\".nope\")\nend\n")
               }))
end

test "a lazy key of an inherited action: under each child's path" do
  assert_equal [["error", "helps.show.title or abouts.show.title"]], keys_of(CheckApp.of("blog", PAGES))
  one = "en:\n  helps:\n    show:\n      title: \"Help\"\n"
  app = CheckApp.of("blog", PAGES.merge("config/locales/pages.en.yml" => one))
  assert_equal [[], 1], [app.findings, app.unjudged]
  app = CheckApp.of("blog", PAGES.merge("config/locales/pages.en.yml" => "#{one}  abouts:\n    show:\n      title: \"About\"\n"))
  assert_equal [[], 0], [app.findings, app.unjudged]
end

test "a lazy key of an action: what other classes do does not matter" do
  other = "app/controllers/drafts_controller.rb"
  ["class DraftsController < ArticlesController\nend\n",
   "class DraftsController < ApplicationController\n  def again = create\nend\n",
   "class DraftsController < ApplicationController\n  before_action :create\n\n  def create = nil\nend\n"].each do |text|
    assert_equal [text, ["error"]], [text, create('t(".nope")', other => text).report.findings.map(&:severity)]
  end
end

test "silent, and counted: a lazy key whose action is not known" do
  first = ->(line) { { "ApplicationController\n" => "ApplicationController\n  #{line}\n" } }
  { "a private method" => noted('t(".nope")'),
    "a method no route names" => CheckApp.of("blog", CONTROLLER => ["  def create\n", "  def note = t(\".nope\")\n\n  def create\n"]),
    "a concern" => CheckApp.of("blog", "app/controllers/concerns/admin_gate.rb" => GATE.call(".nope")),
    "send" => noted('t(".nope")', CALLED.merge("  def update\n" => "  def update\n    send(:note)\n")),
    "an alias" => noted('t(".nope")', CALLED.merge("  private\n" => "  alias told note\n\n  private\n")),
    "a callback's block" => noted('t(".nope")', CALLED.merge(first.call("before_action { note }"))),
    "a callback with computed actions" => noted('t(".nope")', CALLED.merge(first.call("before_action :note, only: SOME"))),
    "a macro" => noted('t(".nope")', CALLED.merge(first.call("rescue_with :note"))),
    "a callback nothing leaves to run" => noted('t(".nope")', first.call("before_action :note\n  skip_before_action :note")),
    "a method the framework calls" => create("nil", CONTROLLER => ->(text) { text.sub(/^end\s*\z/, "\n  def default_render = t(\".nope\")\nend\n") }),
    "an overridden one its child calls super of" => CheckApp.of("blog", PAGES.merge("app/controllers/helps_controller.rb" => "class HelpsController < PagesController\n  def show = super\nend\n")) }
    .each do |what, app|
    assert_equal [what, []], [what, app.findings.grep(/i18n/)]
    assert_equal [what, true], [what, app.unjudged.positive?]
  end
end

test "a lazy key with several scopes is missing only when every one misses it" do
  Translations = Cybertrain::Check::Rules::Translations
  app = CheckApp.of("blog", WORDS)
  judged = lambda do |*scopes|
    found = Cybertrain::Check::Findings.new(["i18n-missing-key"])
    Dir.chdir(app.dir) do
      facts = Cybertrain::Check::App.new(app.dir)
      span = Cybertrain::Check::Span.line(CONTROLLER, 1)
      use = Translations::Use.new(span, nil, ".created", scopes, [], {}, nil, false, nil)
      Translations::Judge.new(Cybertrain::Check::Dictionary.new(facts.locales, facts.classes), found).judge(use)
    end
    found.list.map(&:message)
  end
  assert_equal [], judged.call("nope.create", "articles.create")
  assert_equal ["no dictionary has the translation nope.create.created or nope.update.created (en, ja)"], judged.call("nope.create", "nope.update")
end

test "silent: a t or an I18n that is not the framework's" do
  assert_equal [], create('t("nope.gone")', "app/controllers/concerns/words.rb" => "module Words\n  def t(key) = key\nend\n").findings
  assert_equal [], create('t("nope.gone")', "lib/x.rb" => "class X\n  define_method(X.name) { 1 }\nend\n").findings
  assert_equal [], create('t("nope.gone")', "lib/x.rb" => "class Cybertrain::Controller\n  include Links::Words\nend\n").findings
  assert_equal [], CheckApp.of("blog", "app/models/x.rb" => "class X\n  def self.t(key) = key\n\n  def self.y = t(\"nope.gone\")\nend\n").findings
  assert_equal [], CheckApp.of("blog", "lib/x.rb" => "module X\n  module I18n\n    def self.t(key) = key\n  end\n\n  def self.y = I18n.t(\"nope.gone\")\nend\n").findings
  assert_equal [], CheckApp.of("blog", "lib/x.rb" => "def I18n.t(key) = key\n\nmodule X\n  def self.y = I18n.t(\"nope.gone\")\nend\n").findings
  assert_equal [], page('<%= t("nope.gone") %>', "lib/x.rb" => "I18n.install_dictionary(X.texts, X.lists)\n").findings
end

test "the available locales: those of config/app.rb, or every dictionary's when it does not say" do
  key = '<%= t("words.only_fr") %>'
  fr = { "config/locales/words.fr.yml" => "fr:\n  words:\n    only_fr: \"fr\"\n" }
  assert_equal ["#{SHOW}:1 #{MISSING} words.only_fr (en, ja)"], page(key, fr).findings
  { "not set" => [LOCALES, ""], "computed" => [LOCALES, "  c.i18n_available_locales = ENV.fetch(\"L\").split(\",\")\n"],
    "added to" => [LOCALES, "#{LOCALES}  c.i18n_available_locales << :fr\n"], "+=" => [LOCALES, "#{LOCALES}  c.i18n_available_locales += [:fr]\n"],
    "empty" => [LOCALES, "  c.i18n_available_locales = []\n"], "named" => [LOCALES, "  c.i18n_available_locales = %i[en ja fr]\n"],
    "a default" => [LOCALES, "#{LOCALES}  c.i18n_default_locale = :fr\n"] }.each do |what, change|
    assert_equal [what, []], [what, page(key, fr.merge(CONFIG => change)).findings]
    assert_equal [what, 1], [what, page('<%= t("words.nope") %>', fr.merge(CONFIG => change)).findings.size]
  end
end

Cybertrain::Test.run!
