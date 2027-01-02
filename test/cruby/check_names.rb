require_relative "support/check_app"

# validates-unknown-attribute, callback-unknown-action,
# template-unassigned-ivar, template-ignored-argument, i18n-locale-gap and
# i18n-argument-mismatch: each on copies of examples/blog
# (support/check_app.rb).

ARTICLE = "app/models/article.rb"
CONTROLLER = "app/controllers/articles_controller.rb"
INDEX = "app/views/articles/index.html.erb"
SHOW = "app/views/articles/show.html.erb"
TITLE = "  validates :title, presence: true\n"
FILTER = "  before_action :set_article, only: [:show, :edit, :update, :destroy, :cover]\n"

def blog(files) = CheckApp.of("blog", files)
def model(lines, files = {}) = blog({ ARTICLE => [TITLE, lines] }.merge(files))
def filter(lines, files = {}) = blog({ CONTROLLER => [FILTER, FILTER + lines] }.merge(files))
def show(lines, files = {}) = blog({ SHOW => ["<h1>", "#{lines}\n<h1>"] }.merge(files))

# A key of the shared texts, each locale's or nil.
def words(texts, files = {})
  blog(texts.to_h { |locale, text| ["config/locales/#{locale}.yml", ->(now) { now + text }] }.merge(files))
end

def assert_silent(app) = assert_equal([], app.findings)

# --- validates-unknown-attribute --------------------------------------------------------

test "a validation of a name that nothing answers: gen stops" do
  app = model("  validates :titel, presence: true\n")
  assert_equal "#{ARTICLE}:86 error gen-refused: validates :titel: Article has no attribute, association or method of this " \
               "name: add the column with a migration, declare it with attribute :titel, :string, or define it in " \
               "./#{ARTICLE}", app.findings.first
end

test "a uniqueness within what is no column" do
  app = model("#{TITLE}  validates :title, uniqueness: { scope: :boddy }\n")
  assert_equal ["#{ARTICLE}:87 warning validates-unknown-attribute: Article has no column \"boddy\": validates cannot read it"],
               app.findings
  assert_equal ["body"], app.report.findings.first.did_you_mean
  assert_silent app.repair
  assert_silent model("#{TITLE}  # cybertrain:disable validates-unknown-attribute -- as it was\n" \
                      "  validates :title, uniqueness: { scope: :boddy }\n")
  assert_equal ["Article has no column \"comments\": validates_uniqueness_of cannot read it",
                "Article has no column \"cover_url\": validates_uniqueness_of cannot read it"],
               model("#{TITLE}  validates_uniqueness_of :title, scope: %i[comments cover_url]\n").report.findings.map(&:message)
end

test "silent: an association, a method and an accessor, which a validation reads" do
  app = model("#{TITLE}  attr_accessor :pin\n  validates :comments, presence: true\n" \
              "  validates :cover_url, presence: true\n  validates :pin, length: { maximum: 3 }\n" \
              "  validates_each(:hidden) { |record, name, value| nil }\n\n  private def hidden = 1\n")
  assert_silent app
  app.migrate
  said = app.run("-r", "cybertrain/preview", "-e", <<~RUBY)
    require "cybertrain"
    require "./gen/views"
    require "./config/app"
    require "./gen/app"
    Cybertrain::DB.connect(Cybertrain::DB::Adapter.connect_target(Cybertrain.config), size: 1)
    article = Article.new(title: "a", body: "long enough, this", cover_key: "k", pin: "1234")
    article.save(validate: false)
    puts article.valid?, article.errors.full_messages
    Comment.create!(article_id: article.id, commenter: "b", body: "c")
    article.pin = "123"
    puts article.valid?
  RUBY
  assert_equal ["false", "Comments can't be blank", "Pin is too long (maximum is 3 characters)", "true"],
               said.lines.last(4).map(&:strip)
end

test "silent: columns, declared attributes and a concern's" do
  assert_silent model("#{TITLE}  validates :terms, acceptance: true\n  validates :body, confirmation: true\n  attribute :rating, :integer\n  validates :rating, presence: true\n  validates_each(:title) { |record, name, value| nil }\n  validates :cover_filename, " \
                      "length: { maximum: 9 }\n  validates \"title\", presence: true\n")
  concern = "module Rated\n  extend ActiveSupport::Concern\n\n  included do\n    validates :rating, presence: true\n" \
            "    validates :title, length: { maximum: 90 }\n  end\nend\n"
  assert_silent model("#{TITLE}  attribute :rating, :integer\n  include Rated\n", "app/models/concerns/rated.rb" => concern)
end

# --- callback-unknown-action ------------------------------------------------------------

test "an only: and an except: that name no action" do
  app = blog(CONTROLLER => ["only: [:show, :edit, :update, :destroy, :cover]", "only: [:show, :edit, :updat, :destroy, :cover]"])
  assert_equal ["#{CONTROLLER}:10 warning callback-unknown-action: only: of before_action names updat, which is no action " \
                "of ArticlesController"], app.findings
  assert_silent app.repair

  app = filter("  after_action :set_article, except: [:list]\n")
  assert_equal ["except: of after_action names list, which is no action of ArticlesController"], app.report.findings.map(&:message)
  assert_silent filter("  # cybertrain:disable callback-unknown-action -- to come\n  after_action :set_article, except: [:list]\n")
end

test "the action new is named by its action, not its method" do
  app = filter("  after_action :set_article, only: [:new_action]\n")
  assert_equal ["new"], app.report.findings.first.did_you_mean
  assert_silent app.repair
end

test "silent: an action outside an Array, one that is a String, and nil" do
  assert_silent filter("  after_action :set_article, only: :show\n  around_action :set_article, only: [\"show\"]\n" \
                       "  before_action :html_lang, :admin?, except: %w[edit], if: :admin?\n  append_after_action :admin?, only: \"edit\"\n" \
                       "  after_action :html_lang, only: nil, except: nil\n  layout \"application\", only: :show\n" \
                       "  protect_from_forgery except: :cover\n  allow_browser versions: :modern, only: :show\n")
end

test "every declaration that takes only: and except:, and the options of a with_options" do
  assert_equal ["only: of around_action names shwo, which is no action of ArticlesController",
                "except: of prepend_before_action names edti, which is no action of ArticlesController",
                "only: of protect_from_forgery names list, which is no action of ArticlesController",
                "only: of with_options names updat, which is no action of ArticlesController"],
               filter("  around_action :set_article, only: :shwo\n  prepend_before_action :html_lang, except: \"edti\"\n" \
                      "  protect_from_forgery only: :list\n  with_options only: [:updat] do\n    after_action :html_lang\n" \
                      "    after_action :admin?\n  end\n").report.findings.map(&:message)
  assert_silent filter("  around_action :html_lang, only: \"shwo\"\n").repair
end

test "the names of one line are one warning" do
  app = filter("  after_action :set_article, only: [:shw, :list, :edti]\n")
  assert_equal ["only: of after_action names shw, list, edti, which are no actions of ArticlesController"],
               app.report.findings.map(&:message)
  assert_equal ["show", "edit"], app.report.findings.first.did_you_mean
  assert_includes app.repair.text(CONTROLLER), "only: [:show, :list, :edit]"
end

test "a concern and a class above name the actions of a resource, whichever a controller has" do
  titled = lambda do |names|
    { "app/controllers/concerns/titled.rb" => "module Titled\n  extend ActiveSupport::Concern\n\n  included do\n    after_action :noted, " \
                                              "only: [#{names}]\n  end\n\n  private\n\n  def noted = nil\nend\n",
      "app/controllers/comments_controller.rb" => ->(now) { now.sub(/^class .*\n/) { "#{_1}  include Titled\n" } } }
  end
  assert_silent blog(titled.(":index, :show, :update"))
  assert_equal ["only: of after_action names archive, which is no action of CommentsController"],
               blog(titled.(":index, :archive")).report.findings.map(&:message)
  crud = "class CrudController < ApplicationController\n  after_action :noted, except: [:index, :edit]\n\n  private\n\n  def noted = nil\nend\n"
  assert_silent blog("app/controllers/crud_controller.rb" => crud,
                     "app/controllers/comments_controller.rb" => ["< ApplicationController", "< CrudController"])
  # Its own line says what it has.
  own = blog("app/controllers/comments_controller.rb" => ->(now) { now.sub(/^class .*\n/) { "#{_1}  after_action :noted, only: [:edit]\n" } + "\ndef noted = nil\n" })
  assert_equal ["callback-unknown-action"], own.report.findings.map(&:rule)
end

test "silent: a concern several controllers share, an action of one of them, and names that are computed" do
  shared = "module Shared\n  extend ActiveSupport::Concern\n\n  included do\n    after_action :noted, only: [:cover, :create]\n  end\n\n" \
           "  private\n\n  def noted = nil\nend\n"
  assert_silent filter("  include Shared\n", "app/controllers/concerns/shared.rb" => shared,
                                              "app/controllers/comments_controller.rb" =>
                                                ->(now) { now.sub(/^class .*\n/) { "#{_1}  include Shared\n" } })
  assert_silent filter("  WRITES = %i[create update].freeze\n  after_action :set_article, only: WRITES\n")
  assert_silent filter("  layout \"application\", only: :show\n  http_basic_authenticate_with name: \"a\", password: \"b\", only: :edit\n")
  # Of the class above, for the actions of those below.
  assert_silent blog("app/controllers/application_controller.rb" => ["  before_action :set_locale\n",
                                                                       "  before_action :set_locale\n  after_action :noted, only: [:cover]\n"],
                     "app/controllers/concerns/authentication.rb" => ["  private\n", "  private\n\n  def noted = nil\n"])
end

# --- template-unassigned-ivar -----------------------------------------------------------

test "an instance variable no action assigns" do
  app = show("<p><%= @artcle&.title %><%= @artcle&.body %></p>")
  assert_equal ["#{SHOW}:1 warning template-unassigned-ivar: nothing assigns @artcle for this template " \
                "(ArticlesController): it is always nil"], app.findings
  assert_equal ["@article", "@articles"], app.report.findings.first.did_you_mean
  assert_silent app.repair
  assert_silent show("<%# cybertrain:disable template-unassigned-ivar -- set by a later version %>\n<p><%= @subtitle %></p>")
end

test "for a layout, the controllers that use it" do
  layouts = { "app/views/layouts/plain.html.erb" => "<html><%= @subtitle %><%= yield %></html>\n",
              "app/controllers/comments_controller.rb" => ->(now) { now.sub(/^class .*\n/) { "#{_1}  layout \"plain\"\n" } } }
  assert_equal ["nothing assigns @subtitle for this template (CommentsController): it is always nil"],
               blog(layouts).report.findings.map(&:message)
end

test "silent: assigned by a filter, a concern, the class above, another action, a component and a mail's own" do
  assert_silent show("<p><%= @from %><%= @current_user&.id %></p>")
  assert_silent show("<p><%= @seen %><%= @noted %></p>",
                     "app/controllers/application_controller.rb" => ["  def set_locale\n", "  def set_locale\n    @seen = 1\n"],
                     "app/controllers/concerns/authentication.rb" => ["  private\n", "  private\n\n  def note = @noted ||= 1\n"])
  assert_silent blog("app/views/layouts/application.html.erb" => ["<main>", "<main><%= @current_user&.id %>"])
  assert_silent blog("app/components/comment_component.html.erb" => ->(now) { "<%= @comment.id %>#{now}" })
  card = "class CardComponent < Cybertrain::Component\n  def initialize(title:)\n    @title = title\n  end\nend\n"
  assert_silent show("<%= render component: \"card\", title: \"x\" %>",
                     "app/components/card_component.rb" => card, "app/components/card_component.html.erb" => "<%= render \"cards/line\" %>\n",
                     "app/views/cards/_line.html.erb" => "<%= @title %>\n")
end

test "silent: a template that asks for it first" do
  assert_silent show("<%= @subtitle if defined?(@subtitle) %><% if defined?(@intro) %><%= @intro %><% end %>")
end

# --- template-ignored-argument ----------------------------------------------------------

test "an option the helper does not read" do
  app = show("<%= rails_blob_path(nil, dispositon: \"inline\") %>")
  assert_equal ["#{SHOW}:1 warning template-ignored-argument"], app.findings.map { |found| found[/\A.*?ignored-argument/] }
  assert_includes app.report.findings.first.message, "rails_blob_path ignores dispositon: (it takes disposition:"
  assert_equal ["disposition"], app.report.findings.first.did_you_mean
  assert_silent app.repair
  assert_silent show("<%# cybertrain:disable template-ignored-argument -- as it was %>\n<%= rails_blob_path(nil, plural: \"y\") %>")
end

test "an option the helper refuses" do
  app = show("<%= truncate(\"All of them\", lenght: 5) %>")
  assert_equal ["#{SHOW}:1 warning template-ignored-argument"], app.findings.map { |found| found[/\A.*?ignored-argument/] }
  assert_equal "truncate does not take lenght: (it takes escape:, length:, omission:, separator:)", app.report.findings.first.message
  assert_equal ["length"], app.report.findings.first.did_you_mean
  assert_silent app.repair
  { "pluralize(2, \"ox\", pural: \"oxen\")" => "plural", "sanitize(\"x\", tag: [])" => "tags", "cycle(\"a\", \"b\", nam: \"c\")" => "name",
    "number_with_precision(1, precison: 2)" => "precision",
    "path_to_image(\"a.png\", hots: \"b\")" => "host", "time_ago_in_words(1, include_second: true)" => "include_seconds", "number_to_percentage(1, precison: 2)" => "precision",
    "excerpt(\"x\", \"y\", radus: nil)" => "radius", "content_for(:a, \"x\", flsh: true)" => "flush" }.each do |call, near|
    assert_equal [call, [near]], [call, show("<%= #{call} %>").report.findings.flat_map(&:did_you_mean)]
  end
end

test "an option of a form that is written as an attribute by a slip" do
  { "form_with(modle: @article, url: \"/a\")" => "model", "form_with(url: \"/a\", metod: :patch)" => "method",
    "form_for(:search, ulr: \"/a\")" => "url" }.each do |call, near|
    app = show("<%= #{call} do |f| %><% end %>")
    assert_equal [call, [[near]]], [call, app.report.findings.map(&:did_you_mean)]
  end
  app = show("<%= form_with(url: \"/a\", metod: :patch) do |f| %><% end %>")
  assert_includes app.report.findings.first.message, "form_with writes metod: as an attribute (it takes "
  assert_silent app.repair
  assert_silent show("<%= form_with(url: \"/a\", method: :patch, multipart: true, name: \"n\", target: \"_top\", rel: \"x\", role: \"search\", " \
                     "title: \"t\", style: \"s\", lang: \"en\", autocomplete: \"off\", novalidate: true, onsubmit: \"x()\", " \
                     "class: \"c\", id: \"i\", data: { a: 1 }, aria: { label: \"l\" }) do |f| %><% end %>")
end

test "an option render does not take, beside partial:" do
  note = { "app/views/articles/_note.html.erb" => "n\n" }
  app = show("<%= render partial: \"articles/note\", colection: [], locals: { size: 1 } %>", note)
  assert_equal ["render does not take colection: (it takes as:, cached:, collection:, formats:, layout:, locals:, object:, partial:, spacer_template:)"],
               app.report.findings.map(&:message)
  assert_equal ["collection"], app.report.findings.first.did_you_mean
  assert_silent app.repair
  other = show("<%= render partial: \"articles/note\", writer: 1 %>", note)
  assert_includes other.report.findings.first.fixes.map(&:description), "put it into locals: { ... }"
  assert_silent show("<%= render \"articles/note\", writer: 1 %><%= render partial: \"articles/note\", layout: \"articles/note\", formats: [:html] %>", note)
end

test "silent: what a helper that refuses options takes, and options that are not all known" do
  assert_silent show("<% given = { lenght: 5 } %><% name = :length %><%= truncate(\"x\", lenght: 5, **given) %>" \
                     "<%= truncate(\"x\", name => 5, lenght: 5) %><%= truncate(\"x\", escape: false) { \"more\" } %>" \
                     "<%= simple_format(\"x\", class: \"a\", lang: \"b\") %><%= simple_format(\"x\", {}, wrapper_tag: \"div\") %>" \
                     "<%= time_tag(1, rel: \"x\") %><%= cycle(\"a\", \"b\", name: \"c\") %><%= sanitize(\"x\", tags: [], attributes: []) %>" \
                     "<%= number_with_precision(1, precision: 2, strip_insignificant_zeros: true) %>" \
                     "<%= number_to_currency(1, unit: \"x\", format: \"%n\") %><%= distance_of_time_in_words(1, 2, scope: \"a\", locale: :en) %>" \
                     "<%= highlight(\"x\", \"y\", highlighter: \"z\", sanitize: false) %><%= word_wrap(\"x\", line_width: 2) %>" \
                     "<%= path_to_image(\"a.png\", host: \"b\") %><%= auto_discovery_link_tag(:rss, \"/f\", title: \"x\") %>" \
                     "<%= image_tag(\"/a.png\", loading: \"lazy\") %><%= turbo_frame_tag(\"x\", data: { a: 1 }) %>")
end

test "silent: the helpers that answer after the application's own" do
  assert_silent show("<%= to_sentence([\"a\", \"b\"], last_word_connector: \" or \") %><%= [\"a\"].to_sentence(words_connector: \", \") %>" \
                     "<%= escape_once(\"&amp;\") %><%= dom_class(@article, :edit) %><%= dom_target(@article, :x) %>" \
                     "<%= field_id(:a, :b, index: 1) %><%= field_name(:a, :b, multiple: true) %>" \
                     "<%= options_for_select(\"A\" => 1) %><%= number_to_human_size(1, precision: 2) %>")
  assert_silent show("<%= form_with(model: @article) do |f| %><%= f.select :title, \"A\" => 1 %><% end %>")
end

test "the host of an address, under a key written as text" do
  app = show("<%= link_to \"All\", { controller: \"articles\", action: \"index\", \"host\" => \"a.example\" } %>")
  assert_equal ["link_to takes \"host\" for a parameter of the page, ?host=..."], app.report.findings.map(&:message)
  assert_equal ["write the key as a Symbol, host: ..."], app.report.findings.first.fixes.map(&:description)
  assert_silent show("<%= link_to \"All\", { controller: \"articles\", action: \"index\", host: \"a.example\" } %>")
  assert_silent show("<%= link_to \"All\", url_for(controller: \"articles\", action: \"index\", host: \"a.example\") %>" \
                     "<%= link_to \"All\", { controller: \"articles\", action: \"index\", page: 2, anchor: \"x\" } %>")
end

test "what is said of an option holds where it runs" do
  source = "<p id=\"p\"><%= rails_blob_path(nil, as: 5, disposition: \"y\") %><%= csrf_token(id: \"x\") %></p>"
  app = show(source)
  assert_equal ["csrf_token ignores id:", "rails_blob_path ignores as:"],
               app.report.findings.map { |found| found.message[/\A[^(]*/].strip }.sort
end

test "silent: the options helpers do read, nil, and any attribute of a tag" do
  assert_silent show("<%= tag(:meta, name: \"x\", content: \"y\") %><%= current_page?(\"/a\", check_parameters: true) %>")
  assert_silent show("<%= link_to \"All\", articles_path, class: \"a\", id: \"b\", title: \"c\", data: { turbo: false } %>" \
                     "<%= link_to \"All\", articles_path, rel: \"x\", method: :put %><%= rails_blob_path(\"x\", as: nil) %>" \
                     "<%= text_field_tag :from, \"\", placeholder: \"x\", maxlength: 3, form: \"none\" %>" \
                     "<%= truncate(\"abc\", length: 2, omission: \"-\") %><%= pluralize(2, \"ox\", plural: \"oxen\") %>" \
                     "<%= button_to \"x\", articles_path, method: :get, data: { turbo: false }, class: \"b\" %>")
end

# --- the dictionaries --------------------------------------------------------------------

test "a text one locale does not have" do
  app = words("en" => "  shared:\n    all: \"All\"\n    more: \"More\"\n", "ja" => "  shared:\n    all: \"全部\"\n")
  assert_equal ["i18n-locale-gap: shared.more is in en, and not in ja"], app.findings.map { |found| found[/i18n.*/] }
  assert_silent app.change("config/locales/ja.yml", ->(now) { "#{now}    more: \"続き\"\n" })
  assert_silent words("en" => "  # cybertrain:disable i18n-locale-gap -- to be translated\n  shared: \"More\"\n")
  # An administration in one language: nothing of it is in the other.
  assert_silent words("en" => "  backoffice:\n    title: \"Office\"\n    export: \"Export\"\n")
  # Asked for in the locale that has it.
  assert_silent words({ "ja" => "  kana: \"かな\"\n" }, SHOW => ["<h1>", "<%= t(\"kana\", locale: :ja) %><h1>"])
  assert_silent words({ "ja" => "  kana: \"かな\"\n" },
                      CONTROLLER => ["    @comment = Comment.new\n", "    @comment = Comment.new\n    I18n.t(\"kana\", locale: :ja)\n"])
end

test "a key written otherwise in the other locale" do
  app = words("en" => "  shared_text: \"More\"\n", "ja" => "  shared_txt: \"続き\"\n")
  assert_equal [["shared_txt"], ["shared_text"]], app.report.findings.map(&:did_you_mean)
end

test "texts that take different arguments" do
  app = words("en" => "  shared: \"%{name} left\"\n", "ja" => "  shared: \"%{user}が退出\"\n")
  assert_equal ["shared takes %{user} in ja and %{name} in en"], app.report.findings.map(&:message)
  assert_equal ["i18n-argument-mismatch"], app.report.findings.map(&:rule)
  assert_silent app.change("config/locales/ja.yml", ["%{user}", "%{name}"])
  # A language that says less.
  assert_silent words("en" => "  shared: \"Hello, %{name}\"\n", "ja" => "  shared: \"こんにちは\"\n")
  assert_silent words("en" => "  shared: \"%{first_name} %{last_name}\"\n", "ja" => "  shared: \"%{last_name}さん\"\n")
end

test "silent: the framework's texts, plural forms, a default:, a region's locale and one that is begun" do
  assert_silent words("en" => "  activerecord:\n    attributes:\n      user:\n        name: \"Name\"\n".sub("  activerecord:\n", "  helpers:\n") +
                              "  errors:\n    messages:\n      odd: \"is odd\"\n")
  assert_silent words("en" => "  shared:\n    one: \"One\"\n    other: \"%{count} of them\"\n", "ja" => "  shared:\n    other: \"多数\"\n")
  assert_silent words({ "en" => "  shared: \"More\"\n" }, SHOW => ["<h1>", "<%= t(\"shared\", default: \"More\") %><h1>"])
  assert_silent words({ "en" => "  shared:\n    a: \"More\"\n" }, SHOW => ["<h1>", "<%= t(\"shared.\#{@article.id}\", default: \"\") %><h1>"])
  assert_silent blog("config/app.rb" => ["[:en, :ja]", "[:en, :ja, :\"en-GB\", :fr]"],
                     "config/locales/en-GB.yml" => "en-GB:\n  layouts:\n    application:\n      title: \"Blogue\"\n",
                     "config/locales/fr.yml" => "fr:\n  layouts:\n    application:\n      title: \"Blogue\"\n")
  # Not one of the locales the application offers.
  assert_silent blog("config/app.rb" => ["[:en, :ja]", "[:en]"], "config/locales/ja.yml" => "ja:\n  shared: \"続き\"\n")
end

Cybertrain::Test.run!
