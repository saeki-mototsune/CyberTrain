require "cybertrain/test"
require "cybertrain/preview"
require "cybertrain/console/ffi_source_shim"
require "tmpdir"
require "fileutils"

# The scanning half of `cybertrain console`'s ffi_source shim
# (cybertrain/console/ffi_source_shim.rb, docs/design.md D142): which files
# it reads, the fragments and libraries it finds in them, and the C it
# compiles. The shim itself runs under Fluxpinel; this half is plain Ruby,
# and the object it builds is checked here with the CRuby preview's
# FFILibrary and Fiddle, which load it the same way.

Shim = Cybertrain::Console::FfiSourceShim

TEXT = <<~'RUBY'
  module A
    ffi_lib "z"
    ffi_source <<~C
      int a_one(void) { return 1; }
    C
    ffi_func :a_one, [], :int

    ffi_source <<-C
      long a_twice(long n) { return a_two(n); }
      C
  end

  module B
    ffi_lib 'sqlite3'
    ffi_source <<~C
      const char *b_text(void) { return "x\n"; }
    C
    ffi_source <<~'C'
      const char *b_raw(void) { return "y\n"; }
    C
  end
RUBY

test "fragments: each heredoc in order; one that escapes or interpolates is left out with its line" do
  skipped = []
  found = Shim.fragments(TEXT, skipped)
  assert_equal 3, found.size
  assert_equal "int a_one(void) { return 1; }\n", found[0].strip + "\n"
  assert found[1].include?("long a_twice(long n)"), "the <<- form"
  assert found[2].include?("b_raw"), "a single-quoted heredoc keeps its backslash"
  assert_equal [15], skipped
end

test "libraries: the ffi_lib names, once each" do
  assert_equal ["z", "sqlite3"], Shim.libraries(TEXT)
  assert_equal [], Shim.libraries("module C; end\n")
end

test "c_source: the prelude, then each fragment" do
  c = Shim.c_source(["int x;\n", "int y;\n"])
  assert c.start_with?(Shim::PRELUDE), "starts with the prelude"
  assert c.include?("extern __thread int sp_ffi_bin_len __attribute__((weak));"), "declares Fluxpinel's byte count"
  assert c.end_with?("\nint x;\n\nint y;\n")
end

test "files: package roots of the load path, the application's app/ and lib/, not tests or the preview" do
  Dir.mktmpdir("console-shim") do |dir|
    root = File.join(dir, "pkg")
    app = File.join(dir, "app_root")
    paths = ["pkg/lib1.rb", "pkg/lib1/a.rb", "pkg/lib1/deep/b.rb", "pkg/lib1/test/t.rb",
             "pkg/lib1/preview/p.rb", "pkg/loose.rb", "pkg/other/c.rb",
             "app_root/app/models/m.rb", "app_root/lib/l.rb", "app_root/bin/app.rb", "app_root/gen/g.rb"]
    paths.each do |path|
      full = File.join(dir, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, "")
    end
    got = Shim.files([root, File.join(dir, "missing")], app).map { |path| path.delete_prefix("#{File.realpath(dir)}/").delete_prefix("#{dir}/") }
    assert_equal ["app_root/app/models/m.rb", "app_root/lib/l.rb", "pkg/lib1.rb", "pkg/lib1/a.rb", "pkg/lib1/deep/b.rb"], got
  end
end

test "the framework's own fragments compile into one object per file, and their functions answer" do
  Dir.mktmpdir("console-shim-cache") do |cache|
    File.chmod(0o700, cache)
    path = File.expand_path("../../cybertrain/db/sqlite_ffi.rb", __dir__)
    source = File.read(path)
    skipped = []
    found = Shim.fragments(source, skipped)
    assert_equal [], skipped
    assert found.size >= 5, "sqlite_ffi.rb has its statement helpers"
    object = Cybertrain::Preview::FFILibrary.build(Shim.c_source(found), Shim.libraries(source), cache, Shim.link_flags)
    handle = Fiddle.dlopen(object)
    stat = Fiddle::Function.new(handle["cybertrain_sqlite_busy_stat"], [Fiddle::TYPE_INT], Fiddle::TYPE_LONG)
    assert_equal 0, stat.call(0)
  end
end

test "the shim's files under this repository: every fragment it would compile has no escape" do
  files = Shim.files([File.expand_path("../..", __dir__)], File.expand_path("../../examples/blog", __dir__))
  with_fragments = files.select { |path| File.read(path).include?("ffi_source <<") }
  names = with_fragments.map { |path| path.delete_prefix(File.expand_path("../..", __dir__) + "/") }
  assert names.include?("cybertrain/db/sqlite_ffi.rb"), "the SQLite adapter is read"
  assert !names.any? { |name| name.start_with?("cybertrain/preview/") }, "the preview is not"
  with_fragments.each do |path|
    skipped = []
    Shim.fragments(File.read(path), skipped)
    assert_equal [], skipped.map { |line| "#{path}:#{line}" }
  end
end
Cybertrain::Test.run!
