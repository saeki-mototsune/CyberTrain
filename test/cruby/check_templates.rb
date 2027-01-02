require_relative "support/check_app"

# The rules of `cybertrain check` about what templates and `render` name
# (cybertrain/check/rules/rendering.rb and helper_calls.rb) on copies of the
# examples: each mistake is found once, at its place, and what only looks
# like one is not found at all.

CheckApp.leave_out "template-unassigned-ivar", "answered-twice"

SHOW = "app/views/articles/show.html.erb"
FORM = "app/views/comments/_form.html.erb"
EDIT = "app/views/articles/edit.html.erb"
ARTICLES = "app/controllers/articles_controller.rb"
HELPER = "app/helpers/comments_helper.rb"
LAYOUT = "app/views/layouts/application.html.erb"
BLOG = File.join(CheckApp::REPO, "examples/blog")

# The article page with a line of these tags added at its end.
def show(tags, files = {})
  CheckApp.of("blog", { SHOW => ->(text) { "#{text}#{tags}\n" } }.merge(files))
end
LAST = File.readlines(File.join(BLOG, SHOW)).size + 1

# articles#show with these statements first.
def action(code, files = {})
  CheckApp.of("blog", { ARTICLES => ["  def show\n", "  def show\n    #{code}\n"] }.merge(files))
end
ACTION = File.readlines(File.join(BLOG, ARTICLES)).index("  def show\n") + 2

def one(app)
  found = app.report.findings
  assert_equal 1, found.size
  found[0]
end

# Nothing is found; more: how many references it leaves alone besides those
# of the example itself.
def assert_silent(app, more = nil)
  assert_equal [], app.findings
  assert_equal more, app.unjudged - UNJUDGED unless more.nil?
end
UNJUDGED = CheckApp.of("blog").unjudged

# --- template-missing-partial -------------------------------------------------

test "a partial there is not, and its one edit" do
  app = CheckApp.of("blog", EDIT => ['render "form"', 'render "frm"'])
  line = app.text(EDIT).lines.index { |text| text.include?("frm") } + 1
  assert_equal ["#{EDIT}:#{line} error template-missing-partial: no partial \"frm\": " \
                "app/views/articles/_frm.html.erb does not exist"], app.findings
  finding = one(app)
  assert_equal "form", finding.did_you_mean.first
  assert_equal ["render \"form\"", "create app/views/articles/_frm.html.erb"], finding.fixes.map(&:description)
  assert_equal [], app.repair.findings
end

test "a partial of another directory: the name it is there by" do
  app = show('<%= render partial: "author" %>', "app/views/accounts/_author.html.erb" => "x\n")
  assert_equal "#{SHOW}:#{LAST}", "#{one(app).file}:#{one(app).line}"
  assert_equal ["accounts/author"], one(app).did_you_mean
  assert_equal [], app.repair.findings
end

test "missing partials in a collection's spacer, a stream tag and Ruby" do
  assert_equal ["#{SHOW}:#{LAST} error template-missing-partial: no partial \"comments/line\": " \
                "app/views/comments/_line.html.erb does not exist"],
               show('<%= render partial: "comments/form", collection: [], as: :comment, spacer_template: "comments/line" %>').findings
  assert_equal ["#{SHOW}:#{LAST} error template-missing-partial: no partial \"articles/gone\": " \
                "app/views/articles/_gone.html.erb does not exist"],
               show('<%= turbo_stream.replace("x", partial: "articles/gone") %>').findings
  assert_equal ["#{ARTICLES}:#{ACTION} error template-missing-partial: no partial \"gone\": " \
                "app/views/articles/_gone.html.erb does not exist"], action('render partial: "gone"').findings
  assert_equal ["#{ARTICLES}:#{ACTION} error template-missing-partial: no partial \"articles/gone\": " \
                "app/views/articles/_gone.html.erb does not exist"],
               action('Cybertrain::Stream.broadcast_replace_to("a", target: "b", partial: "articles/gone")').findings
end

test "missing partials in layout:, with a block and without" do
  gone = ["#{SHOW}:#{LAST} error template-missing-partial: no partial \"articles/gone\": app/views/articles/_gone.html.erb does not exist"]
  assert_equal gone, show('<%= render layout: "articles/gone" do %>x<% end %>').findings
  assert_equal gone, show('<%= render partial: "articles/form", layout: "articles/gone", locals: { article: @article } %>').findings
  assert_equal gone, show('<%= render "articles/gone" do %>x<% end %>').findings
end

test "what layout:, object:, as: and a collection give their partials" do
  strict = "app/views/articles/_strict.html.erb"
  turns = "app/views/articles/_turns.html.erb"
  box = "app/views/articles/_box.html.erb"
  files = { strict => "<%# locals: (entry:, size: 1) %><%= entry.title %><%= size %>\n",
            turns => "<%= turns %><%= turns_counter %><%= turns_iteration.last? %>\n",
            box => "<%= yield %><%= size %>\n" }
  assert_silent show('<%= render partial: "articles/strict", object: @article, as: :entry %>' \
                     '<%= render partial: "articles/strict", collection: [@article], as: :entry, locals: { size: 2 } %>' \
                     '<%= render partial: "articles/turns", collection: [1] %>' \
                     '<%= render layout: "articles/box", locals: { size: 1 } do %>x<% end %>' \
                     '<%= render partial: "articles/strict", layout: "articles/box", locals: { entry: @article, size: 1 } %>', files)
  app = show('<%= render partial: "articles/strict", object: @article %>', files.slice(strict))
  assert_equal 1, app.findings.size
  assert_includes app.findings.first, "entry"
end

test "a record's partial has a local that is not written: its layout's are not judged" do
  box = "app/views/articles/_sbox.html.erb"
  files = { box => "<%# locals: (article:) %><%= article.title %><%= yield %>\n" }
  assert_silent show('<%= render partial: @article, layout: "articles/sbox" %>', files)
  assert_silent show('<%= render partial: [@article], layout: "articles/sbox" %>', files)
  app = show('<%= render partial: "articles/form", layout: "articles/sbox", locals: { article: @article, size: 1 } %>', files)
  assert_includes app.findings.join, "articles/sbox is given size"
  # A text is no record, however it is made.
  ['@article ? "articles/form" : "articles/note"', '"articles/" + "form"', '"articles/#{@article.id}"'].each do |name|
    app = show("<%= render partial: #{name}, layout: \"articles/sbox\" %>", files)
    assert_equal [name, 1], [name, app.findings.grep(%r{articles/sbox misses article}).size]
  end
  assert_silent show('<%= render partial: (@article ? @article : "articles/form"), layout: "articles/sbox" %>', files)
end

test "a disable comment beside it" do
  app = show('<%# cybertrain:disable template-missing-partial -- written tomorrow %><%= render "gone" %>')
  assert_equal [], app.findings
  assert_equal 1, app.report.disabled
  app = show('<% # cybertrain:disable template-missing-partial -- written tomorrow %><%= render "gone" %>')
  assert_equal [[], 1], [app.findings, app.report.disabled]
end

test "a template that is not UTF-8: said at its place" do
  app = CheckApp.of("blog", "app/views/articles/_old.html.erb" => "ok\ncaf\xE9\n")
  found = app.report.findings
  assert_equal [["template-syntax", "error", "app/views/articles/_old.html.erb", 2, 4]],
               found.map { |one| [one.rule, one.severity, one.file, one.line, one.column] }
end

test "partials that are there, by every way to name one" do
  page = <<~ERB.chomp
    <%= render "articles/note.html.erb" %><%= render "note.html.erb" %><%= render :note %>
    <%= render "admin/articles/note" %><%= render nil %><%= render @article.comments %>
    <%= render partial: "note", locals: { a: 1 } %>
  ERB
  assert_silent show(page, "app/views/articles/_note.html.erb" => "n\n", "app/views/admin/articles/_note.html.erb" => "n\n",
                           "app/views/comments/_comment.html.erb" => "<%= comment.body %><%= comment_counter %>\n")
end

test "a computed name is left alone, and what it may name is not called missing" do
  assert_silent show('<%= render "comments/#{@article.title}" %><%= render @article.title, zebra: 1 %>',
                     "app/views/comments/_loose.html.erb" => "<%= zebra %>\n"), 2
end

test "a partial only a computed name may reach: warnings" do
  loose = "app/views/comments/_loose.html.erb"
  assert_equal ["#{loose}:1 warning template-unknown-helper: no helper \"zebra\""],
               action('render partial: "comments/#{@article.title}"', loose => "<%= zebra() %>\n").findings
end

test "a bare name in a shared partial: in the directory of each page, and wrong only for all" do
  shared = { FORM => ->(text) { "#{text}<%= render \"mine\" %>\n" } }
  # comments/form is rendered for ArticlesController and CommentsController.
  assert_silent CheckApp.of("blog", shared.merge("app/views/articles/_mine.html.erb" => "x\n",
                                                 "app/views/comments/_mine.html.erb" => "x\n"))
  assert_silent CheckApp.of("blog", shared.merge("app/views/articles/_mine.html.erb" => "x\n")), 1
  finding = one(CheckApp.of("blog", shared.merge("app/views/accounts/_mine.html.erb" => "x\n")))
  assert_equal ["template-missing-partial", "error"], [finding.rule, finding.severity]
end

test "a template nothing renders: warnings" do
  dead = "app/views/articles/_dead.html.erb"
  app = CheckApp.of("blog", dead => "<%= render \"articles/gone\" %>\n<%= render \"gone\" %>\n<%= zebra() %>\n<%= zebra %>\n")
  assert_equal ["#{dead}:1 warning template-missing-partial: no partial \"articles/gone\": " \
                "app/views/articles/_gone.html.erb does not exist",
                "#{dead}:3 warning template-unknown-helper: no helper \"zebra\""], app.findings
end

test "in a mail's text part, a partial's text file" do
  mail = {
    "app/mailers/news_mailer.rb" => <<~RUBY,
      class NewsMailer < Cybertrain::Mailer::Base
        default from: "a@example.com"

        def weekly(article)
          @article = article
          mail(to: "b@example.com", subject: "News")
        end
      end
    RUBY
    "app/views/news_mailer/weekly.html.erb" => "<%= @article.title %><%= render \"foot\" %>\n",
    "app/views/news_mailer/weekly.text.erb" => "<%= @article.title %><%= render \"foot\" %>\n",
    "app/views/news_mailer/_foot.html.erb" => "foot\n",
    "app/views/news_mailer/_foot.text.erb" => "foot\n"
  }
  assert_silent CheckApp.of("blog", mail)
  app = CheckApp.of("blog", mail.merge("app/views/news_mailer/_foot.text.erb" => nil))
  assert_equal ["app/views/news_mailer/weekly.text.erb:1 error template-missing-partial: no partial \"foot\": " \
                "app/views/news_mailer/_foot.text.erb does not exist"], app.findings
  # _foot.html.erb is there, which is no help: no edit to the name it has.
  assert_equal [[], []], [one(app).did_you_mean, one(app).fixes.flat_map(&:edits)]
end

# --- render-missing-template ----------------------------------------------------

test "render of a template there is not, and its edit" do
  app = CheckApp.of("blog", ARTICLES => ["render :edit", "render :edti"])
  line = app.text(ARTICLES).lines.index { |text| text.include?(":edti") } + 1
  assert_equal ["#{ARTICLES}:#{line} error render-missing-template: no template \"edti\": " \
                "app/views/articles/edti.html.erb does not exist"], app.findings
  assert_equal ["edit"], one(app).did_you_mean
  assert_equal [], app.repair.findings
end

test "render of another controller's template: there, and misspelled" do
  assert_silent action('render "accounts/edit"')
  app = action('render "accounts/edti", status: 422')
  assert_equal ["#{ARTICLES}:#{ACTION} error render-missing-template: no template \"accounts/edti\": " \
                "app/views/accounts/edti.html.erb does not exist"], app.findings
  assert_equal ["accounts/edit"], one(app).did_you_mean
  assert_equal [], app.repair.findings
end

test "render action: and template:, there and misspelled" do
  assert_silent action("render action: :edit")
  assert_silent action('render template: "articles/edit", status: 422')
  assert_silent action('render template: "nowhere"')
  assert_silent action("render :edit, formats: [:json]")
  app = action("render action: :edti")
  assert_equal ["#{ARTICLES}:#{ACTION} error render-missing-template: no template \"edti\": " \
                "app/views/articles/edti.html.erb does not exist"], app.findings
  assert_equal [], app.repair.findings
  assert_equal ["#{ARTICLES}:#{ACTION} error render-missing-template: no template \"articles/edti\": " \
                "app/views/articles/edti.html.erb does not exist"],
               action('render template: "articles/edti", status: 422').findings
end

test "layouts there are not: declared, and given to render" do
  app = CheckApp.of("blog", ARTICLES => ["  allow_unauth", "  layout \"applicatoin\"\n  allow_unauth"])
  line = app.text(ARTICLES).lines.index { |text| text.include?("layout") } + 1
  assert_equal ["#{ARTICLES}:#{line} error render-missing-template: no layout \"applicatoin\": " \
                "app/views/layouts/applicatoin.html.erb does not exist"], app.findings
  assert_equal [], app.repair.findings
  assert_equal ["#{ARTICLES}:#{ACTION} error render-missing-template: no layout \"print\": " \
                "app/views/layouts/print.html.erb does not exist"], action('render :edit, layout: "print"').findings
  some = CheckApp.of("blog", ARTICLES => ["  allow_unauth", "  layout \"print\", only: [:show]\n  allow_unauth"])
  assert_equal ["warning"], some.report.findings.map(&:severity)
end

test "an action that answers nothing: a warning, only where nothing could answer" do
  finding = one(CheckApp.of("blog", EDIT => nil, ARTICLES => ["render :edit", "render :new"]))
  assert_equal ["render-missing-template", "warning", ARTICLES], [finding.rule, finding.severity, finding.file]
  assert_equal "articles#edit answers nothing: it calls no render, redirect_to or head, and " \
               "app/views/articles/edit.html.erb does not exist", finding.message
  ["stop", "Reply.new(self).go", "yield", "super", "response.status = 204", "head :ok if @article", "raise \"no\""].each do |code|
    assert_silent CheckApp.of("blog", EDIT => nil, ARTICLES => ->(text) {
      text.sub("render :edit", "render :new").sub("  def edit\n", "  def edit\n    #{code}\n")
          .sub("  private\n", "  private\n\n  def stop\n    head :no_content\n  end\n")
    })
  end
end

test "an action that only drops the session answers nothing" do
  app = CheckApp.of("blog", EDIT => nil, ARTICLES => ->(text) {
    text.sub("render :edit", "render :new").sub("  def edit\n", "  def edit\n    reset_session\n    logger.info(notice.to_s)\n")
  })
  assert_equal [["render-missing-template", "warning"]], severities(app)
end

test "a controller's partial of another format than HTML" do
  json = { "app/views/articles/_summary.json.erb" => "<%# locals: (a:) %>{}\n" }
  matched = "respond_to { |format| format.json { render partial: \"summary\", locals: { a: 1 } } }"
  assert_silent action(matched, json)
  assert_silent action(matched.sub("partial:", "collection: [1], as: :a, partial:").sub("a: 1", ""), json)
  assert_equal ["template-strict-locals"], action(matched.sub("a: 1", "b: 1"), json).report.findings.map(&:rule)
  # The request's format decides.
  assert_silent action("render partial: \"summary\", locals: { a: 1 }", json)
  missing = action(matched.sub("json", "html"), json)
  assert_equal ["template-missing-partial"], missing.report.findings.map(&:rule)
  missing = action(matched, "app/views/articles/_summary.xml.erb" => "<a/>\n")
  assert_equal ["template-missing-partial"], missing.report.findings.map(&:rule)
end

test "templates that are there, in each format and by every way to name one" do
  assert_silent action(<<~RUBY, "app/views/articles/feed.json.erb" => "{}\n", "app/views/articles/bits/part.html.erb" => "x\n",
                    respond_to do |format|
                      format.json { render :feed }
                      format.html { render "articles/bits/part", locals: { a: 1 }, layout: false }
                    end
                    render "edit", status: 422, layout: "application"
                    render plain: "x"
                    render @article.title
                  RUBY
                                "app/views/layouts/application.html.erb" => ->(text) { text })
end

test "render on another object, and by a class nothing routes to" do
  assert_silent action("PageRenderer.new.render(:gone)\n@other.render :gone",
                       "app/controllers/unrouted_controller.rb" => <<~RUBY)
                         class UnroutedController < ApplicationController
                           def index
                             render :gone
                           end
                         end
                       RUBY
end

test "a parent's render, judged for the controllers that run it" do
  parent = "app/controllers/pages_controller.rb"
  files = {
    parent => "class PagesController < ApplicationController\n  def show\n    render :page\n  end\nend\n",
    "app/controllers/helps_controller.rb" => "class HelpsController < PagesController\nend\n",
    "app/controllers/abouts_controller.rb" => "class AboutsController < PagesController\nend\n",
    "config/routes.rb" => ["  root ", "  resource :help, only: [:show]\n  resource :about, only: [:show]\n  root "],
    "app/views/helps/page.html.erb" => "help\n"
  }
  assert_silent CheckApp.of("blog", files.merge("app/views/abouts/page.html.erb" => "about\n"))
  assert_silent CheckApp.of("blog", files), 1
  assert_equal ["#{parent}:3 error render-missing-template: no template \"page\": app/views/helps/page.html.erb does not exist"],
               CheckApp.of("blog", files.merge("app/views/helps/page.html.erb" => nil)).findings
end

# TagsController, whose routes draw index alone, with these files besides.
def tags(code, files = {})
  CheckApp.of("blog", { "app/controllers/tags_controller.rb" => "class TagsController < ApplicationController\n#{code}end\n",
                        "config/routes.rb" => ["  root ", "  resources :tags, only: [:index]\n  root "] }.merge(files))
end
TAGS = "app/controllers/tags_controller.rb"
INDEX = "  def index = render(plain: \"tags\")\n"

def severities(app) = app.report.findings.map { |found| [found.rule, found.severity] }

test "what no routed action surely runs: warnings, and errors once one does" do
  strict = { "app/views/tags/_row.html.erb" => "<%# locals: (tag:) %>\n<%= tag %>\n",
             "app/views/tags/page.html.erb" => "page\n" }
  { "render :gone" => "render-missing-template", "render partial: \"gone\"" => "template-missing-partial",
    "render partial: \"row\", locals: {}" => "template-strict-locals",
    "render :page, layout: \"gone\"" => "render-missing-template" }.each do |call, rule|
    made = "  def answer_gone\n    #{call}\n  end\n"
    assert_equal [call, [[rule, "warning"]]], [call, severities(tags(INDEX + made, strict))]
    assert_equal [call, [[rule, "error"]]], [call, severities(tags("  before_action :answer_gone\n#{INDEX}#{made}", strict))]
    assert_equal [call, [[rule, "error"]]], [call, severities(tags("  before_action { #{call} }\n#{INDEX}", strict))]
    ["around_action :admin?, :answer_gone", "prepend_before_action(:admin?, if: :answer_gone)",
     "with_options only: :index do\n    after_action :answer_gone\n  end"].each do |line|
      assert_equal [line, call, [[rule, "error"]]], [line, call, severities(tags("  #{line}\n#{INDEX}#{made}", strict))]
    end
  end
end

test "a method that a skipped callback names is no longer surely run" do
  made = "  def answer_gone\n    render :gone\n  end\n"
  { "skip_before_action :answer_gone" => "warning", "skip_before_action :answer_gone, only: []" => "error",
    "skip_before_action :answer_gone, only: :index" => "warning", "skip_before_action :answer_gone, except: :index" => "error",
    "skip_before_action :answer_gone, if: :admin?" => "warning",
    "skip_before_action :answer_gone\n  before_action :answer_gone" => "error" }.each do |line, severity|
    found = severities(tags("  before_action :answer_gone\n  #{line}\n#{INDEX}#{made}"))
    assert_equal [line, [["render-missing-template", severity]]], [line, found]
  end
end

test "a parent's action its only routed child overrides: a warning" do
  crud = { "app/controllers/crud_controller.rb" => "class CrudController < ApplicationController\n  def index\n    render :gone\n  end\nend\n" }
  code = "class TagsController < CrudController\n"
  own = tags("", crud.merge(TAGS => "#{code}#{INDEX}end\n"))
  assert_equal [["render-missing-template", "warning"]], severities(own)
  assert_equal [["render-missing-template", "error"]], severities(own.change(TAGS, "#{code}end\n"))
end

test "a declared layout there is not: an error only where an action uses it" do
  declared = "  layout \"gone\"\n"
  page = { "app/views/tags/page.html.erb" => "page\n" }
  assert_equal [["render-missing-template", "error"]], severities(tags("#{declared}  def index = render(:page)\n", page))
  ["render(html: \"x\", layout: false)", "render(html: \"x\", layout: \"application\")", "render(plain: \"x\")"].each do |call|
    assert_equal [call, [["render-missing-template", "warning"]]], [call, severities(tags("#{declared}  def index = #{call}\n"))]
  end
end

test "pages and layouts named with their .erb" do
  page = { "app/views/tags/row.html.erb" => "row\n", "app/views/tags/feed.turbo_stream.erb" => "feed\n",
           "app/views/layouts/print.html.erb" => "<%= yield %>\n" }
  assert_silent tags("  layout \"print.html.erb\"\n  def index\n    return render(\"feed.turbo_stream.erb\", layout: false) if params[:x]\n\n" \
                     "    render \"row.html.erb\", layout: \"print.html.erb\"\n  end\n", page)
  app = tags("  def index = render(\"rwo.html.erb\")\n", page)
  assert_equal ["#{TAGS}:2 error render-missing-template: no template \"rwo.html.erb\": app/views/tags/rwo.html.erb does not exist"],
               app.findings
end

# --- template-strict-locals -------------------------------------------------------

test "a misspelled local: one finding, repaired by its edit" do
  app = CheckApp.of("blog", SHOW => ['"comments/form", comment:', '"comments/form", coment:'])
  line = app.text(SHOW).lines.index { |text| text.include?("coment:") } + 1
  assert_equal ["#{SHOW}:#{line} error template-strict-locals: partial comments/form misses comment and is given coment, " \
                "which it does not declare"], app.findings
  assert_equal ["comment"], one(app).did_you_mean
  assert_equal [], app.repair.findings
end

test "locals missing and unknown, from Ruby and in locals:" do
  assert_equal ["#{SHOW}:#{LAST} error template-strict-locals: partial comments/form misses comment"],
               show('<%= render "comments/form" %>').findings
  assert_equal ["#{SHOW}:#{LAST} error template-strict-locals: partial comments/form is given size, which it does not declare"],
               show('<%= render partial: "comments/form", locals: { comment: @comment, size: 1 } %>').findings
  app = action('render partial: "comments/form", locals: { coment: @article }')
  assert_equal ["#{ARTICLES}:#{ACTION} error template-strict-locals: partial comments/form misses comment and is given coment, " \
                "which it does not declare"], app.findings
  assert_equal [], app.repair.findings
end

test "locals that are right, or not to be read" do
  assert_silent show(<<~ERB.chomp, "app/views/comments/_row.html.erb" => "<%# locals: (row:, row_counter:) %>\n<%= row_counter %>\n",
    <%= render partial: "comments/form", collection: @article.comments, as: :comment %>
    <%= render partial: "comments/row", collection: @article.comments %>
    <%= render partial: "comments/form", locals: @locals %>
  ERB
                                   "app/views/comments/_comment.html.erb" => "<%# locals: (comment:) %>\n<%= comment.body %>\n")
  assert_silent action("given = { comment: 1 }\nrender partial: \"comments/form\", locals: given\n" \
                       "render partial: \"comments/form\", locals: { **given }")
end

test "locals with a default, and the rest of them" do
  row = "app/views/comments/_row.html.erb"
  files = { row => "<%# locals: (a:, b: 1, **options) %>\n<%= a %><%= b %><%= options[:c] %><%= local_assigns[:b] %>\n" }
  assert_silent show("<%= render \"comments/row\", a: 1 %><%= render \"comments/row\", a: 1, b: 2, c: 3 %>", files)
  assert_equal ["#{SHOW}:#{LAST} error template-strict-locals: partial comments/row misses a"],
               show("<%= render \"comments/row\", b: 1 %>", files).findings
  files = { row => "<%# locals: (a:, b: 1) %>\n<%= a %><%= b %>\n" }
  app = show("<%= render \"comments/row\", a: 1, c: 1 %>", files)
  assert_equal ["#{SHOW}:#{LAST} error template-strict-locals: partial comments/row is given c, which it does not declare"],
               app.findings
end

test "the locals in a Hash, and render's options in one" do
  files = { "app/views/comments/_row.html.erb" => "<%# locals: (a:) %>\n<%= a %>\n" }
  assert_silent show("<% o = { a: 1 } %><%= render \"comments/row\", o %><%= render \"comments/row\", { a: 1 } %>" \
                     "<%= render({ partial: \"comments/row\", locals: { a: 1 } }) %><% o = { partial: \"x\" } %><%= render(o) %>", files)
  assert_equal ["#{SHOW}:#{LAST} error template-strict-locals: partial comments/row misses a and is given b, which it does not declare"],
               show("<%= render \"comments/row\", { b: 1 } %>", files).findings
  assert_equal ["#{SHOW}:#{LAST} error template-strict-locals: partial comments/row misses a"],
               show("<%= render({ partial: \"comments/row\" }) %>", files).findings
end

test "names that statements give: multiple assignment, for, loops and their jumps" do
  assert_silent show("<% a, (b, *c) = 1, [2, 3] %><%= a %><%= b %><%= c.size %><% for x in c do %><%= x %><% end %><%= x %>" \
                     "<% loop do %><% n = a if a %><% break if n %><% end %><% a += 1 while a < 9 %><%= (a.foo rescue b) %>")
end

# --- template-unknown-helper --------------------------------------------------------

test "a name that is no local and no helper, and its edit" do
  app = CheckApp.of("blog", FORM => ["article, comment", "article, comentt"])
  assert_equal ["#{FORM}:2 error template-unknown-helper: \"comentt\" is no local here and no helper"], app.findings
  assert_equal "comment", one(app).did_you_mean.first
  assert_equal [], app.repair.findings
  app = show('<%= comment_auhtor(@comment) %>')
  assert_equal ["#{SHOW}:#{LAST} error template-unknown-helper: no helper \"comment_auhtor\""], app.findings
  assert_equal [], app.repair.findings
end

test "a framework helper misspelled" do
  app = show('<%= lnk_to "x", "/" %>')
  assert_equal ["link_to"], one(app).did_you_mean.first(1)
  assert_equal [], app.repair.findings
end

test "a view reads the types an add_flash_types line adds by their names" do
  own = { "app/controllers/application_controller.rb" => ->(text) {
    text.sub(/^class .*\n/) { |line| "#{line}  add_flash_types :warning\n" }
  } }
  assert_equal [], show("<%= warning %>", own).findings
  assert_equal 1, show("<%= warnin %>", own).findings.size
end

test "methods that exist and are not a helper here" do
  assert_equal ["#{SHOW}:#{LAST} error template-unknown-helper: \"article_params\" is no local here and no helper: " \
                "ArticlesController defines it, and has no helper_method for it"], show("<%= article_params %>").findings
  own = { "app/controllers/accounts_controller.rb" => ->(text) {
    text.sub(/^class .*\n/) { |line| "#{line}  helper_method :quota\n" }.sub("  private\n", "  private\n\n  def quota = 3\n\n")
  } }
  assert_equal ["#{SHOW}:#{LAST} error template-unknown-helper: \"quota\" is no local here and no helper: " \
                "it is a helper_method of AccountsController, whose requests do not render this"],
               show("<%= quota %>", own).findings
  # The layout is rendered for accounts too.
  assert_silent CheckApp.of("blog", own.merge(LAYOUT => ["<body>", "<body><%= quota %>"])), 1
end

test "names with a meaning: locals, blocks, assigns, instance variables" do
  assert_silent show(<<~ERB.chomp, FORM => ->(text) { "#{text}<%= @article.title %><%= @order %><%= flash %>\n" })
    <% total = 1 %><% if total == 2 %><% later = 1 %><% end %><%= later %><%= @article.title %>
    <% @article.comments.each do |item| %><%= render "comments/form", comment: item %><% end %>
    <% @article.comments.each_with_index do |one, at| %><%= one.body %><%= at %><% end %>
    <%= content_tag(:p) do %><%= total %><% end %><%= params[:id] %><%= admin? %><%= html_lang %>
    <%= @article.comments.map { |c| c.body }.join %>
  ERB
end

test "locals that are not literal, at any render: that partial's bare names are left alone" do
  partial = { "app/views/comments/_loose.html.erb" => "<%= zebra %><%= lion() %>\n" }
  found = ["app/views/comments/_loose.html.erb:1 error template-unknown-helper: no helper \"lion\""]
  assert_equal found, show('<%= render partial: "comments/loose", locals: @locals %>', partial).findings
  assert_equal found, action("render partial: \"comments/loose\", locals: given", partial).findings
  assert_equal found, action('draw(partial: "comments/loose")', partial).findings
end

test "a controller's template rendered by another object, with locals of its own" do
  app = CheckApp.of("blog", EDIT => ->(text) { "#{text}<%= zebra %>\n" },
                            "lib/reply.rb" => "class Reply\n  def go(page) = page.render(:edit, locals: { zebra: 1 })\nend\n")
  assert_silent app
end

test "a component nothing renders: its own names, and a warning for another" do
  dead = { "app/components/card_component.rb" => "class CardComponent < Cybertrain::Component\n  def initialize(title:)\n" \
                                                 "    @title = title\n  end\nend\n" }
  template = "app/components/card_component.html.erb"
  assert_silent CheckApp.of("blog", dead.merge(template => "<%= @title %><%= content %>\n")), 0
  assert_equal ["#{template}:1 warning template-unknown-helper: \"titel\" is no local here and no helper"],
               CheckApp.of("blog", dead.merge(template => "<%= titel %>\n")).findings
end

test "a mailer's helper_method, callbacks, appended view path and layout by lambda" do
  files = {
    "app/mailers/application_mailer.rb" => <<~RUBY,
      class ApplicationMailer < ActionMailer::Base
        default from: -> { "a@example.com" }, "X-Site" => "blog"
        layout -> { action_name == "plain" ? "bare" : "mailer" }
        append_view_path Rails.root.join("app/views/mailers")
      end
    RUBY
    "app/mailers/digest_mailer.rb" => <<~RUBY,
      class DigestMailer < ApplicationMailer
        before_action :set_article
        helper_method :off_url

        def weekly = mail(to: %w[b@example.com], subject: "x")

        private

        def set_article
          @article = Article.first
        end

        def off_url = "https://blog.example/off"
      end
    RUBY
    "app/views/mailers/digest_mailer/weekly.html.erb" => "<%= @article&.title %> <%= off_url %>\n"
  }
  assert_equal [], CheckApp.of("blog", files).findings
  files["app/views/mailers/digest_mailer/weekly.html.erb"] = "<%= @artikel %> <%= of_url %>\n"
  told = CheckApp.of("blog", files).findings
  assert_equal ["of_url"], told.map { |line| line[/\bof_url\b/] }.compact
end

test "a partial only a job, a model or a mailer renders has its locals alone" do
  job = "app/jobs/notify_comment_job.rb"
  files = {
    job => ->(text) { "#{text}\nclass Teller\n  def tell\n    Cybertrain::Views.render_partial(\"comments/told\", { word: 1 })\n  end\nend\n" },
    "app/views/comments/_told.html.erb" => "<%= word %><%= comment_author(word) %>\n"
  }
  assert_silent CheckApp.of("blog", files)
  assert_equal ["app/views/comments/_told.html.erb:1 error template-unknown-helper: \"admin?\" is no local here and no helper: " \
                "it is a helper_method of ApplicationController, whose requests do not render this"],
               CheckApp.of("blog", files.merge("app/views/comments/_told.html.erb" => "<%= admin? %>\n")).findings
end

# --- an instance variable, a local and a helper of one name -----------------------

test "a bare name that only an instance variable has: an error, and its edit" do
  app = show("<%= article.title %><% @size = 1 %><%= size %>")
  told = "is no local here and no helper: the instance variable is"
  assert_equal ["#{SHOW}:#{LAST} error template-unknown-helper: \"article\" #{told} @article",
                "#{SHOW}:#{LAST} error template-unknown-helper: \"size\" #{told} @size"], app.findings
  assert_equal [["@article"], ["write @article"]],
               [app.report.findings[0].did_you_mean, app.report.findings[0].fixes.map(&:description)]
  assert_equal [], app.repair.findings
  assert_includes app.text(SHOW), "<%= @article.title %><% @size = 1 %><%= @size %>"

  component = "app/components/comment_component.html.erb"
  app = CheckApp.of("blog", component => ["@comment.body", "comment.body"])
  assert_equal ["#{component}:4 error template-unknown-helper: \"comment\" #{told} @comment"], app.findings
  assert_equal [], app.repair.findings
  reader = ["class CommentComponent < Cybertrain::Component\n", "class CommentComponent < Cybertrain::Component\n  attr_reader :comment\n"]
  assert_silent CheckApp.of("blog", component => ["@comment.body", "comment.body"],
                                    "app/components/comment_component.rb" => reader)
end

test "a bare name that the instance variable of some pages alone has: no edit" do
  both = { LAYOUT => ["<body>", "<body><% if admin? %><%= article.title %><% end %>"] }
  found = one(CheckApp.of("blog", both))
  assert_equal [["write @article"], []], [found.fixes.map(&:description), found.fixes.flat_map(&:edits)]
end

test "a misspelled instance variable without its mark: the edit writes the mark" do
  app = show("<%= artcle.title %>")
  assert_equal ["@article"], one(app).did_you_mean.first(1)
  assert_equal [], app.repair.findings
end

test "a local of the caller's that a partial is not given: an error, and the edits that pass it" do
  row = "app/views/comments/_row.html.erb"
  files = { row => "<%= item.body %>\n" }
  told = "#{row}:1 error template-unknown-helper: \"item\" is no local here and no helper: articles/show has it, " \
         "and does not pass it"
  loop = ->(render) { "<% @article.comments.to_a.each do |item| %><%= #{render} %><% end %>" }
  { 'render "comments/row"' => 'render "comments/row", item: item',
    'render "comments/row", size: 1' => 'render "comments/row", item: item, size: 1',
    "render 'comments/row'" => "render 'comments/row', item: item",
    'render partial: "comments/row"' => 'render partial: "comments/row", locals: { item: item }',
    'render partial: "comments/row", locals: { size: 1 }' => 'render partial: "comments/row", locals: { item: item, size: 1 }',
    'render "comments/row", { size: 1 }' => 'render "comments/row", { item: item, size: 1 }' }.each do |before, after|
    app = show(loop.call(before), files)
    assert_equal [before, [told]], [before, app.findings]
    assert_equal [], app.repair.findings
    assert_includes app.text(SHOW), loop.call(after)
  end
  # Another render has no such local: nothing to pass there.
  app = show("#{loop.call('render "comments/row"')}<%= render \"comments/row\" %>", files)
  assert_equal [[told], ["pass it: item: item"], []],
               [app.findings, one(app).fixes.map(&:description), one(app).fixes.flat_map(&:edits)]
  app = show(loop.call('render({ partial: "comments/row" })'), files)
  assert_equal [[told], []], [app.findings, one(app).fixes.flat_map(&:edits)]
  # A block that is over: the caller has none there.
  app = show('<% @article.comments.to_a.each do |item| %><% end %><%= render "comments/row" %>', files)
  assert_equal ["#{row}:1 error template-unknown-helper: \"item\" is no local here and no helper"], app.findings
end

test "a name a template asks for first is not judged" do
  files = { "app/views/comments/_row.html.erb" => "<% if defined?(size) %><%= size %><% end %>" \
                                                  "<% if local_assigns[:note] %><%= note %><% end %>" \
                                                  "<%= mark if local_assigns.key?(:mark) %>\n" }
  assert_silent show('<%= render "comments/row" %>', files)
end

test "a framework helper's name where the instance variable of it is set: a warning" do
  flash = "@notice = \"x\""
  notice = '<%= notice %>'
  told = "#{SHOW}:#{LAST} warning template-helper-for-ivar: \"notice\" is the framework's helper here, not @notice, " \
         "which no template reads"
  with = ->(line, tags) { action(line, SHOW => ->(text) { "#{text}#{tags}\n" }) }
  assert_equal [told], with.call(flash, notice).findings
  assert_equal 1, with.call("@tag = \"x\"", "<%= tag %>").findings.size
  assert_silent with.call(flash, "#{notice}<%= @notice %>")
  assert_silent with.call("@tag = \"x\"", "<%= tag.p(@tag) %><%= tag.p \"a\" %>")
  assert_silent show(notice)
  # An action that renders the page too leaves the name to the helper.
  controller = "app/controllers/articles_controller.rb"
  tags = { SHOW => ->(text) { "#{text}#{notice}\n" } }
  assert_silent CheckApp.of("blog", tags.merge(controller => ["  def index\n", "  def index\n    #{flash}\n"]))
  both = ->(text) { text.sub("  def show\n", "  def show\n    #{flash}\n").sub("  def index\n", "  def index\n    return render :show if params[:one]\n\n") }
  assert_silent CheckApp.of("blog", tags.merge(controller => both))
end

test "an instance variable a template assigns is there for the layout" do
  CheckApp.leave_out "answered-twice"
  app = show('<% @page_title = "x" %>', LAYOUT => ["<body>", "<body><%= @page_title %>"])
  assert_silent app
ensure
  CheckApp.leave_out "template-unassigned-ivar", "answered-twice"
end

test "a component's template: its instance variables, methods, and content" do
  card = {
    "app/components/card_component.rb" => <<~RUBY,
      class CardComponent < Cybertrain::Component
        include Shouting

        def initialize(title:)
          @title = title
        end

        def big? = true
        def sized(n, unit: "px") = "\#{n}\#{unit}"
      end
    RUBY
    "app/helpers/shouting.rb" => "module Shouting\n  def shout(text) = text.to_s\nend\n",
    "app/components/card_component.html.erb" => "<%= @title %><%= content %><%= big? %><%= sized(1, unit: 2) %><%= shout(1) %>" \
                                                "<%= admin? %><%= comment_author(1) %>\n"
  }
  page = '<%= render component: "card", title: "x" do %><%= @article.title %><%= big? %><% end %>'
  assert_silent show(page, card)
  app = show(page, card.merge("app/components/card_component.html.erb" => "<%= titel %>\n<%= sized %>\n"))
  file = "app/components/card_component.html.erb"
  assert_equal ["#{file}:1 error template-unknown-helper: \"titel\" is no local here and no helper",
                "#{file}:2 error template-helper-arguments: wrong number of arguments for \"sized\" (given 0, expected 1)"],
               app.findings
end

test "nothing is judged while something cannot be read, or changes how rendering works" do
  wrong = '<%= zebra %><%= render "gone" %><%= comment_author %>'
  [
    { "lib/broken.rb" => "def x(\n" },
    { "app/views/articles/bad.html.erb" => "<% if %>\n" },
    { "app/controllers/application_controller.rb" => ["  private\n", "  def view_assigns = super\n\n  private\n"] },
    { "lib/patch.rb" => "module Cybertrain\n  module Template\n    class Helpers\n      def zebra = 1\n    end\n  end\nend\n" },
    { "lib/patch.rb" => "Cybertrain::Views.views_root = \"other\"\n" }
  ].each do |files|
    report = show(wrong, files).report
    assert_equal [], report.findings.reject { |finding| finding.rule.end_with?("-syntax") }
    # It is said, and no comment for a rule is called unused meanwhile.
    skipped = report.skipped.select { |skip| skip.rule == "template-unknown-helper" }
    broken = files.keys.first.match?(/broken|bad/)
    assert_equal [broken ? "#{files.keys.first} does not parse" : skipped[0].reason, !broken], [skipped[0].reason, skipped[0].expected]
    assert report.unjudged.positive?
    comment = "<%# cybertrain:disable template-unknown-helper -- x %>\n<%= zebra %>"
    assert_equal [], show(comment, files).report.findings.reject { |finding| finding.rule.end_with?("-syntax") }
  end
  # A feature of the application's own, whose helpers no list has.
  assert_silent show("<%= zebra(1) %>", "lib/zoo.rb" => "class Zoo < Cybertrain::Feature\n  def feature_helper?(name) = name.size > 4\nend\n")
  # A helper a file outside the ones read may define.
  assert_silent show("<%= zebra %>", "vendor/zoo/zebra.rb" => "class Cybertrain::Template::Helpers\n  def zebra = 1\nend\n"), 1
end

# --- template-helper-arguments --------------------------------------------------------

test "too many arguments, too few, and keywords" do
  assert_equal ["#{SHOW}:#{LAST} error template-helper-arguments: wrong number of arguments for \"comment_author\" (given 2, expected 1)"],
               show("<%= comment_author(@comment, 1) %>").findings
  assert_equal ["#{SHOW}:#{LAST} error template-helper-arguments: wrong number of arguments for \"path_in_locale\" (given 0, expected 1)"],
               show("<%= path_in_locale %>").findings
  assert_equal ["#{SHOW}:#{LAST} error template-helper-arguments: \"comment_author\" has no keyword size"],
               show("<%= comment_author(@comment, size: 1) %>").findings
end

test "a misspelled keyword, repaired by its edit" do
  priced = { HELPER => ["module CommentsHelper\n", "module CommentsHelper\n  def price(value, unit:, round: 2) = value.to_s\n\n"] }
  app = show('<%= price(3, untl: "$") %>', priced.merge(HELPER => [
    "module CommentsHelper\n", "module CommentsHelper\n  def price(value, until_day:, round: 2) = value.to_s\n\n"
  ]))
  assert_equal "template-helper-arguments", one(app).rule
  app = show('<%= price(3, untt: "$") %>', priced)
  assert_equal ["#{SHOW}:#{LAST} error template-helper-arguments: \"price\" misses the keyword unit and has no keyword untt"],
               app.findings
  assert_equal ["unit"], one(app).did_you_mean
  assert_equal [], app.repair.findings
  assert_silent show('<%= price(3, unit: "$") %><%= price(3, unit: "$", round: 1) %>', priced)
end

test "a helper_method some controllers override: wrong only for all" do
  over = { "app/controllers/accounts_controller.rb" => ->(text) {
    text.sub(/^class .*\n/) { |line| "#{line}  helper_method :path_in_locale\n" }
        .sub("  private\n", "  private\n\n  def path_in_locale(locale, extra) = locale\n\n")
  } }
  # The layout calls it twice, with one argument.
  assert_silent CheckApp.of("blog", over), 2
  assert_equal 1, CheckApp.of("blog", over.merge(LAYOUT => ["<body>", "<body><%= path_in_locale(1, 2, 3) %>"]))
                          .report.findings.size
end

test "the framework's own helpers are never called unknown" do
  require "cybertrain/template/helpers"
  require "cybertrain/feature_catalog"
  known = Cybertrain::Check::TemplateLookup::Framework
  arms = %w[link_to render h t dom_id fields_for reset_cycle content_security_policy_nonce rails_blob_url]
  assert_equal [], arms.reject { |name| known.helper?(name) }
  # Every name a feature of the framework says it answers, asked of the
  # feature itself, and those of a package, which are in the catalog.
  dir = File.join(CheckApp::REPO, "cybertrain")
  asked = Dir.glob("#{dir}/**/*.rb").reject { |file| file.include?("/check/") }.flat_map do |file|
    File.read(file)[/def feature_helper\?.*?\n    end\n/m].to_s.scan(/"(\w+[?!]?)"/).flatten
  end
  assert_equal %w[cache cache_if cache_unless], asked.sort
  asked |= Cybertrain::FeatureCatalog.view_helpers
  assert_equal %w[cache cache_if cache_unless signed_stream_name stream_source_path turbo_stream turbo_stream_from],
               asked.sort.grep_v(/\Aturbo_(?!stream(?:_from)?\z)/)
  assert_equal [], asked.reject { |name| known.helper?(name) }
  assert_silent show(asked.map { |name| "<% x = #{name}(1) %>" }.join)
end

test "a partial's file is looked up as the framework does" do
  [["posts", "form"], ["posts", "comments/comment"], ["", "a/b/c"], ["x", "note.html.erb"]].each do |dir, name|
    assert_equal Cybertrain::Template::Helpers.partial_path(dir, name), Cybertrain::Check::RenderSites.partial_path(dir, name)
  end
end

test "the examples as they are" do
  assert_equal [], CheckApp.of("blog").findings
  assert_equal [], CheckApp.of("chat").findings
end

Cybertrain::Test.run!
