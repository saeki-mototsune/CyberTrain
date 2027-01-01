# frozen_string_literal: true

# Tells the two halves of a built site apart (script/site-build): the latest
# release at the top and the development version under next/. Edits the built
# HTML, so that the hand-written pages, the guides and YARD's API reference
# all get it from here, whichever version built them.
#
#   next/     a notice on every page, with a link to the released page; the
#             URLs in <head>, JSON-LD and links under next/; noindex; no
#             robots.txt
#   release   a line on the guides, the tutorial, the deploy page and the API
#             reference naming the release, with a link to the development
#             version; links to the repository's files go to the tag, not main
#   both      a page only next/ has gets a redirect at its place in the
#             release: such addresses were published before there was a next/,
#             and messages and READMEs name them

require "cgi"
require "fileutils"
require "pathname"

module SiteBuild
  class Versions
    BASE = "https://www.cybertrain.dev/"
    NEXT = "next/"
    REPO = "https://github.com/saeki-mototsune/CyberTrain/"
    LANGS = %w[ja zh ru fr].freeze
    # YARD's frame and search lists, shown inside other pages.
    FRAMES = %w[api/frames.html api/class_list.html api/file_list.html api/method_list.html].freeze
    # The pages of the release that name it.
    DOCS = %r{\A(?:(?:#{LANGS.join("|")})/)?(?:guide/|tutorial\.html|deploy\.html)|\Aapi/}
    # %s: the release's number. to_*: the link's text.
    WORDS = {
      "en" => { released: "These pages describe CyberTrain %s, the latest release.", to_next: "Development version",
                next: "Development version: these pages follow the main branch and may describe what is not released yet.",
                to_released: "This page for %s", only_next: "%s does not have this page." },
      "ja" => { released: "最新リリースの CyberTrain %s の内容です。", to_next: "開発版を見る",
                next: "開発版: main ブランチの内容です。まだリリースされていない機能を含むことがあります。",
                to_released: "%s のページを見る", only_next: "このページは %s にはありません。" },
      "zh" => { released: "本页内容对应最新版本 CyberTrain %s。", to_next: "查看开发版",
                next: "开发版：内容来自 main 分支，可能包含尚未发布的功能。",
                to_released: "查看 %s 的页面", only_next: "%s 中没有此页面。" },
      "ru" => { released: "Страницы описывают CyberTrain %s, последний выпуск.", to_next: "Версия в разработке",
                next: "Версия в разработке: страницы следуют ветке main и могут описывать то, что ещё не выпущено.",
                to_released: "Эта страница для %s", only_next: "В %s этой страницы нет." },
      "fr" => { released: "Ces pages décrivent CyberTrain %s, la dernière version publiée.", to_next: "Version en développement",
                next: "Version en développement : ces pages suivent la branche main et peuvent décrire ce qui n’est pas encore publié.",
                to_released: "Cette page pour %s", only_next: "%s n’a pas cette page." }
    }.freeze
    # With the notice rather than in style.css: a release's own style.css and
    # YARD's pages do not have it.
    STYLE = "<style>.site-version{margin:0;padding:10px 24px;font-size:14px;line-height:1.5;text-align:center;" \
            "background:rgba(128,128,128,.14)}.site-version a{color:inherit;text-decoration:underline;white-space:nowrap}" \
            ".site-version-next{background:#c8a96a;color:#0a0a0a}</style>"

    def initialize(site, tag:, release_tree:)
      @site = site
      @tag = tag
      @number = tag.delete_prefix("v")
      @tree = release_tree
      @released = pages(site).reject { |rel| rel.start_with?(NEXT) }
      @next = pages(File.join(site, NEXT))
    end

    def run
      # Before the edits: a redirect is told by the page as it was built.
      moved = (@next - @released - FRAMES).reject { |rel| redirect?(read(NEXT + rel)) }
      @next.each { |rel| edit(NEXT + rel) { |html| next_page(rel, html) } }
      @released.each { |rel| edit(rel) { |html| released_page(rel, html) } }
      moved.each { |rel| write_redirect(rel) }
      FileUtils.rm_f(File.join(@site, NEXT, "robots.txt"))
      texts
      "script/site-build: #{@released.size} pages of #{@tag}, #{@next.size} of the development version, " \
        "#{moved.size} redirects to pages only it has"
    end

    private

    def pages(dir) = Dir.glob("**/*.html", base: dir).sort
    def read(rel) = File.read(File.join(@site, rel), encoding: "UTF-8")
    def redirect?(html) = html[0, 4096].match?(/http-equiv="refresh"/i)

    def edit(rel)
      html = read(rel)
      edited = yield(html)
      File.write(File.join(@site, rel), edited) unless edited == html
    end

    def next_page(rel, html)
      # Addresses in attributes and JSON-LD, not the ones the text shows.
      html = html.gsub(%r{((?:href|content)=["'])#{Regexp.escape(BASE)}}) { "#{$1}#{BASE}#{NEXT}" }
      html = html.gsub(%r{<script type="application/ld\+json">.*?</script>}m) { |json| json.gsub(BASE, BASE + NEXT) }
      return html if redirect?(html)

      html = html.sub(/<meta charset=[^>]*>/i) { "#{$&}\n<meta name=\"robots\" content=\"noindex\">" } unless html.include?('content="noindex"')
      return html if FRAMES.include?(rel)

      words = words_for(rel)
      released = @released.include?(rel)
      text = released ? words[:next] : "#{words[:next]} #{format(words[:only_next], @number)}"
      link = released && %(<a href="#{relative(rel, from: NEXT + rel)}">#{format(words[:to_released], @number)}</a>)
      notice(NEXT + rel, html, text, link, "site-version site-version-next")
    end

    def released_page(rel, html)
      return html if redirect?(html)

      html = tagged(html)
      return html if FRAMES.include?(rel) || !rel.match?(DOCS)

      words = words_for(rel)
      # A page only the release has: to the index of its part.
      target = @next.include?(rel) ? rel : rel[%r{\Aapi/|\A(?:\w\w/)?(?:guide/)?}] + "index.html"
      link = %(<a href="#{relative(NEXT + target, from: rel)}">#{words[:to_next]}</a>)
      notice(rel, html, format(words[:released], @number), link, "site-version")
    end

    # Links to the repository's files at the release, where it has them.
    def tagged(text)
      text.gsub(%r{#{Regexp.escape(REPO)}(blob|tree)/main/([^"'#?)\s<]*)}) do
        File.exist?(File.join(@tree, $2)) ? "#{REPO}#{$1}/#{@tag}/#{$2}" : $&
      end
    end

    def words_for(rel) = WORDS.fetch(LANGS.find { |l| rel.start_with?("#{l}/") } || "en")
    def relative(rel, from:) = Pathname.new(rel).relative_path_from(Pathname.new(File.dirname(from))).to_s

    # Under the site's header; on YARD's pages, at the top of the content.
    def notice(rel, html, text, link, css)
      line = %(<p class="#{css}">#{[text, link || nil].compact.join(" ")}</p>\n)
      placed = html.sub(/<main id="main">|<div id="main"[^>]*>/) { |at| at.start_with?("<main") ? line + at : "#{at}\n#{line}" }
      raise "#{rel}: no place for the version notice" if placed == html

      placed.sub("</head>") { "#{STYLE}\n</head>" }
    end

    def write_redirect(rel)
      to = CGI.escapeHTML(relative(NEXT + rel, from: rel))
      file = File.join(@site, rel)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, <<~HTML)
        <!doctype html><meta charset="utf-8"><title>Moved</title><meta name="robots" content="noindex"><link rel="canonical" href="#{BASE}#{NEXT}#{rel}">
        <script>location.replace("#{to}" + location.hash)</script><meta http-equiv="refresh" content="0; url=#{to}">
        <p>Only the development version has this page: <a href="#{to}">#{to}</a>.</p>
      HTML
    end

    # llms.txt and llms-full.txt say which version they are, after the
    # description ("> ...").
    def texts
      { "" => "These pages describe CyberTrain #{@number}, the latest release. Development version: #{BASE}#{NEXT}llms.txt",
        NEXT => "Development version: these pages follow the main branch and may describe what is not released yet. " \
                "Latest release (#{@number}): #{BASE}llms.txt" }.each do |dir, line|
        %w[llms.txt llms-full.txt].each do |name|
          file = dir + name
          next unless File.exist?(File.join(@site, file))

          edit(file) do |text|
            text = dir.empty? ? tagged(text) : text.gsub(BASE, BASE + NEXT)
            marked = text.sub(/^> .*\n/) { "#{$&}\n#{line}\n" }
            raise "#{file}: no description line to put the version under" if marked == text

            marked
          end
        end
      end
    end
  end
end
