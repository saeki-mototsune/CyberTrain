require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/router"
require "cybertrain/app"
require "cybertrain/test/client"
require "fileutils"
require "tmpdir"

# cybertrain/controller links SQLite through FFI, so this program cannot run
# under CRuby: its snapshot comes from the compiled binary (spikes/NOTES.md
# rule 23).
#
# allow_browser (docs/design.md D256): the browsers a User-Agent names, the
# versions `:modern` and a Hash take, and what a refused one is answered.

AGENTS = {
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36" =>
    "chrome 120.0.0.0",
  "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/118.0.0.0 Mobile Safari/537.36" =>
    "chrome 118.0.0.0",
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/119.0.0.0 Safari/537.36 " \
  "Edg/119.0.0.0" => "edge 119.0.0.0",
  "Mozilla/5.0 (Windows NT 10.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/118.0.0.0 Safari/537.36 OPR/104.0.0.0" =>
    "opera 104.0.0.0",
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Safari/605.1.15" =>
    "safari 17.2",
  "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 " \
  "Mobile/15E148 Safari/604.1" => "safari 16.6",
  "Mozilla/5.0 (iPhone; CPU iPhone OS 17_4_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/21E236" =>
    "safari 17.4.1",
  "Mozilla/5.0 (X11; Linux x86_64; rv:120.0) Gecko/20100101 Firefox/120.0" => "firefox 120.0",
  "Mozilla/5.0 (Windows NT 10.0; WOW64; Trident/7.0; rv:11.0) like Gecko" => "ie 11.0",
  "Mozilla/4.0 (compatible; MSIE 8.0; Windows NT 6.1)" => "ie 8.0",
  "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)" => " ",
  "curl/8.5.0" => "curl 8.5.0",
  "" => " ",
  "not a product" => " "
}

OLD_CHROME = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/119.0.0.0 Safari/537.36"
NEW_CHROME = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
OLD_FIREFOX = "Mozilla/5.0 (X11; Linux x86_64; rv:100.0) Gecko/20100101 Firefox/100.0"

class ModernPagesController < Cybertrain::Controller
  allow_browser versions: :modern, except: :health

  def show = render plain: "modern"
  def health = render plain: "ok"
end

class ModernChildController < ModernPagesController
  def show = render plain: "child"
end

class PickyPagesController < Cybertrain::Controller
  allow_browser versions: { firefox: 100, chrome: false }, block: :old_browser, only: [:show]

  def show = render plain: "picky"

  def old_browser
    redirect_to "/upgrade"
  end

  def run_callback(name)
    case name
    when :old_browser then old_browser
    else super
    end
  end
end

def build_app
  router = Cybertrain::Router.new
  router.add("GET", "/modern", "") { |ctx| ModernPagesController.new(ctx).process(:show) { |c| c.show } }
  router.add("GET", "/health", "") { |ctx| ModernPagesController.new(ctx).process(:health) { |c| c.health } }
  router.add("GET", "/child", "") { |ctx| ModernChildController.new(ctx).process(:show) { |c| c.show } }
  router.add("GET", "/picky", "") { |ctx| PickyPagesController.new(ctx).process(:show) { |c| c.show } }
  Cybertrain::App.new(router, public_root: "test/no_such_public_dir", logging: false)
end

def visit_as(path, agent)
  Cybertrain::Test::Client.new(build_app).get(path, { "user-agent" => agent })
end

test "identify names the browser and its version" do
  AGENTS.each { |agent, expected| assert_equal expected, Cybertrain::AllowBrowser.identify(agent).join(" ") }
end

test "older? compares number by number" do
  assert Cybertrain::AllowBrowser.older?("17", "17.2")
  assert Cybertrain::AllowBrowser.older?("9.9", "17.2")
  assert Cybertrain::AllowBrowser.older?("17.1.9", "17.2")
  assert_not Cybertrain::AllowBrowser.older?("17.2", "17.2")
  assert_not Cybertrain::AllowBrowser.older?("17.10", "17.2")
  assert_not Cybertrain::AllowBrowser.older?("120.0.0.0", "120")
end

test "versions: :modern refuses an older browser with 406 and lets the others in" do
  res = visit_as("/modern", OLD_CHROME)
  assert_equal 406, res.status
  assert_equal "This browser is not supported. Please update it to continue.\n", res.body
  assert_equal "no-store", res.headers["Cache-Control"].to_s
  assert_equal "modern", visit_as("/modern", NEW_CHROME).body
  assert_equal "modern", visit_as("/modern", "curl/8.5.0").body
  assert_equal "modern", visit_as("/modern", "").body
end

test "every Internet Explorer is refused by :modern" do
  assert_equal 406, visit_as("/modern", "Mozilla/5.0 (Windows NT 10.0; Trident/7.0; rv:11.0) like Gecko").status
end

test "except: leaves an action alone, and a subclass inherits the line" do
  assert_equal "ok", visit_as("/health", OLD_CHROME).body
  assert_equal 406, visit_as("/child", OLD_CHROME).status
  assert_equal "child", visit_as("/child", NEW_CHROME).body
end

test "a Hash names the browsers, false refuses one whatever its version, block: answers" do
  assert_equal "picky", visit_as("/picky", OLD_FIREFOX).body
  res = visit_as("/picky", NEW_CHROME)
  assert_equal 302, res.status
  assert_equal "/upgrade", res.headers["Location"].to_s
end

test "the page is public/406-unsupported-browser.html" do
  root = Dir.mktmpdir("cybertrain-allow-browser")
  File.write("#{root}/406-unsupported-browser.html", "<h1>Please update</h1>\n")
  saved = Cybertrain.config.public_root
  Cybertrain.config.public_root = root
  res = visit_as("/modern", OLD_CHROME)
  Cybertrain.config.public_root = saved
  FileUtils.rm_rf(root)
  assert_equal 406, res.status
  assert_equal "<h1>Please update</h1>\n", res.body
  assert_equal "text/html; charset=utf-8", res.headers["Content-Type"].to_s
end

test "versions: takes :modern or a Hash" do
  message = assert_raises(ArgumentError) { Cybertrain::AllowBrowser.least_versions_of(:recent) }
  assert_equal "allow_browser: versions: takes :modern or a Hash of browsers, not :recent", message
end

Cybertrain::Test.run!
