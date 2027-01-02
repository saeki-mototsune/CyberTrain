require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/context"
require "cybertrain/template"
require "cybertrain/controller"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# has_rich_text (docs/design.md D168) on the checked-in gen/models file of
# test/fixtures/gen_rich_text: an Essay has a content and a summary,
# kept in Rails' action_text_rich_texts table, sanitized when shown.
# cybertrain-test: bundle fixtures_b -- other tests define classes of the same names (D143)
require_relative "fixtures/gen_rich_text/db/schema"
require_relative "fixtures/gen_rich_text/gen/models/essay"
require_relative "fixtures/gen_rich_text/app/models/essay"

RICH_FIXTURE = "test/fixtures/gen_rich_text"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# A record whose text is markup of its own, which no one vouched for.
class LoudRecord < Cybertrain::Model
  def self.table_name = "essays"
  def self.column_names = ["id"]
  def model_name = "LoudRecord"
  def to_s = "<b>loud</b>"
end

class RichTextController < Cybertrain::Controller
  def show(value)
    render html: value
  end
end

def sent_html(value)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/", {}, "", "127.0.0.1"))
  RichTextController.new(ctx).process(:show) { |c| c.show(value) }
  ctx.response.body
end

def rows_of(essay)
  Cybertrain::DB.with do |c|
    c.execute("SELECT name, body FROM action_text_rich_texts WHERE record_type = ? AND record_id = ? ORDER BY name",
              Cybertrain::Cast.binds("Essay", essay.id))
  end
end

def render_with(essay, src)
  env = {}
  env["__template_dir"] = "d"
  env["essay"] = essay
  template = Cybertrain::Template::Template.parse(src, "d/page")
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

test "the checked-in gen/models file matches the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(RICH_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{RICH_FIXTURE}/#{path}"), source }
  # No model for Rails' own table.
  assert_equal 1, outputs.size
end

test "a record without a body answers an empty one" do
  essay = Essay.create!(title: "a")
  assert essay.content.blank?
  assert essay.content.empty?
  assert_equal "", essay.content.to_s
  assert_equal "", essay.content.body
  assert_equal 0, rows_of(essay).size
end

test "new with the attribute writes the row after the record's" do
  essay = Essay.new(title: "b", content: "<div>Hello <strong>world</strong></div>")
  assert essay.save
  rows = rows_of(essay)
  assert_equal 1, rows.size
  assert_equal "content", rows[0]["name"]
  assert_equal "<div>Hello <strong>world</strong></div>", rows[0]["body"]
  again = Essay.find(essay.id)
  assert_equal "<div>Hello <strong>world</strong></div>", again.content.body
  assert again.content.present?
end

test "update replaces the body in its row; a save without a change writes nothing" do
  essay = Essay.create!(title: "c", content: "<div>one</div>")
  assert essay.update(content: "<div>two</div>")
  assert_equal 1, rows_of(essay).size
  assert_equal "<div>two</div>", Essay.find(essay.id).content.body
  essay.content = "<div>three</div>"
  essay.save
  assert_equal "<div>three</div>", rows_of(essay)[0]["body"]
  same = Essay.find(essay.id)
  same.content
  same.save
  assert_equal "<div>three</div>", rows_of(essay)[0]["body"]
end

test "an invalid record writes no body" do
  before = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM action_text_rich_texts") }[0]["n"].to_i
  essay = Essay.new(title: "", content: "<div>x</div>")
  refute essay.save
  after = Cybertrain::DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM action_text_rich_texts") }[0]["n"].to_i
  assert_equal before, after
  assert_equal "<div>x</div>", essay.content.body
end

test "two rich texts of one record are two rows; destroy deletes them" do
  essay = Essay.create!(title: "d", content: "<div>c</div>", summary: "<div>s</div>")
  rows = rows_of(essay)
  assert_equal ["content", "summary"], rows.map { |r| r["name"].to_s }
  essay.destroy
  assert_equal 0, rows_of(essay).size
end

test "to_s sanitizes into Rails' trix-content layout; to_plain_text drops markup" do
  essay = Essay.create!(title: "e", content: "<div>Fish &amp; <em>chips</em><script>alert(1)</script>" \
                                                 "<a href=\"javascript:x()\" onclick=\"y()\">link</a></div>" \
                                                 "<figure><figcaption>cap</figcaption></figure><ul><li>one</li><li>two</li></ul>")
  html = essay.content.to_s
  assert html.start_with?("<div class=\"trix-content\">\n  <div>Fish &amp; <em>chips</em><a>link</a></div>")
  assert_includes html, "<figure><figcaption>cap</figcaption></figure>"
  refute html.include?("script")
  refute html.include?("onclick")
  assert html.end_with?("\n</div>\n")
  assert_equal "Fish & chipslink\ncap\none\ntwo", essay.content.to_plain_text
  blank = Essay.create!(title: "f", content: "<div><br></div>")
  assert blank.content.blank?
  refute blank.content.empty?
end

test "a template prints the sanitized HTML and reads to_plain_text" do
  essay = Essay.create!(title: "g", content: "<div>Hi <b>there</b><img src=x onerror=alert(1)></div>")
  out = render_with(essay, "<%= essay.content %>")
  assert_equal "<div class=\"trix-content\">\n  <div>Hi <b>there</b><img src=\"x\"></div>\n</div>\n", out
  assert_equal "Hi there", render_with(essay, "<%= essay.content.to_plain_text %>")
  assert_equal "yes", render_with(essay, "<% if essay.content.present? %>yes<% end %>")
end

test "render html: sends the sanitized HTML of a rich text, and escapes another record's text" do
  essay = Essay.create!(title: "h", content: "<div>Hi <b>there</b><script>alert(1)</script></div>")
  shown = "<div class=\"trix-content\">\n  <div>Hi <b>there</b></div>\n</div>\n"
  assert_equal shown, sent_html(essay.content)
  assert_equal shown, Cybertrain::Html.out(essay.content)
  assert_equal "&lt;b&gt;loud&lt;/b&gt;", sent_html(LoudRecord.new)
  assert_equal "&lt;b&gt;loud&lt;/b&gt;", Cybertrain::Html.out(LoudRecord.new)
end

test "f.rich_text_area: the hidden input with the stored HTML and the trix-editor" do
  essay = Essay.create!(title: "h", content: "<div>a \"q\"</div>")
  html = Cybertrain::FormBuilder.new(essay).call_method(:rich_text_area, [:content], {}).to_s
  assert_equal "<input type=\"hidden\" name=\"essay[content]\" id=\"essay_content_trix_input_essay_#{essay.id}\" " \
               "value=\"&lt;div&gt;a &quot;q&quot;&lt;/div&gt;\">" \
               "<trix-editor id=\"essay_content\" input=\"essay_content_trix_input_essay_#{essay.id}\" " \
               "class=\"trix-content\"></trix-editor>", html
  fresh = Cybertrain::FormBuilder.new(Essay.new).call_method(:rich_textarea, [:summary], {}).to_s
  assert_includes fresh, "value=\"\""
  # The attributes are the editor's: a class takes the place of Trix' own.
  html = Cybertrain::FormBuilder.new(essay).call_method(:rich_textarea, [:content],
                                                        { "class" => "big", "value" => "<b>", "placeholder" => "Say", "form" => "g" }).to_s
  assert_equal "<input type=\"hidden\" name=\"essay[content]\" id=\"essay_content_trix_input_essay_#{essay.id}\" " \
               "value=\"&lt;b&gt;\" form=\"g\"><trix-editor id=\"essay_content\" " \
               "input=\"essay_content_trix_input_essay_#{essay.id}\" class=\"big\" placeholder=\"Say\"></trix-editor>", html
  essay.errors.add(:content, "is empty")
  html = Cybertrain::FormBuilder.new(essay).call_method(:rich_textarea, [:content], {}).to_s
  assert_equal true, html.start_with?("<div class=\"field_with_errors\"><input type=\"hidden\"")
  assert_equal true, html.end_with?("</trix-editor></div>")
end

test "has_rich_text is refused on a taken name and with options" do
  info = Cybertrain::Gen::ModelScan.scan_source("app/models/essay.rb",
                                                "class Essay < ApplicationRecord\n  has_rich_text :title\nend\n")
  message = assert_raises("Cybertrain::Gen::ModelScan::Error") do
    Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, [info])
  end
  assert_includes message, "has_rich_text :title: title is already a column"
  bad = assert_raises("Cybertrain::Gen::ModelScan::Error") do
    Cybertrain::Gen::ModelScan.scan_source("app/models/essay.rb",
                                           "class Essay < ApplicationRecord\n  has_rich_text :body, encrypted: true\nend\n")
  end
  assert_includes bad, "takes a name as a Symbol and no option"
end

Cybertrain::Test.run!
