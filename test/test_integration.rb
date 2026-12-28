# cybertrain-test: bundle test_help -- it requires cybertrain/test_help, whose reset hooks run before every test of the program (D143)
# ActionDispatch::IntegrationTest (docs/design.md D84):
# get, post, patch, put, delete and head with nested params: (lists too),
# `as: :json`
# bodies, a String params: sent as the body itself, response.parsed_body, the cookie jar per test, follow_redirect!, the instance
# assert_response /
# assert_redirected_to beside the top-level forms (one shared check
# each), *_url targets on the test host reduced to their
# path (another host refused), Rails' header names (REMOTE_ADDR as the
# request's address) and status Symbols,
# Cybertrain::Test.flatten_params, with_forgery_protection (put back when
# an assertion in it fails), and the bundle's boot silencing the request
# log. A small application (articles kept in memory, routes in
# the shape gen/routes.rb emits for `resources :articles` plus
# `get "/remember"`) booted the way gen/tests.rb boots one. Application#boot
# links SQLite through FFI, so this runs compiled only (NOTES rule 23).
require "cybertrain"
require "cybertrain/test_help/all"
require "cybertrain/test/bundle"

# The articles' titles and bodies; an article's id is its index + 1.
TITLES = Array.new(0) { "" }
BODIES = Array.new(0) { "" }
TAGS = Array.new(0) { "" }

class TestIntegrationArticlesController < Cybertrain::Controller
  def controller_path = "articles"
  def index
    render plain: TITLES.join(",")
  end

  def show
    id = params[:id].to_i
    return head(:not_found) if id < 1 || id > TITLES.length

    render plain: "#{TITLES[id - 1]}: #{BODIES[id - 1]}"
  end

  def create
    article = params.require(:article)
    TITLES << article[:title].to_s
    BODIES << article[:body].to_s
    TAGS << article.nested(:tags)[:a].to_s
    redirect_to "/articles/#{TITLES.length}", status: :see_other
  end

  def update
    id = params[:id].to_i
    TITLES[id - 1] = params.require(:article)[:title].to_s
    render plain: "updated #{id} #{request.method}"
  end

  def destroy
    render plain: "destroyed #{params[:id]}"
  end

  def remember
    cookies[:n] = params[:n].to_s
    render plain: "remembered #{params[:n]}"
  end

  # An absolute redirect on the test host, and one to another host.
  def go_here
    redirect_to "http://www.example.com/articles"
  end

  def go_away
    redirect_to "https://elsewhere.example/x", allow_other_host: true
  end

  # Redirects whose Location carries a fragment (never sent).
  def go_fragment
    redirect_to "/articles/1#comments", status: :see_other
  end

  def go_absolute_fragment
    redirect_to "http://www.example.com/remember?n=5#top"
  end

  def accept
    render plain: "#{request.header("Accept")} #{request.header("X-Token")}"
  end

  # Each typed param read back through the casts a model's writers use
  # (models_emitter's cast_for): what create and update would store.
  def casts
    v = params.require(:value)
    on = Cybertrain::Cast.date_or_nil(v[:on].to_s)
    at = Cybertrain::Cast.time_or_nil(v[:at].to_s)
    parts = Array.new(0) { "" }
    parts << request.method
    parts << on.to_s
    parts << (at.nil? ? "nil" : Cybertrain::Cast.sql_datetime(at))
    parts << Cybertrain::Cast.float(v[:f].to_s).to_s
    parts << Cybertrain::Cast.int(v[:n].to_s).to_s
    parts << Cybertrain::Cast.bool(v[:yes].to_s).to_s
    parts << Cybertrain::Cast.bool(v[:no].to_s).to_s
    parts << v[:none].to_s.empty?.to_s
    render plain: parts.join("|")
  end

  # A JSON request as the action sees it: the method, the request's
  # Content-Type and Accept, and the params the body filled.
  def json_echo
    note = params.nested(:note)
    render plain: "#{request.method} #{request.content_type} #{request.header("Accept")} " \
                  "id=#{params[:id]} title=#{note[:title]} n=#{note[:n]} draft=#{note[:draft]} tags=#{note.list(:tags).join("+")}"
  end

  # A body as the action reads it: the method, its Content-Type and the
  # bytes, and what params a form or JSON body filled.
  def raw
    render plain: "#{request.method} #{request.content_type} [#{request.body}] title=#{params[:title]}"
  end

  # A JSON document and an HTML page, for response.parsed_body.
  def doc
    if params[:html].to_s == "1"
      render html: Cybertrain::SafeString.of("<p>page</p>")
    else
      render json: { "title" => "Hi", "tags" => ["a", "b"], "n" => 2 }
    end
  end

  # The address the request came from, and whether a REMOTE_ADDR header
  # reached the application.
  def address
    render plain: "#{request.remote_addr} loopback=#{request.loopback?} header=#{request.header("REMOTE_ADDR")}"
  end

  def address_hop
    redirect_to "/address", status: :see_other
  end

  # A multipart form: the text field, then the file's name, declared type
  # and size (and the bytes' checksum), as the action sees them.
  def upload
    doc = params.nested(:doc)
    file = doc.upload(:file)
    if file.nil?
      render plain: "#{request.method} #{doc[:title]} no file"
    else
      render plain: "#{request.method} #{doc[:title]} #{file.original_filename} #{file.declared_content_type} #{file.byte_size} #{file.sha256_hex[0, 8]}"
    end
  end
end

def build_router
  router = Cybertrain::Router.new
  router.add("GET", "/articles", "articles") { |ctx| TestIntegrationArticlesController.new(ctx).process(:index) { |c| c.index } }
  router.add("POST", "/articles", "articles") { |ctx| TestIntegrationArticlesController.new(ctx).process(:create) { |c| c.create } }
  router.add("GET", "/articles/:id", "article") { |ctx| TestIntegrationArticlesController.new(ctx).process(:show) { |c| c.show } }
  router.add("PATCH", "/articles/:id", "article") { |ctx| TestIntegrationArticlesController.new(ctx).process(:update) { |c| c.update } }
  router.add("PUT", "/articles/:id", "article") { |ctx| TestIntegrationArticlesController.new(ctx).process(:update) { |c| c.update } }
  router.add("DELETE", "/articles/:id", "article") { |ctx| TestIntegrationArticlesController.new(ctx).process(:destroy) { |c| c.destroy } }
  router.add("GET", "/remember", "remember") { |ctx| TestIntegrationArticlesController.new(ctx).process(:remember) { |c| c.remember } }
  router.add("GET", "/go_here", "go_here") { |ctx| TestIntegrationArticlesController.new(ctx).process(:go_here) { |c| c.go_here } }
  router.add("GET", "/go_away", "go_away") { |ctx| TestIntegrationArticlesController.new(ctx).process(:go_away) { |c| c.go_away } }
  router.add("GET", "/go_fragment", "go_fragment") { |ctx| TestIntegrationArticlesController.new(ctx).process(:go_fragment) { |c| c.go_fragment } }
  router.add("GET", "/go_absolute_fragment", "go_absolute_fragment") do |ctx|
    TestIntegrationArticlesController.new(ctx).process(:go_absolute_fragment) { |c| c.go_absolute_fragment }
  end
  router.add("GET", "/accept", "accept") { |ctx| TestIntegrationArticlesController.new(ctx).process(:accept) { |c| c.accept } }
  router.add("POST", "/casts", "casts") { |ctx| TestIntegrationArticlesController.new(ctx).process(:casts) { |c| c.casts } }
  router.add("PATCH", "/casts/:id", "cast") { |ctx| TestIntegrationArticlesController.new(ctx).process(:casts) { |c| c.casts } }
  %w[GET POST PATCH PUT DELETE].each do |verb|
    router.add(verb, "/notes/:id", "note") { |ctx| TestIntegrationArticlesController.new(ctx).process(:json_echo) { |c| c.json_echo } }
  end
  %w[POST PATCH PUT DELETE].each do |verb|
    router.add(verb, "/raw", "raw") { |ctx| TestIntegrationArticlesController.new(ctx).process(:raw) { |c| c.raw } }
  end
  router.add("GET", "/doc", "doc") { |ctx| TestIntegrationArticlesController.new(ctx).process(:doc) { |c| c.doc } }
  router.add("GET", "/address", "address") { |ctx| TestIntegrationArticlesController.new(ctx).process(:address) { |c| c.address } }
  router.add("POST", "/address", "address") { |ctx| TestIntegrationArticlesController.new(ctx).process(:address_hop) { |c| c.address_hop } }
  router.add("POST", "/uploads", "uploads") { |ctx| TestIntegrationArticlesController.new(ctx).process(:upload) { |c| c.upload } }
  router.add("PATCH", "/uploads/:id", "upload") { |ctx| TestIntegrationArticlesController.new(ctx).process(:upload) { |c| c.upload } }
  router.add("PUT", "/uploads/:id", "upload") { |ctx| TestIntegrationArticlesController.new(ctx).process(:upload) { |c| c.upload } }
  router
end

def resolver
  ->(name, args, options) { "/" }
end

# gen/routes.rb's helper module, and gen/tests.rb's reopening of the class.
module TestIntegrationGen
  module UrlHelpers
    def article_path(id, options = {})
      "/articles/#{id}"
    end

    def article_url(id, options = {})
      Cybertrain.url_root + article_path(id, options)
    end

    def articles_url(options = {})
      "#{Cybertrain.url_root}/articles"
    end
  end
end

class ActionDispatch::IntegrationTest
  include ::TestIntegrationGen::UrlHelpers
end

# Class-form tests as gen's rewrite writes them (each method ends in nil).
class ArticlesTest < ActionDispatch::IntegrationTest
  def test_requests
    begin
      assert_difference(-> { TITLES.length }, 1) do
        post "/articles", params: { article: { title: "New", body: "A body long enough", tags: { a: "1" } } }
      end
      assert_equal "1", TAGS[0]
      assert_response :redirect
      assert_response :see_other
      assert_redirected_to "/articles/1"
      assert_redirected_to article_path(1)
      follow_redirect!
      assert_response :success
      assert_equal "New: A body long enough", response.body
      assert_equal "New: A body long enough", Cybertrain::Test.last_html
      res = get "/articles"
      assert_equal "New", res.body
      assert_equal res, response
      assert_equal "updated 1 PATCH", patch(article_path(1), params: { article: { title: "Newer" } }).body
      assert_equal "updated 1 PUT", put("/articles/1", params: { article: { title: "Newest" } }).body
      assert_equal "destroyed 1", delete("/articles/1").body
      res = head "/articles"
      assert_equal 200, res.status
      assert_equal "", res.body
      assert_equal "", Cybertrain::Test.last_html
    end
    nil
  end

  def test_query_params
    begin
      get "/remember", params: { n: "7" }
      assert_equal "remembered 7", response.body
      get "/remember?x=1", params: { n: 8 }
      assert_equal "remembered 8", response.body
    end
    nil
  end

  def test_remember
    begin
      assert cookies.empty?
      get "/remember?n=1"
      assert_equal "1", cookies["n"]
      get "/articles"
      assert_equal "1", cookies["n"]
    end
    nil
  end

  def test_statuses
    begin
      get "/articles/99"
      assert_response :not_found
      assert_response 404
      message = assert_raises("AssertionFailed") { assert_response :success }
      assert_equal "expected response :success, got 404", message
      message = assert_raises("AssertionFailed") { assert_response 200 }
      assert_equal "expected response 200, got 404", message
      message = assert_raises("AssertionFailed") { assert_redirected_to "/articles" }
      assert_equal "expected a redirect to \"/articles\", got 404", message
      message = assert_raises("AssertionFailed") { follow_redirect! }
      assert_equal "follow_redirect!: the last response was 404, not a redirect (3xx with a Location)", message
    end
    nil
  end
end

class UrlTest < ActionDispatch::IntegrationTest
  def test_urls
    begin
      post "/articles", params: { article: { title: "New" } }
      # redirect_to a path, asserted with the *_url helper, and the other way round.
      assert_redirected_to article_url(1)
      assert_redirected_to "http://www.example.com/articles/1"
      get articles_url
      assert_response :success
      assert_equal "New", response.body
      get "http://www.example.com/articles/1"
      assert_equal "New: ", response.body
      get "/go_here"
      assert_redirected_to "/articles"
      assert_redirected_to articles_url
      follow_redirect!
      assert_equal "New", response.body
      get "/go_away"
      assert_redirected_to "https://elsewhere.example/x"
      message = assert_raises("AssertionFailed") { assert_redirected_to "/x" }
      assert_equal "expected a redirect to \"/x\", got \"https://elsewhere.example/x\"", message
      message = assert_raises(ArgumentError) { follow_redirect! }
      assert_equal "https://elsewhere.example/x is on another host: an integration test requests the booted application " \
                   "(www.example.com, or the host of Cybertrain.url_root)", message
      message = assert_raises(ArgumentError) { get "https://elsewhere.example/articles" }
      assert_includes message, "https://elsewhere.example/articles is on another host"
      get "/remember#top", params: { n: 3 }
      assert_equal "remembered 3", response.body
      get "/accept", headers: { "HTTP_ACCEPT" => "application/json", "HTTP_X_TOKEN" => "t" }
      assert_equal "application/json t", response.body
    end
    nil
  end

  def test_fragment_redirects
    begin
      post "/articles", params: { article: { title: "New", body: "b" } }
      get "/go_fragment"
      follow_redirect!
      assert_response :success
      assert_equal "New: b", response.body
      get "/go_absolute_fragment"
      follow_redirect!
      assert_equal "remembered 5", response.body
    end
    nil
  end

  # What a test set before the block (the generated attachment test's
  # upload directory, a zone) is what the block and the rest of the test
  # see: the block boots nothing.
  def test_forgery_protection_keeps_settings
    begin
      Cybertrain::BlobStore.root = "tmp/test_integration/uploads"
      Cybertrain::Clock.zone = Cybertrain::TimeZone.find("Asia/Tokyo")
      with_forgery_protection do
        assert_equal "tmp/test_integration/uploads", Cybertrain::BlobStore.root
        assert_equal "Asia/Tokyo", Cybertrain::Clock.zone.zone_name
        post "/articles", params: { article: { title: "Refused" } }
        assert_response :forbidden
      end
      assert_equal "tmp/test_integration/uploads", Cybertrain::BlobStore.root
      assert_equal "Asia/Tokyo", Cybertrain::Clock.zone.zone_name
      message = assert_raises("AssertionFailed") do
        with_forgery_protection { flunk "inside" }
      end
      assert_equal "inside", message
      assert_equal "tmp/test_integration/uploads", Cybertrain::BlobStore.root
      assert_equal "Asia/Tokyo", Cybertrain::Clock.zone.zone_name
    end
    nil
  end

  def test_failing_inside_forgery_protection
    begin
      with_forgery_protection do
        post "/articles", params: { article: { title: "Refused" } }
        assert_response :success
      end
    end
    nil
  end

  def test_forgery_protection
    begin
      with_forgery_protection do
        post "/articles", params: { article: { title: "Refused" } }
        assert_response :forbidden
        get "/articles"
        assert_response :success
      end
      assert_equal 0, TITLES.length
      post "/articles", params: { article: { title: "Kept" } }
      assert_response :see_other
      assert_equal ["Kept"], TITLES
    end
    nil
  end
end

# A record's readers answer Dates, Times, Floats, Integers, booleans and nil;
# a scaffold's test sends them as they are (params: { event: { on: @event.on } }),
# and what the model casts them back to is what was sent.
class TypedParamsTest < ActionDispatch::IntegrationTest
  def test_typed_params
    begin
      on = Date.new(2028, 2, 29)
      at = Time.utc(2026, 11, 11, 12, 0, 0, 123456)
      post "/casts", params: { value: { on: on, at: at, f: 1.5, n: 42, yes: true, no: false, none: nil } }
      assert_equal "POST|2028-02-29|2026-11-11 12:00:00.123456|1.5|42|true|false|true", response.body
      patch "/casts/1", params: { value: { on: on, at: at, f: 0.1, n: -7, yes: true, no: false, none: nil } }
      assert_equal "PATCH|2028-02-29|2026-11-11 12:00:00.123456|0.1|-7|true|false|true", response.body
      flat = Cybertrain::Test.flatten_params({ value: { on: on, at: at, f: 1.5 } })
      assert_equal "2028-02-29", flat["value[on]"]
      assert_equal "2026-11-11 12:00:00.123456", flat["value[at]"]
      assert_equal "1.5", flat["value[f]"]
      assert_equal at, Cybertrain::Cast.time_or_nil(flat["value[at]"])
      assert_equal on, Cybertrain::Cast.date_or_nil(flat["value[on]"])
    end
    nil
  end
end

# fixture_file_upload in params: (Rails' shape): a File value in a nested
# Hash beside Strings makes post / patch / put send multipart/form-data.
class UploadTest < ActionDispatch::IntegrationTest
  def test_uploads
    begin
      png = File.binread("tmp/test_integration/files/pixel.png")
      sum = Cybertrain::UploadedFile.new("x", "", png).sha256_hex[0, 8]
      file = fixture_file_upload("pixel.png", "image/png")
      assert_equal "pixel.png", file.filename
      assert_equal "image/png", file.content_type
      assert_equal png, file.data
      post "/uploads", params: { doc: { title: "Hi", file: file } }
      assert_response :success
      assert_equal "POST Hi pixel.png image/png #{png.bytesize} #{sum}", response.body
      patch "/uploads/1", params: { doc: { title: "Again", file: fixture_file_upload("pixel.png") } }
      assert_equal "PATCH Again pixel.png image/png #{png.bytesize} #{sum}", response.body
      put "/uploads/1", params: { doc: { title: "Put", file: fixture_file_upload("tmp/test_integration/files/notes.txt") } }
      assert_equal "PUT Put notes.txt text/plain 3 #{Cybertrain::UploadedFile.new("x", "", "abc").sha256_hex[0, 8]}", response.body
      # Without a file the same params go as a form.
      post "/uploads", params: { doc: { title: "Plain" } }
      assert_equal "POST Plain no file", response.body
      message = assert_raises(ArgumentError) { fixture_file_upload("missing.png") }
      assert_equal "fixture_file_upload: no file test/fixtures/files/missing.png (nor missing.png)", message
      message = assert_raises(ArgumentError) { get "/uploads", params: { doc: { file: file } } }
      assert_equal "params: a file (fixture_file_upload) is sent by post, patch or put as a form, not in a query string (at doc[file])", message
    end
    nil
  end
end

class JsonTest < ActionDispatch::IntegrationTest
  def test_json
    begin
      post "/notes/1", params: { note: { title: "Hi", n: 2, draft: true, tags: ["a", "b"] } }, as: :json
      assert_equal "POST application/json application/json id=1 title=Hi n=2 draft=true tags=a+b", response.body
      patch "/notes/2", params: { note: { title: "Patched" } }, as: :json
      assert_equal "PATCH application/json application/json id=2 title=Patched n= draft= tags=", response.body
      put "/notes/3", params: { note: { title: "Put" } }, as: :json, headers: { "Accept" => "text/plain" }
      assert_equal "PUT application/json text/plain id=3 title=Put n= draft= tags=", response.body
      delete "/notes/4", params: { note: { title: "Gone" } }, as: :json
      assert_equal "DELETE application/json application/json id=4 title=Gone n= draft= tags=", response.body
      # as: :form is the default: the same params as a form.
      post "/notes/5", params: { note: { title: "Form" } }, as: :form
      assert_equal "POST application/x-www-form-urlencoded  id=5 title=Form n= draft= tags=", response.body
      message = assert_raises(ArgumentError) { post "/notes/6", params: {}, as: :xml }
      assert_equal "as: :xml: an integration request is sent as :form (the default) or :json", message
    end
    nil
  end
end

class RawBodyTest < ActionDispatch::IntegrationTest
  def test_raw_body
    post "/raw", params: "Deployed v1.2", headers: { "Content-Type" => "text/plain" }
    assert_equal "POST text/plain [Deployed v1.2] title=", response.body
    post "/raw", params: "title=Form"
    assert_equal "POST application/x-www-form-urlencoded [title=Form] title=Form", response.body
    patch "/raw", params: "{\"title\":\"Json\"}", as: :json
    assert_equal "PATCH application/json [{\"title\":\"Json\"}] title=Json", response.body
    put "/raw", params: "x", headers: { "CONTENT_TYPE" => "text/csv" }
    assert_equal "PUT text/csv [x] title=", response.body
    delete "/raw", params: "y", headers: { "Content-Type" => "text/plain" }
    assert_equal "DELETE text/plain [y] title=", response.body
    nil
  end

  def test_parsed_body
    get "/doc"
    assert_equal "Hi", response.parsed_body["title"]
    assert_equal "b", response.parsed_body["tags"][1]
    assert_equal 2, response.parsed_body["n"]
    get "/doc", params: { html: "1" }
    assert_equal "<p>page</p>", response.parsed_body
    nil
  end
end

class AddressTest < ActionDispatch::IntegrationTest
  def test_remote_addr
    get "/address"
    assert_equal "127.0.0.1 loopback=true header=", response.body
    get "/address", headers: { "REMOTE_ADDR" => "203.0.113.7" }
    assert_equal "203.0.113.7 loopback=false header=", response.body
    # each request names its own; none is 127.0.0.1 again
    get "/address"
    assert_equal "127.0.0.1 loopback=true header=", response.body
    post "/address", headers: { "REMOTE_ADDR" => "203.0.113.8" }
    assert_redirected_to "/address"
    follow_redirect!
    assert_equal "127.0.0.1 loopback=true header=", response.body
    other = ActionDispatch::IntegrationTest.new
    other.get "/address", headers: { "REMOTE_ADDR" => "198.51.100.1" }
    assert_equal "198.51.100.1 loopback=false header=", other.response.body
    nil
  end
end

class ListTest < ActionDispatch::IntegrationTest
  def test_lists
    begin
      post "/notes/1", params: { note: { title: "Hi", tags: ["a", :b, 3] } }
      assert_equal "POST application/x-www-form-urlencoded  id=1 title=Hi n= draft= tags=a+b+3", response.body
      get "/notes/2", params: { note: { tags: ["x y", "z"] } }
      assert_equal "GET   id=2 title= n= draft= tags=x y+z", response.body
      patch "/notes/3", params: { note: { tags: [] } }
      assert_equal "PATCH   id=3 title= n= draft= tags=", response.body
      put "/notes/4", params: { note: { tags: ["only"] } }
      assert_equal "PUT application/x-www-form-urlencoded  id=4 title= n= draft= tags=only", response.body
      delete "/notes/5", params: { note: { tags: ["p", "q"] } }
      assert_equal "DELETE application/x-www-form-urlencoded  id=5 title= n= draft= tags=p+q", response.body
      message = assert_raises(ArgumentError) { post "/notes/6", params: { note: { tags: [{ a: "1" }] } } }
      assert_equal "params: values must be Strings or Hashes (got Hash at note[tags][])", message
      file = fixture_file_upload("pixel.png", "image/png")
      message = assert_raises(ArgumentError) { post "/uploads", params: { doc: { tags: ["a", "b"], file: file } } }
      assert_equal "params: a list of several values (at doc[tags][]) is not sent beside a file (fixture_file_upload)", message
      assert_equal [["a[]", "1"], ["a[]", "2"], ["b", "x"]], Cybertrain::Test.flatten_pairs({ a: [1, 2], b: "x" }, Cybertrain::Test.no_uploads)
      assert_equal "a%5B%5D=1&a%5B%5D=2&b=x+y", Cybertrain::Test.encode_pairs([["a[]", "1"], ["a[]", "2"], ["b", "x y"]])
    end
    nil
  end
end

# ---- the boot, as gen/tests.rb does it ----

def make_dir(dir)
  Dir.mkdir(dir) unless File.directory?(dir)
  nil
end

DATABASE = "tmp/test_integration/test.sqlite3"
make_dir("tmp")
make_dir("tmp/test_integration")
# fixture_file_upload reads test/fixtures/files/ (relative to the current
# directory, the app's root in the bundle; this program runs from the
# repository root, whose test/fixtures/files/pixel.png is committed), and a
# path that is not there as given.
make_dir("tmp/test_integration/files")
File.binwrite("tmp/test_integration/files/pixel.png", Cybertrain::Test.binary([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF]))
File.write("tmp/test_integration/files/notes.txt", "abc")
ENV["CYBERTRAIN_TEST_DATABASE"] = DATABASE

def integration_config
  c = Cybertrain::Config.new
  c.env = "test"
  c.database_path = DATABASE
  c.secret_key_base = "test-integration-secret"
  c.views_root = "tmp/test_integration/views"
  c.public_root = "tmp/test_integration/public"
  Cybertrain.config = c
  c
end

def no_app_message
  ArticlesTest.new
  ""
rescue RuntimeError => e
  e.message
end

CONFIG = integration_config
NO_APP_BEFORE_BOOT = Cybertrain::Test.app.nil?
NO_APP_MESSAGE = no_app_message
APP = Cybertrain::Test::Bundle.boot(build_router, resolver)
at_exit do
  [DATABASE, "#{DATABASE}-wal", "#{DATABASE}-shm"].each { |f| File.delete(f) if File.exist?(f) }
end

setup do
  TITLES.clear
  BODIES.clear
  TAGS.clear
end

test "without a booted application an integration test says where it runs" do
  assert NO_APP_BEFORE_BOOT
  assert_equal "no application booted: IntegrationTest runs in the bundle (cybertrain test)", NO_APP_MESSAGE
end

test "get, post with nested params, patch, put, delete, head answer the response" do
  ArticlesTest.new.test_requests
end

test "get puts params: in the query string, after any already there" do
  ArticlesTest.new.test_query_params
end

test "cookies persist across requests in one test and not into the next" do
  ArticlesTest.new.test_remember
  assert ArticlesTest.new.cookies.empty?
end

test "assert_response with a symbol, an Integer and the wrong status" do
  ArticlesTest.new.test_statuses
end

test "the top-level forms share the instance forms' checks" do
  t = ArticlesTest.new
  res = t.get("/articles/99")
  assert_response res, :not_found
  message = assert_raises("AssertionFailed") { assert_response res, :success }
  assert_equal "expected response :success, got 404", message
  message = assert_raises("AssertionFailed") { assert_redirected_to res, "/articles" }
  assert_equal "expected a redirect to \"/articles\", got 404", message
  message = assert_raises("AssertionFailed") { assert_response res, :teapot }
  assert_equal "unknown status symbol :teapot", message
end

test "flatten_params encodes brackets and refuses arrays" do
  flat = Cybertrain::Test.flatten_params({ article: { title: "x", tags: { a: "1" } } })
  assert_equal({ "article[title]" => "x", "article[tags][a]" => "1" }, flat)
  assert_equal({ "n" => "1", "s" => "sym", "f" => "1.5", "t" => "true", "no" => "false" },
               Cybertrain::Test.flatten_params({ n: 1, s: :sym, f: 1.5, t: true, no: false }))
  # The narrower form: keys already written with brackets are kept.
  assert_equal({ "article[title]" => "x" }, Cybertrain::Test.flatten_params({ "article[title]" => "x" }))
  assert Cybertrain::Test.flatten_params({}).empty?
  assert_equal({ "q" => "" }, Cybertrain::Test.flatten_params({ q: nil }))
  message = assert_raises(ArgumentError) { Cybertrain::Test.flatten_params({ article: { ids: [1, 2] } }) }
  assert_equal "params: values must be Strings or Hashes (got Array at article[ids])", message
end

test "the bundle's boot silences the request log and turns forgery protection off unless config gives them" do
  assert_equal :none, CONFIG.log_level
  refute CONFIG.csrf
  c = Cybertrain::Config.new
  c.log_level = :debug
  c.log_level_unless_given(:none)
  assert_equal :debug, c.log_level
  d = Cybertrain::Config.new
  d.log_level_unless_given(:none)
  assert_equal :none, d.log_level
end

test "with_forgery_protection turns it on for its block only" do
  UrlTest.new.test_forgery_protection
  assert_equal APP, Cybertrain::Test.app
  refute CONFIG.csrf
  refute CONFIG.csrf_given?
end

test "with_forgery_protection leaves the upload directory and the zone the test set, also when the block fails" do
  root = Cybertrain::BlobStore.root
  zone = Cybertrain::Clock.zone
  begin
    UrlTest.new.test_forgery_protection_keeps_settings
  ensure
    Cybertrain::BlobStore.root = root
    Cybertrain::Clock.zone = zone
  end
end

test "follow_redirect! never sends the Location's fragment" do
  UrlTest.new.test_fragment_redirects
end

test "an assertion failing inside with_forgery_protection puts everything back" do
  message = assert_raises("AssertionFailed") { UrlTest.new.test_failing_inside_forgery_protection }
  assert_equal "expected response :success, got 403", message
  assert_equal APP, Cybertrain::Test.app
  refute CONFIG.csrf
end

test "and the next test's post is accepted" do
  t = ArticlesTest.new
  t.post("/articles", params: { article: { title: "After" } })
  t.assert_response :see_other
  assert_equal ["After"], TITLES
end

test "the backstop after the test restores the application and csrf" do
  strict = Cybertrain::Application.new(router: build_router, url_resolver: resolver).boot
  Cybertrain::Test.app = strict
  CONFIG.csrf = true
  Cybertrain::Test.forgery_restore(APP, false, false).call
  assert_equal APP, Cybertrain::Test.app
  refute CONFIG.csrf
  refute CONFIG.csrf_given?
end

test "*_url helpers are requested and asserted by their path; another host is refused" do
  UrlTest.new.test_urls
end

test "the top-level assert_redirected_to reduces a URL on the test host too" do
  t = ArticlesTest.new
  res = t.get("/go_here")
  assert_redirected_to res, "/articles"
  assert_redirected_to res, "http://localhost:3000/articles"
  res = t.get("/go_away")
  message = assert_raises("AssertionFailed") { assert_redirected_to res, "/x" }
  assert_equal "expected a redirect to \"/x\", got \"https://elsewhere.example/x\"", message
  assert_equal "/a?b", Cybertrain::Test::Client.local_target("http://WWW.example.com/a?b")
  assert_equal "http://www.example.com.evil/a", Cybertrain::Test::Client.local_target("http://www.example.com.evil/a")
  assert_equal "/", Cybertrain::Test::Client.local_target("http://localhost:3000")
end

test "every status Symbol the controller knows, and Rails' :missing" do
  # The two lists are kept by hand (the test layer loads without the
  # Controller): this is where a drift shows.
  Cybertrain::Controller::STATUS_SYMBOLS.each do |sym, code|
    assert_equal [code, code], Cybertrain::Test::Client.status_range(sym)
  end
  assert_equal 66, Cybertrain::Controller::STATUS_SYMBOLS.size
  assert_equal [404, 404], Cybertrain::Test::Client.status_range(:missing)
  t = ArticlesTest.new
  t.get("/articles/99")
  t.assert_response :missing
end

test "Rails' CGI-style header names" do
  assert_equal "accept", Cybertrain::Test.request_header_name("HTTP_ACCEPT")
  assert_equal "x-token", Cybertrain::Test.request_header_name("HTTP_X_TOKEN")
  assert_equal "content-type", Cybertrain::Test.request_header_name("CONTENT_TYPE")
  assert_equal "content-length", Cybertrain::Test.request_header_name("CONTENT_LENGTH")
  assert_equal "X-Token", Cybertrain::Test.request_header_name("X-Token")
end

test "Date, Time, Float, Integer, booleans and nil in params: are sent as the casts read them back" do
  TypedParamsTest.new.test_typed_params
end

test "as: :json sends post, patch, put and delete params as a JSON body" do
  JsonTest.new.test_json
end

test "an Array in params: is sent as a list, key[] once a value, as a form sends it" do
  ListTest.new.test_lists
end

test "fixture_file_upload in params: sends post, patch and put as multipart/form-data" do
  UploadTest.new.test_uploads
end

test "a String params: is the body itself, labelled by the headers or by as:" do
  RawBodyTest.new.test_raw_body
end

test "response.parsed_body reads a JSON body, and answers any other as its text" do
  RawBodyTest.new.test_parsed_body
end

test "headers: { \"REMOTE_ADDR\" => ip } sets the address one request comes from" do
  AddressTest.new.test_remote_addr
end

Cybertrain::Test.run!
