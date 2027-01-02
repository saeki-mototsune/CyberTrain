require_relative "support/check_app"

# form-field-dropped, form-missing-scope, form-unknown-field,
# params-unassignable, params-name-on-value and, with --enable,
# params-never-sent: each on copies of examples/blog (support/check_app.rb).

FORM = "app/views/articles/_form.html.erb"
CONTROLLER = "app/controllers/articles_controller.rb"
LIST = "params.expect(article: [:title, :body])"
FIELD = "    <%= f.text_area :body %>\n"

# The blog with this written after the form's body field, and the list, if
# any, instead of the controller's.
def form(line, list = nil, files = {})
  files = { CONTROLLER => [LIST, list] }.merge(files) if list
  CheckApp.of("blog", { FORM => [FIELD, "#{FIELD}#{line}\n"] }.merge(files))
end

def list(text, files = {}) = CheckApp.of("blog", { CONTROLLER => [LIST, text] }.merge(files))

def assert_silent(app) = assert_equal([], app.findings)

BOTH = "articles#create and articles#update"

# --- form-field-dropped -----------------------------------------------------------------

test "a field the action's list does not have" do
  app = form("<%= f.text_field :cover_filename %>")
  assert_equal ["#{FORM}:22 warning form-field-dropped: this field sends article[cover_filename] to #{BOTH}, and " \
                "nothing there reads it"], app.findings
  fix = app.report.findings.first.fixes.first
  assert_equal "add :cover_filename to the list at #{CONTROLLER}:112", fix.description
  app.change(CONTROLLER, [LIST, "params.require(:article).permit(:title, :body, :cover_filename)"])
  assert_silent app
end

test "form_for is read as form_with is, and a form whose names or address are not known is not" do
  head = File.read("examples/blog/#{FORM}")[/form_with\(model: article.*?\) do/]
  field = "<%= f.text_field :cover_filename %>"
  message = "this field sends article[cover_filename] to #{BOTH}, and nothing there reads it"
  { "form_for(article) do" => [message], "form_for(article, as: :article, html: { id: \"x\" }) do" => [message],
    "form_for(article, index: 1) do" => [], "form_with(model: article, html: { method: :get }) do" => [],
    "form_with(model: article, html: params) do" => [], "form_with(model: article, url: false) do" => [] }.each do |opening, found|
    app = CheckApp.of("blog", FORM => ->(text) { text.sub(head, opening).sub(FIELD, "#{FIELD}#{field}\n") })
    assert_equal [opening, found], [opening, app.report.findings.map(&:message)]
  end
end

test "a number field's tag is a field of the form" do
  app = CheckApp.of("blog", "app/views/articles/index.html.erb" => ["<%= f.label :from", "<%= number_field_tag :size %><%= f.label :from"])
  assert_equal ["this field sends size to articles#index, and nothing there reads it"], app.report.findings.map(&:message)
end

test "a field of the first level, of a tag helper and of a search form" do
  app = CheckApp.of("blog", "app/views/passwords/new.html.erb" => ["f.email_field :email_address", "f.email_field :email_adress"],
                            "app/views/articles/index.html.erb" => ["<%= f.label :from", "<%= text_field_tag :author %><%= f.label :from"])
  assert_equal ["this field sends author to articles#index, and nothing there reads it",
                "this field sends email_adress to passwords#create, and nothing there reads it"], app.report.findings.map(&:message)
  app.report.findings.select { |found| found.did_you_mean.any? }.each do |found|
    assert_equal ["email_address"], found.did_you_mean
  end
end

test "a field of a level, which the action reads outside it" do
  app = CheckApp.of("blog", "app/views/passwords/new.html.erb" => ["form_with(", "form_with(scope: :user, "])
  assert_equal ["this field sends user[email_address] to passwords#create, which reads email_address by itself"],
               app.report.findings.map(&:message)
  assert_silent app.change("app/controllers/passwords_controller.rb",
                           ["User.normalize_email_address(params[:email_address]", "User.normalize_email_address(params.dig(:user, :email_address)"])
end

test "a form sent to a route of every verb, of parts that may be missing, or behind another" do
  page = "app/views/articles/index.html.erb"
  sent = lambda do |form, routes|
    CheckApp.of("blog", page => ->(text) { "#{text}\n<%= form_with url: #{form} do |f| %><%= f.text_field :author %>" \
                                           "<%= f.text_field :kind %><% end %>\n" },
                        "config/routes.rb" => ->(text) { text.sub(/^end\s*\z/, "#{routes}\nend\n") },
                        "app/controllers/finds_controller.rb" => <<~RUBY).report.findings.map(&:message)
                          class FindsController < ApplicationController
                            def any = render(plain: params[:author].to_s)
                            def other = render(plain: params[:kind].to_s + params[:author].to_s)
                            def strict = render(plain: params.require(:find).permit(:name).to_h.size.to_s)
                          end
                        RUBY
  end
  assert_equal ["this field sends kind to finds#any, and nothing there reads it"],
               sent.call("find_path", 'match "/find(/:page)", to: "finds#any", via: :all, as: :find')
  # A segment's parameter is read by the route.
  assert_equal [], sent.call('find_path("a")', 'post "/find/@:kind", to: "finds#any", as: :find')
  assert_equal [], sent.call("find_path", 'post "/find", to: "finds#other", as: :find' "\n" 'match "/find", to: "finds#strict", via: :all, as: :rest')
  # Which one answers is the request's to say.
  assert_equal [], sent.call("find_path", 'constraints(subdomain: "a") { post "/find", to: "finds#other", as: :find }' "\n" \
                                          'match "/find", to: "finds#any", via: :all, as: :rest')
end

test "a list's field and a value's, each permitted as the other" do
  app = form("<%= f.select :body, [\"a\"], multiple: true %><%= f.text_field :title %>",
             "params.require(:article).permit(:body, title: [])")
  assert_equal ["this field sends article[title] to #{BOTH} as one value, and it is permitted as a list: it is dropped",
                "this field sends article[body][] to #{BOTH} as a list, and it is permitted as one value: it is dropped",
                "this field sends article[title] to #{BOTH} as one value, and it is permitted as a list: it is dropped"],
               app.report.findings.map(&:message)
  assert_equal "write body: [] in the list at #{CONTROLLER}:112", app.report.findings[1].fixes.first.description
end

test "nested attributes, and those the list leaves out" do
  nested = "<%= f.fields_for :comments do |c| %><%= c.text_field :commenter %><%= c.text_area :body %><% end %>"
  model = { "app/models/article.rb" => ["  has_many :comments, dependent: :destroy\n",
                                        "  has_many :comments, dependent: :destroy\n  accepts_nested_attributes_for :comments\n"] }
  assert_silent form(nested, "params.require(:article).permit(:title, :body, comments_attributes: [:id, :commenter, :body])", model)
  assert_silent form(nested, "params.expect(article: [:title, :body, comments_attributes: [:commenter, :body]])", model)
  app = form(nested, "params.require(:article).permit(:title, :body, comments_attributes: [:id, :body])", model)
  assert_equal ["this field sends article[comments_attributes][commenter] to #{BOTH}, and nothing there reads it"],
               app.report.findings.map(&:message)
end

test "fields the action reads in another way" do
  name = "<%= f.check_box :cover_byte_size %>"
  [
    "params.require(:article).permit(:title, :body, :cover_byte_size)",
    "params.require(:article).permit(*FIELDS)",
    "params.require(:article).permit(Article.column_names)",
    "params.expect(article: [:title, :body, :cover_byte_size])",
    "Cleaner.clean(params.require(:article))",
    "clean(params)",
    "raw = params.require(:article)\n    raw[:cover_byte_size]\n    raw.permit(:title, :body)",
    "params.nested(:article).list(:cover_byte_size)\n    #{LIST}",
    "Article.new(params.require(:article).permit(:title)) if params[:x]\n    request.body\n    #{LIST}",
    "%w[cover_byte_size].each { |key| params.require(:article)[key] }\n    #{LIST}",
    "params[:article][:cover_byte_size]\n    #{LIST}",
    "params.dig(:article, :cover_byte_size)\n    #{LIST}",
    "params.fetch(:article, {}).fetch(:cover_byte_size, 0)\n    #{LIST}",
    "params[:article].delete(:cover_byte_size)\n    #{LIST}",
    "params[:article].slice(:cover_byte_size)\n    #{LIST}",
    "params[:article].each { |key, _| logger.info(key) }\n    #{LIST}",
    "params.fetch(:article) { {} }.permit(:cover_byte_size)\n    #{LIST}",
    "params.delete(:article).permit(:cover_byte_size)\n    #{LIST}",
    "given = params[:article]\n    clean(given)\n    #{LIST}",
    "params.to_unsafe_h\n    #{LIST}",
    "params.dig(:article, key)\n    #{LIST}",
    "params.expect(:id, article: [:title, :body, :cover_byte_size]).last",
    "params.expect(article: [[:title, :body, :cover_byte_size]])",
    "params.permit(article: {})\n    #{LIST}",
    "params.expect(article: {})",
    "params.require(:article).permit([:title, :body, :cover_byte_size])"
  ].each { |text| assert_equal [text, []], [text, form(name, text).findings] }
end

test "a field the action's list does not have, however the level is read" do
  [
    "params[:article].permit(:title, :body)",
    "params.fetch(:article, {}).permit(:title, :body)",
    "params.required(:article).permit([:title, :body])",
    "params[:article] && params[:article][:title]\n    #{LIST}",
    "logger.info(params.dig(:article, :title).to_s) if params[:article].present?\n    #{LIST}",
    "params.expect(:id, article: [:title, :body]).last",
    "params.expect(article: [[:title, :body]])"
  ].each do |text|
    found = form("<%= f.text_field :cover_filename %>", text).report.findings
    assert_equal [text, ["this field sends article[cover_filename] to #{BOTH}, and nothing there reads it"]], [text, found.map(&:message)]
  end
end

test "one name permitted without its Array, and a level with whatever is in it" do
  assert_equal ["this field sends article[body] to #{BOTH}, and nothing there reads it",
                "this field sends article[title] to #{BOTH}, and nothing there reads it"],
               form("<%= f.text_field :cover_key %>", "params.expect(article: :cover_key)").report.findings.map(&:message).sort
  settings = "<%= f.fields_for :settings do |c| %><%= c.text_field :theme %><% end %>"
  model = { "app/models/article.rb" => ["  validates :title, presence: true\n", "  validates :title, presence: true\n  attr_accessor :settings\n"] }
  assert_silent form(settings, "params.require(:article).permit(:title, :body, settings: {})", model)
end

test "read by a callback, a parent, a concern or a method of theirs" do
  name = "<%= f.check_box :cover_byte_size %>"
  read = "params.nested(:article)[:cover_byte_size]"
  assert_silent form(name, nil, CONTROLLER => ["  # GET /articles/1/cover", "  before_action { #{read} }\n  # GET /articles/1/cover"])
  assert_silent form(name, nil, CONTROLLER => ["  # GET /articles/1/cover", "  before_action :size, only: [:create]\n  # GET /articles/1/cover"],
                                "app/controllers/application_controller.rb" => ["  private\n",
                                                                                "  private\n\n  def size = #{read}\n"])
  ["before_action -> { #{read} }, only: :create", "around_action :admin?, :size, only: \"create\"",
   "before_action :admin?, if: -> { #{read} }", "after_action :admin?, unless: [:desktop?, :size]", "prepend_before_action :size",
   "with_options if: :size do |on|\n    on.before_action :admin?\n  end",
   "def self.sized(**options) = before_action(:size, **options)\n  sized only: :create"].each do |line|
    app = form(name, nil, CONTROLLER => ["  # GET /articles/1/cover", "  #{line}\n  # GET /articles/1/cover"],
                          "app/controllers/application_controller.rb" => ["  private\n", "  private\n\n  def size = #{read}\n"])
    assert_equal [line, []], [line, app.findings]
  end
  app = form(name, nil, CONTROLLER => ["  # GET /articles/1/cover", "  before_action :size, only: [:index]\n  # GET /articles/1/cover"],
                        "app/controllers/application_controller.rb" => ["  private\n", "  private\n\n  def size = #{read}\n"])
  assert_equal ["form-field-dropped"], app.report.findings.map(&:rule)
end

test "fields that no one means to send, or that something else may read" do
  assert_silent form("<%= f.text_field :cover_filename, disabled: true %><%= f.text_field :cover_key, readonly: true %>" \
                     "<%= f.hidden_field :cover_checksum, data: { sum: true } %><%= hidden_field_tag :commit, 1 %>")
  assert_silent form("<%= hidden_field_tag :tab, 1 %>", nil, "app/views/articles/new.html.erb" => ->(text) { "#{text}<%= params[:tab] %>" })
  assert_silent form("<%= hidden_field_tag :tab, 1 %>", nil, "app/helpers/tabs_helper.rb" => "module TabsHelper\n  def tab = params[:tab]\nend\n")
  assert_silent form("<%= f.text_field :cover_filename %>", nil, FORM => ["form_with(model: article", "form_with(model: article, url: request_path"])
end

# --- form-unknown-field ------------------------------------------------------------------

test "a field for an attribute the model does not have" do
  app = CheckApp.of("blog", FORM => ["f.text_field :title", "f.text_field :titel"])
  assert_equal ["#{FORM}:16 warning form-unknown-field: Article has no attribute \"titel\": the field is always empty, " \
                "and nothing reads it"], app.findings
  assert_silent app.repair
  assert app.text(FORM).include?("f.text_field :title")
  given = form("<%= f.text_field :total, value: 3 %>").report.findings.map(&:message)
  assert_equal ["Article has no attribute \"total\": nothing reads it"], given
end

test "an attribute of its own, a method, a file, and one the controller reads" do
  model = { "app/models/article.rb" => ["  validates :title, presence: true\n", <<-RUBY] }
  validates :title, presence: true
  attribute :remember, :boolean, default: false
  attr_accessor :tag_list
  def headline = title.to_s.upcase
  has_one_attached :sheet
  RUBY
  assert_silent form("<%= f.check_box :remember %>", "params.require(:article).permit(:title, :body, :remember)", model)
  assert_silent form("<%= f.file_field :sheet %>", "params.require(:article).permit(:title, :body, :sheet)", model)
  assert_silent form("<%= f.text_field :tags %>", "@tags = params.require(:article)[:tags]\n    #{LIST}")
  assert_silent form("<%= f.text_field :tags %>", "@tags = params.require(:article).permit(:tags)[\"tags\"]\n    #{LIST}")
end

test "a field's own name and its options in Hashes" do
  sent = ->(line) { form(line).report.findings.map { |found| found.message[/sends (\S+)/, 1] } }
  { "<%= f.text_field :body, name: \"article[cover_filename]\" %>" => "article[cover_filename]",
    "<%= f.text_field :body, { name: \"extra\" } %>" => "extra", "<%= f.textarea :cover_filename, rows: 3 %>" => "article[cover_filename]",
    "<%= f.checkbox :cover_filename, {}, \"a\", \"b\" %>" => "article[cover_filename]",
    "<%= f.select :cover_filename, [\"a\"], {}, { multiple: true } %>" => "article[cover_filename][]",
    "<%= f.fields :extra do |g| %><%= g.text_field :a %><% end %>" => "article[extra][a]",
    "<%= f.button :cover_filename, value: \"1\" %>" => "article[cover_filename]", "<%= f.submit \"Go\", name: \"extra\" %>" => "extra",
    "<%= f.collection_checkboxes(:cover_filename, [], :id, :name) { |b| b.check_box } %>" => "article[cover_filename][]" }.each do |line, name|
    assert_equal [line, [name]], [line, sent.call(line)]
  end
  ["<%= f.text_field :title, name: \"article[body]\" %>", "<%= f.button \"Go\" %>", "<%= f.text_field :title, index: 1 %>",
   "<%= f.label :title do |label| %><%= label.translation %><% end %>"].each do |line|
    assert_equal [line, []], [line, sent.call(line)]
  end
end

# --- form-missing-scope --------------------------------------------------------------------

test "a form without the level the action requires" do
  app = CheckApp.of("blog", "app/views/comments/_form.html.erb" => ["model: [@article, comment]", "model: [@article, comment], scope: :note"])
  assert_equal ["app/views/comments/_form.html.erb:2 warning form-missing-scope: comments#create requires comment " \
                "(app/controllers/comments_controller.rb:57), and this form sends note[...] alone: it is answered 400"], app.findings
  assert_silent app.repair

  app = CheckApp.of("blog", "app/views/comments/_form.html.erb" => ["form_with(model: [@article, comment])",
                                                                    "form_with(url: article_comments_path(@article))"])
  assert_equal ["comments#create requires comment (app/controllers/comments_controller.rb:57), and this form sends " \
                "no comment[...]: it is answered 400"], app.report.findings.map(&:message)
end

test "a required name that is one value is no level the form lacks" do
  controller = "app/controllers/passwords_controller.rb"
  read = "User.normalize_email_address(params[:email_address]"
  ["params.require(:email_address)", "params.expect(:email_address)", "params.required(:email_address).to_s",
   "params.require([:email_address]).first"].each do |text|
    app = CheckApp.of("blog", controller => [read, "User.normalize_email_address(#{text}"])
    assert_equal [text, []], [text, app.findings]
  end
end

test "a level sent as one value: only expect answers it 400" do
  level = "params.require(:comment).permit(:commenter, :body)"
  form = { "app/views/comments/_form.html.erb" => "<%= form_with(url: article_comments_path(@article)) do |f| %><%= f.text_field :comment %><% end %>\n" }
  { level => 500, "params.expect(comment: [:commenter, :body])" => 400 }.each do |text, status|
    app = CheckApp.of("blog", form)
    app.change("app/controllers/comments_controller.rb", ->(old) { old.sub(/^  def comment_params\n.*?^  end/m) { "  def comment_params\n    #{text}\n  end" } })
    assert_equal ["comments#create requires comment (app/controllers/comments_controller.rb:57), and this form sends " \
                  "no comment[...]: it is answered #{status}"], app.report.findings.select { |found| found.rule == "form-missing-scope" }.map(&:message)
  end
end

test "a level that is not required, or sent by what is not read" do
  comment = "params.require(:comment).permit(:commenter, :body)"
  plain = { "app/views/comments/_form.html.erb" => ["form_with(model: [@article, comment])",
                                                    "form_with(url: article_comments_path(@article))"] }
  controller = "app/controllers/comments_controller.rb"
  app = CheckApp.of("blog", plain)
  assert_equal 1, app.findings.size
  [
    "params[:commenter] && params[:body] ? {} : #{comment}",
    "return {} if params[:commenter] || params[:body]\n    #{comment}",
    "#{comment}\n  rescue Cybertrain::Params::ParameterMissing\n    { \"commenter\" => params[:commenter], \"body\" => params[:body] }"
  ].each { |text| assert_equal [text, []], [text, app.change(controller, ->(old) { old.sub(/^  def comment_params\n.*?^  end/m) { "  def comment_params\n    #{text}\n  end" } }).findings] }
  # The fields are a partial's, which is given the builder.
  assert_silent CheckApp.of("blog", "app/views/comments/_form.html.erb" => <<~ERB, "app/views/comments/_fields.html.erb" => "<%= f.text_field :body %>\n")
    <%# locals: (comment:) %>
    <%= form_with(url: article_comments_path(@article)) do |f| %>
      <%= f.fields_for :comment do |inner| %><%= render "comments/fields", f: inner %><% end %>
    <% end %>
  ERB
end

# --- params-unassignable --------------------------------------------------------------------

def on_unassignable(app) = app.report.findings.select { |found| found.rule == "params-unassignable" }

test "a permitted name the record has no attribute for" do
  app = list("params.require(:article).permit(:titel, :body)", FORM => ["    <%= f.text_field :title %>\n", ""])
  assert_equal ["#{CONTROLLER}:112 warning params-unassignable: Article has no attribute \"titel\": it raises when " \
                "a request sends it"], app.findings
  assert_silent app.repair
  assert app.text(CONTROLLER).include?("permit(:title, :body)")

  ["params[:article].permit(:titel, :body)", "params.fetch(:article, {}).permit([:titel, :body])",
   "params.expect(article: :titel)"].each do |text|
    found = on_unassignable(list(text, FORM => ["    <%= f.text_field :title %>\n", ""]))
    assert_equal [text, ["Article has no attribute \"titel\": it raises when a request sends it"]], [text, found.map(&:message)]
  end

  app = list("params.expect(article: [:title, :body, :nickname, comments_attributes: [:body]])")
  assert_equal ["Article has no attribute \"nickname\": it raises when a request sends it",
                "Article has no attribute \"comments_attributes\": it raises when a request sends it"],
               app.report.findings.map(&:message)
  assert_equal "declare accepts_nested_attributes_for :comments in Article", app.report.findings.last.fixes.first.description
end

test "a permitted name that is taken out, or that a setter of the model's takes" do
  [
    "params.require(:article).permit(:title, :body, :nickname).except(\"nickname\")",
    "given = params.require(:article).permit(:title, :body, :nickname)\n    given.delete(\"nickname\")\n    given",
    "params.require(:article).permit(:title, :body, :cover_key)",
    "params.require(:article).permit(:title, :body, :nickname).reject { |key, _| key == \"nickname\" }"
  ].each { |text| assert_equal [text, []], [text, list(text).findings] }
  own = { "app/models/article.rb" => ["  validates :title, presence: true\n",
                                      "  validates :title, presence: true\n  def assign_attributes(given)\n    super\n  end\n"] }
  assert_silent list("params.require(:article).permit(:title, :body, :nickname)", own)
end

# --- params-name-on-value -------------------------------------------------------------------

def on_values(app) = app.report.findings.select { |found| found.rule == "params-name-on-value" }

test "a name asked of the value that expect answers (D266)" do
  pin = "User.find_by(email_address: params.expect(:pin)[\"pin\"])\n    #{LIST}"
  app = list(pin)
  assert_equal ["#{CONTROLLER}:112 error params-name-on-value: params.expect(:pin) answers the value now, not a level: " \
                "[\"pin\"] of it is nil, or part of its text"], app.findings
  assert_equal 1, app.report.exit_status
  assert_silent app.repair
  assert app.text(CONTROLLER).include?("find_by(email_address: params.expect(:pin))")
end

test "a name asked of a local that holds the value" do
  app = list("pin = params.expect(:pin)\n    User.find_by(email_address: pin[:pin])\n    #{LIST}")
  assert_equal ["#{CONTROLLER}:113 error params-name-on-value: params.expect(:pin) answers the value now, not a level: " \
                "[:pin] of it raises TypeError"], app.findings
  assert_silent app.repair
  app = list("ids = params.expect(ids: [])\n    logger.info(ids[\"ids\"].to_s)\n    #{LIST}")
  assert_equal ["params.expect(ids: []) answers a list now, not a level: [\"ids\"] of it raises TypeError"], on_values(app).map(&:message)
  app = list("both = params.expect(:title, article: [:title])\n    logger.info(both[\"title\"].to_s)\n    #{LIST}")
  assert_equal ["params.expect(:title, article: [:title]) answers a list now, not a level: [\"title\"] of it raises TypeError"], on_values(app).map(&:message)
end

test "a name asked through the method [] itself is a hint, no edit" do
  [".", "&."].each do |dot|
    app = list("logger.info(params.expect(:pin)#{dot}[](\"pin\").to_s)\n    #{LIST}")
    assert_equal ["params.expect(:pin) answers the value now, not a level: #{dot}[](\"pin\") of it is nil, or part of its text"],
                 on_values(app).map(&:message)
    fix = on_values(app).first.fixes.first
    assert_equal ["delete #{dot}[](\"pin\")", []], [fix.description, fix.edits]
  end
end

# The blog whose list's method asks pin_param, a method with this body.
def pin_param(body, use = "pin_param[\"pin\"]", files = {})
  list("User.find_by(email_address: #{use})\n    #{LIST}\n  end\n\n  def pin_param\n    #{body}", files)
end

test "a name asked of a method that answers the value" do
  app = pin_param("params.expect(:pin)")
  assert_equal ["#{CONTROLLER}:112 error params-name-on-value: params.expect(:pin) answers the value now, not a level: " \
                "[\"pin\"] of it is nil, or part of its text"], app.findings
  assert_silent app.repair
  assert app.text(CONTROLLER).include?("find_by(email_address: pin_param)")
  assert_equal 1, on_values(pin_param("params.expect(:pin)", "(given = pin_param) && given[\"pin\"]")).size
end

test "a method that may answer something else" do
  assert_equal [], on_values(pin_param("params.expect(:pin)", "pin_param[\"-\"]"))
  assert_equal [], on_values(pin_param("params.expect(article: [:title])", "pin_param[\"title\"]"))
  assert_equal [], on_values(pin_param("return { \"pin\" => \"1\" } if params[:x]\n    params.expect(:pin)"))
  assert_equal [], on_values(pin_param("@pin ||= params.expect(:pin)"))
  # Which of the two there is, only the start of the program says.
  assert_equal [], on_values(pin_param("{ \"pin\" => \"1\" }\n  end\n\n  if ENV[\"PLAIN\"]\n    def pin_param\n      params.expect(:pin)\n" \
                                       "    end\n  end\n\n  def other_param\n    1"))
  child = "class SpecialsController < ArticlesController\n  private\n\n  def pin_param = { \"pin\" => \"1\" }\nend\n"
  assert_equal [], on_values(pin_param("params.expect(:pin)", "pin_param[\"pin\"]", "app/controllers/specials_controller.rb" => child))
end

test "the value given whole as a record's attributes, which took the Hash" do
  app = list("Article.create(params.expect(:title))\n    #{LIST}")
  assert_equal ["params.expect(:title) answers the value now, not a Hash of attributes: create raises ArgumentError"], on_values(app).map(&:message)
  assert_equal "name the column: create(title: params.expect(:title))", on_values(app).first.fixes.first.description
  ["title = params.expect(:title)\n    Article.first.update(title)", "@article = Article.find(1)\n    @article.assign_attributes(params.expect(:title))",
   "Article.find_or_create_by(params.expect(:title))", "Article.where(id: 1).find_or_initialize_by(params.expect(:title, :body))",
   "Article.new(params.expect(:title))", "Article.first.comments.create!(params.expect(:body))"].each do |text|
    assert_equal [text, ["error"]], [text, on_values(list("#{text}\n    #{LIST}")).map(&:severity)]
  end
  assert_equal 1, on_values(pin_param("params.expect(:title)", "Article.create(pin_param).title")).size
  ["Article.create(title: params.expect(:title))", "Article.create(params.expect(article: [:title]))",
   "given = params.expect(:title)\n    given = { title: given } if given\n    Article.create(given)",
   "Article.find(params.expect(:id))", "Token.create(params.expect(:title))"].each do |text|
    assert_equal [text, []], [text, on_values(list("#{text}\n    #{LIST}"))]
  end
end

test "silent: a value that the method asks what it is" do
  ["pin = params.expect(:pin)\n    logger.info(pin[\"pin\"].to_s) if pin.is_a?(Hash)",
   "pin = params.expect(:pin)\n    logger.info(pin[\"pin\"].to_s) if Hash === pin",
   "pin = params.expect(:pin)\n    case pin\n    when Hash then logger.info(pin[\"pin\"].to_s)\n    end"].each do |text|
    assert_equal [text, []], [text, on_values(list("#{text}\n    #{LIST}"))]
  end
end

test "what expect answers, asked for what it has" do
  [
    "logger.info(params.expect(:n)[0].to_s)",
    "logger.info(params.expect(ids: [])[0].to_s)",
    "logger.info(params.expect(article: [:title])[\"title\"].to_s)",
    "given = params.expect(article: [:title])\n    logger.info(given[:title].to_s)",
    "given = params.expect(:n)\n    given = { \"n\" => given } if given == \"1\"\n    logger.info(given[\"n\"].to_s)",
    "id, list = params.expect(:id, ids: [])\n    logger.info(list[0].to_s + id)",
    "given = { \"n\" => params.expect(:n) }\n    logger.info(given[\"n\"].to_s)",
    "logger.info(params.expect(*NAMES)[\"n\"].to_s)",
    "name = \"n\"\n    logger.info(params.expect(:n)[name].to_s)",
    "logger.info(params.expect(:token)[\"-\"].to_s)",
    "token = params.expect(:token)\n    logger.info(token[\"-\"].to_s)",
    "@pin = params.expect(:pin)\n    logger.info(@pin[\"pin\"].to_s)"
  ].each { |text| assert_equal [text, []], [text, on_values(list("#{text}\n    #{LIST}"))] }
end

# --- params-never-sent ------------------------------------------------------------------------

test "a permitted name no form sends, when asked for" do
  app = list("params.require(:article).permit(:title, :body, :cover_key)")
  assert_silent app
  app.enable("params-never-sent")
  assert_equal ["#{CONTROLLER}:112 warning params-never-sent: no form sends article[cover_key], which is permitted here"],
               app.findings
  assert_silent app.change(FORM, ->(text) { "#{text}<form></form>" })
  assert_silent CheckApp.of("blog").enable("params-never-sent")
  assert_silent CheckApp.of("chat").enable("params-never-sent")
end

test "a disable comment above each" do
  assert_silent form("<%# cybertrain:disable form-field-dropped -- a script reads it %>\n<%= f.text_field :cover_filename %>")
  assert_silent form("<%# cybertrain:disable form-unknown-field -- a test %>\n<%= f.text_field :titel %>")
  assert_silent CheckApp.of("blog", "app/views/comments/_form.html.erb" =>
    ["<%= form_with(model: [@article, comment])", "<%# cybertrain:disable form-missing-scope -- a test %>\n<%= form_with(url: article_comments_path(@article))"])
  assert_silent list("# cybertrain:disable params-unassignable -- a test\n    params.require(:article).permit(:title, :body, :nickname)")
end

Cybertrain::Test.run!
