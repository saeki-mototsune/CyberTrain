require "cybertrain/test"
require "fileutils"
require "prism"
require "tmpdir"
require "cybertrain/cli/port/scan/views"
require "cybertrain/generator/helper_scan"

# `cybertrain port --report` on views, helpers, components, assets and
# dictionaries: every rule is found in one small Rails application written
# here, and the lines beside it that need no change are not. The tables of
# what a template can call are compared with the framework's sources.

PORT = Cybertrain::CLI::Port
TABLES = PORT::TemplateHelpers
Ast = PORT::Ast

def scan(files)
  Dir.mktmpdir do |root|
    files.each do |path, text|
      full = File.join(root, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.binwrite(full, text)
    end
    source = PORT::Source.new(root)
    scan = PORT::ViewScan.new(source)
    [scan.run, scan.facts, source.unread]
  end
end

# path => the ids of its rules, sorted.
def rules_of(findings) = findings.group_by(&:path).transform_values { |found| found.map { |f| f.rule.id }.sort }

# The texts of the findings of one rule.
def texts_of(findings, rule) = findings.select { |found| found.rule.id == rule }.map(&:text)

# Lines a template holds as they are.
AS_IS = <<~'ERB'.lines(chomp: true)
  <%= @article.title %>
  <% if @articles.any? %><p>x</p><% end %>
  <%= @open ? "a" : "b" %>
  <% count = @articles.size %><%= count %>
  <% case @state when "a" %>A<% end %>
  <% @pairs.each do |key, value| %><%= key %><% end %>
  <%= @articles.map { |a| a.title }.join(", ") %>
  <%= @articles.select { |a| a.open? && !a.old? }.size %>
  <%= "a\n\t\"b\"" %><%= 'a\u' %>
  <%= link_to "Show", article_path(@article), class: "x", data: { turbo_frame: "_top" } %>
  <%= link_to("Show", @article) %>
  <%= link_to "All", { action: :index } %><%= url_for(action: "index", page: 2) %><%= url_for(page: 2) %>
  <%= button_to "Delete", @article, method: :delete, data: { turbo_confirm: "Sure?" } %>
  <%= link_to @article, class: "x" do %>y<% end %><%= link_to "x", @article, target: "_blank", rel: "nofollow", method: :delete %>
  <%= link_to "x", :back %><%= link_to "x", action: "index" %><%= link_to "x", @article, { class: "y" } %><%= link_to @article %>
  <%= button_to @article, form: { class: "x" }, params: { a: 1 } do %>y<% end %><%= button_to "x", { action: :index }, class: "y" %>
  <%= link_to_if @open, "x", @article, { class: "y" } %><%= link_to_unless(@open, "x", @article) { "y" } %>
  <%= current_page?(action: "index") %><%= current_page?("/x", check_parameters: true, method: :post) %>
  <%= tag(:meta, name: "x") %><%= tag("p", { class: "x" }, true) %><p <%= tag.attributes(id: 1) %>>x</p>
  <%= tag.div data: { ids: [1, 2], x: { a: 1 } } %><%= content_tag :p, "x", data: { a: [1] } %><%= t("x", scope: "y") %>
  <%= submit_tag "x" do %>y<% end %><%= mail_to "a@b" do %>y<% end %><%= time_tag @article.starts_at do %>y<% end %>
  <%= form_with model: @article do |article| %><%= article.submit %><% end %><% @articles.each do |article| %><%= article.title %><% end %>
  <%= image_tag "a.png", alt: "A", size: 20, aria: { hidden: true } %>
  <%= javascript_include_tag "a", "b", defer: true %>
  <%= image_url("a.png") %>
  <%= image_url "a.png", host: "cdn.test" %><%= stylesheet_link_tag "a", integrity: "sha384-x", nopush: true %>
  <%= stylesheet_link_tag "a", preload_links_header: false %><%= image_tag "a.png", integrity: true, host: "a%d" %>
  <%= auto_discovery_link_tag :atom, { action: "feed" }, { title: "News" } %>
  <%= auto_discovery_link_tag :rss, action: "feed", page: 2 %>
  <%= video_tag "a.mp4", "a.ogv", controls: true %>
  <%= tag.a "x", href: "/", target: "_blank", data: { a: "b" } %>
  <%= tag.div class: "x" do %>y<% end %>
  <%= content_tag :p, "x", data: { a: "b" } %>
  <%= stylesheet_link_tag "application" %>
  <%= turbo_frame_tag dom_id(@article) do %>x<% end %><%= turbo_frame_tag @article, :edit, loading: :lazy, role: "x" do %>x<% end %>
  <%= turbo_stream_from @article %><%= turbo_stream_from @article, :comments, id: "feed", channel: "Turbo::StreamsChannel" %>
  <%= turbo_stream.replace([@article, :meta], partial: "article", locals: { article: @article }, method: :morph) %>
  <%= turbo_stream.append "list", partial: "article", collection: @articles, as: :article %>
  <%= turbo_stream.append "list", @article %><%= turbo_stream.update_all ".n", "1" %><%= turbo_stream.refresh %>
  <%= turbo_stream.replace "frame", template: "articles/index" %>
  <%= turbo_stream_action_tag :append, target: "list", incomplete: true, template: raw("x") %>
  <% turbo_refreshes_with method: :morph, scroll: :preserve %><% turbo_exempts_page_from_cache %>
  <%= t("x.y", count: 2) %>
  <%= truncate @article.title, length: 20 %>
  <%= render "form", article: @article %>
  <%= render partial: "article", collection: @articles, as: :article %>
  <%= render "box", a: 1 do %>x<% end %><%= render layout: "t/box", locals: { a: 1 } do |b| %><%= b %><% end %>
  <%= render partial: "a", collection: @a, cached: true, layout: "t/box", spacer_template: "b" %>
  <%= render partial: "a", object: @a, as: :b, formats: [:html] %><%= render @articles, cached: true %>
  <%= render component: "card", title: "x" do %>y<% end %>
  <% content_for :title, "x" %><%= yield(:title) %>
  <%= form_with model: @article do |f| %><%= f.text_field :title, class: "x" %><% end %>
  <%= form_with model: @article do |f| %><%= f.check_box :open, id: nil %><% end %>
  <%= form_with url: "/search" do |f| %><%= f.text_field :q, value: params[:q] %><% end %>
  <%= form_with model: @article do |f| %><%= f.text_field :title, { class: "x" } %><%= f.textarea :body, id: "y", name: "z" %><% end %>
  <%= form_with model: @article do |f| %><%= f.checkbox :open, {}, "a", "b" %><%= f.month_field :on %><%= f.object.title %><% end %>
  <%= form_with model: @article do |f| %><%= f.select :state, @states, { prompt: true }, { class: "x" } %><%= f.button "x", class: "y" %><% end %>
  <%= form_with model: @article do |f| %><%= f.select :state do %><option>x</option><% end %><%= f.field_id :title, :hint %><% end %>
  <%= form_with model: @article do |f| %><%= f.label :title do |l| %><%= l.translation %><% end %><%= f.select(*@given) %><% end %>
  <%= form_with model: @article do |f| %><%= f.fields :author, model: @author do |g| %><%= g.text_field :name %><% end %><%= f.collection_check_boxes :ids, @all, :id, :name, {}, { object: 1 } %><% end %>
  <%= form_with model: @article do |f| %><%= f.rich_text_area :body, placeholder: "x" %><%= f.submit "x", object: 1 %><% end %>
  <%= form_with model: @article, multipart: true do |f| %><%= f.file_field :image %><% end %>
  <%= @article.errors.full_messages.join %><%= flash[:notice] %><%= params[:q] %>
  <%= @articles.first.title %><%= @articles.take(2).size %>
  <%= image_tag @article.image.variant(resize_to_limit: [10, 10]) %>
  <%= rails_blob_path(@article.image, only_path: true) %>
  <%= "#{number_with_delimiter @article.views} views" %>
  <%= app_badge(@article, size: 1) %><%= current_user.name %>
  <%= safe_join([@a, @b]) %><%# a note with `x if y` %>
  <%= @article.author %><%= @article.starts_at.strftime("%Y") %>
  <%= @article.draft? %><%= @article.kind_note? %><%= @article.titled? %><%= @article.persisted? %>
  <%= @article.image.filename %><%= @page.next_number %><%= article_url(@article) %>
  <%= paginate @page, articles_path %><%= paginate @comments, articles_path, param: :comments_page %>
  <% @page_title = "x" %><% @page_title ||= "y" %><% x = 1 %><% x += 1 %><% x &&= 2 %><% @counts[:a] += 1 %>
  <%= "x" if @open %><% if (x = @article.title) %><%= x %><% end %><%= (x = @article.title) && x %>
  <% case when @open %>x<% end %><% case @state when "a", /b/ then %>x<% else %>y<% end %>
  <% @articles.each do |a| %><% next if a.old? %><% break unless a.open? %><% end %>
  <% a, b = @pair %><% first, *rest = @list %><% @pairs.each_with_index do |(k, v), i| %><%= k %><% end %>
  <% @articles.each do %>x<% end %><% @rows.each do |a, b, c| %>x<% end %><% @rows.each do |a, *b| %>x<% end %>
  <%= @articles.map { _1.title }.join %><%= @articles.map { it.title }.join %><%= @articles.map(&:title).join %>
  <%= render partial: "a", collection: @a, locals: { x: ->(a) { a } } %><% y = lambda { |a| a } %><%= y.call(1) %>
  <% @articles.each { |a| %>x<% } %><% @articles.each { |a| x = a.title } %>
  <%= render "a", title: %><%= link_to "x", article_path(dom_id @article) %><%= link_to ("x"), @article %>
  <%= @article.title.match?(/x/i) %><%= @article.title =~ /\d+/ %><% (1..3).each do |i| %>x<% end %><%= @a[1..] %>
  <%= @a and @b %><%= not @a %><%= %w[a b].join %><%= %i[a b].size %><%= %(a "b") %><%= @a.fetch(:"a-b") %>
  <%= "a…A" %><%= "a" "b" %><% a = 1; b = 2 %><%= [1, 2,].size %><%= @a <=> @b %><%= 1_000 + 0x1f %>
  <%= @articles.first(4).size %><%= @articles.last(2).size %><%= "%.1f" % @x %><%= "-" * 3 %><%= [1] * 3 %>
  <%= @articles.index_by(&:title).size %><%= @pairs.to_h.size %><%= @articles.map(&:title).tally.size %>
  <% while x > 1 %><% x -= 1 %><% end %><% for a in @articles %>x<% end %><%= defined?(@a) %><%= @a.to_i rescue 0 %>
  <%= label_tag :a, class: "l" do %>x<% end %><%= button_tag type: "button" do %>x<% end %><%= email_field_tag :a, "x", class: "y" %>
  <%= number_field_tag :a, 1, in: 1..9 %><%= radio_button_tag :a, 1, true, id: "x" %><%= fieldset_tag "x" do %>y<% end %>
  <%= select_tag :a, grouped_options_for_select(@groups, 1, prompt: "x"), { include_blank: true } %>
  <%= text_area_tag :a, "x", size: "1x2" %><%= options_from_collection_for_select(@articles, :id, :title, disabled: ->(a) { a }) %>
  <%# locals: (title:, size: 1, **options) %><%= title %><%= tag.p(**options) %>
ERB

# Ruby outside the template grammar.
REFUSED = <<~'ERB'.lines(chomp: true)
  <% begin %>x<% rescue %>y<% end %>
  <%= begin; @a.to_i; rescue; 0; end %>
  <% def x %>y<% end %>
  <% @a.size += 1 %>
  <% @a.size ||= 1 %>
  <%= $1 %>
  <% $x = 1 %>
  <%= @@x %>
  <%= `ls` %>
  <% x = self %>
  <%= @articles.map { |a, size: 1| size }.size %>
  <%= 3r %>
  <%= <<~X %>
  <% next %>
  <% break if @a %>
ERB

# rule => a template that holds it, and nothing else that needs a change.
HITS = {
  "views.constant" => "<%= Current.user.name %>",
  "views.return" => "<% return if @a.nil? %>x",
  "views.syntax" => "<% @a.title = \"x\" %>",
  "views.kernel_method" => "<%= format(\"%.1f\", @x) %>",
  "views.form_options" => "<%= form_with model: @article, builder: @b do |f| %>x<% end %>",
  "views.stylesheet" => "<%= stylesheet_link_tag :app %>",
  "views.frame" => "<%= turbo_frame_tag \"a\", { class: \"x\" } do %>x<% end %>",
  "views.helper_options" => "<%= sanitize @article.body, scrubber: @scrubber %>",
  "views.dropped_options" => "<%= rails_blob_path @article.image, as: \"x\" %>",
  "views.dropped_block" => "<%= t(\"x\") do |text| %>y<% end %>",
  "views.request_objects" => "<%= session[:a] %>",
  "views.turbo_tag" => "<%= turbo_include_tags %>",
  "views.missing_helper" => "<%= cdata_section(\"a\") %>",
  "views.unknown_helper" => "<%= gem_widget(@article) %>",
  "views.paginate" => "<%= paginate @articles, articles_path, param_name: :p %>",
  "views.render_block" => "<%= render partial: \"box\" do %>x<% end %>",
  "views.render_options" => "<%= render partial: \"a\", variants: [:phone] %>",
  "views.render_other" => "<%= render template: \"a/b\" %>",
  "views.component_render" => "<%= render CardComponent.new(title: \"x\") %>",
  "views.form_method" => "<%= form_with model: @a do |f| %><%= f.weekday_select :x %><% end %>",
  "views.form_block" => "<%= form_with model: @a do |f| %><%= f.text_field :x do %>y<% end %><% end %>",
  "views.form_arguments" => "<%= form_with model: @a do |f| %><%= f.select :x %><% end %>",
  "views.field_options" => "<%= form_with model: @a do |f| %><%= f.date_select :x, { year_format: 1 }, { class: \"y\" } %><% end %>",
  "views.rich_text_editor" => "<%= form_with model: @a do |f| %><%= f.rich_text_area :x do %>y<% end %><% end %>",
  "views.errors_each" => "<% @article.errors.each do |attr, message| %>x<% end %>",
  "views.errors_method" => "<%= @article.errors.as_json %>",
  "views.params_method" => "<%= params.permit(:q) %>",
  "views.core_method" => "<%= @article.title.squish %>",
  "views.relation" => "<%= @author.articles.published.order(:id).size %>",
  "views.method_arguments" => "<%= @article.editable_by?(@user) %><%= @article.excerpt_text %>",
  "views.unknown_reader" => "<%= @article.wordcount %>",
  "views.attachment" => "<%= @article.attachable_sgid %>",
  "views.stream_arguments" => "<%= turbo_stream.append \"x\", partial: \"y\", layout: false %>",
  "views.stream_action" => "<%= turbo_stream.highlight \"x\" %>",
  "views.stream_channel" => "<%= turbo_stream_from @article, channel: \"X\" %>",
  "views.action_cable_meta" => "<%= action_cable_meta_tag %>",
  "views.variant" => "<%= image_tag @article.image.variant(:thumb) %>",
  "views.representation" => "<%= image_tag @article.image.representation(resize_to_limit: [1, 1]) %>"
}.freeze
TWICE = %w[views.method_arguments].freeze # a call with an argument, and one without

MODEL = <<~'RUBY'
  class Article < ApplicationRecord
    belongs_to :author
    has_one_attached :image
    scope :published, -> { where(published: true) }
    scope :author, -> { all }
    enum :status, %w[draft published]
    enum :kind, { note: 0 }, prefix: true
    def to_attachable_partial_path = "articles/mention"
    def open? = true
    def old? = false
    def editable_by?(user) = true
    def excerpt_text(size = 10) = body[0, size]
  end
RUBY

HELPERS = <<~'RUBY'
  module ArticlesHelper
    def app_badge(article, size: 2) = Cybertrain::Html.tag("b", {}, article.title)
    def options(**rest) = rest
    def raw(text) = text
    def draft_path = "/drafts"
    def box(name) = tag.div(name)
    def label(article) = dom_id(article)
    def wrap = yield(1)
    def title = @title
    def here = request.path
    def both = concat("x")
    def linked(text) = Nokogiri::HTML5.fragment(text)
    private

    def secret(*) = nil
  end
RUBY

FILES = {
  "db/schema.rb" => <<~'RUBY',
    ActiveRecord::Schema[8.0].define(version: 1) do
      create_table "articles" do |t|
        t.string "title"
        t.text "body"
        t.integer "views"
        t.boolean "titled"
        t.datetime "starts_at"
      end
      create_table("users") { |t| t.string "name" }
    end
  RUBY
  "app/models/article.rb" => MODEL,
  "app/models/author.rb" => "class Author < ApplicationRecord\n  has_many :articles\nend\n",
  "app/helpers/articles_helper.rb" => HELPERS,
  "app/helpers/other_helper.rb" => "module OtherHelper\n  def app_badge = \"x\"\nend\n",
  "app/helpers/emoji_helper.rb" => "module EmojiHelper\n  ALL = %w[a]\n  OWN = 1\nend\n",
  # The methods of a class are not helpers: `render` stays Rails' own.
  "app/helpers/badge.rb" => "class Badge\n  def render = nil\nend\n",
  "app/mailers/post_mailer.rb" => "class PostMailer < ApplicationMailer\n  layout \"post\"\n" \
                                    "  helper_method :excerpt\n  def excerpt(text) = text\nend\n",
  "app/views/post_mailer/sent.html.erb" => "<%= post_url(@post) %><%= post_path(@post) %><%= @url %><%= flash[:x] %>" \
                                           "<%= render \"shared/foot\", home_url: @url %>",
  "app/views/post_mailer/digest.html.erb" => "<%= excerpt(@text) %>",
  "app/helpers/greeting_helper.rb" => <<~'RUBY',
    module GreetingHelper
      def greeting = "Hello #{current_user.name}"
      def greeting_to(current_name) = "Hello #{current_name}"
    end
  RUBY
  "app/views/shared/_foot.html.erb" => "<%= home_url %><%= root_url %><%= csrf_token %>",
  "app/views/shared/_side.html.erb" => "<%= root_url %>",
  "app/views/layouts/post.html.erb" => "<html><head></head><%= request_path %></html>",
  "app/views/x/emoji.html.erb" => "<%= EmojiHelper::ALL.size %>",
  "app/views/articles/_mention.html.erb" => "x",
  "app/views/articles/_row.html.erb" => "x",
  "app/views/action_text/attachables/_link.html.erb" => "x",
  "app/views/active_storage/blobs/_blob.html.erb" => "x",
  "app/views/layouts/action_text/contents/_content.html.erb" => "<%= yield %>",
  "app/views/kaminari/_page.html.erb" => "x",
  "app/controllers/application_controller.rb" => "class ApplicationController\n  helper_method :current_user\nend\n",
  "app/views/layouts/application.html.erb" => "<html>\n<%# csrf_meta_tags %>\n<head></head></html>",
  "app/views/layouts/mailer.html.erb" => "<html><head></head></html>",
  "app/views/layouts/turbo_rails/frame.html.erb" => "<html><head></head></html>",
  "app/views/x/index.json.jbuilder" => "json.x 1",
  "app/views/x/a.html.haml" => "%p x",
  "app/views/x/a.html.slim" => "p x",
  "app/views/x/feed.rss.builder" => "xml.rss",
  "app/views/x/data.json" => "{}",
  "app/views/x/show.svg.erb" => "<svg/>",
  "app/views/x/show.html+phone.erb" => "x",
  "app/views/x/_row.turbo_stream.erb" => "x",
  "app/views/x/_row.html.erb" => "<%= row.title %>",
  "app/views/x/list.turbo_stream.erb" => "x",
  "app/views/pwa/manifest.json.erb" => "{}",
  "app/views/pwa/_prompt.html.erb" => "x",
  "app/views/x/page.rb" => "class X::Page < Phlex::HTML\nend\n",
  "app/components/card_component.rb" => <<~'RUBY',
    class CardComponent < ViewComponent::Base
      renders_one :header
      def call = "x"
    end
  RUBY
  "app/components/list_component.rb" => "class ListComponent < Cybertrain::Component\nend\n",
  "app/components/list_component.html.erb" => "<%= title %><%= label_for(1) %>",
  "config/routes.rb" => "Rails.application.routes.draw do\n  # get \"manifest\" => \"rails/pwa#manifest\"\nend\n",
  "config/locales/en.yml" => "en:\n  a: \"x\"\n  b:\n    - y\n  c: |\n    two\n    lines\n",
  "config/locales/de.yml" => "de:\n  a: &x b\n",
  "config/locales/fr.rb" => "{}",
  "config/importmap.rb" => <<~'RUBY',
    pin "application"
    pin "local", to: "lib/local.js", preload: true
    pin "remote", to: "https://example.com/x.js"
    pin_all_from "app/javascript/controllers", under: "controllers"
    pin "@hotwired/stimulus", to: "stimulus.min.js"
    pin "local", preload: "admin"
  RUBY
  "app/javascript/application.js" => "import \"@hotwired/turbo-rails\"\nimport \"@rails/actiontext\"\n",
  "app/javascript/lib/local.js" => "// lexxy\n// import \"@hotwired/turbo-rails\"\nimport \"@hotwired/turbo\"\n",
  "app/javascript/cable.js" => "import { cable } from \"@hotwired/turbo-rails\"\n",
  "app/javascript/editor.js" => "const x = 1\nimport \"lexxy\"\n",
  "app/javascript/app.ts" => "let x: number = 1",
  "app/assets/stylesheets/application.css" => "body { color: red }",
  "app/assets/stylesheets/old.css" => "/*\n *= require_tree .\n */",
  "app/assets/stylesheets/theme.scss" => "a { b { c: d } }",
  "app/assets/tailwind/application.css" => "@import \"tailwindcss\";",
  "app/assets/builds/app.css" => "@import \"tailwindcss\";",
  "app/assets/images/a b.png" => "x",
  "vendor/assets/x.css" => "x",
  "package.json" => "{\n  \"devDependencies\": {\n    \"esbuild\": \"1\"\n  }\n}\n"
}.freeze

# file => the rules it is found by; a file that is not here has none.
FILE_RULES = {
  "app/helpers/emoji_helper.rb" => %w[helpers.constant],
  "app/helpers/greeting_helper.rb" => %w[helpers.controller_method],
  "app/views/post_mailer/digest.html.erb" => %w[views.mailer_method],
  "app/views/post_mailer/sent.html.erb" => %w[views.mail_url],
  "app/views/shared/_foot.html.erb" => %w[views.mail_url],
  "app/views/layouts/post.html.erb" => %w[views.mail_url],
  "app/views/x/emoji.html.erb" => %w[views.constant],
  "app/views/articles/_mention.html.erb" => %w[views.attachment],
  "app/views/action_text/attachables/_link.html.erb" => %w[views.attachment],
  "app/views/active_storage/blobs/_blob.html.erb" => %w[views.attachment],
  "app/views/layouts/action_text/contents/_content.html.erb" => %w[views.rich_text_layout],
  "app/views/kaminari/_page.html.erb" => %w[views.gem_template],
  "app/helpers/articles_helper.rb" => %w[helpers.capture helpers.instance_variable helpers.name helpers.name
                                         helpers.parameters helpers.request_objects helpers.rich_text
                                         helpers.tag_builder helpers.template_helper helpers.yield_argument],
  "app/helpers/other_helper.rb" => %w[helpers.duplicate],
  "app/views/layouts/application.html.erb" => %w[views.csrf_meta_tags],
  "app/views/layouts/turbo_rails/frame.html.erb" => %w[views.frame_layout],
  "app/views/x/index.json.jbuilder" => %w[views.jbuilder],
  "app/views/x/a.html.haml" => %w[views.haml],
  "app/views/x/a.html.slim" => %w[views.slim],
  "app/views/x/feed.rss.builder" => %w[views.xml_builder],
  "app/views/x/data.json" => %w[views.not_erb],
  "app/views/x/show.svg.erb" => %w[views.file_format],
  "app/views/x/show.html+phone.erb" => %w[views.file_name],
  "app/views/x/_row.turbo_stream.erb" => %w[views.partial_format],
  "app/views/pwa/manifest.json.erb" => %w[views.pwa_unrouted],
  "app/views/x/page.rb" => %w[views.phlex],
  "app/components/card_component.rb" => %w[views.component_inline views.component_slots views.view_component],
  "config/locales/de.yml" => %w[views.locale_yaml],
  "config/locales/fr.rb" => %w[views.locale_ruby],
  "config/importmap.rb" => %w[assets.importmap_line assets.importmap_pin],
  "app/javascript/application.js" => %w[assets.action_text assets.turbo_rails],
  "app/javascript/cable.js" => %w[assets.action_cable],
  "app/javascript/editor.js" => %w[assets.lexxy],
  "app/javascript/app.ts" => %w[assets.compiled_script],
  "app/assets/stylesheets/old.css" => %w[assets.sprockets],
  "app/assets/stylesheets/theme.scss" => %w[assets.sass],
  "app/assets/tailwind/application.css" => %w[assets.duplicate assets.tailwind],
  "app/assets/images/a b.png" => %w[assets.name],
  "vendor/assets/x.css" => %w[assets.vendor],
  "package.json" => %w[assets.bundler]
}.freeze

def template(index) = format("app/views/t/a%03d.html.erb", index)

TEMPLATES = HITS.values.each_with_index.to_h { |text, i| [template(i), text] }
CLEAN = AS_IS.each_with_index.to_h { |text, i| [format("app/views/t/ok%03d.html.erb", i), text] }
APP = FILES.merge(TEMPLATES, CLEAN).freeze
FOUND, FACTS, UNREAD = scan(APP)
BY_FILE = rules_of(FOUND)

test "each template has its rule and no other" do
  HITS.each_key.with_index do |id, i|
    assert_equal [id, [id] * (TWICE.include?(id) ? 2 : 1)], [id, BY_FILE[template(i)]]
  end
end

test "a template that needs no change has none" do
  CLEAN.each { |path, text| assert_equal [text, nil], [text, BY_FILE[path]] }
end

test "the template parser reads each of these, and none of what it refuses goes unsaid" do
  AS_IS.each { |text| assert_equal [text, nil], [text, refusal(text)] }
  REFUSED.each do |text|
    assert refusal(text), text
    found, _, unread = scan("app/views/a/b.html.erb" => text)
    next if unread.any? # what Ruby does not read either

    assert_equal [text, ["views.syntax"]], [text, found.map { |finding| finding.rule.id }.uniq]
  end
end

# What the template parser says of a template it does not read.
def refusal(text)
  Cybertrain::Template::Parser.parse(Cybertrain::Template::Lexer.tokenize(text, "a"), "a")
  nil
rescue Cybertrain::Template::SyntaxError => e
  e.message
end

test "each other file has its rules and no other" do
  FILES.each_key { |path| assert_equal [path, FILE_RULES[path]], [path, BY_FILE[path]] }
end

test "every rule of views, helpers and assets is found, but the one for routed pwa templates" do
  ids = PORT::Rules::ALL.values.select { |rule| %w[views helpers assets].include?(rule.area) }.map(&:id)
  assert_equal %w[views.pwa], ids - FOUND.map { |finding| finding.rule.id }
end

test "what an asset helper refuses when it renders" do
  {
    "stylesheet_link_tag \"a\", :app" => "views.stylesheet", "stylesheet_link_tag :all, media: \"all\"" => "views.stylesheet",
    "javascript_include_tag \"a\", :all" => "views.stylesheet",
    "stylesheet_link_tag \"a\", preload_links_header: true" => "views.helper_options",
    "javascript_include_tag \"a\", { preload_links_header: true }" => "views.helper_options",
    "javascript_include_tag \"a\", host: \"a%d.test\"" => "views.helper_options",
    "asset_path \"a\", host: \"a%d.test\"" => "views.helper_options",
    "image_url \"a\", host: \"a%d.test\"" => "views.helper_options",
    "path_to_image \"a\", host: \"a%d.\#{x}\"" => "views.helper_options",
    "stylesheet_link_tag \"a\", integrity: true" => "views.helper_options",
    "preload_link_tag \"a.js\", integrity: true" => "views.helper_options",
    "javascript_include_tag \"a\", \"Integrity\" => true" => "views.helper_options",
    "auto_discovery_link_tag :rss, \"/f\", hreflang: \"en\"" => "views.helper_options",
    "auto_discovery_link_tag :rss, \"/f\", { class: \"a\" }" => "views.helper_options",
    "auto_discovery_link_tag :xml, \"/f\"" => "views.helper_options"
  }.each do |call, rule|
    found, = scan("app/views/a/b.html.erb" => "<%= #{call} %>")
    assert_equal [call, [rule]], [call, found.map { |finding| finding.rule.id }]
  end
  # A file of that name is one in Rails too.
  found, = scan("app/views/a/b.html.erb" => "<%= javascript_include_tag :app %>", "app/assets/javascripts/app.js" => "")
  assert_equal [], found.map { |finding| finding.rule.id }
end

test "an asset's address that app/helpers asks for, unless a route may have the name" do
  calls = %w[image_path image_url asset_url audio_path path_to_image]
  calls.each do |name|
    helper = "module AHelper\n  def icon(x) = #{name}(x)\nend\n"
    found, = scan("app/helpers/a_helper.rb" => helper)
    assert_equal [name, ["helpers.template_helper"]], [name, found.map { |finding| finding.rule.id }]
  end
  drawn = { "app/helpers/a_helper.rb" => "module AHelper\n  def icon(x) = image_path(x) + asset_path(x)\nend\n" }
  ["resources :images", "get \"x\", as: :image", "get \"/image\" => \"a#b\""].each do |line|
    found, = scan(drawn.merge("config/routes.rb" => "Rails.application.routes.draw do\n  #{line}\nend\n"))
    assert_equal [line, []], [line, found.map { |finding| finding.rule.id }]
  end
  found, = scan(drawn.merge("app/views/a/b.html.erb" => "<%= image_path x, host: \"a%d\" %>",
                            "config/routes/a.rb" => "resource :image\n"))
  assert_equal [], found.map { |finding| finding.rule.id }
end

test "pwa templates that a route draws are to be moved" do
  routes = "Rails.application.routes.draw do\n  get \"manifest\" => \"rails/pwa#manifest\"\nend\n"
  found, = scan("config/routes.rb" => routes, "app/views/pwa/manifest.json.erb" => "{}")
  assert_equal %w[views.pwa], found.map { |finding| finding.rule.id }
end

test "a gem's directory with a controller of the application's own holds its views" do
  found, = scan("app/controllers/devise/sessions_controller.rb" => "", "app/views/devise/sessions/new.html.erb" => "x")
  assert_equal [], found
end

test "the columns come from schema.rb, structure.sql or the migrations; without any, no name is unknown" do
  view = { "app/views/a/b.html.erb" => "<%= @a.title %><%= @a.titel %>" }
  schemas = { "db/schema.rb" => "create_table(\"a\") { |t| t.string \"title\" }",
              "db/structure.sql" => "CREATE TABLE a (\n  \"title\" varchar\n);",
              "db/migrate/1_a.rb" => "create_table(:a) { |t| t.string :title }" }
  schemas.each do |path, text|
    found, = scan(view.merge(path => text))
    assert_equal [path, ["@a.titel"]], [path, found.map(&:text)]
  end
  assert_equal [], scan(view).first
end

test "a form builder is the name of its own block, and a record's column is no method of it" do
  schema = { "db/schema.rb" => "create_table(\"a\") { |t| t.string \"title\" }" }
  found, = scan(schema.merge("app/views/a/b.html.erb" => "<%= fields_for :x do |x| %><%= x.label :a %><%= x.nope %><% end %>" \
                                                         "<% @xs.each do |x| %><%= x.title %><% end %>",
                             "app/views/a/_c.html.erb" => "<%= form.title %><%= form.text_field :a %><%= form.nope %>"))
  assert_equal %w[form.nope x.nope], texts_of(found, "views.form_method").sort
  assert_equal 2, found.size
end

test "a Hash for an attribute that is no list of names" do
  { "tag.p(style: { color: \"red\" })" => 1, "link_to(\"x\", \"/\", style: { color: \"red\" })" => 1,
    "button_to(\"x\", \"/\", params: { a: 1 }, style: { a: 1 })" => 1, "button_to(\"x\", \"/\", params: { a: 1 })" => 0,
    "select_tag(:a, @b, html: { required: true })" => 1, "text_field_tag(:a, 1, { style: {} })" => 1,
    "tag.p(data: { a: 1 }, aria: { b: 2 }, class: { c: true })" => 0, "select_tag(:a, @b, class: { c: true })" => 0 }.each do |call, count|
    found, = scan("app/views/a/b.html.erb" => "<%= #{call} %>")
    assert_equal [call, ["views.helper_options"] * count], [call, found.map { |finding| finding.rule.id }]
  end
end

test "a block's tag is no builder of elements" do
  found, = scan("app/views/a/b.html.erb" => "<% @tags.each do |tag| %><%= tag.name(1, 2) %><% end %><%= tag.name(1, 2) %>")
  assert_equal %w[views.method_arguments views.helper_options], found.map { |finding| finding.rule.id }
end

test "a block that Rails uses and a helper here does not" do
  { "t(\"a\") { |text| text }" => "views.dropped_block", "translate(:a) { 1 }" => "views.dropped_block",
    "highlight(@a, \"b\") { |found| found }" => "views.helper_options" }.each do |call, rule|
    found, = scan("app/views/a/b.html.erb" => "<%= #{call} %>")
    assert_equal [call, [rule]], [call, found.map { |finding| finding.rule.id }]
  end
end

test "helpers that answer after the application's own" do
  { "to_sentence(@xs, last_word_connector: \" or \")" => 0, "to_sentence(@xs, conector: 1)" => 1, "escape_once(@a)" => 0,
    "dom_class(@a, :edit)" => 0, "dom_target(@a, :x)" => 0, "field_id(:a, :b, index: 1)" => 0, "field_name(:a)" => 1,
    "@xs.to_sentence(words_connector: \", \")" => 0 }.each do |call, count|
    found, = scan("app/views/a/b.html.erb" => "<%= #{call} %>")
    assert_equal [call, ["views.helper_options"] * count], [call, found.map { |finding| finding.rule.id }]
  end
end

test "a missing helper that is called by its bare name" do
  found, = scan("app/views/a/b.html.erb" => "<%= select_tag :zone, time_zone_options_for_select %>")
  assert_equal [["views.missing_helper", "time_zone_options_for_select"]], found.map { |finding| [finding.rule.id, finding.text] }
end

test "the line and the text of a finding are the template's own" do
  found, = scan("app/views/a/b.html.erb" => "<p>\n\n<% @x.y = [1,\n2] %>\n<%= x %>\n<%= link_to \"x\",\n  session[:a] %>")
  assert_equal [["views.syntax", 3, "@x.y = [1,"], ["views.request_objects", 7, "session"]],
               found.map { |finding| [finding.rule.id, finding.line, finding.text] }
end

test "a partial's local is not taken for Rails' name" do
  _, facts, = scan("app/views/a/show.html.erb" => "<%= render \"row\", notice: @x %>",
                   "app/views/a/_row.html.erb" => "<%= notice %>")
  assert_equal({ names_to_check: { bare: 1, readers: 0 } }, facts)
end

test "notice and alert are read from the flash" do
  found, facts, = scan("app/views/a/b.html.erb" => "<%= notice %><% if alert.present? %><%= flash.notice %><% end %>" \
                                                   "<%= flash.alert %><%= flash[:notice] %><%= flash.keep %>",
                       "db/schema.rb" => "create_table(\"a\") { |t| t.string \"title\" }")
  assert_equal [["views.unknown_reader", "flash.keep"]], found.map { |finding| [finding.rule.id, finding.text] }
  assert_equal 0, facts[:names_to_check][:bare]
end

test "the names of a request are read, and a method they do not have is reported" do
  found, facts, = scan("app/views/a/b.html.erb" => "<%= request.path %><%= request.format.html? %><%= controller_name %>" \
                                                   "<%= request.headers[\"X\"] %><%= controller.action_name %>" \
                                                   "<%= request.cookie_jar %><%= controller.helpers %><%= response.body %>" \
                                                   "<%= request.format.to_s %><%= request.format.symbol %><%= request.format.nil? %>" \
                                                   "<%= request.format.size %><%= request.format.to_s.upcase %>",
                       "app/views/a/_row.html.erb" => "<%= request.title %>",
                       "app/views/a/c.html.erb" => "<%= render \"row\", request: @request %>")
  assert_equal ["request.cookie_jar", "controller.helpers", "response.body", "request.format.size"], texts_of(found, "views.request_objects")
  assert_equal 1, facts[:names_to_check][:bare]
end

test "the names of a request in a mail, and in app/helpers" do
  found, = scan("app/mailers/a_mailer.rb" => "class AMailer < ApplicationMailer\nend\n",
                "app/views/a_mailer/b.html.erb" => "<%= request.host %><%= controller_name %>",
                "app/helpers/a_helper.rb" => "module AHelper\n  def here = request.path\n  def name = controller_name\nend\n")
  assert_equal %w[request controller_name], texts_of(found, "views.mail_url")
  assert_equal %w[request controller_name], texts_of(found, "helpers.request_objects")
end

test "the methods of a request's names are those they answer" do
  source = File.read("cybertrain/template/request_object.rb")
  { "request" => "RequestObject", "response" => "ResponseObject", "controller" => "ControllerObject" }.each do |name, type|
    arms = source[/class #{type} .*?\n    end\n/m].scan(/when ((?::\w+\??(?:, )?)+) then/).flat_map { |(names)| names.scan(/\w+\??/) }
    assert_equal [name, arms.sort], [name, TABLES::REQUEST_METHODS.fetch(name).sort]
  end
end

test "the options of the text and time helpers" do
  known = "<%= truncate @a, length: 5, separator: \" \", escape: false %><%= truncate @a, { omission: \"-\" } %>" \
          "<%= pluralize 2, \"ox\", plural: \"oxen\" %><%= pluralize 2, \"ox\", \"oxen\" %><%= time_tag @a, rel: \"x\" %>" \
          "<%= distance_of_time_in_words @a, include_seconds: true %><% content_for :a, \"x\", { flush: true } %>" \
          "<%= content_for :a %><% provide :a, \"x\" %><% x = capture do %>y<% end %><% concat x %><%= j x %>" \
          "<%= simple_format @a, class: \"x\" %><%= simple_format @a, {}, wrapper_tag: \"div\" %>" \
          "<%= simple_format @a, { id: 1 }, { sanitize: false } %><%= simple_format @a, {}, **@b %>"
  assert_equal [], scan("app/views/a/b.html.erb" => known).first.map(&:text)
  refused = ["truncate @a, size: 5", "truncate @a, { size: 5 }", "pluralize 2", "strip_tags @a, 1", "j", "provide :a, 1, 2",
             "distance_of_time_in_words 1, 2, 3", "simple_format @a, wrapper_tag: \"div\"", "simple_format @a, { sanitize: false }",
             "simple_format @a, {}, id: 1", "simple_format @a, {}, { id: 1 }", "content_for :a, \"x\", flash: true"]
  refused.each do |call|
    found, = scan("app/views/a/b.html.erb" => "<%= #{call} %>")
    assert_equal [call, ["views.helper_options"]], [call, found.map { |finding| finding.rule.id }]
  end
end

test "form_with, form_for and form_tag take Rails' options, and the two of a builder are reported" do
  known = ["form_with(model: @a, id: 1, html: { class: 1 }, namespace: :x) { |f| }", "form_with(model: [:b, @a], url: false)",
           "form_for(@a, as: :b, html: { multipart: true }, index: 1) { |f| }", "form_tag(\"/x\", method: :get, class: 1) { }",
           "form_tag({ action: :index }, { id: 1 })", "fields_for(:a, @a, index: 1) { |f| }", "fields(model: @a) { |f| }"]
  known.each { |call| assert_equal [call, []], [call, scan("app/views/a/b.html.erb" => "<%= #{call} %>").first.map(&:text)] }
  refused = ["form_with(model: @a, builder: B) { |f| }", "form_with(model: nil) { |f| }", "form_with(action: :index) { |f| }",
             "form_for(@a, { builder: B }) { |f| }", "form_with(url: \"/\", as: :a) { |f| }", "form_with(url: \"/\", remote: true) { |f| }",
             "form_for(@a, scope: :b) { |f| }", "form_for(:b, model: @a) { |f| }", "form_for(@a, local: false) { |f| }",
             "form_for(@a, class: \"c\") { |f| }", "form_for(@a, { id: \"i\" }) { |f| }"]
  refused.each do |call|
    found, = scan("app/views/a/b.html.erb" => "<%= #{call} %>")
    assert_equal [call, ["views.form_options"]], [call, found.map { |finding| finding.rule.id }.grep(/form/)]
  end
end

test "names whose types the views do not show are counted" do
  assert_equal %i[names_to_check], FACTS.keys
  assert_equal %i[bare readers], FACTS[:names_to_check].keys
end

test "a file that cannot be read is named, and the others are scanned" do
  assert_equal({}, UNREAD)
  found, _, unread = scan("app/views/a/bad.html.erb" => "<% if %>", "app/views/a/latin.html.erb" => "caf\xE9".b,
                          "app/views/a/good.html.erb" => "<%= cookies[:a] %>", "app/helpers/bad.rb" => "def (",
                          "config/locales/en.yml" => "en: [", "package.json" => "{")
  assert_equal %w[app/helpers/bad.rb app/views/a/bad.html.erb app/views/a/latin.html.erb config/locales/en.yml
                  package.json], unread.keys.sort
  assert_equal %w[views.request_objects], found.map { |finding| finding.rule.id }
end

test "package.json that is no object, or begins with a byte order mark" do
  ["[1]", "1", "null"].each do |text|
    assert_equal({ "package.json" => "not a JSON object" }, scan("package.json" => text).last)
  end
  found, _, unread = scan("package.json" => "\uFEFF{\"dependencies\": {\"vite\": \"1\"}}")
  assert_equal [["assets.bundler"], {}], [found.map { |finding| finding.rule.id }, unread]
end

test "literals that are not UTF-8" do
  found, _, unread = scan("config/routes.rb" => "x \"\\xff\"\n", "config/importmap.rb" => "pin \"\\xff\"\n",
                          "app/mailers/a_mailer.rb" => "class AMailer\n  layout \"\\xff/a\"\nend\n",
                          "app/models/a.rb" => "class A\n  enum :\"\\xff\", %i[\\xff]\nend\n",
                          "app/views/a/b.html.erb" => "<%= :\"\\xff\" %><%= render \"\\xff\" %>")
  # Prism 1.0 and later refuse such a Symbol, as Ruby does.
  assert_equal [], unread.values.grep_v(/invalid symbol\z/)
  assert_includes found.map { |finding| finding.rule.id }, "assets.importmap_pin"
end

test "a block's parameter is a form builder only when the call is named like a form" do
  places = %w[profile_form_with fields_for transform perform].map do |name|
    scan("app/views/a/b.html.erb" => "<%= @x.#{name} do |f| %><%= f.textarea :a %><% end %>\n")[0]
      .none? { |finding| finding.rule.id == "views.method_arguments" && finding.text.include?("textarea") }
  end
  assert_equal [true, true, false, false], places
end

test "a dictionary nested too deeply is named" do
  _, _, unread = scan("config/locales/en.yml" => "en: #{"[" * 20_000}#{"]" * 20_000}\n")
  # Newer versions of libyaml refuse the depth themselves.
  assert_equal ["config/locales/en.yml"], unread.keys
end

test "tags that only a method or a loop can hold are read, whatever Prism says" do
  found, _, unread = scan("app/views/layouts/a.html.erb" => "<head><%= csrf_meta_tags %></head>\n<%= yield %>\n" \
                                                            "<%= yield :b %>\n<% next if @a %>\n<% break %>\n" \
                                                            "<%= yield # c %>\n<%= @a.each { it } %>\n<%= cookies[:a] %>\n")
  assert_equal({}, unread)
  places = found.map { |finding| [finding.line, finding.rule.id] }.reject { |line, _| line == 7 }
  # The parser stops at the first tag it refuses.
  assert_equal [[4, "views.syntax"], [8, "views.request_objects"]], places.sort
end

test "the tags of a template: mark, code and line, in text outside ASCII too" do
  tags = []
  text = "\u00E9\n\u00E9 <%= a\n %>\u00E9<%# b %>\n<%- c -%>\n<% d"
  PORT::Erb.each_tag(text) { |*tag| tags << tag }
  assert_equal [["=", " a\n ", 1], ["#", " b ", 2], ["-", " c ", 3]], tags
  assert_equal text.count("\n"), PORT::Erb.to_ruby(text).count("\n")
end

# Sizes that took minutes when each place was counted from the start of the
# file; the bound is far above what they take.
test "large files take time in proportion" do
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  found, _, unread = scan("app/views/a/b.html.erb" => "\u00E9 <%= cookies[:a] %>\n" * 20_000,
                          "app/javascript/a.js" => "import a from \"lexxy\" // \u00E9\n" * 20_000,
                          "config/locales/en.yml" => "en:\n#{(1..20_000).map { |n| "  k#{n}: v\n" }.join}  k7: w\n")
  assert_equal({}, unread)
  assert_equal [["app/javascript/a.js", 20_000], ["app/views/a/b.html.erb", 20_000], ["config/locales/en.yml", 8]],
               found.group_by(&:path).map { |path, list| [path, list.last.line] }.sort
  assert Process.clock_gettime(Process::CLOCK_MONOTONIC) - started < 30
end

test "an application without views has no findings" do
  assert_equal [[], { names_to_check: { bare: 0, readers: 0 } }, {}], scan("app/models/article.rb" => MODEL)
end

test "the same application gives the same findings" do
  again, = scan(APP)
  assert_equal FOUND.map(&:to_a), again.map(&:to_a)
end

test "every rule names a file of this repository and fits a table" do
  FOUND.map(&:rule).uniq.each do |rule|
    assert File.file?(rule.doc), "#{rule.id}: #{rule.doc}"
    [rule.found, rule.write, rule.silent].compact.each do |text|
      assert text.length <= 160 && !text.include?("\n") && !text.end_with?("."), "#{rule.id}: #{text}"
    end
    assert rule.decide, "#{rule.id} has no options" if rule.kind == :unsupported && rule.size == :L
  end
end

# --- the tables against the framework's sources --------------------------

# The Turbo Streams' helpers and builder are held to these tables by the
# package cybertrain-hotwire, which has their sources.
SOURCE = %w[helpers render_helpers asset_helpers text_helpers form_tags form_helpers cache_helpers form_builder form_builder/calls form_builder/dates
            interpreter rare_values].to_h do |name|
  [name, File.read("cybertrain/template/#{name}.rb")]
end
HELPER_CALLS = SOURCE.values_at("helpers", "render_helpers", "asset_helpers", "text_helpers", "form_tags", "form_helpers", "cache_helpers")
                     .flat_map { |text| Ast.calls(Prism.parse(text).value) }

# The literal calls `check!("helper", ...)`: name => its arguments.
def checks(check)
  HELPER_CALLS.select { |call| call.name == check && call.arguments&.arguments&.first.is_a?(Prism::StringNode) }
              .map { |call| [Ast.literal(call.arguments.arguments.first), call.arguments.arguments] }
end

# An Array literal, or the constant or local that holds one.
def names_in(node)
  return node.elements.map { |element| Ast.literal(element) } if node.is_a?(Prism::ArrayNode)

  list = SOURCE.values_at("helpers", "text_helpers", "form_tags", "form_helpers", "form_builder").join[/^\s*#{node.slice[/\w+\z/]} = (%w\[.*?\]|\[.*?\])/m, 1]
  Prism.parse(list).value.statements.body.first.elements.map { |element| Ast.literal(element) }
end

test "the helpers' numbers of arguments are those they check" do
  checks(:helper_arity!).each do |name, (_, _, least, most)|
    # Two at most only where the first is a record.
    next if %w[render turbo_frame_tag].include?(name) || TABLES::AFTER_OWN.include?(name)

    limits = [least, most].map { |node| node.slice[/\d+\z/] || node.slice }
    # `block.nil? ? 1 : 0`: the table has the one without a block.
    limits[1] = most.slice[/\? (\d+) :/, 1] if most.is_a?(Prism::IfNode)
    assert_equal [name, *limits.map(&:to_i)], [name, *(TABLES::BUILT_IN[name] || TABLES::AFTER_OWN.fetch(name)).first(2)]
  end
end

test "the helpers' keywords are those they check" do
  checks(:helper_keywords!).each do |name, (_, _, known)|
    # simple_format's keywords are attributes but behind those.
    table = name == "simple_format" ? TABLES::FORMAT_OPTIONS : (TABLES::BUILT_IN[name] || TABLES::AFTER_OWN.fetch(name))[2]
    assert_equal [name, names_in(known).sort], [name, table.sort]
  end
end

test "the helpers' names are the generator's reserved ones" do
  reserved = Cybertrain::Gen::HelperScan::RESERVED_HELPER_NAMES
  assert_equal reserved.uniq.sort, (TABLES::BUILT_IN.keys + TABLES::RESERVED).sort
  assert_equal Cybertrain::Gen::HelperScan::MAX_OPTIONAL, PORT::ViewHelperScan::MAX_OPTIONAL
  assert_equal [], TABLES::MISSING.keys & reserved
end

test "the form builder's methods are those it answers" do
  body = SOURCE["form_builder"][/^    def call_method\(.*?^    end/m] +
         SOURCE["form_builder/calls"][/^      def builder_call__forms\(.*?^      end/m]
  answered = body.scan(/when (:\w+(?:, :\w+)*)/).flat_map { |(names)| names.scan(/\w+/) }
  assert_equal answered.uniq.sort, TABLES::FORM.keys.sort
end

test "what the block of a label or of a collection's boxes gets answers a few methods" do
  found, = scan("app/views/a/b.html.erb" => "<%= form_with model: @a do |f| %><%= f.collection_check_boxes :ids, @all, :id, :name do |b| %>" \
                                            "<%= b.label(class: \"x\") { b.check_box(class: \"y\") } %><%= b.text %><%= b.object.title %><%= b.radio_button %>" \
                                            "<% end %><%= f.label(:x) { |l| l.translation } %><%= f.label(:x) { |l| l.text } %><% end %>")
  assert_equal %w[b.radio_button l.text], texts_of(found, "views.form_method")
  calls = SOURCE["form_builder/calls"]
  answered = %w[choice_call__forms label_call__forms].flat_map do |name|
    calls[/^      def #{name}\(.*?^      end/m].scan(/when (:\w+(?:, :\w+)*)/).flat_map { |(names)| names.scan(/\w+/) }
  end
  assert_equal answered.uniq.sort, TABLES::FORM_PARTS.values.flatten.uniq.sort
end

test "a field of f.fields is one of a form builder" do
  found, = scan("app/views/a/b.html.erb" => "<%= form_with model: @a do |f| %><%= f.fields :b do |g| %><%= g.weekday_select :c %><% end %><% end %>" \
                                            "<%= fields :b do |h| %><%= h.weekday_select :c %><% end %>")
  assert_equal ["g.weekday_select :c", "h.weekday_select :c"], texts_of(found, "views.form_method")
end

test "the options a field refuses are those that raise" do
  listed = ->(file, name) { SOURCE[file][/^    #{name} = %w\[(.*?)\]/m, 1].split }
  assert_equal listed.call("form_builder", "REFUSED_KEYS"), TABLES::FIELD_REFUSED
  assert_equal listed.call("form_builder/dates", "DATE_REFUSED_KEYS"), TABLES::DATE_REFUSED
end

test "the options of render partial: are those it takes" do
  assert_equal SOURCE["render_helpers"][/RENDER_OPTIONS = %w\[(.*?)\]/m, 1].split.sort, TABLES::RENDER_OPTIONS.sort
end

test "the values' methods are those the interpreter answers" do
  arms = SOURCE.values_at("interpreter", "rare_values").join.scan(/when ((?::[a-z_]+[?]?(?:,\s*)?)+)/).flat_map { |(names)| names.scan(/[a-z_]+\??/) }
  assert_equal [], TABLES::VALUES - arms
  assert_equal [], TABLES::CORE & arms
  # An Array answers find_each here, but in a Rails view it is a query.
  assert_equal %w[find_each], TABLES::QUERIES & arms
end

test "the helpers that need a request are those that ask for one" do
  bound = SOURCE.values_at("helpers", "asset_helpers", "text_helpers", "form_tags", "form_helpers").join.scan(/request_bound!\("(.*?)"\)/).flatten & TABLES::BUILT_IN.keys
  assert_equal bound.sort, TABLES::REQUEST_BOUND.sort
end

test "what records, files, rich texts and pages answer is what a template can read of them" do
  sources = %w[storage/attachment storage/variant rich_text].map { |name| File.read("cybertrain/#{name}.rb") }
  arms = [*sources, SOURCE["interpreter"], SOURCE["helpers"]].join.scan(/when :([a-z_]+\??) then/).flatten
  assert_equal %w[created_at updated_at], TABLES::RECORDS - arms
end

Cybertrain::Test.run!
