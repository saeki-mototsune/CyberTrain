require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require_relative "support/file_tree"

# What the generators edit an application's files with, those of the packages
# cybertrain-authentication and cybertrain-agent too: a line inserted beside
# another (CLI::SourceEdit), the diff printed for a file that is left alone
# (CLI::LineDiff), and what of CLI::Authentication is not the generator's own
# (the include line, record_file, record_migration).
SOURCE_EDIT_TMP = Dir.mktmpdir("cybertrain-cli-source-edit")
at_exit { FileTree.remove(SOURCE_EDIT_TMP) }

# A controller as 0.4 generated it and as the generator of 2026-12 does: two
# long texts with changes all over them.
SOURCE_EDIT_BEFORE = File.read("test/fixtures/line_diff/before.txt")
SOURCE_EDIT_AFTER = File.read("test/fixtures/line_diff/after.txt")

# `patch -p1` of diff_text in TMP/name: whether it applied.
def patch_in(name, diff_text)
  File.write("#{SOURCE_EDIT_TMP}/#{name}.patch", diff_text)
  system("sh", "-c", "cd \"$1\" && patch -s -p1 < \"$2\"", "sh", "#{SOURCE_EDIT_TMP}/#{name}", "#{SOURCE_EDIT_TMP}/#{name}.patch")
end

# How many `@@` lines a diff has.
def hunks(diff)
  n = 0
  diff.each_line { |line| n += 1 if line.start_with?("@@ ") }
  n
end

test "insert_before_line inserts at the start of the line" do
  out = Cybertrain::CLI::SourceEdit.insert_before_line("a\nexit(x)\n", "exit(", "b\n")
  assert_equal "a\nb\nexit(x)\n", out
  out = Cybertrain::CLI::SourceEdit.insert_before_line("exit(x)\n", "exit(", "b\n")
  assert_equal "b\nexit(x)\n", out
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::SourceEdit.insert_before_line("# exit(x)\n", "exit(", "b\n") }
  assert_includes message, "no line starting with `exit(`"
end

test "insert_after_line keeps the rest of the file" do
  out = Cybertrain::CLI::SourceEdit.insert_after_line("a\nb\nc\n", "b", "  x\n  y\n")
  assert_equal "a\nb\n  x\n  y\nc\n", out
  out = Cybertrain::CLI::SourceEdit.insert_after_line("a\nb", "b", "  x\n")
  assert_equal "a\nb\n  x\n", out
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::SourceEdit.insert_after_line("a\n", "z", "x\n") }
  assert_includes message, "no `z` line"
end

test "LineDiff.unified writes diff -u's hunks" do
  assert_equal "", Cybertrain::CLI::LineDiff.unified("x.txt", "a\nb\n", "a\nb\n")
  assert_equal "--- a/x.txt\n+++ b/x.txt\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n",
               Cybertrain::CLI::LineDiff.unified("x.txt", "a\nb\nc\n", "a\nB\nc\n")
  # Three lines of context; a change at the start; one line is `l` alone.
  old = "1\n2\n3\n4\n5\n6\n7\n8\n9\n"
  assert_equal "--- a/n\n+++ b/n\n@@ -1,4 +1,4 @@\n-1\n+one\n 2\n 3\n 4\n",
               Cybertrain::CLI::LineDiff.unified("n", old, old.sub("1\n", "one\n"))
  assert_equal "--- a/n\n+++ b/n\n@@ -1 +1 @@\n-x\n+y\n", Cybertrain::CLI::LineDiff.unified("n", "x\n", "y\n")
  # An empty side is `0,0`; added lines after the last one start after it.
  assert_equal "--- a/n\n+++ b/n\n@@ -0,0 +1,2 @@\n+a\n+b\n", Cybertrain::CLI::LineDiff.unified("n", "", "a\nb\n")
  assert_equal "--- a/n\n+++ b/n\n@@ -7,3 +7,4 @@\n 7\n 8\n 9\n+10\n", Cybertrain::CLI::LineDiff.unified("n", old, "#{old}10\n")
  # Changes six same lines apart share a hunk; seven apart, they do not.
  long = +""
  20.times { |i| long << "#{i}\n" }
  six = long.sub("2\n", "two\n").sub("9\n", "nine\n")
  assert_equal 1, hunks(Cybertrain::CLI::LineDiff.unified("n", long, six))
  seven = long.sub("2\n", "two\n").sub("10\n", "ten\n")
  assert_equal "--- a/n\n+++ b/n\n@@ -1,6 +1,6 @@\n 0\n 1\n-2\n+two\n 3\n 4\n 5\n@@ -8,7 +8,7 @@\n 7\n 8\n 9\n-10\n+ten\n 11\n 12\n 13\n",
               Cybertrain::CLI::LineDiff.unified("n", long, seven)
  # A last line without its newline.
  assert_equal "--- a/n\n+++ b/n\n@@ -1 +1 @@\n-x\n\\ No newline at end of file\n+x\n",
               Cybertrain::CLI::LineDiff.unified("n", "x", "x\n")
end

test "LineDiff.unified output applies with patch -p1" do
  cases = [
    ["a\nb\nc\n", "a\nB\nc\n"],
    ["", "new\nfile\n"],
    ["gone\n", ""],
    ["x", "x\n"],
    ["x\n", "x"],
    ["1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n14\n15\n16\n", "0\n1\n2\nthree\n4\n5\n6\n7\n8\n9\n10\n11\n12\nfourteen\n15\n16\n17\n"],
    ["same\nsame\nsame\nx\nsame\nsame\n", "same\nx\nsame\nsame\nsame\nsame\ny\n"],
    [SOURCE_EDIT_BEFORE, SOURCE_EDIT_AFTER]
  ]
  Dir.mkdir("#{SOURCE_EDIT_TMP}/patched")
  cases.each_with_index do |pair, i|
    name = "dir#{i}/f.txt"
    Dir.mkdir("#{SOURCE_EDIT_TMP}/patched/dir#{i}")
    File.write("#{SOURCE_EDIT_TMP}/patched/#{name}", pair[0])
    assert patch_in("patched", Cybertrain::CLI::LineDiff.unified(name, pair[0], pair[1])), "case #{i}"
    assert_equal pair[1], File.read("#{SOURCE_EDIT_TMP}/patched/#{name}") if File.exist?("#{SOURCE_EDIT_TMP}/patched/#{name}")
    assert_equal "", pair[1] unless File.exist?("#{SOURCE_EDIT_TMP}/patched/#{name}")
  end
end

test "only an include Authentication line counts, not a comment or another module" do
  auth = Cybertrain::CLI::Authentication
  assert_equal false, auth.included?("class A < B\n  # include Authentication\nend\n")
  assert_equal false, auth.included?("class A < B\n  include AuthenticationHelpers\nend\n")
  assert_equal false, auth.included?("class A < B\n  include Authentication::X\nend\n")
  assert_equal true, auth.included?("class A < B\n  include Authentication\nend\n")
  assert_equal true, auth.included?("class A < B\n  include Authentication # here\nend\n")
end

test "record_file never overwrites an edited file without force, and says what to apply" do
  auth = Cybertrain::CLI::Authentication
  result = auth::GenerateResult.new(Array.new(0) { "" }, Array.new(0) { "" }, Array.new(0) { "" }, Array.new(0) { "" })
  path = "app/note.txt"
  full = "#{SOURCE_EDIT_TMP}/#{path}"
  auth.record_file(result, SOURCE_EDIT_TMP, path, "a\nb\n")
  assert_equal [path], result.created
  auth.record_file(result, SOURCE_EDIT_TMP, path, "a\nb\n", true)
  assert_equal [], result.forced
  File.write(full, "a\nmine\n")
  auth.record_file(result, SOURCE_EDIT_TMP, path, "a\nb\n", false, "read this")
  assert_equal "a\nmine\n", File.read(full)
  assert_equal ["manual  app/note.txt: apply this diff by hand, or re-run with --force to overwrite the file\nIMPORTANT: read this\n" \
                "--- a/app/note.txt\n+++ b/app/note.txt\n@@ -1,2 +1,2 @@\n a\n-mine\n+b\n"], result.manual
  auth.record_file(result, SOURCE_EDIT_TMP, path, "a\nb\n", true)
  assert_equal [path], result.forced
  assert_equal "a\nb\n", File.read(full)
  # A migration may have run: it is written once.
  auth.record_migration(result, SOURCE_EDIT_TMP, "db/migrate/1_a.rb", "one\n")
  auth.record_migration(result, SOURCE_EDIT_TMP, "db/migrate/1_a.rb", "two\n")
  assert_equal "one\n", File.read("#{SOURCE_EDIT_TMP}/db/migrate/1_a.rb")
  assert_equal [path, "db/migrate/1_a.rb"], result.created
end

Cybertrain::Test.run!
