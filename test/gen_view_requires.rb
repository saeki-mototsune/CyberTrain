require "tmpdir"
require "cybertrain/test"
require "cybertrain/generator"

# `spin run gen` refuses a view that calls a helper of a subsystem
# bin/NAME.rb does not require (Gen::ViewRequires, docs/design.md D85): file, line, helper and the require to add, exit 1,
# nothing written, with or without --check. The stream helpers' line comes from a
# package, cybertrain-hotwire: the refusal says how to add it, and `require
# "cybertrain"` does not load it. A tree with no bin/NAME.rb (a fixture)
# refuses nothing. A helper's name inside a string, a comment,
# a `<%# %>` tag, after a receiver or as a `name:` key is not a call.

ROOT = Dir.mktmpdir("cybertrain-gen-view-requires")
DIRS = ["bin", "app", "app/views", "app/views/articles", "app/components", "app/controllers"]
DIRS.each { |d| Dir.mkdir("#{ROOT}/#{d}") }
FILES = ["spin.toml", "bin/shop.rb", "app/views/articles/show.html.erb", "app/views/articles/index.html.erb",
         "app/components/feed_component.html.erb",
         "app/controllers/sessions_controller.rb"]

at_exit do
  FILES.each { |f| File.delete("#{ROOT}/#{f}") if File.exist?("#{ROOT}/#{f}") }
  DIRS.reverse.each { |d| Dir.rmdir("#{ROOT}/#{d}") }
  Dir.rmdir(ROOT)
end

File.write("#{ROOT}/spin.toml", "[package]\nname = \"shop\"\nversion = \"0.1.0\"\n\n[dependencies]\ncybertrain = { path = \"../..\" }\n")
File.write("#{ROOT}/app/views/articles/show.html.erb",
           "<h1><%= @article.title %></h1>\n" \
           "<%# turbo_stream_from @article %>\n" \
           "<%= turbo_stream_from @article %>\n" \
           "<p><%= \"turbo_stream_from\" %> <%= link_to \"Back\", articles_path # turbo_stream_from\n%></p>\n" \
           "<%= dom_id(@article) %> <%= turbo_frame_tag \"x\" do %><% end %>\n")
File.write("#{ROOT}/app/views/articles/index.html.erb",
           "<%= render \"list\", turbo_stream_from: 1 %>\n<%= @x.turbo_stream_from %>\n")
File.write("#{ROOT}/app/components/feed_component.html.erb",
           "<div>\n  <%= turbo_stream.replace \"feed\" do %>x<% end %>\n</div>\n")

def write_bin(text)
  File.write("#{ROOT}/bin/shop.rb", text)
  nil
end

ADD = "cybertrain spin add cybertrain-hotwire --git https://github.com/saeki-mototsune/cybertrain-hotwire --ref v0.2.1"
REFUSALS = [
  "app/views/articles/show.html.erb:3: turbo_stream_from needs require \"cybertrain/streams\" in bin/shop.rb, from the package cybertrain-hotwire (#{ADD})",
  "app/components/feed_component.html.erb:2: turbo_stream needs require \"cybertrain/streams\" in bin/shop.rb, from the package cybertrain-hotwire (#{ADD})"
].freeze

test "a stream helper without cybertrain/streams is refused, with file and line" do
  write_bin("require \"cybertrain/core\"\nrequire \"cybertrain/jobs\"\n\nexit(Cybertrain::Main.run(\"shop\", ARGV))\n")
  assert_equal REFUSALS.join("\n"), Cybertrain::Gen::ViewRequires.problems(ROOT).join("\n")
end

test "gen refuses before writing anything, and so does --check" do
  assert_equal 1, Cybertrain::Gen::Runner.run(ROOT, [])
  assert_equal 1, Cybertrain::Gen::Runner.run(ROOT, ["--check"])
  refute File.exist?("#{ROOT}/gen")
end

test "require \"cybertrain/streams\" accepts the views" do
  write_bin("require \"cybertrain/core\"\nrequire 'cybertrain/streams'\n")
  assert_equal 0, Cybertrain::Gen::ViewRequires.problems(ROOT).size
end

test "require \"cybertrain\" alone does not: the stream helpers are a package's" do
  assert_equal ADD, Cybertrain::FeatureCatalog.add_command("cybertrain-hotwire")
  ["cybertrain", "cybertrain/mysql"].each do |entry|
    write_bin("require \"#{entry}\"\n")
    assert_equal REFUSALS.join("\n"), Cybertrain::Gen::ViewRequires.problems(ROOT).join("\n")
    write_bin("require \"#{entry}\"\nrequire \"cybertrain/streams\"\n")
    assert_equal 0, Cybertrain::Gen::ViewRequires.problems(ROOT).size
  end
end

test "a helper's name in any literal is text, and a call in its interpolation" do
  write_bin("require \"cybertrain/core\"\n")
  page = "#{ROOT}/app/views/articles/index.html.erb"
  kept = File.read(page)
  File.write(page, "<%= %q(it's turbo_stream_from) %> <%= %w[turbo_stream a] %> <%= x =~ /turbo_stream/ %>\n" \
                   "<%= t :turbo_stream %>\n<%= %(a\n \#{turbo_stream_from x}) %>\n")
  refusals = Cybertrain::Gen::ViewRequires.problems(ROOT)
  File.write(page, kept)
  assert_equal 1, (refusals.count { |line| line.start_with?("app/views/articles/index.html.erb") })
  assert_includes refusals.join("\n"), "app/views/articles/index.html.erb:4: turbo_stream_from needs"
end

test "a helper given as a method is a call of it" do
  write_bin("require \"cybertrain/core\"\n")
  page = "#{ROOT}/app/views/articles/index.html.erb"
  kept = File.read(page)
  File.write(page, "<%= x.map(&method(:raw)) %>\n<%= x.map(&method(:turbo_stream_from)) %>\n" \
                   "<%= x.map(&:turbo_stream) %>\n<%= \"\#{x.sub(/'/, \"\")}\" %><%= \"\#{turbo_stream_from x}\" %>\n")
  refusals = Cybertrain::Gen::ViewRequires.problems(ROOT)
  File.write(page, kept)
  found = refusals.select { |line| line.start_with?("app/views/articles/index.html.erb") }
  assert_equal 2, found.size
  assert_includes found[0], "app/views/articles/index.html.erb:2: turbo_stream_from needs"
  assert_includes found[1], "app/views/articles/index.html.erb:4: turbo_stream_from needs"
end

test "the kept partials of a collection need cybertrain/cache" do
  page = "#{ROOT}/app/views/articles/index.html.erb"
  kept = File.read(page)
  File.write(page, "<%= render partial: \"list\", collection: @a, cached: true %>\n" \
                   "<%= render(partial: \"list\",\n  cached: ->(a) { a.title }, collection: @a) %>\n" \
                   "<%= render partial: \"list\", collection: @a, cached: false %><%= render \"list\", collection: @a, cached: true %>\n" \
                   "<%= render partial: \"list\", collection: @a, locals: { cached: true } %><%= render partial: \"list\", cached: true %>\n" \
                   "<%= (render partial: \"list\", collection: @a) + other(cached: true) %>\n" \
                   "<%= render partial: @articles, cached: true %>\n" \
                   "<%= render(cached: true, partial: [a, b]) %><%= render partial: articles, cached: nil %>\n" \
                   "<%= render partial: nil, cached: true %><%= render partial: \"a\", locals: { partial: @a }, cached: true %>\n" \
                   "<%= render partial: (@articles), cached: true %>\n" \
                   "<%= render cached: true, partial: ((@user.articles)) %>\n" \
                   "<%= render cached: true, partial: @articles %>\n" \
                   "<%= render partial: (@wide ? \"a\" : \"b\"), cached: true %><%= render cached: true, partial: @wide ? \"a\" : \"b\" %>\n")
  write_bin("require \"cybertrain/core\"\nrequire \"cybertrain/streams\"\n")
  refusals = Cybertrain::Gen::ViewRequires.problems(ROOT)
  write_bin("require \"cybertrain/core\"\nrequire \"cybertrain/streams\"\nrequire \"cybertrain/cache\"\n")
  loaded = Cybertrain::Gen::ViewRequires.problems(ROOT)
  File.write(page, kept)
  assert_equal [1, 3, 7, 8, 10, 11, 12].map { |line| "app/views/articles/index.html.erb:#{line}: cached: of render needs require \"cybertrain/cache\" in bin/shop.rb" }.join("\n"),
               refusals.join("\n")
  assert_equal 0, loaded.size
end

test "turbo_frame_tag and dom_id need no line and no package" do
  write_bin("require \"cybertrain/core\"\n")
  show = "#{ROOT}/app/views/articles/show.html.erb"
  feed = "#{ROOT}/app/components/feed_component.html.erb"
  kept = [File.read(show), File.read(feed)]
  File.write(show, "<%= dom_id(@article) %> <%= turbo_frame_tag \"x\" do %><% end %>\n")
  File.write(feed, "<p>feed</p>\n")
  assert_equal 0, Cybertrain::Gen::ViewRequires.problems(ROOT).size
  File.write(show, kept[0])
  File.write(feed, kept[1])
end

test "the catalog knows which package holds a subsystem" do
  catalog = Cybertrain::FeatureCatalog
  assert_equal "cybertrain-hotwire", catalog.package_of("streams")
  assert_equal "", catalog.package_of("jobs")
  assert_equal "", catalog.package_of("nothing")
  assert_equal "", catalog.add_command("")
  assert_equal ["streams"], catalog.loaded_by("cybertrain/streams")
  refute catalog.loaded_by("cybertrain").include?("streams")
  refute catalog.loaded_by("cybertrain/mysql").include?("streams")
end

test "the catalog knows the agent access's package, its line in bin/gen.rb and the packages' generators" do
  catalog = Cybertrain::FeatureCatalog
  assert_equal "cybertrain-agent", catalog.package_of("agent")
  assert_equal ["agent", "rate_limit", "cache"], catalog.loaded_by("cybertrain/agent")
  refute catalog.loaded_by("cybertrain").include?("agent")
  refute catalog.loaded_by("cybertrain/mysql").include?("agent")
  assert_equal "cybertrain/generator/agent", catalog.gen_line("agent")
  assert_equal "", catalog.gen_line("streams")
  assert_equal "require \"cybertrain/generator/agent\" in bin/gen.rb, from the package cybertrain-agent " \
               "(cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)",
               catalog.gen_requirement("agent")
  assert_equal "", catalog.gen_requirement("streams")
  assert_equal "require \"cybertrain/generator/agent\" needs the package cybertrain-agent (#{catalog.add_command("cybertrain-agent")})",
               catalog.gen_line_requirement("agent")
  assert_equal "", catalog.gen_line_requirement("streams")
  assert_equal "cybertrain-agent", catalog.generator_package("agent_tokens")
  assert_equal "cybertrain-hotwire", catalog.generator_package("hotwire")
  assert_equal "cybertrain-authentication", catalog.generator_package("authentication")
  assert_equal "", catalog.generator_package("scaffold")
  assert_equal "generate agent_tokens needs the package cybertrain-agent " \
               "(cybertrain spin add cybertrain-agent --git https://github.com/saeki-mototsune/cybertrain-agent --ref v0.1.5)",
               catalog.missing_generator_message("agent_tokens")
  assert_equal "generate hotwire needs the package cybertrain-hotwire (#{ADD})", catalog.missing_generator_message("hotwire")
  assert_equal "", catalog.missing_generator_message("scaffold")
end

test "the catalog knows the package that receives mail, its line in bin/gen.rb and its two generators" do
  catalog = Cybertrain::FeatureCatalog
  add = "cybertrain spin add cybertrain-mailbox --git https://github.com/saeki-mototsune/cybertrain-mailbox --ref v0.1.0"
  assert_equal "cybertrain-mailbox", catalog.package_of("mailbox")
  assert_equal "cybertrain/mailbox", catalog.require_line("mailbox")
  assert_equal add, catalog.add_command("cybertrain-mailbox")
  refute catalog.loaded_by("cybertrain").include?("mailbox")
  refute catalog.loaded_by("cybertrain/mysql").include?("mailbox")
  assert_equal "require \"cybertrain/generator/mailbox\" in bin/gen.rb, from the package cybertrain-mailbox (#{add})",
               catalog.gen_requirement("mailbox")
  ["action_mailbox", "mailbox"].each do |name|
    assert_equal "generate #{name} needs the package cybertrain-mailbox (#{add})", catalog.missing_generator_message(name)
  end
end

test "a commented-out line does not count" do
  write_bin("require \"cybertrain/core\"\n# require \"cybertrain/streams\"\n")
  assert_equal 2, Cybertrain::Gen::ViewRequires.problems(ROOT).size
end

test "a controller's rate_limit without cybertrain/rate_limit is refused" do
  write_bin("require \"cybertrain/core\"\nrequire \"cybertrain/streams\"\n")
  File.write("#{ROOT}/app/controllers/sessions_controller.rb",
             "class SessionsController < ApplicationController\n  # rate_limit to: 1, within: 1\n" \
             "  rate_limit to: 10, within: 180, only: :create\n\n  def rate_limit_text = \"rate_limit to: 1\"\nend\n")
  assert_equal "app/controllers/sessions_controller.rb:3: rate_limit needs require \"cybertrain/rate_limit\" in bin/shop.rb",
               Cybertrain::Gen::ViewRequires.problems(ROOT).join("\n")
  assert_equal 1, Cybertrain::Gen::Runner.run(ROOT, [])
  write_bin("require \"cybertrain/core\"\nrequire \"cybertrain/streams\"\nrequire \"cybertrain/rate_limit\"\n")
  assert_equal 0, Cybertrain::Gen::ViewRequires.problems(ROOT).size
end

test "with no bin/NAME.rb nothing is refused" do
  File.delete("#{ROOT}/bin/shop.rb")
  assert_equal 0, Cybertrain::Gen::ViewRequires.problems(ROOT).size
end

Cybertrain::Test.run!
