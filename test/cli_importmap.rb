require "tmpdir"
require "fileutils"
require "cybertrain/cli"
require "cybertrain/generator/asset_scan"
require "cybertrain/generator/importmap_reader"
require "cybertrain/test"
require_relative "support/file_tree"

# `cybertrain importmap pin` (docs/design.md D134), against a file:// tree
# laid out as jsDelivr serves packages, so no network is used.
TMP = Dir.mktmpdir("cybertrain-cli-importmap")
Dir.chdir(TMP)

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

CDN = File.join(TMP, "cdn")
ENV["CYBERTRAIN_IMPORTMAP_CDN"] = "file://#{CDN}"

def publish(name, spec, version, body)
  dir = File.join(CDN, "#{name}@#{spec}")
  Cybertrain::CLI::Templates.mkdir_p(dir)
  File.write(File.join(dir, "package.json"), "{\n  \"name\": \"#{name}\",\n  \"version\": \"#{version}\"\n}\n")
  esm = File.join(CDN, "#{name}@#{version}")
  Cybertrain::CLI::Templates.mkdir_p(esm)
  File.write(File.join(esm, "+esm"), body)
end

publish("@hotwired/turbo", "latest", "8.0.12", "/* turbo 8.0.12 */\nexport function start() {}\n")
publish("@hotwired/turbo", "8.0.4", "8.0.4", "/* turbo 8.0.4 */\nexport function start() {}\n")
publish("needs-deps", "latest", "1.0.0", "import a from\"/npm/left-pad@1.3.0/+esm\";export default a;\n")

Cybertrain::CLI::NewApp.create("shop", "{ path = \"../cybertrain\" }")

def importmap(args)
  Dir.chdir("shop") { Cybertrain::CLI.run(["importmap"] + args) }
end

def pins_text
  File.read("shop/config/importmap.rb")
end

test "pin without --download writes a URL pin of the resolved release" do
  assert_equal 0, importmap(["pin", "@hotwired/turbo"])
  assert_includes pins_text, "\npin \"@hotwired/turbo\", to: \"file://#{CDN}/@hotwired/turbo@8.0.12/+esm\"\n"
  refute File.exist?("shop/vendor/javascript/@hotwired/turbo.js")
end

test "pin --download saves the module under vendor/javascript and replaces the pin" do
  assert_equal 0, importmap(["pin", "@hotwired/turbo", "--download"])
  assert_equal "/* turbo 8.0.12 */\nexport function start() {}\n", File.read("shop/vendor/javascript/@hotwired/turbo.js")
  text = pins_text
  assert_includes text, "\npin \"@hotwired/turbo\" # @8.0.12\n"
  refute text.include?("+esm")
  assert_equal 1, text.split("\n").count { |l| l.start_with?("pin \"@hotwired/turbo\"") }
  assert_equal [], Dir.children("shop/tmp").select { |f| f.start_with?("importmap-") }
  assert_equal [], Dir.children("shop/vendor/javascript/@hotwired").select { |f| f.end_with?(".tmp") }
end

test "gen reads the downloaded pin as an asset of the application" do
  files = Cybertrain::Gen::AssetScan.scan("shop")
  pins = Cybertrain::Gen::ImportmapReader.read(pins_text, files)
  turbo = pins.find { |p| p.pin_name == "@hotwired/turbo" }
  refute turbo.nil?
  assert_equal "@hotwired/turbo.js", turbo.pin_target
  refute turbo.pin_url?
end

test "NAME@VERSION pins that release" do
  assert_equal 0, importmap(["pin", "@hotwired/turbo@8.0.4", "--download"])
  assert_includes pins_text, "\npin \"@hotwired/turbo\" # @8.0.4\n"
  assert_includes File.read("shop/vendor/javascript/@hotwired/turbo.js"), "turbo 8.0.4"
end

test "a name pinned twice keeps one pin, the new one" do
  File.write("shop/config/importmap.rb", pins_text + "pin \"@hotwired/turbo\", to: \"https://example.com/old.js\"\n")
  assert_equal 0, importmap(["pin", "@hotwired/turbo", "--download"])
  lines = pins_text.split("\n").select { |l| l.start_with?("pin \"@hotwired/turbo\"") }
  assert_equal ["pin \"@hotwired/turbo\" # @8.0.12"], lines
end

test "a pin that is already what was asked leaves both files unwritten" do
  assert_equal 0, importmap(["pin", "@hotwired/turbo", "--download"])
  paths = ["shop/config/importmap.rb", "shop/vendor/javascript/@hotwired/turbo.js"]
  before = paths.map { |path| Cybertrain::CLI::TestCommand.mtime_ns(path) }
  sleep 0.02
  assert_equal 0, importmap(["pin", "@hotwired/turbo", "--download"])
  assert_equal before, paths.map { |path| Cybertrain::CLI::TestCommand.mtime_ns(path) }
end

test "a link in the path written is refused" do
  File.symlink(File.join(TMP, "elsewhere", "x.js"), "shop/vendor/javascript/lodash.js")
  publish("lodash", "latest", "4.17.21", "export default 1;\n")
  assert_equal 1, importmap(["pin", "lodash", "--download"])
  refute File.exist?("elsewhere/x.js")
  refute pins_text.include?("lodash")
end

test "a module that imports other packages is refused with --download" do
  assert_equal 1, importmap(["pin", "needs-deps", "--download"])
  refute File.exist?("shop/vendor/javascript/needs-deps.js")
  refute pins_text.include?("needs-deps")
end

test "a release the CDN does not have fails and changes nothing" do
  before = pins_text
  assert_equal 1, importmap(["pin", "@hotwired/turbo@9.9.9"])
  assert_equal before, pins_text
end

test "bad names, versions and usage are rejected" do
  assert_equal 1, importmap(["pin", "Turbo"])
  assert_equal 1, importmap(["pin", "../etc"])
  assert_equal 1, importmap(["pin", "@hotwired/turbo@1;rm"])
  assert_equal 1, importmap(["pin"])
  assert_equal 1, importmap(["pin", "a", "b"])
  assert_equal 1, importmap(["pin", "a", "--vendor"])
  assert_equal 1, importmap(["unpin", "a"])
  assert_equal 1, Cybertrain::CLI.run(["importmap", "pin", "@hotwired/turbo"])
end

Cybertrain::Test.run!
