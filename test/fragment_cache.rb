require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/session"
require "cybertrain/cache"

# Fragment caching (docs/design.md D153): Model#cache_key and
# cache_key_with_version, and the template `cache` / `cache_if` /
# `cache_unless` helpers over Cybertrain::Cache, with the template's digest
# in the key, Russian-doll nesting and Config#perform_caching. Cache links
# SQLite through FFI, so the snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).

# Each read of a title, so a test sees whether a block rendered.
READS = Array.new(0) { "" }

class FragmentCacheArticle < Cybertrain::Model
  def initialize(id, title, updated_at)
    super()
    set_id(id)
    mark_persisted! if id > 0
    @title = title
    @updated_at = updated_at
  end

  def model_name = "Article"

  def touch_at(time)
    @updated_at = time
    nil
  end

  def read_attribute(name)
    case name
    when :id then @id
    when :title
      READS << @title
      @title
    when :updated_at then @updated_at
    else nil
    end
  end
end

Cybertrain::DB.connect(":memory:", size: 1)

def helpers
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/", { "host" => "example.test" }, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "T0K" })
  Cybertrain::Template::Helpers.new(Cybertrain::Controller.new(ctx))
end

def render(src, article, name = "articles/show.html.erb")
  env = {}
  env["article"] = article
  template = Cybertrain::Template::Template.parse(src, name)
  Cybertrain::Template::Interpreter.new(helpers).render(template, env)
end

def at(hour) = Time.utc(2026, 12, 15, hour, 0, 0)

setup do
  Cybertrain.config.perform_caching = true
  READS.clear
end

teardown do
  Cybertrain.config.perform_caching = false
end

test "cache_key, cache_version and cache_key_with_version, as Rails'" do
  a = FragmentCacheArticle.new(3, "x", Time.utc(2026, 12, 15, 9, 0, 0, 123456))
  assert_equal "articles/3", a.cache_key
  assert_equal "20261215090000123456", a.cache_version
  assert_equal "articles/3-20261215090000123456", a.cache_key_with_version
  assert_equal "articles/new", FragmentCacheArticle.new(0, "x", nil).cache_key
  assert_equal "articles/new", FragmentCacheArticle.new(0, "x", nil).cache_key_with_version
end

test "cache renders once and answers the stored fragment while the record is unchanged" do
  a = FragmentCacheArticle.new(1, "One", at(9))
  src = "<% cache article do %><p><%= article.title %></p><% end %>"
  assert_equal "<p>One</p>", render(src, a)
  assert_equal "<p>One</p>", render(src, a)
  assert_equal ["One"], READS
  a.touch_at(at(10))
  assert_equal "<p>One</p>", render(src, a)
  assert_equal ["One", "One"], READS
end

test "the key holds the template's name and digest: another template or an edit renders again" do
  a = FragmentCacheArticle.new(2, "Two", at(9))
  render("<% cache article do %><%= article.title %><% end %>", a)
  render("<% cache article do %><%= article.title %><% end %>", a, "articles/index.html.erb")
  render("<% cache article do %><b><%= article.title %></b><% end %>", a)
  assert_equal ["Two", "Two", "Two"], READS
  digest = Cybertrain::Template::Template.digest_of("<% cache article do %><%= article.title %><% end %>")
  key = "views/articles/show:#{digest}/articles/2-20261215090000000000"
  assert_equal "Two", Cybertrain::Cache.read(key)
end

test "Russian dolls: an outer fragment keyed on the parent holds inner ones" do
  a = FragmentCacheArticle.new(4, "Four", at(9))
  src = "<% cache ['v1', article] do %>[<% cache article do %><%= article.title %><% end %>]<% end %>"
  assert_equal "[Four]", render(src, a)
  assert_equal "[Four]", render(src, a)
  assert_equal ["Four"], READS
  assert_equal "<i>Four</i>", render("<%= cache(article, skip_digest: true) do %><i><%= article.title %></i><% end %>", a)
end

test "cache_if, cache_unless, a String key, expires_in: and perform_caching off" do
  a = FragmentCacheArticle.new(5, "Five", at(9))
  render("<% cache_if false, article do %><%= article.title %><% end %>", a)
  render("<% cache_if false, article do %><%= article.title %><% end %>", a)
  render("<% cache_unless true, article do %><%= article.title %><% end %>", a)
  assert_equal 3, READS.size
  render("<% cache 'sidebar', expires_in: 60 do %><%= article.title %><% end %>", a)
  render("<% cache 'sidebar', expires_in: 60 do %><%= article.title %><% end %>", a)
  assert_equal 4, READS.size
  Cybertrain.config.perform_caching = false
  render("<% cache article do %><%= article.title %><% end %>", a)
  render("<% cache article do %><%= article.title %><% end %>", a)
  assert_equal 6, READS.size
end

test "cache without a block, with two keys or an unknown option raises" do
  a = FragmentCacheArticle.new(6, "Six", at(9))
  error = "Cybertrain::Template::RuntimeError"
  assert_includes assert_raises(error) { render("<%= cache article %>", a) }, "cache takes a block"
  assert_includes assert_raises(error) { render("<% cache article, 1 do %>x<% end %>", a) }, "one key"
  assert_includes assert_raises(error) { render("<% cache article, race: 1 do %>x<% end %>", a) },
                  "cache takes expires_in: and skip_digest: (got race:)"
end

Cybertrain::Test.run!
