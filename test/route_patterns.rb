require "cybertrain/test"
require "cybertrain/router"
require "cybertrain/generator/url_support"

# The paths of routes that are more than text and whole segments: what the
# router takes, what a helper writes, and that one is the inverse of the other.
# The expected values are those of Rails 8.1.1 (Journey) for the same path and
# options, unless a line says otherwise.
def segments_of(path)
  path.split("/").reject { |part| part.empty? }.map { |part| URI.decode_www_form_component(part.gsub("+", "%2B")) }
end

# "name=ada format=json", "-" for no match.
def taken(route, path)
  given = segments_of(path)
  captured = route.match("GET", given)
  return "-" if captured.nil?

  out = Array.new(0) { "" }
  captured.each_key { |name| out << "#{name}=#{captured[name]}" }
  extension = route.matched_extension(given)
  out << ".#{extension}" unless extension.empty? || captured.key?("format")
  out.empty? ? "yes" : out.join(" ")
end

def drawn(pattern, takes_format = true)
  Cybertrain::Route.new("GET", pattern, "", ->(ctx) { ctx.nil? }, takes_format)
end

def show(route, paths)
  puts route.path_pattern
  paths.each { |path| puts "  #{path} #{taken(route, path)}" }
end

test "the parts of a pattern" do
  ["/posts/:id", "/@:name", "/:year-:month", "/files/*path/edit", "/posts(/:page)", "/a(/b(/:c))/d", "/x\\:y", "/a*b"].each do |text|
    pattern = Cybertrain::RoutePattern.new(text)
    puts "#{text}: #{pattern.segment_names.join(",")} #{pattern.required_names.join(",")} " \
         "#{pattern.by_parts? ? "whole" : "text"} #{pattern.pattern_variants.map { |one| one.pattern_text }.join(" ")}"
  end
  puts ["/posts/", "//a//b", "/posts/(:id)", "(:locale)", "/(:l)/x", ""].map { |text| Cybertrain::RoutePattern.tidy(text) }.join(" ")
  puts ["/:", "/a(", "/a)", "/*"].map { |text| Cybertrain::RoutePattern.new(text).pattern_problem }.join("; ")
end

test "a segment between other text" do
  show(drawn("/@:name"), ["/@ada", "/@ada.json", "/@", "/ada", "/@a%2Fb", "/@a/b", "/@%E6%97%A5"])
  show(drawn("/:id.png"), ["/7.png", "/7.png.json", "/7.jpg", "/.png", "/a.b.png"])
  show(drawn("/:year-:month"), ["/2026-12", "/2026-12-24", "/2026", "/-12"])
  show(drawn("/v:ver/z"), ["/v2/z", "/v/z", "/v2/z.xml"])
  show(drawn("/\u00E9/:id"), ["/%C3%A9/1", "/e/1"])
end

test "parts that may be missing" do
  show(drawn("/posts(/:page)"), ["/posts", "/posts/2", "/posts/2.json", "/posts.json", "/posts/2/3"])
  show(drawn("/a(/b(/:c))/d"), ["/a/d", "/a/b/d", "/a/b/1/d", "/a/1/d"])
  show(drawn("(/:locale)/about"), ["/about", "/fr/about", "/fr/x/about"])
  show(drawn("/s/:id(-:slug)"), ["/s/1", "/s/1-a", "/s/1-a-b", "/s/1-"])
  show(drawn("/(:x)"), ["/", "/a", "/a/b"])
end

test "a glob in the middle, and two" do
  show(drawn("/files/*path/edit"), ["/files/a/edit", "/files/a/b/edit", "/files/edit", "/files/a/edit/edit", "/files/a.b/edit.json"])
  show(drawn("/w(/*any)"), ["/w", "/w/a/b", "/w/a/b.json"])
  show(drawn("/:a/*b/*c"), ["/1/2/3", "/1/2/3/4", "/1/2"])
  show(drawn("/w(/*any)", false), ["/w/a/b.json"])
end

test "extensions and constraints" do
  show(drawn("/x.:format", false), ["/x.json", "/x", "/x.a.b"])
  show(drawn("/x.:format", false).constrain("format", /\A(?:.+)\z/), ["/x.a.b"])
  show(drawn("/@:name").take_formats(/\A(?:json|xml)\z/), ["/@ada.json", "/@ada.html", "/@ada"])
  # A pattern says what the segment is, a "." included.
  show(drawn("/domains/:name").constrain("name", /\A(?:[^\/]+)\z/), ["/domains/example.com", "/domains/a", "/domains/a%2Fb"])
  show(drawn("/domains/:name").constrain("name", /\A(?:[^\/]+?)\z/), ["/domains/example.com"])
  show(drawn("/s/:id/x").constrain("id", /\A(?:(\d)(\d+)|N\d)\z/i), ["/s/12/x", "/s/n1/x", "/s/n/x", "/s/12/x.json"])
  show(drawn("/:a-:b").constrain("a", /\A(?:(x)|y)\z/).constrain("b", /\A(?:\d+)\z/), ["/x-1", "/y-22.js", "/z-1", "/x-a"])
end

test "a slash within a value meets the segment's constraint too" do
  show(drawn("/f/:name").constrain("name", /\A(?:[^\/.]+)\z/), ["/f/a", "/f/a%2Fb", "/f/..%2F..%2Fetc%2Fpasswd"])
  show(drawn("/f/:name").constrain("name", /\A(?:[a-z.\/]+|x.y)\z/), ["/f/a%2Fb", "/f/a/b", "/f/x%2Fy", "/f/A%2Fb"])
  show(drawn("/f/:name-:id").constrain("id", /\A(?:\d+)\z/), ["/f/a%2Fb-1", "/f/a-1%2F2"])
end

test "no character of a client is a slash" do
  show(drawn("/@:name"), ["/@a%EF%BF%BFb", "/@a%EF%BF%BFb%2Fc", "/@a%EE%80%80b%2Fc", "/@%EE%80%80%EE%80%81%2F%EE%80%83"])
end

test "several globs: the first takes as little as it can" do
  show(drawn("/*a/x/*b"), ["/1/x/2", "/1/x/x/2.json", "/x/x/x/x", "/x/x", "/1/2", "/\u00E9/x/\u00E9%2F1"])
  show(drawn("/*a/x/*b", false), ["/1/x/2/x/3.json", "/x/x/x/x"])
  show(drawn("/*a/x(/*b/:c)/y"), ["/1/x/y", "/1/x/2/3/y", "/1/x/2/y", "/1/x/2/3/x/y.js"])
  show(drawn("/*a/-:s-/*b").take_formats(/\A(?:tar\.gz)\z/), ["/1/-2-/3.tar.gz", "/1/-2-/3.gz", "/1/--/-2-/3"])
  show(drawn("/*a/*b.:format", false), ["/1/2/3.json", "/1/2"])
end

test "several globs of a long path take no longer than one" do
  three = drawn("/*a/x/*b/x/*c/y")
  long = Array.new(20_000) { "x" }
  found = three.match("GET", long + ["y"])
  puts three.match("GET", long).nil?, found.nil? ? "-" : "#{found["a"]} #{found["b"]} #{found["c"].to_s.size}"
  ["/*a:s-(*b)-:t/q", "/:a-:b-:c/q", "/*a(/:b)(/:c)/q"].each do |pattern|
    route = drawn(pattern)
    ["a-" * 20_000, "." * 40_000, "-" * 40_000].each { |segment| print route.match("GET", [segment, "Q"]).nil?, " " }
    puts route.match("GET", ["a-" * 20_000 + "b", "q"]).nil?
  end
end

test "every verb" do
  route = Cybertrain::Route.new("ANY", "/x", "", ->(ctx) { ctx.nil? })
  puts ["GET", "HEAD", "POST", "PROPFIND"].map { |verb| route.match(verb, ["x"]).nil? ? "-" : "yes" }.join(" ")
end

# --- what a helper writes -------------------------------------------------------

NO = { page: 2 }
NO.clear

def written(path, args, options = NO)
  path.drawn_path(args, options)
rescue ArgumentError => e
  e.message
end

test "the path of a helper" do
  top = DRAWN_TOP
  puts written(top, []), written(top, ["week"]), written(top, [nil]), written(top, [7], { page: 2 })
  puts written(top, [{ page: 2 }]), written(top, [], { length: "a b", format: :json }), written(top, [""])
  user = Cybertrain::Gen::DrawnPath.new("/@:name", "users#show").constrain("name", /\A(?:[a-z]+)\z/)
  puts written(user, ["ada"]), written(user, []), written(user, ["A1"]), written(user, [], { name: "eve", anchor: "x" })
  day = Cybertrain::Gen::DrawnPath.new("/\u00E9t\u00E9/:year-:month", "days#show")
  puts written(day, [2026, 12]), written(day, [2026]), written(day, ["a/b", "\u65E5"])
  nested = Cybertrain::Gen::DrawnPath.new("/a(/b(/:c))/d", "a#b")
  puts written(nested, []), written(nested, [1])
end

test "a value more than the path has" do
  user = Cybertrain::Gen::DrawnPath.new("/@:name", "users#show")
  puts assert_raises("ArgumentError") { user.drawn_path(["ada"], 3) }
  puts assert_raises("ArgumentError") { Cybertrain::Gen.with_options("/posts/1", :json) }
end

test "defaults: fewer arguments pass over them, a part at the end is left out" do
  pages = Cybertrain::Gen::DrawnPath.new("/posts(/:page)", "posts#index").with_param("page", "1").with_param("kind", "all")
  puts written(pages, []), written(pages, [1]), written(pages, [2]), written(pages, [], { kind: "all" }), written(pages, [], { kind: "x" })
  puts written(pages, [1], { format: "json" })
  both = Cybertrain::Gen::DrawnPath.new("/:locale/:id", "a#b").with_param("locale", "en")
  puts written(both, [3]), written(both, ["fr", 3]), written(both, [])
  plain = Cybertrain::Gen::DrawnPath.new("/@:name", "a#b").without_format
  puts written(plain, ["a"], { format: "json" })
end

LOCALE = Cybertrain::Gen::DrawnPath.new("(/:locale)/articles/:id", "articles#show").constrain("locale", /\A(?:en|ja)\z/).carry("locale")

test "a value for each segment a path needs, and none for the optional one" do
  assert_equal "/articles/4", written(LOCALE, [4])
  assert_equal "/ja/articles/4", written(LOCALE, ["ja", 4])
  assert_equal "/ja/articles/4", written(LOCALE, [4], { locale: "ja" })
  assert_equal "/articles/4?page=2", written(LOCALE, [4], { page: 2 })
  nested = Cybertrain::Gen::DrawnPath.new("(/:locale)/articles/:article_id/comments/:id", "comments#show")
  assert_equal "/articles/4/comments/5", written(nested, [4, 5])
  assert_equal "/en/articles/4/comments/5", written(nested, ["en", 4, 5])
  # Not a value for each: the order of the path, as before.
  about = Cybertrain::Gen::DrawnPath.new("(/:locale)/about", "pages#about")
  assert_equal "/ja/about", written(about, ["ja"])
end

test "a segment of the request's own path" do
  ja = { "locale" => "ja", "id" => "9" }
  assert_equal "/ja/articles/4", LOCALE.drawn_path([4], {}, ja)
  assert_equal "/en/articles/4", LOCALE.drawn_path([4], { locale: "en" }, ja)
  assert_equal "/articles/4", LOCALE.drawn_path([4], { locale: nil }, {})
  # As Rails: what the path needs is not taken from the request here.
  assert_raises("ArgumentError") { LOCALE.drawn_path([], {}, ja) }
  # Without the scope's own option only before a segment that is given.
  plain = Cybertrain::Gen::DrawnPath.new("(/:locale)/about(/:page)", "pages#about")
  assert_equal "/about", plain.drawn_path([], {}, ja)
  assert_equal "/ja/about/2", plain.drawn_path([], { page: 2 }, ja)
  assert_equal "/ja/articles/4", LOCALE.drawn_path([4], { _recall: ja })
end

test "a glob and a first segment never name a host" do
  any = Cybertrain::Gen::DrawnPath.new("/(*any)", "a#b")
  puts written(any, ["/evil.example/x"]), written(any, ["a/b c"]), written(any, ["//"]), written(any, [])
  first = Cybertrain::Gen::DrawnPath.new("(/:a)(/:b)", "a#b")
  puts written(first, ["/evil.example"]), written(first, ["", "evil.example"])
end

DRAWN_TOP = Cybertrain::Gen::DrawnPath.new("/top(/:length)", "topics#top")

# --- one is the inverse of the other ----------------------------------------------

# A generator of numbers of its own, the same compiled and under CRuby.
class Dice
  def initialize(seed)
    @state = seed
  end

  def roll(sides)
    @state = (@state * 1_103_515_245 + 12_345) % 2_147_483_648
    (@state / 65_536) % sides
  end
end

VALUES = ["a", "1", "a.b", "a/b", "a-b", "@x", "%", "a%2Fb", "\u00E9", "a b", "", ".x", "x_y", "A+B", "\u65E5\u672C", "-", "/",
          "//e.x", "/a", "png", "a?b", "a#b", ";", "~", "*", "(x)", "a:b"].freeze
PATTERNS = ["/@:name", "/:id.png", "/:year-:month", "/files/*path/edit", "/posts(/:page)", "/a(/b(/:c))/d", "(/:x)/y", "/w(/*any)",
            "/v:ver/z", "/x/:a/*b/*c", "/s/:id(-:slug)", "/\u00E9/:id(.:kind)", "/f_(:p)_v(:q)", "/n/:a(/:b(/:c))"].freeze

# "same", "raised", or "other": the path means other values in Rails too,
# since one of them holds what ends the segment.
def there_and_back(pattern, values)
  names = Cybertrain::RoutePattern.new(pattern).segment_names
  path = Cybertrain::Gen::DrawnPath.new(pattern, "a#b")
  begin
    text = path.drawn_path(values, NO)
  rescue ArgumentError
    return "raised"
  end
  assert !text.start_with?("//"), text
  found = drawn(pattern).match("GET", segments_of(text))
  same = !found.nil?
  names.each_with_index do |name, i|
    given = values[i].to_s
    # A glob has no empty parts.
    given = given.split("/").reject { |part| part.empty? }.join("/") if path.drawn_pattern.glob_name?(name)
    same = false if !found.nil? && found[name].to_s != given
  end
  return "same" if same

  # Each has a ".", a "-" or "_v" that the pattern reads, or a value after
  # an empty one, which is left out with its part.
  plain = values.all? { |value| !value.empty? && !value.include?(".") && !value.include?("-") && !value.include?("/") }
  # "/s/1-a" may be the id "1-a", which :id takes first.
  assert !plain || pattern.include?("(-"), "#{pattern} #{values.inspect}: #{text}"
  "other"
end

test "what the router reads of a helper's path is what the helper was given" do
  dice = Dice.new(20_261_228)
  PATTERNS.each do |pattern|
    size = Cybertrain::RoutePattern.new(pattern).segment_names.size
    counts = [0, 0, 0]
    200.times do
      values = Array.new(0) { "" }
      size.times { values << VALUES[dice.roll(VALUES.size)] }
      counts[["same", "raised", "other"].index(there_and_back(pattern, values)).to_i] += 1
    end
    puts "#{pattern}: #{counts[0]} the same, #{counts[1]} raised, #{counts[2]} another reading"
  end
end

test "a constraint without anchors, which only Ruby code makes, sees the whole of its segment" do
  route = Cybertrain::Route.new("GET", "/a/:x/:y", "", ->(ctx) { ctx.nil? }, false).constrain("x", /\d/)
  found = ["/a/1.5/2", "/a/1/2.5"].map do |path|
    params = route.match("GET", segments_of(path))
    params.nil? ? "none" : "#{params["x"]} #{params["y"]}"
  end
  assert_equal "1.5 2, 1 2.5", found.join(", ")
  assert_nil route.match("GET", segments_of("/a/b.c/2"))
end

Cybertrain::Test.run!
