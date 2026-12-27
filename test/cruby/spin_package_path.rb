require "cybertrain/test"
require "tmpdir"
require "open3"
require_relative "../../script/spin_package_path"

# script/spin_package_path.rb fetches the commit spin.lock pins with git
# into a scratch directory. The pre-commit hook runs it (script/gate, the
# check-* scripts), and inside a hook git sets GIT_DIR and GIT_INDEX_FILE
# for the repository being committed to: unless the fetch clears them, its
# `git init` re-initialises that repository bare and its checkout writes
# the package's files into that index. Here the fetch runs with both
# pointing at a throwaway repository, from a local bare repository as the
# package source (no network), and the throwaway must come out untouched.
# Not preview code: it is here because script/test-cruby is where a test
# that Spinel cannot compile (a subprocess) runs.

def git!(*args, chdir:)
  out, status = Open3.capture2e(SpinPackagePath::GIT_ENV, "git", *args, chdir: chdir)
  raise "git #{args.join(" ")} failed in #{chdir}:\n#{out}" unless status.success?

  out
end

# A bare repository holding one commit with pkg.rb; its path and the commit.
def package_source(dir)
  src = File.join(dir, "src")
  Dir.mkdir(src)
  git!("init", "-q", chdir: src)
  File.write(File.join(src, "pkg.rb"), "PKG = 1\n")
  git!("add", "pkg.rb", chdir: src)
  git!("-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "pkg", chdir: src)
  sha = git!("rev-parse", "HEAD", chdir: src).strip
  bare = File.join(dir, "src.git")
  git!("clone", "-q", "--bare", src, bare, chdir: dir)
  git!("config", "uploadpack.allowAnySHA1InWant", "true", chdir: bare)
  [bare, sha]
end

# What a fetch must leave as it was: the throwaway's config, index and tree.
def snapshot(repo)
  [File.read(File.join(repo, ".git", "config")),
   File.binread(File.join(repo, ".git", "index")),
   git!("ls-files", "--stage", chdir: repo),
   git!("config", "--bool", "core.bare", chdir: repo).strip]
end

test "the fetch leaves the repository GIT_DIR and GIT_INDEX_FILE name alone" do
  Dir.mktmpdir("spin-package-path") do |dir|
    bare, sha = package_source(dir)

    repo = File.join(dir, "committing")
    Dir.mkdir(repo)
    git!("init", "-q", chdir: repo)
    File.write(File.join(repo, "app.rb"), "APP = 1\n")
    git!("add", "app.rb", chdir: repo)
    before = snapshot(repo)
    assert_equal "false", before.last

    saved = ENV.to_h.slice("GIT_DIR", "GIT_INDEX_FILE")
    begin
      ENV["GIT_DIR"] = File.join(repo, ".git")
      ENV["GIT_INDEX_FILE"] = File.join(repo, ".git", "index")
      fetched = SpinPackagePath.fetch("file://#{bare}", sha, File.join(dir, "pkg-#{sha}"), "pkg")
    ensure
      %w[GIT_DIR GIT_INDEX_FILE].each { |name| ENV[name] = saved[name] }
    end

    assert_equal before, snapshot(repo)
    assert_equal "PKG = 1\n", File.read(File.join(fetched, "pkg.rb"))
    assert_equal sha, git!("rev-parse", "HEAD", chdir: fetched).strip
    assert_equal "", git!("cat-file", "--batch-check", "--batch-all-objects", chdir: repo).lines.grep(/\A#{sha} /).join
  end
end

test "spin and git run with every repository-naming GIT_* variable unset" do
  %w[GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
     GIT_COMMON_DIR GIT_PREFIX].each do |name|
    assert SpinPackagePath::GIT_ENV.key?(name) && SpinPackagePath::GIT_ENV[name].nil?, name
  end
end

test "a package the examples alone depend on is the one the blog locks, found by a file it holds" do
  assert_equal SpinPackagePath::ROOT, File.expand_path(SpinPackagePath.home("spinel-http"))
  assert_equal "spinel-http.rb", SpinPackagePath.entry("spinel-http")
  %w[cybertrain-hotwire cybertrain-agent cybertrain-authentication].each do |name|
    Dir.mktmpdir("spin-package-path") do |dir|
      assert_equal File.join(SpinPackagePath::ROOT, "examples/blog"), SpinPackagePath.home(name)
      # A checkout that holds the entry is taken as it is, without a fetch.
      FileUtils.mkdir_p(File.join(dir, File.dirname(SpinPackagePath.entry(name))))
      File.write(File.join(dir, SpinPackagePath.entry(name)), "")
      assert_equal dir, SpinPackagePath.fetch("file:///nowhere", "0" * 40, dir, name)
    end
  end
end

Cybertrain::Test.run!
