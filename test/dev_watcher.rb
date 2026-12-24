# Cybertrain::Dev::Watcher: mtime snapshots over Dir.glob patterns and the
# changed? semantics the development loop polls with. Runs under CRuby too.
require "cybertrain/dev/watcher"
require "cybertrain/dev/watched"
require "cybertrain/test"
require_relative "support/file_tree"

ROOT = "tmp/dev_watcher_test"

def reset_root
  FileTree.remove(ROOT)
  Dir.mkdir("tmp") unless Dir.exist?("tmp")
  Dir.mkdir(ROOT)
  Dir.mkdir("#{ROOT}/app")
  Dir.mkdir("#{ROOT}/app/models")
  File.write("#{ROOT}/app/models/post.rb", "class Post\nend\n")
  File.write("#{ROOT}/app/application.rb", "# app\n")
  File.write("#{ROOT}/app/notes.txt", "not watched\n")
  nil
end

# Filesystem timestamps can be coarse (a few ms on Linux): leave a gap so a
# rewrite gets a different mtime than the snapshot saw.
def pause
  sleep 0.05
end

def watcher
  Cybertrain::Dev::Watcher.new(["#{ROOT}/app/**/*.rb"], 0.05)
end

at_exit { FileTree.remove(ROOT) }

test "snapshot maps every matching file to its mtime" do
  reset_root
  snap = watcher.snapshot
  assert_equal ["#{ROOT}/app/application.rb", "#{ROOT}/app/models/post.rb"], snap.keys.sort
  t = File.mtime("#{ROOT}/app/models/post.rb")
  assert_equal t.to_i * 1_000_000_000 + t.nsec, snap["#{ROOT}/app/models/post.rb"]
end

test "changed? is false before anything changes" do
  reset_root
  w = watcher
  refute w.changed?
  refute w.changed?
end

test "changed? is true after a file is rewritten" do
  reset_root
  w = watcher
  pause
  File.write("#{ROOT}/app/models/post.rb", "class Post\n  # edited\nend\n")
  assert w.changed?
end

test "changed? is true after a file is added" do
  reset_root
  w = watcher
  File.write("#{ROOT}/app/models/comment.rb", "class Comment\nend\n")
  assert w.changed?
end

test "changed? is true after a file is removed" do
  reset_root
  w = watcher
  File.delete("#{ROOT}/app/application.rb")
  assert w.changed?
end

test "changed? is false again once the change has been seen" do
  reset_root
  w = watcher
  File.write("#{ROOT}/app/models/comment.rb", "class Comment\nend\n")
  assert w.changed?
  refute w.changed?
end

test "files outside the patterns are ignored" do
  reset_root
  w = watcher
  pause
  File.write("#{ROOT}/app/notes.txt", "still not watched\n")
  refute w.changed?
end

test "ignored paths never count as a change" do
  reset_root
  Dir.mkdir("#{ROOT}/gen")
  File.write("#{ROOT}/gen/views.rb", "# empty\n")
  w = Cybertrain::Dev::Watcher.new(["#{ROOT}/gen/**/*.rb"], 0.05, ["#{ROOT}/gen/"], ["#{ROOT}/gen/views.rb"])
  assert_equal [], w.snapshot.keys
  pause
  File.write("#{ROOT}/gen/views.rb", "# embedded\n")
  refute w.changed?
  File.write("#{ROOT}/gen/routes.rb", "# routes\n")
  assert_equal ["#{ROOT}/gen/routes.rb"], w.changed_paths
end

test "an ignored entry ending in / covers everything under it, and no sibling" do
  reset_root
  Dir.mkdir("#{ROOT}/gen")
  Dir.mkdir("#{ROOT}/gen/test")
  Dir.mkdir("#{ROOT}/gen/test/models")
  File.write("#{ROOT}/gen/tests.rb", "# the bundle\n")
  File.write("#{ROOT}/gen/test/data.rb", "# fixtures\n")
  File.write("#{ROOT}/gen/test/models/a_test.rb", "# a test\n")
  File.write("#{ROOT}/gen/test_help.rb", "# a sibling\n")
  ignored = ["#{ROOT}/gen/tests.rb", "#{ROOT}/gen/test/"]
  w = Cybertrain::Dev::Watcher.new(["#{ROOT}/gen/**/*.rb"], 0.05, ["#{ROOT}/gen/"], ignored)
  assert_equal ["#{ROOT}/gen/test_help.rb"], w.snapshot.keys
  pause
  File.write("#{ROOT}/gen/tests.rb", "# the bundle, again\n")
  File.write("#{ROOT}/gen/test/data.rb", "# fixtures, again\n")
  File.write("#{ROOT}/gen/test/models/b_test.rb", "# another\n")
  refute w.changed?
end

test "the test bundle's generated files are ignored" do
  assert Cybertrain::Dev::Watcher.ignored_path?("gen/tests.rb", Cybertrain::Dev::IGNORED)
  assert Cybertrain::Dev::Watcher.ignored_path?("gen/test/models/a_test.rb", Cybertrain::Dev::IGNORED)
  assert Cybertrain::Dev::Watcher.ignored_path?("gen/views.rb", Cybertrain::Dev::IGNORED)
  assert Cybertrain::Dev::Watcher.ignored_path?("gen/public.rb", Cybertrain::Dev::IGNORED)
  refute Cybertrain::Dev::Watcher.ignored_path?("gen/routes.rb", Cybertrain::Dev::IGNORED)
  refute Cybertrain::Dev::Watcher.ignored_path?("gen/test.rb", Cybertrain::Dev::IGNORED)
end

test "changed_paths lists what was added, modified and removed" do
  reset_root
  w = watcher
  pause
  File.write("#{ROOT}/app/models/post.rb", "class Post\n  # edited\nend\n")
  File.write("#{ROOT}/app/models/comment.rb", "class Comment\nend\n")
  File.delete("#{ROOT}/app/application.rb")
  assert_equal ["#{ROOT}/app/application.rb", "#{ROOT}/app/models/comment.rb", "#{ROOT}/app/models/post.rb"],
               w.changed_paths
  assert_equal [], w.changed_paths
end

test "start yields the changed paths from its polling thread until stop" do
  reset_root
  w = watcher
  seen = []
  w.start { |paths| paths.each { |p| seen << p } }
  File.write("#{ROOT}/app/models/comment.rb", "class Comment\nend\n")
  waited = 0
  while seen.empty? && waited < 100
    sleep 0.02
    waited += 1
  end
  w.stop
  assert_equal ["#{ROOT}/app/models/comment.rb"], seen
  File.write("#{ROOT}/app/models/tag.rb", "class Tag\nend\n")
  sleep 0.15
  assert_equal 1, seen.size
end

test "an asset change triggers a rebuild" do
  reset_root
  ["app/assets", "app/assets/stylesheets", "app/javascript", "vendor", "vendor/javascript", "config"].each { |d| Dir.mkdir("#{ROOT}/#{d}") }
  sources = ["app/assets/stylesheets/application.css", "app/javascript/application.js", "vendor/javascript/chart.js", "config/importmap.rb"]
  sources.each { |f| File.write("#{ROOT}/#{f}", "// v1\n") }
  w = Cybertrain::Dev::Watcher.new(Cybertrain::Dev::WATCHED.map { |p| "#{ROOT}/#{p}" }, 0.05)
  sources.each do |f|
    pause
    File.write("#{ROOT}/#{f}", "// v2\n")
    assert_equal ["#{ROOT}/#{f}"], w.changed_paths
  end
  pause
  ["application.css~", "#application.css#", ".application.css.swp", "4913"].each do |name|
    File.write("#{ROOT}/app/assets/stylesheets/#{name}", "scratch\n")
  end
  assert_equal [], w.changed_paths
end

test "a locale file change triggers a rebuild" do
  reset_root
  ["config", "config/locales", "config/locales/posts"].each { |d| Dir.mkdir("#{ROOT}/#{d}") }
  sources = ["config/locales/en.yml", "config/locales/posts/ja.yml"]
  sources.each { |f| File.write("#{ROOT}/#{f}", "en:\n  a: v1\n") }
  w = Cybertrain::Dev::Watcher.new(Cybertrain::Dev::WATCHED.map { |p| "#{ROOT}/#{p}" }, 0.05)
  sources.each do |f|
    pause
    File.write("#{ROOT}/#{f}", "en:\n  a: v2\n")
    assert_equal ["#{ROOT}/#{f}"], w.changed_paths
  end
  File.write("#{ROOT}/config/locales/fr.yml", "fr:\n  a: v1\n")
  assert_equal ["#{ROOT}/config/locales/fr.yml"], w.changed_paths
  # Other files there are not dictionaries: no rebuild.
  ["README.md", "en.yml~", "en.yml.swp"].each { |name| File.write("#{ROOT}/config/locales/#{name}", "scratch\n") }
  assert_equal [], w.changed_paths
end

def wait_for_calls(calls, count)
  waited = 0
  while calls.size < count && waited < 150
    sleep 0.02
    waited += 1
  end
  nil
end

test "an edit saved while the block runs is reported next time; generated files are absorbed" do
  reset_root
  Dir.mkdir("#{ROOT}/gen")
  File.write("#{ROOT}/gen/routes.rb", "# routes v1\n")
  w = Cybertrain::Dev::Watcher.new(["#{ROOT}/app/**/*.rb", "#{ROOT}/gen/**/*.rb"], 0.05, ["#{ROOT}/gen/"])
  calls = []
  w.start do |paths|
    calls << paths.join(",")
    if calls.size == 1
      # What a rebuild does to gen/, and a developer saving a fix meanwhile.
      pause
      File.write("#{ROOT}/gen/routes.rb", "# routes v2\n")
      File.write("#{ROOT}/gen/models.rb", "# models\n")
      File.write("#{ROOT}/app/models/post.rb", "class Post\n  # fixed during the build\nend\n")
    end
  end
  File.write("#{ROOT}/app/models/comment.rb", "class Comment\nend\n")
  wait_for_calls(calls, 2)
  sleep 0.15
  w.stop
  assert_equal ["#{ROOT}/app/models/comment.rb", "#{ROOT}/app/models/post.rb"], calls
end

test "without generated prefixes every change made by the block is reported next time" do
  reset_root
  w = watcher
  calls = []
  w.start do |paths|
    calls << paths.join(",")
    File.write("#{ROOT}/app/models/tag.rb", "class Tag\nend\n") if calls.size == 1
  end
  File.write("#{ROOT}/app/models/comment.rb", "class Comment\nend\n")
  wait_for_calls(calls, 2)
  sleep 0.15
  w.stop
  assert_equal ["#{ROOT}/app/models/comment.rb", "#{ROOT}/app/models/tag.rb"], calls
end

Cybertrain::Test.run!
