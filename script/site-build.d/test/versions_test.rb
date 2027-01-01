# Tests for SiteBuild::Versions, over a small built site.
# usage: ruby script/site-build.d/test/versions_test.rb

require "minitest/autorun"
require "fileutils"
require "tmpdir"
require_relative "../lib/versions"

class VersionsTest < Minitest::Test
  BASE = "https://www.cybertrain.dev/"
  GITHUB = "https://github.com/saeki-mototsune/CyberTrain/"
  MOVED = %(<!doctype html><meta charset="utf-8"><link rel="canonical" href="#{BASE}guide/a.html">) +
          %(<meta http-equiv="refresh" content="0; url=../guide/a.html">)

  def setup
    @dir = Dir.mktmpdir
    @site = File.join(@dir, "site")
    @tree = File.join(@dir, "tree")
    write(@tree, "docs/kept.md", "")
    ["", "next/"].each do |half|
      %w[index.html guide/index.html guide/a.html ja/guide/index.html ja/guide/a.html].each { |rel| write(@site, half + rel, page(rel)) }
      write(@site, "#{half}api/A.html", yard("A"))
      write(@site, "#{half}api/class_list.html", "<html><head><meta charset=\"utf-8\"></head><body></body></html>")
      write(@site, "#{half}api/file.a.html", MOVED)
      write(@site, "#{half}robots.txt", "")
      write(@site, "#{half}llms.txt", "# CyberTrain\n\n> Words.\n\n[a](#{BASE}guide/a.html) [k](#{GITHUB}blob/main/docs/kept.md)\n")
    end
    %w[guide/old.html ja/guide/old.html api/Old.html].each { |rel| write(@site, rel, rel.start_with?("api") ? yard("Old") : page(rel)) }
    write(@site, "next/ja/guide/new.html", page("ja/guide/new.html"))
    write(@site, "next/api/file.new.html", MOVED)
    SiteBuild::Versions.new(@site, tag: "v1.2.3", release_tree: @tree).run
  end

  def teardown = FileUtils.rm_rf(@dir)

  def write(dir, rel, text)
    FileUtils.mkdir_p(File.dirname(File.join(dir, rel)))
    File.write(File.join(dir, rel), text)
  end

  def read(rel) = File.read(File.join(@site, rel), encoding: "UTF-8")
  def notice(rel) = read(rel)[%r{<p class="site-version.*?</p>}m]

  def page(rel)
    <<~HTML
      <!doctype html><html><head>
      <meta charset="utf-8">
      <link rel="canonical" href="#{BASE}#{rel}">
      <script type="application/ld+json">{"url":"#{BASE}#{rel}"}</script>
      </head><body>
      <main id="main"><code>#{BASE}</code> <a href="#{GITHUB}blob/main/docs/kept.md#x">k</a> <a href="#{GITHUB}blob/main/docs/gone.md">g</a></main>
      </body></html>
    HTML
  end

  def yard(name) = %(<html><head><meta charset="utf-8"></head><body><div id="main" tabindex="-1">#{name}</div></body></html>)

  def test_the_releases_guides_name_it
    assert_includes notice("guide/a.html"), "CyberTrain 1.2.3, the latest release. <a href=\"../next/guide/a.html\">"
    assert_includes notice("ja/guide/a.html"), "最新リリースの CyberTrain 1.2.3"
    assert_includes notice("api/A.html"), "\"../next/api/A.html\""
    assert_nil notice("index.html")
    refute_includes read("guide/a.html"), "noindex"
    assert_includes read("guide/a.html"), %(rel="canonical" href="#{BASE}guide/a.html")
  end

  def test_a_page_only_the_release_has_links_to_the_index_of_its_part
    assert_includes notice("guide/old.html"), "\"../next/guide/index.html\""
    assert_includes notice("ja/guide/old.html"), "\"../../next/ja/guide/index.html\""
    assert_includes notice("api/Old.html"), "\"../next/api/index.html\""
  end

  def test_the_releases_links_to_files_name_its_tag
    assert_includes read("guide/a.html"), "#{GITHUB}blob/v1.2.3/docs/kept.md#x"
    assert_includes read("guide/a.html"), "#{GITHUB}blob/main/docs/gone.md"
    assert_includes read("next/guide/a.html"), "#{GITHUB}blob/main/docs/kept.md#x"
  end

  def test_the_development_version_says_so_and_stays_out_of_search
    html = read("next/guide/a.html")
    assert_includes notice("next/guide/a.html"), "<a href=\"../../guide/a.html\">This page for 1.2.3</a>"
    assert_includes html, '<meta name="robots" content="noindex">'
    assert_includes html, %(rel="canonical" href="#{BASE}next/guide/a.html")
    assert_includes html, %({"url":"#{BASE}next/guide/a.html"})
    assert_includes html, "<code>#{BASE}</code>"
    assert notice("next/index.html")
    assert_nil notice("next/api/class_list.html")
    refute File.exist?(File.join(@site, "next/robots.txt"))
    assert File.exist?(File.join(@site, "robots.txt"))
  end

  def test_a_page_only_the_development_version_has
    assert_includes notice("next/ja/guide/new.html"), "このページは 1.2.3 にはありません。</p>"
    assert_includes read("ja/guide/new.html"), 'content="0; url=../../next/ja/guide/new.html"'
    refute File.exist?(File.join(@site, "api/file.new.html")) # an old address's redirect
  end

  def test_redirects_are_left_alone
    assert_equal MOVED, read("api/file.a.html")
    assert_includes read("next/api/file.a.html"), "#{BASE}next/guide/a.html"
  end

  def test_llms_txt
    assert_includes read("llms.txt"), "> Words.\n\nThese pages describe CyberTrain 1.2.3"
    assert_includes read("llms.txt"), "#{GITHUB}blob/v1.2.3/docs/kept.md"
    assert_includes read("next/llms.txt"), "[a](#{BASE}next/guide/a.html)"
    assert_includes read("next/llms.txt"), "Latest release (1.2.3): #{BASE}llms.txt"
  end
end
