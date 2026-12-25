require_relative "support/check_app"

# template-unknown-method: a page added to copies of examples/blog, with
# lines that call something on what the page is given (support/check_app.rb).
# The interpreter's own names are held to it by test/cruby/check_types.rb.

CheckApp.leave_out "form-missing-scope", "form-field-dropped", "form-unknown-field"

VIEW = "app/views/pages/show.html.erb"
CONTROLLER = "app/controllers/pages_controller.rb"
FILES = {
  "config/routes.rb" => ["  root ", "  resource :page, only: [:show]\n  root "],
  CONTROLLER => <<~RUBY,
    class PagesController < ApplicationController
      allow_unauthenticated_access

      def show
        @article = Article.first
        @articles = Article.recent.to_a
        @recent = Article.recent
        @comments = Comment.where(article_id: 1).to_a
        @day = Article.first.published_on
        @page = Article.recent.page(1, per: 5)
        @count = Article.count
        @names = @articles.map { |article| article.title.to_s }
        @hash = { "a" => 1 }
        @none = nil
        @word = params[:word]
        @item = params[:kind] == "comment" ? Comment.first : Article.first
        @grouped = @articles.group_by { |article| article.title }
        @draft = Article.new
        @draft.valid?
      end
    end
  RUBY
  "db/schema.rb" => ["    t.text \"body\"\n", "    t.text \"body\"\n    t.date \"published_on\"\n    t.exact_decimal \"price\", precision: 8, scale: 2\n"],
  "app/helpers/pages_helper.rb" => <<~RUBY,
    module PagesHelper
      def newest = Article.recent
      def newest_titles = Article.recent.to_a.map { |article| article.title.to_s }

      def either(flag)
        return Article.first if flag

        "none"
      end
    end
  RUBY
  "app/models/article.rb" => ->(text) { text.sub(/^end\s*\z/, "  def excerpt(size) = title[0, size]\n\n  private\n\n  def draft_word = 1\nend\n") },
  "app/components/card_component.rb" => <<~RUBY,
    class CardComponent < Cybertrain::Component
      def initialize(comment:, size: 1)
        @comment = comment
        @size = size
      end

      def heading = @comment.commenter.to_s
    end
  RUBY
  "app/components/card_component.html.erb" => "<%= comment.commenter %><%= size + 1 %><%= heading.upcase %>\n",
  "app/views/pages/_row.html.erb" => "<%# locals: (article:, note:) %>\n<%= article.title %><%= note.upcase %>\n"
}.freeze

def page(lines, files = {}) = CheckApp.of("blog", FILES.merge(VIEW => "#{lines.join("\n")}\n").merge(files))

# Each line's finding, as column and message, and the line after the first
# fix, nil when that is no edit of the page.
def assert_found(table)
  app = page(table.map(&:first))
  found = table.each_with_index.map { |(_, message, _), at| "#{VIEW}:#{at + 1} error template-unknown-method: #{message}" }
  assert_equal found, app.findings
  app.repair
  assert_equal table.map { |line, _, repaired| repaired || line }, app.text(VIEW).lines.map(&:chomp)
  assert_equal table.count { |row| row[2].nil? }, app.findings.size
end

def assert_silent(lines, files = {})
  assert_equal [], page(lines, files).findings
end

test "a method the value does not have in a template, on every kind" do
  assert_found [
    ["<%= @article.titel %>", 'Article has no column, association or method "titel"', "<%= @article.title %>"],
    ["<% @articles.each do |one| %><%= one.titel %><% end %>", 'Article has no column, association or method "titel"',
     "<% @articles.each do |one| %><%= one.title %><% end %>"],
    ["<%= @articles.map { |one| one.boody }.join %>", 'Article has no column, association or method "boody"',
     "<%= @articles.map { |one| one.body }.join %>"],
    ["<%= @article.comments.first&.boddy %>", 'Comment has no column, association or method "boddy"',
     "<%= @article.comments.first&.body %>"],
    ["<%= @article.title.upcse %>", 'a String has no method "upcse" in a template', "<%= @article.title.upcase %>"],
    ["<%= @article.created_at.strftme(\"%Y\") %>", 'a Time has no method "strftme" in a template',
     "<%= @article.created_at.strftime(\"%Y\") %>"],
    ["<%= @articles.lenght %>", 'an Array has no method "lenght" in a template', "<%= @articles.length %>"],
    ["<%= @draft.errors.full_message %>", 'a record\'s errors has no method "full_message" in a template',
     "<%= @draft.errors.full_messages %>"],
    ["<%= form_with model: @draft do |f| %><%= f.text_feild :title %><% end %>",
     'a form builder has no method "text_feild" in a template', "<%= form_with model: @draft do |f| %><%= f.text_field :title %><% end %>"],
    ["<%= form_with model: @draft do |f| %><%= f.fields_for :comments do |g| %><%= g.text_feild :body %><% end %><% end %>",
     'a form builder has no method "text_feild" in a template',
     "<%= form_with model: @draft do |f| %><%= f.fields_for :comments do |g| %><%= g.text_field :body %><% end %><% end %>"],
    ["<%= turbo_stream.apend \"x\", html: \"y\" %>", 'turbo_stream has no method "apend" in a template',
     "<%= turbo_stream.append \"x\", html: \"y\" %>"],
    ["<%= @article.created_at.ago %>", 'a Time has no method "ago" in a template'],
    ["<%= @day.year %>", 'a Date has no method "year" in a template'],
    ["<%= @article.price.round %>", 'a BigDecimal has no method "round" in a template'],
    ["<%= @article.comments.pluck %>", 'an Array has no method "pluck" in a template'],
    ["<%= @count.ordinalize %>", 'an Integer has no method "ordinalize" in a template'],
    ["<%= newest_titles.shuffle %>", 'an Array has no method "shuffle" in a template'],
    ["<%= @article.excerpt %>", "Article's \"excerpt\" is not for templates, which read columns, associations and public " \
                                'methods without parameters'],
    ["<%= @article.draft_word %>", "Article's \"draft_word\" is not for templates, which read columns, associations and " \
                                   'public methods without parameters'],
    ["<%= @article.where %>", 'Article has no column, association or method "where"']
  ]
end

test "a relation, which a template does not read: its Array, made where it is set" do
  ["<% @recent.each do |one| %><%= one.title %><% end %>", "<%= render @recent %>",
   "<%= render partial: \"row\", collection: @recent, as: :article, locals: { note: \"x\" } %>", "<%= @recent.size %>"].each do |line|
    app = page([line], "app/views/articles/_article.html.erb" => "<%= article.title %>\n")
    assert_equal [line, ["template-unknown-method"]], [line, app.report.findings.map(&:rule)]
    assert_equal [line, []], [line, app.repair.findings]
    assert app.text(CONTROLLER).include?("@recent = Article.recent.to_a")
  end
  # Another use of it may want the relation.
  app = page(["<% @recent.each do |one| %><%= one.title %><% end %>"],
             "app/views/pages/other.html.erb" => "<% if @recent %><% end %>\n")
  assert_equal [], app.report.findings.flat_map { |finding| finding.fixes.flat_map(&:edits) }
  assert_equal ["#{VIEW}:1 error template-unknown-method: each loops over an Array or a Hash, not a relation of Article"],
               page(["<% newest.each do |one| %><%= one.title %><% end %>"]).findings
  assert_equal ["#{VIEW}:1 error template-unknown-method: each loops over an Array or a Hash, not one Article"],
               page(["<% @article.each do |one| %><%= one %><% end %>"]).findings
end

test "in a partial, a component and a mail, by what they are given" do
  row = "app/views/pages/_row.html.erb"
  app = page(['<%= render "row", article: @article, note: "a" %><%= render "row", article: @draft, note: "b" %>'],
             row => "<%= article.titel %><%= note.upcse %>\n")
  assert_equal ["#{row}:1 error template-unknown-method: Article has no column, association or method \"titel\"",
                "#{row}:1 error template-unknown-method: a String has no method \"upcse\" in a template"], app.findings
  card = "app/components/card_component.html.erb"
  app = page(['<%= render component: "card", comment: @comments.first %>'], card => "<%= comment.boddy %>\n<%= size.upcase %>\n")
  assert_equal ["#{card}:1 error template-unknown-method: Comment has no column, association or method \"boddy\"",
                "#{card}:2 error template-unknown-method: an Integer has no method \"upcase\" in a template"], app.findings
  mail = "app/views/mail/_password_reset.html.erb"
  app = CheckApp.of("blog", mail => ->(text) { text.gsub("user.email_address", "user.email") })
  assert_equal ["template-unknown-method"], app.report.findings.map(&:rule).uniq
end

test "a disable comment, and a partial nothing renders: a warning" do
  assert_silent ["<%# cybertrain:disable template-unknown-method -- a test %>\n<%= @article.titel %>"]
  unused = "app/views/pages/_unused.html.erb"
  app = page(["x"], unused => "<% word = \"a\" %><%= word.upcse %>\n")
  assert_equal ["#{unused}:1 warning template-unknown-method: a String has no method \"upcse\" in a template"], app.findings
end

test "silent: what records, lists and values answer" do
  assert_silent [
    "<%= @article.title.upcase %><%= @article.comments.size %><%= @article.cover_url %><%= @article.persisted? %>",
    "<%= @article.created_at.strftime(\"%Y\") %><%= @article.created_at.year %><%= @article.nil? %><%= @article.id.to_s %>",
    "<%= @articles.map { |one| one.title }.join(\", \") %><%= @articles.reverse.first.title %><%= @articles[0].title %>",
    "<%= @articles.sort_by { |one| one.id }.first.title %><%= @articles.select { |one| one.id > 1 }.size %>",
    "<% @articles.each_with_index do |one, at| %><%= at + 1 %><%= one.title %><% end %>",
    "<% @articles.each_slice(2) do |pair| %><%= pair.first.title %><%= pair.size %><% end %>",
    "<% @grouped.each do |title, ones| %><%= title %><%= ones.size %><%= ones.first.title %><% end %>",
    "<% @hash.each do |key, value| %><%= key %><%= value %><% end %><%= @hash[\"a\"] %>",
    "<%= @day.nil? %><%= l(@day) %><%= @page.next? %><%= @page.number %><%= @count + 1 %>",
    "<%= @draft.errors.any? %><%= @draft.errors[:title].size %><% @draft.errors.full_messages.each do |one| %><%= one.upcase %><% end %>",
    "<%= tag.article(\"x\") %><%= tag.custom_name %><%= turbo_stream.remove \"x\" %><%= params[:q].to_s %><%= flash[:notice] %>",
    "<%= form_with model: @draft do |f| %><%= f.label :title %><%= f.file_field :cover %><%= f.submit %><% end %>",
    "<%= render \"row\", article: @article, note: \"x\" %><%= render component: \"card\", comment: @comments.first, size: 2 %>",
    "<%= newest_titles.first %><%= newest_titles.join(\",\").upcase %>"
  ]
end

test "silent: a value that may be more than one thing, and one of which nothing is known" do
  assert_silent [
    "<%= @word.whatever %><%= @item.title %><%= @item.commenter %><%= either(true).title %><%= either(false).upcase %>",
    "<% if @none %><%= @none.title %><% end %><%= @none&.title %>",
    "<% thing = @article %><% thing = \"text\" %><%= thing.upcase %><%= thing.title %>",
    "<% rows = @articles %><% rows.each do |row| %><%= row.title %><% end %>"
  ]
  # The same partial, for an article and for a comment.
  assert_silent ['<%= render "row", article: @article, note: "a" %><%= render "row", article: @comments.first, note: "a" %>'],
                "app/views/pages/_row.html.erb" => "<%= article.title %><%= article.commenter %><%= note.upcase %>\n"
  # Another action, and a parent's before_action, set it to something else.
  app = page(["<%= @article.commenter %>"],
             CONTROLLER => FILES[CONTROLLER].sub("  def show\n", "  before_action { @article = Comment.first }\n\n  def show\n"))
  assert_equal [], app.findings
  # A model whose records answer templates by code of its own.
  assert_silent ["<%= @article.anything %>"],
                "app/models/article.rb" => ->(text) { text.sub(/^end\s*\z/, "  def read_attribute(name) = name.to_s\nend\n") }
end

Cybertrain::Test.run!
