require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"

# What `render`, `render_to_string` and `head` take in a Rails controller
# (docs/design.md D270), and what the response says afterwards. The
# templates are test/fixtures/views/answers; view_assigns, run_callback and
# the model are hand-written in the shape the generator emits.
#
# cybertrain/controller links SQLite through FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

class AnswerPost < Cybertrain::Model
  def initialize(id, title)
    super()
    set_id(id)
    mark_persisted! if id > 0
    @title = title
  end

  def title = @title
  def model_name = "AnswerPost"

  def read_attribute(name)
    case name
    when :id then @id
    when :title then @title
    end
  end
end

class AnswerNote < AnswerPost
  def model_name = "AnswerNote"
end

class AnswerPostRelation < Cybertrain::Relation
  def to_a = [AnswerPost.new(1, "One"), AnswerPost.new(2, "Two & more")]
end

class AnswerFeed
  def to_xml(_options = nil) = "<feed/>"
end

class AnswersController < Cybertrain::Controller
  def controller_path = "answers"

  # Every form, by the name its test gives.
  def answer(form)
    @title = "Hi"
    @post = AnswerPost.new(7, "Seven")
    @posts = [AnswerPost.new(1, "One"), AnswerPost.new(2, "Two & more")]
    case form
    when "bare" then render
    when "status only" then render status: :created
    when "layout only" then render layout: "print"
    when "action" then render action: :show
    when "action status" then render :show, status: :unprocessable_entity
    when "action slash" then render action: "answers/show", layout: false
    when "template" then render template: "answers/show", layout: nil
    when "template top" then render template: "top", layout: false
    when "layout true" then render :show, layout: true
    when "json format" then render :show, formats: [:json]
    when "json format symbol" then render :show, formats: :json
    when "format fallback" then render :index, formats: [:json, :html], layout: false
    when "missing format" then render :index, formats: :json
    when "partial" then render partial: "tag", locals: { label: "a" }
    when "partial json" then render partial: "tag", formats: [:json], locals: { label: "a" }
    when "collection" then render partial: "item", collection: ["a", "<b>"]
    when "collection as" then render partial: "tag", collection: [1, 2], as: :label, spacer_template: "rule"
    when "collection nil" then render partial: "item", collection: nil
    when "collection records" then render partial: "answer_posts/answer_post", collection: @posts
    when "object" then render partial: "item", object: "one"
    when "object as" then render partial: "tag", object: "one", as: :label
    when "record" then render @post
    when "records" then render @posts
    when "relation" then render AnswerPostRelation.new("answer_posts")
    when "partial record" then render partial: @post
    when "record locals" then render AnswerNote.new(1, "One"), locals: { mark: "m" }, as: :thing
    when "partial record locals" then render partial: AnswerNote.new(1, "One"), locals: { mark: "m" }, as: :thing
    when "records locals" then render_notes
    when "record json" then render @post, formats: :json, locals: { mark: "m" }
    when "records json" then render partial: @posts, formats: [:json], locals: { mark: "m" }, spacer_template: "rule"
    when "records none" then render []
    when "records none spacer" then render partial: [], spacer_template: "no_such"
    when "records spacer" then render @posts, locals: { mark: "m" }, spacer_template: "marked"
    when "records matched"
      respond_to { |format| format.json { render @posts, locals: { mark: "m" }, spacer_template: "rule" } }
    when "collection json" then render partial: "tag", formats: [:json], collection: [1, 2], as: :label
    when "plain" then render plain: "a < b"
    when "plain nil" then render plain: nil
    when "plain number" then render plain: 42
    when "body" then render body: "raw"
    when "html" then render html: "<b>"
    when "html safe" then render html: Cybertrain::SafeString.new("<b>x</b>")
    when "html layout" then render html: Cybertrain::SafeString.new("<b>x</b>"), layout: "print"
    when "html app layout" then render html: "x", layout: true
    when "xml" then render xml: "<a/>"
    when "xml object" then render xml: AnswerFeed.new
    when "js" then render js: "alert(1)"
    when "json location" then render json: { "ok" => true }, status: :created, location: @post
    when "location url" then render plain: "x", location: "/somewhere"
    when "type" then render plain: "a,b", content_type: "text/csv"
    when "type symbol" then render plain: "{}", content_type: :json
    when "type symbol html" then render plain: "<b>", content_type: :html
    when "type symbol text" then render json: {}, content_type: :text
    else more(form)
    end
  end

  def more(form)
    case form
    when "set status" then missing_page
    when "set type" then typed("text/csv")
    when "set type html" then html_after_type
    when "refused inline" then render inline: "<%= 1 %>"
    when "refused file" then render file: "public/404.html"
    when "refused variants" then render :show, variants: :phone
    when "refused callback" then render json: {}, callback: "cb"
    when "refused nothing" then render nothing: true
    when "refused two" then render plain: "a", json: {}
    when "refused two names" then render :show, partial: "tag"
    when "refused xml" then render xml: { "a" => 1 }
    when "refused format" then render :show, formats: :nonsense
    when "refused layout" then render plain: "x", layout: "print"
    when "refused layout name" then render :show, layout: "prnt"
    when "refused argument" then render 5
    when "refused collection" then render partial: "item", collection: "text"
    when "refused partial nil" then render partial: nil
    when "refused location" then render plain: "x", location: 5
    end
  end

  def render_notes
    render [AnswerNote.new(1, "One"), AnswerNote.new(2, "Two")], locals: { mark: "m" }, as: :thing, spacer_template: "rule"
  end

  # A render that fails, and the answer about it.
  def failed_html(layout)
    render html: "x", layout: layout, content_type: :html
  rescue Cybertrain::MissingTemplate
    render plain: "<script>1</script>"
  end

  def missing_page
    self.status = :not_found
    render plain: "gone"
  end

  def typed(type)
    response.content_type = type
    render plain: "a,b"
  end

  def html_after_type
    self.content_type = "text/csv"
    render html: "x"
  end

  def empty(form)
    post = AnswerPost.new(7, "Seven")
    case form
    when "symbol" then head :no_content
    when "number" then head 410
    when "created" then head :created, location: post
    when "location" then head :created, location: "/x"
    when "nested" then head :created, location: [post, AnswerPost.new(9, "Nine")]
    when "names" then head :ok, "X-Total" => 5, x_page_count: "2", "etag" => "abc"
    when "type" then head :ok, content_type: "image/png"
    when "nil options" then head :ok, nil
    when "type symbol" then head :ok, content_type: :html
    when "nil header" then head :ok, "X-None" => nil
    when "line break" then head :ok, "X-Bad" => "a\r\nSet-Cookie: b"
    when "hash" then head({ "location" => "/x" })
    end
  end

  def strings
    @title = "Hi"
    one = render_to_string(partial: "tag", locals: { label: "a" })
    two = render_to_string(:show, layout: "print")
    three = render_to_string(json: { "a" => 1 }, status: :created)
    four = render_to_string
    render json: { "one" => one, "two" => two, "three" => three, "four" => four, "performed" => performed? }
  end

  def view_assigns
    { "title" => @title }
  end
end

Cybertrain::Views.configure("test/fixtures/views/answers", cache: true)
Cybertrain::Views.layout_name = "layouts/application"
Cybertrain::Views.url_resolver = lambda do |name, args, _options|
  ids = []
  i = 0
  while i < args.size
    a = args[i]
    ids << a.id.to_s if a.is_a?(Cybertrain::Model)
    i += 1
  end
  case name
  when "answer_post_path" then "/answer_posts/#{ids.join("/")}"
  when "answer_post_answer_post_path" then "/answer_posts/#{ids.join("/answer_posts/")}"
  else raise "no route #{name}"
  end
end

def answers_controller(accept = "text/html")
  headers = { "host" => "example.test", "accept" => accept }
  AnswersController.new(Cybertrain::Context.new(Cybertrain::Request.new("GET", "/answers", headers, "")))
end

# "200 text/html <p>...</p>": the status, the media type and the body.
def answered(form, accept = "text/html")
  c = answers_controller(accept)
  c.process(:index) { |x| x.answer(form) }
  shown(c)
end

def shown(c)
  "#{c.response.status} #{c.response.media_type} #{c.response.body.to_s.gsub("\n", "")}"
end

def refused(form)
  answered(form)
  "nothing raised"
rescue ArgumentError, Cybertrain::MissingTemplate, Cybertrain::Template::MissingTemplate => e
  e.message
end

def emptied(form, accept = "text/html")
  c = answers_controller(accept)
  c.process(:index) { |x| x.empty(form) }
  c
end

test "render without a thing to render is the action's own template" do
  assert_equal "200 text/html <html><p>index Hi</p></html>", answered("bare")
  assert_equal "201 text/html <html><p>index Hi</p></html>", answered("status only")
  assert_equal "200 text/html <print><p>index Hi</p></print>", answered("layout only")
end

test "render action:, template: and layout:" do
  assert_equal "200 text/html <html><p>show Hi</p></html>", answered("action")
  assert_equal "422 text/html <html><p>show Hi</p></html>", answered("action status")
  assert_equal "200 text/html <p>show Hi</p>", answered("action slash")
  assert_equal "200 text/html <p>show Hi</p>", answered("template")
  assert_equal "200 text/html <p>top</p>", answered("template top")
  assert_equal "200 text/html <html><p>show Hi</p></html>", answered("layout true")
end

test "render formats:" do
  assert_equal "200 application/json {\"title\":\"Hi\"}", answered("json format")
  assert_equal "200 application/json {\"title\":\"Hi\"}", answered("json format symbol")
  assert_equal "200 text/html <p>index Hi</p>", answered("format fallback")
  assert_equal "200 application/json {\"title\":\"Hi\"}", answered("action", "application/json")
  assert_includes refused("missing format"), "index.json.erb"
end

test "render partial: with locals:, collection: and object:" do
  assert_equal "200 text/html [a]", answered("partial")
  assert_equal "200 application/json {\"tag\":\"a\"}", answered("partial json")
  assert_equal "200 text/html <li>a</li><li>&lt;b&gt;</li>", answered("collection")
  assert_equal "200 text/html [1]<hr>[2]", answered("collection as")
  assert_equal "200 text/html ", answered("collection nil")
  assert_equal "200 text/html <article>One</article><article>Two &amp; more</article>", answered("collection records")
  assert_equal "200 text/html <li>one</li>", answered("object")
  assert_equal "200 text/html [one]", answered("object as")
end

test "render of a record, a list and a relation is their partials" do
  assert_equal "200 text/html <article>Seven</article>", answered("record")
  assert_equal "200 text/html <article>Seven</article>", answered("partial record")
  assert_equal "200 text/html <article>One</article><article>Two &amp; more</article>", answered("records")
  assert_equal "200 text/html <article>One</article><article>Two &amp; more</article>", answered("relation")
end

test "records take locals:, as: and spacer_template:" do
  assert_equal "200 text/html <note>One m</note>", answered("record locals")
  assert_equal "200 text/html <note>One m</note>", answered("partial record locals")
  assert_equal "200 text/html <note>One m</note><hr><note>Two m</note>", answered("records locals")
  # The locals: are the spacer's too; without a record there is none.
  assert_equal "200 text/html <article>One</article><i>m</i><article>Two &amp; more</article>", answered("records spacer")
  assert_equal "200 text/html ", answered("records none spacer")
end

test "records and a collection in another format" do
  one = %({"post":"One","mark":"m"})
  two = %({"post":"Two &amp; more","mark":"m"})
  assert_equal %(200 application/json {"post":"Seven","mark":"m"}), answered("record json")
  assert_equal "200 application/json #{one},#{two}", answered("records json")
  assert_equal "200 application/json #{one},#{two}", answered("records matched", "application/json")
  assert_equal %(200 application/json {"tag":"1"}{"tag":"2"}), answered("collection json")
  assert_equal "200 text/html ", answered("records none")
end

test "a render that failed leaves no content type behind" do
  ["missing", "nowhere"].each do |layout|
    c = answers_controller
    c.failed_html(layout)
    assert_equal "200 text/plain <script>1</script>", shown(c)
  end
end

test "render plain:, body:, html:, xml: and js:" do
  assert_equal "200 text/plain a < b", answered("plain")
  assert_equal "200 text/plain ", answered("plain nil")
  assert_equal "200 text/plain 42", answered("plain number")
  assert_equal "200 text/plain raw", answered("body")
  assert_equal "200 text/html &lt;b&gt;", answered("html")
  assert_equal "200 text/html <b>x</b>", answered("html safe")
  assert_equal "200 text/html <print><b>x</b></print>", answered("html layout")
  assert_equal "200 text/html <html>x</html>", answered("html app layout")
  assert_equal "200 application/xml <a/>", answered("xml")
  assert_equal "200 application/xml <feed/>", answered("xml object")
  assert_equal "200 text/javascript alert(1)", answered("js")
end

test "render status:, location: and content_type:, and what was set before" do
  c = answers_controller
  c.answer("json location")
  assert_equal "201 application/json {\"ok\":true}", shown(c)
  assert_equal "http://example.test/answer_posts/7", c.response.location
  c = answers_controller
  c.answer("location url")
  assert_equal "/somewhere", c.response.location
  assert_equal "200 text/csv a,b", answered("type")
  assert_equal "200 application/json {}", answered("type symbol")
  ["html", "text"].each do |name|
    c = answers_controller
    c.answer("type symbol #{name}")
    assert_equal name == "html" ? "text/html; charset=utf-8" : "text/plain; charset=utf-8", c.response.content_type
  end
  assert_equal "404 text/plain gone", answered("set status")
  assert_equal "200 text/csv a,b", answered("set type")
  assert_equal "200 text/html x", answered("set type html")
end

test "what render refuses says what to write" do
  ["refused inline", "refused file", "refused variants", "refused callback", "refused nothing", "refused two",
   "refused two names", "refused xml", "refused format", "refused layout", "refused layout name", "refused argument",
   "refused collection", "refused partial nil", "refused location"].each do |form|
    puts "#{form}: #{refused(form)}"
  end
end

test "a refused render leaves the action free to render" do
  c = answers_controller
  assert_raises("ArgumentError") { c.answer("refused inline") }
  refute c.performed?
  c.answer("plain")
  assert_equal "200 text/plain a < b", shown(c)
end

test "head: the status, the headers' names and the location of a record" do
  assert_equal 204, emptied("symbol").response.status
  assert_equal 410, emptied("number").response.status
  c = emptied("created")
  assert_equal 201, c.response.status
  assert_equal "http://example.test/answer_posts/7", c.response.header("Location")
  assert_equal "/x", emptied("location").response.header("Location")
  assert_equal "http://example.test/answer_posts/7/answer_posts/9", emptied("nested").response.location
  c = emptied("names")
  assert_equal ["Etag=abc", "X-Page-Count=2", "X-Total=5"], c.response.headers.map { |name, value| "#{name}=#{value}" }.sort
  assert_equal "image/png", emptied("type").response.content_type
  assert_equal 200, emptied("nil options").response.status
  assert_equal "text/html; charset=utf-8", emptied("type symbol").response.content_type
  assert_nil emptied("nil header").response.header("X-None")
  assert_equal "", emptied("names").response.body.to_s
end

test "head has the type of the request's format, unless the status has no content" do
  assert_equal "application/json", emptied("number", "application/json").response.media_type
  assert_nil emptied("symbol", "application/json").response.media_type
end

test "head refuses a line break in a header and a Hash for the status" do
  assert_raises("ArgumentError") { emptied("line break") }
  assert assert_raises("ArgumentError") { emptied("hash") }.start_with?("unknown status ")
end

test "render_to_string answers the text and leaves the response alone" do
  c = answers_controller
  c.process(:index) { |x| x.strings }
  assert_equal 200, c.response.status
  assert_equal "application/json", c.response.media_type
  assert_equal %({"one":"[a]\\n","two":"<print><p>show Hi</p>\\n</print>\\n","three":"{\\"a\\":1}",) +
               %("four":"<html><p>index Hi</p>\\n</html>\\n","performed":false}), c.response.body
end

Cybertrain::Test.run!
