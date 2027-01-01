# Tests for SiteBuild::Backports, over a repository made for each test.
# usage: ruby script/site-build.d/test/backports_test.rb

require "minitest/autorun"
require "fileutils"
require "tmpdir"
require_relative "../lib/backports"

class BackportsTest < Minitest::Test
  B = SiteBuild::Backports

  def setup
    @dir = Dir.mktmpdir
    @root = File.join(@dir, "root")
    @tree = File.join(@dir, "tree")
    FileUtils.mkdir_p(@root)
    git("init", "-q", "-b", "main")
    commit("site/index.html" => "one\ntwo\nthree\n", "cybertrain.rb" => "1\n")
    git("tag", "v1.0.0")
    git("worktree", "add", "-q", "--detach", @tree, "v1.0.0")
  end

  def teardown = FileUtils.rm_rf(@dir)

  def git(*args)
    out, = B.git(@root, "-c", "user.name=t", "-c", "user.email=t@localhost", "-c", "commit.gpgsign=false", *args)
    out.strip
  end

  def commit(files)
    files.each do |name, text|
      FileUtils.mkdir_p(File.dirname(File.join(@root, name)))
      File.write(File.join(@root, name), text)
    end
    git("add", "-A")
    B.git(@root, "-c", "user.name=t", "-c", "user.email=t@localhost", "-c", "commit.gpgsign=false",
          "commit", "-q", "-m", "change", env: { "GIT_COMMITTER_DATE" => "2020-01-02T03:04:05+00:00" })
    git("rev-parse", "HEAD")
  end

  def apply(list, tag: "v1.0.0") = B.apply(root: @root, tree: @tree, tag: tag, list: list)

  def test_parse
    id = "a" * 40
    assert_equal [id, id], B.parse("# note\n\n#{id}  # why\n#{id}\n")
    assert_match(/:2: not a full commit id: abc/, assert_raises(RuntimeError) { B.parse("\nabc\n") }.message)
  end

  def test_applies_the_pages_alone_and_keeps_the_date
    id = commit("site/index.html" => "one\n2\nthree\n", "site/README.md" => "x\n", "cybertrain.rb" => "2\n")
    assert_equal ["backport #{id[0, 8]}: applied to v1.0.0"], apply(id)
    assert_equal "one\n2\nthree\n", File.read(File.join(@tree, "site/index.html"))
    assert_equal "1\n", File.read(File.join(@tree, "cybertrain.rb"))
    refute File.exist?(File.join(@tree, "site/README.md"))
    assert_match(/\A2020-01-02T03:04:05/, B.git(@tree, "log", "-1", "--format=%cI")[0])
  end

  def test_a_merge_commit_brings_its_branch
    git("checkout", "-q", "-b", "topic")
    commit("site/a.html" => "a\n")
    commit("site/b.html" => "b\n")
    git("checkout", "-q", "main")
    commit("site/c.html" => "not this\n")
    git("merge", "-q", "--no-ff", "--no-edit", "topic")
    apply(git("rev-parse", "HEAD"))
    assert_equal %w[a.html b.html index.html], Dir.children(File.join(@tree, "site")).sort
  end

  def test_what_the_release_has_is_skipped
    assert_match(/has it already/, apply(git("rev-parse", "v1.0.0")).first)
  end

  def test_a_conflict_and_an_unknown_commit_fail
    commit("site/index.html" => "one\nnew feature\nthree\n")
    id = commit("site/index.html" => "one\nnew feature, fixed\nthree\n")
    assert_match(/does not apply to v1.0.0/, assert_raises(RuntimeError) { apply(id) }.message)
    assert_match(/not in this branch's history/, assert_raises(RuntimeError) { apply("b" * 40) }.message)
  end
end
