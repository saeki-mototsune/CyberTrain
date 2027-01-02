require "stringio"
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/encryptor"
require "cybertrain/test/client"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/durations"
require "cybertrain/rails_names"
require_relative "support/schema_tables"
require_relative "fixtures/gen_app/db/schema"
require_relative "fixtures/gen_app/gen/models/comment"
require_relative "fixtures/gen_app/gen/models/post"
require_relative "fixtures/gen_app/gen/concerns/models/concerns/visible"
require_relative "fixtures/gen_app/app/models/comment"
require_relative "fixtures/gen_app/app/models/post"

# Rails' forms of fresh_when, stale? and expires_in, the directives of
# response.cache_control, and what an ETag stands for (docs/design.md D271).
# test/http_caching.rb has the conditional request itself. SQLite is FFI, so
# the snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def statements = Cybertrain::DB.with { |c| c.statements_run }

STAMP = 1_700_000_000

# No record, but with a cache_key of its own.
class Timeline
  def initialize(day) = @day = day

  def cache_key = "timeline/#{@day}"
end

class CacheFormsController < Cybertrain::Controller
  def controller_path = "cache_forms"

  # One action for each name: the test says which with ?form=.
  def show
    post = Post.first
    at = Time.at(STAMP).utc
    case params[:form].to_s
    when "record" then fresh_when post
    when "nil record" then fresh_when Post.find_by(title: "none")
    when "relation" then fresh_when(Post.where("views >= ?", 1).order(:id))
    when "relation one" then fresh_when(Post.where("views >= ?", 2).order(:id))
    when "relation select" then fresh_when(Post.where("views >= ?", 1).select(:published_on))
    when "relation distinct" then fresh_when(Post.where("views >= ?", 1).select(:id, :title).distinct)
    when "relation limit" then fresh_when(Post.order(:id).limit(1))
    when "list" then fresh_when(Post.where("views >= ?", 1).order(:id).to_a)
    when "parts" then fresh_when etag: [post, "u1"], last_modified: at, public: true, template: false
    when "parts u2" then fresh_when etag: [post, "u2"], last_modified: at, public: true, template: false
    when "strong" then fresh_when strong_etag: "v1"
    when "weak" then fresh_when weak_etag: "v1"
    when "etag" then fresh_when etag: "v1"
    when "no template" then fresh_when etag: "v1", template: false
    when "timeline" then fresh_when Timeline.new(3)
    when "control" then fresh_when etag: "v1", cache_control: { max_age: 60, stale_while_revalidate: 300 }
    when "control none" then fresh_when etag: "v1", cache_control: {}
    when "no store" then fresh_when etag: "v1", cache_control: { no_store: true }
    when "stale" then return (render plain: "body" if stale?(post, public: true))
    when "stale twice"
      render plain: "body" if stale?(etag: "v1")
      return render(plain: "again")
    when "not a time" then fresh_when etag: "v1", last_modified: "yesterday"
    when "relation twice"
      posts = Post.where("views >= ?", 1).order(:id)
      fresh_when(posts, etag: [posts, "u1"])
    when "day" then fresh_when etag: DateTime.new(2026, 1, 2, 9, 5, 6), last_modified: DateTime.new(2026, 1, 2, 9, 5, 6)
    when "param" then fresh_when etag: params[:tag]
    end
    render plain: "body" unless performed?
  end

  def lifetime
    case params[:form].to_s
    when "full"
      expires_in 3600, public: true, must_revalidate: true, stale_while_revalidate: 60, stale_if_error: 120,
                       immutable: true
    when "duration" then expires_in 1.hour
    when "month" then expires_in 1.month
    when "twice"
      expires_in 60, public: true
      expires_in 30
    when "extra" then expires_in 60, "s-maxage": 10
    when "now" then expires_now
    when "store" then no_store
    when "store then in"
      no_store
      expires_in 60
    when "in then store"
      expires_in 60, public: true
      no_store
    when "understand" then must_understand
    when "in then public"
      expires_in 60
      fresh_when etag: "v1", public: true
    when "forever" then return http_cache_forever(public: true) { render plain: "forever" }
    when "forever private" then return http_cache_forever { render plain: "forever" }
    end
    render plain: "body" unless performed?
  end

  def control
    case params[:form].to_s
    when "replace" then response.cache_control.replace(private: true, no_store: true)
    when "set"
      response.cache_control[:public] = true
      response.cache_control[:max_age] = 10
    when "merge" then response.cache_control.merge!(max_age: 5, extras: ["s-maxage=9"])
    when "header" then headers["Cache-Control"] = "public, no-cache"
    when "header last"
      expires_in 60
      headers["Cache-Control"] = "public, no-cache"
    when "header first"
      headers["Cache-Control"] = "public, max-age=5"
      expires_in 60
    when "header gone"
      response.headers["Cache-Control"] = "public"
      response.headers["Cache-Control"] = nil
      response.cache_control.replace(no_store: true)
    when "delete"
      expires_in 60, public: true
      response.cache_control.delete(:public)
    when "read"
      expires_in 60, public: true
      seen = response.cache_control
      return render(plain: "#{seen[:max_age]} #{seen[:public]} #{seen[:no_store].inspect} #{seen.empty?}")
    when "unknown" then response.cache_control[:max_agee] = 1
    when "split" then response.cache_control[:extras] = ["a\r\nX-Evil: 1"]
    when "split param" then expires_in 60, "s-maxage": params[:value]
    end
    render plain: "body"
  end
end

def show(form, headers = {}) = answer_of("show", form, headers)

ACTIONS = Cybertrain::Router.new
ACTIONS.get("/show", "show") { |ctx| CacheFormsController.new(ctx).process(:show) { |c| c.show } }
ACTIONS.get("/lifetime", "lifetime") { |ctx| CacheFormsController.new(ctx).process(:lifetime) { |c| c.lifetime } }
ACTIONS.get("/control", "control") { |ctx| CacheFormsController.new(ctx).process(:control) { |c| c.control } }

def answer_of(action, form, headers = {}, more = "")
  Cybertrain::Test::Client.new(ACTIONS).get("/#{action}?form=#{form.gsub(" ", "%20")}#{more}", headers)
end

def cache_of(form) = answer_of("control", form).header("Cache-Control").to_s

def life_of(form) = answer_of("lifetime", form).header("Cache-Control").to_s

def tag_of(form) = show(form).header("ETag").to_s

def seed_posts
  Cybertrain::DB.with { |c| c.exec_script("DELETE FROM comments; DELETE FROM posts;") }
  Post.create(title: "A", views: 1)
  Post.create(title: "B", views: 2)
  nil
end

test "a record alone gives the ETag and the Last-Modified" do
  seed_posts
  res = show("record")
  assert_equal 200, res.status
  assert_equal Cybertrain::Request.http_date(Post.first.updated_at), res.header("Last-Modified")
  tag = res.header("ETag").to_s
  assert_equal 304, show("record", { "If-None-Match" => tag }).status
  Post.first.update(title: "A2")
  refute tag == tag_of("record")
  assert_nil show("nil record").header("ETag")
  assert_nil show("nil record").header("Last-Modified")
end

test "a relation is a count and a time, and its rows are not loaded" do
  seed_posts
  before = statements
  tag = tag_of("relation")
  # Post.first of the action is one of them.
  assert_equal 3, statements - before
  assert_equal tag, tag_of("relation")
  refute tag == tag_of("relation one")
  assert_equal Cybertrain::Request.http_date(Post.order(:id).to_a[1].updated_at), show("relation").header("Last-Modified")
  before = statements
  twice = tag_of("relation twice")
  assert_equal 3, statements - before
  refute twice == tag
  assert_equal twice, tag_of("relation twice")
  Post.create(title: "C", views: 3)
  refute twice == tag_of("relation twice")
  more = tag_of("relation")
  refute tag == more
  Post.order(:id).to_a[1].update(title: "B2")
  refute more == tag_of("relation")
end

test "a relation that selects columns counts its records, not their values" do
  seed_posts
  newest = Cybertrain::Request.http_date(Post.order(:id).to_a[1].updated_at)
  # No post has a published_on: count alone would answer 0.
  tag = tag_of("relation select")
  assert_equal newest, show("relation select").header("Last-Modified")
  several = tag_of("relation distinct")
  assert_equal newest, show("relation distinct").header("Last-Modified")
  one = tag_of("relation limit")
  Post.create(title: "C", views: 3)
  refute tag == tag_of("relation select")
  refute several == tag_of("relation distinct")
  assert_equal one, tag_of("relation limit")
end

test "a list of records changes with each of them" do
  seed_posts
  tag = tag_of("list")
  assert_equal tag, tag_of("list")
  refute show("list").header("Last-Modified").nil?
  Post.order(:id).to_a[1].update(title: "B2")
  refute tag == tag_of("list")
end

test "a list of parts, strong and weak, and the template's part" do
  seed_posts
  refute tag_of("parts") == tag_of("parts u2")
  res = show("parts")
  assert_equal Cybertrain::Request.http_date(Time.at(STAMP).utc), res.header("Last-Modified")
  assert_equal "max-age=0, public, must-revalidate", res.header("Cache-Control")
  assert_equal "W/#{tag_of("strong")}", tag_of("weak")
  assert_equal tag_of("weak"), tag_of("etag")
  Cybertrain::Assets.install(Cybertrain::Assets.empty_resolver, "{\"imports\":{}}", Array.new(0) { "" }, "0123")
  with_build = [tag_of("etag"), tag_of("no template")]
  Cybertrain::Assets.install(Cybertrain::Assets.empty_resolver, "{\"imports\":{}}", Array.new(0) { "" })
  refute with_build[0] == tag_of("etag")
  assert_equal with_build[1], tag_of("no template")
  refute tag_of("etag") == tag_of("timeline")
end

test "etag_key keeps values apart" do
  key = Cybertrain::EtagKey
  seen = [key.etag_key(["a/b"]), key.etag_key(["a", "b"]), key.etag_key([["a"], "b"]), key.etag_key(["a", ["b"]]),
          key.etag_key([nil, "a"]), key.etag_key(["", "a"]), key.etag_key({ "a" => nil }), key.etag_key({ "a" => "" }),
          key.etag_key("a"), key.etag_key(1), key.etag_key(1.5), key.etag_key(true), key.etag_key(:b),
          key.etag_key(Time.at(STAMP)), key.etag_key(Date.new(2026, 1, 2)), key.etag_key(1..2)]
  assert_equal seen.size, seen.uniq.size
  refute key.etag_key(DateTime.new(2026, 1, 2, 3)) == key.etag_key(DateTime.new(2026, 1, 2, 9))
  mixed = key.etag_key(["\xFF".b, "é"])
  refute mixed == key.etag_key(["\xFE".b, "é"])
  assert_equal "timeline/3", key.etag_key(Timeline.new(3))
  assert_equal key.etag_key(Time.at(STAMP)), key.etag_key(Time.at(STAMP).utc)
end

test "cache_control: of fresh_when" do
  seed_posts
  assert_equal "max-age=60, private, stale-while-revalidate=300", show("control").header("Cache-Control")
  assert_equal "max-age=0, private, must-revalidate", show("control none").header("Cache-Control")
  assert_equal "no-store", show("no store").header("Cache-Control")
end

test "stale? answers 304, and a render after it is a second answer" do
  seed_posts
  res = show("stale")
  assert_equal "body", res.body
  assert_equal 304, show("stale", { "If-None-Match" => res.header("ETag").to_s }).status
  tag = tag_of("etag")
  assert_raises("Cybertrain::DoubleRenderError") { show("stale twice", { "If-None-Match" => tag }) }
  assert_raises("Cybertrain::DoubleRenderError") { show("stale twice") }
end

test "a parameter of any shape is a part of the ETag, not a header" do
  tags = ["&tag=a", "&tag%5B%5D=a", "&tag%5Bx%5D=a", "&tag=a%0D%0AX-Evil:1"].map do |more|
    res = answer_of("show", "param", {}, more)
    assert_nil res.header("X-Evil")
    res.header("ETag").to_s
  end
  assert_equal 4, tags.uniq.size
  tags.each { |tag| assert_equal 36, tag.bytesize }
  assert_nil answer_of("show", "param").header("ETag")
end

test "last_modified: takes a time" do
  assert_equal "Fri, 02 Jan 2026 09:05:06 GMT", show("day").header("Last-Modified")
  assert_equal 200, show("day", { "If-Modified-Since" => "Fri, 02 Jan 2026 03:04:00 GMT" }).status
  msg = assert_raises("ArgumentError") { show("not a time") }
  assert_includes msg, "last_modified: must be a Time, got String"
end

test "expires_in" do
  ["full", "duration", "twice", "extra", "store then in", "in then store", "in then public"].each do |form|
    puts "#{form}: #{life_of(form)}"
  end
  assert_equal "max-age=3600, public, must-revalidate, stale-while-revalidate=60, stale-if-error=120, immutable", life_of("full")
  assert_equal "max-age=3600, private", life_of("duration")
  assert_equal "max-age=2629746, private", life_of("month")
  refute answer_of("lifetime", "duration").header("Date").nil?
end

test "expires_now, no_store, must_understand and http_cache_forever" do
  assert_equal "no-cache", life_of("now")
  assert_equal "no-store", life_of("store")
  puts "must_understand: #{life_of("understand")}"
  res = answer_of("lifetime", "forever")
  assert_equal "forever", res.body
  puts "forever: #{res.header("Cache-Control")}"
  assert_equal "Sat, 01 Jan 2011 00:00:00 GMT", res.header("Last-Modified")
  again = answer_of("lifetime", "forever", { "If-None-Match" => res.header("ETag").to_s })
  assert_equal 304, again.status
  assert_includes life_of("forever private"), "private"
end

test "response.cache_control and the header itself" do
  ["replace", "set", "merge", "header", "header last", "header first", "header gone", "delete"].each do |form|
    puts "#{form}: #{cache_of(form)}"
  end
  assert_equal "public, no-cache", cache_of("header last")
  assert_equal "60 true nil false", answer_of("control", "read").body
  assert_equal "max-age=0, private, must-revalidate", Cybertrain::Response.new.then { |r| r.cache_control.revalidate__cache(false); r.header("Cache-Control") }
end

test "a name that is no directive, and a line end, are refused" do
  msg = assert_raises("ArgumentError") { cache_of("unknown") }
  assert_includes msg, "max_agee"
  assert_raises("ArgumentError") { cache_of("split") }
  assert_raises("ArgumentError") { answer_of("control", "split param", {}, "&value=1%0D%0AX-Evil:%201") }
end

Cybertrain::Test.run!
