# Builds the guide pages (script/guide-pages): every source in docs/guide/
# and docs/guide/<lang>/, rendered (GuidePages::Render) into the shell of
# layout.html.erb, at its output path (spec "Output"):
#   tutorial.html, <lang>/tutorial.html          front matter path: tutorial.html
#   guide/<name>.html, <lang>/guide/<name>.html  the default (the only other path allowed)
# and, for the English pages, the old YARD URLs as redirects:
#   api/file.<name>.html                         -> the guide (not for index)
#   api/file.walkthrough.html                    -> tutorial.html
# Every problem in every source is collected; when there is any, nothing is
# written.
#
# Each page's <head> carries schema.org JSON-LD (View#json_ld): a TechArticle
# (the tutorial and the guides) or a CollectionPage (the Guides index), with
# its BreadcrumbList, and dateModified from the source's last commit when the
# source is tracked by git (script/sitemap reads it back for <lastmod>). A
# page without an introduction paragraph and no description in its front
# matter takes its description ("Title: Description") from its entry on the
# Guides index
# (index.md's "- [**Title**](name.md) — Description" lines, in its language).
#
#   errors = GuidePages::Build.run(root: repo, out: "site")   # [] when written

require "cgi"
require "erb"
require "fileutils"
require "json"
require "open3"
require_relative "source"
require_relative "outline"
require_relative "links"
require_relative "render"
require_relative "words"

module GuidePages
  module Build
    BASE = "https://www.cybertrain.dev/"
    LAYOUT = File.expand_path("../layout.html.erb", __dir__)
    HREFLANG = { "en" => "en", "ja" => "ja", "zh" => "zh-Hans", "ru" => "ru", "fr" => "fr" }.freeze
    OG_LOCALE = { "en" => "en_US", "ja" => "ja_JP", "zh" => "zh_CN", "ru" => "ru_RU", "fr" => "fr_FR" }.freeze
    LANG_NAME = { "en" => "English", "ja" => "日本語", "zh" => "简体中文", "ru" => "Русский", "fr" => "Français" }.freeze
    # CGI.unescapeHTML decodes only &amp; &lt; &gt; &quot; &apos; and numeric
    # references; the pages also type these named ones.
    NAMED = { "nbsp" => "\u00A0", "mdash" => "\u2014", "ndash" => "\u2013", "rsquo" => "\u2019",
              "lsquo" => "\u2018", "ldquo" => "\u201C", "rdquo" => "\u201D", "hellip" => "\u2026",
              "rarr" => "\u2192", "larr" => "\u2190", "middot" => "\u00B7", "times" => "\u00D7" }.freeze
    NAVS = %w[tutorial guides].freeze
    # og_image: a file name in site/assets/og/<lang>/.
    OG_IMAGE = /\A[\w.-]+\.png\z/
    # The script keeps the URL's fragment; the refresh and the link are for
    # browsers without JavaScript.
    REDIRECT = %(<!doctype html><meta charset="utf-8"><title>Moved</title><link rel="canonical" href="%<abs>s">) +
               %(<script>location.replace("%<rel>s" + location.hash)</script>) +
               %(<meta http-equiv="refresh" content="0; url=%<rel>s"><p>Moved to <a href="%<rel>s">%<rel>s</a>.</p>\n)

    module_function

    def run(root:, out:)
      root = File.expand_path(root)
      errors = []
      sources, bad = load(root, errors)
      links = Links.new(sources: sources, root: root)
      @root = root
      @index_cache = {}
      @git_tree = nil
      layout = ERB.new(File.read(LAYOUT, encoding: "UTF-8"), trim_mode: "-")
      files = {}
      sources.each_value do |by_name|
        by_name.each_value do |src|
          next if bad.include?(src.file)

          en_file = "docs/guide/#{src.name}.md"
          next if bad.include?(en_file)

          english = sources.fetch("en", {})[src.name]
          next errors << "#{src.file}: no English source #{en_file}" unless english

          path = Links.out_path(src)
          next errors << "#{src.file}: output #{path} is also written by another source" if files.key?(path)

          files[path] = page(src, english, links, layout)
        rescue Error => e
          errors << e.message
        end
      end
      errors.concat(links.errors)
      return errors.uniq unless errors.empty?

      files.merge!(redirects(sources.fetch("en", {})))
      files.each do |path, html|
        file = File.join(out, path)
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, html)
      end
      []
    end

    # Source.all, but a source that fails to load, has no single "# " title
    # or a path other than tutorial.html or guide/<name>.html is reported; bad
    # lists those files, which are not rendered (nor, for an English source,
    # its translations).
    def load(root, errors)
      bad = []
      sources = {}
      LANGS.each do |lang|
        dir = lang == "en" ? "docs/guide" : "docs/guide/#{lang}"
        Dir.glob(File.join(root, dir, "*.md")).sort.each do |f|
          next if File.basename(f) == "README.md"

          src = Source.load(f, root: root)
          (sources[lang] ||= {})[src.name] = src
          begin
            Outline.parse(src.body)
            check_path(src)
          rescue Error => e
            errors << "#{src.file}: #{e.message}"
            bad << src.file
          end
        rescue Error => e
          errors << e.message
          bad << File.join(dir, File.basename(f))
        end
      end
      [sources, bad]
    end

    def check_path(src)
      path = src.front["path"]
      allowed = ["tutorial.html", "guide/#{src.name}.html"]
      return if path.nil? || allowed.include?(path)

      raise Error, "path must be #{allowed.join(" or ")}, not #{path.inspect}"
    end

    def page(src, english, links, layout)
      links.ids_for(src.name) # an id used twice fails every page, linked to or not
      words = WORDS.fetch(src.lang)
      index = index_descriptions(@index_cache, src, links, words)
      view = View.new(src, english, Render.page(src, english: english, links: links, words: words), words,
                      index_description: index[src.name], modified: modified(src))
      view.meta = meta(src, links, words)
      layout.result(view.binding_for_layout)
    end

    # name => description, as plain text, from the Guides index in src's
    # language (docs/guide/index.md or docs/guide/<lang>/index.md).
    def index_descriptions(cache, src, links, words)
      cache[src.lang] ||= begin
        dir = src.lang == "en" ? "docs/guide" : "docs/guide/#{src.lang}"
        file = File.join(@root, dir, "index.md")
        text = File.exist?(file) ? File.read(file, encoding: "UTF-8") : ""
        text.scan(/^- \[\*\*.+?\*\*\]\(([\w-]+)\.md\) — (.+)$/).to_h do |name, desc|
          [name, View.flat(Render.inline(desc, source: src, links: links, words: words))]
        end
      end
    end

    # The source's last commit time (ISO 8601); nil when the repository is
    # not a git work tree (the tests' fixtures) or the source is not
    # committed yet. A git that fails inside a work tree is an error, not a
    # page without a date.
    def modified(src)
      @git_tree = git("rev-parse", "--is-inside-work-tree")&.strip == "true" if @git_tree.nil?
      return nil unless @git_tree

      out = git("log", "-1", "--format=%cI", "--", src.file)
      raise Error, "#{src.file}: git log failed" unless out

      out.strip.empty? ? nil : out.strip
    end

    # git's output in the repository, or nil when it fails or is missing.
    def git(*args)
      out, _err, status = Open3.capture3("git", "-C", @root, *args)
      status.success? ? out : nil
    rescue SystemCallError
      nil
    end

    def meta(src, links, words)
      rows = src.front["meta"] || []
      ok = rows.is_a?(Array) && rows.all? { |r| r.is_a?(Hash) && r.keys.map(&:to_s).sort == %w[term text] }
      raise Error, "#{src.file}: meta must be a list of {term, text}" unless ok

      rows.map do |r|
        r = r.transform_keys(&:to_s)
        [View.text(r["term"].to_s), Render.inline(r["text"].to_s, source: src, links: links, words: words)]
      end
    end

    def redirects(english)
      english.each_value.with_object({}) do |src, out|
        next if src.name == "index"

        name = src.name == "tutorial" ? "walkthrough" : src.name
        target = Links.out_path(src)
        rel = "../#{target}"
        out["api/file.#{name}.html"] = format(REDIRECT, abs: BASE + target, rel: rel)
      end
    end

    # What layout.html.erb sees: the page, its words, and its place on the site.
    class View
      Lang = Struct.new(:hreflang, :url, :item)

      attr_accessor :meta
      attr_reader :page, :lang, :url, :langs, :up, :home, :title, :description,
                  :og_title, :og_description, :og_image, :crumbs, :toc_title, :toc_label

      # Front matter text: escaped, but entities kept as typed.
      def self.text(s)
        s.to_s.gsub(/&(?!(?:[A-Za-z][A-Za-z0-9]*|#\d+|#x\h+);)/, "&amp;")
         .gsub("<", "&lt;").gsub(">", "&gt;").gsub('"', "&quot;").gsub("\u00A0", "&nbsp;")
      end

      # HTML text as plain text: every entity the pages use decoded.
      def self.unescape(s) = CGI.unescapeHTML(s.to_s.gsub(/&(#{NAMED.keys.join("|")});/) { NAMED[Regexp.last_match(1)] })

      # Rendered HTML as one line of text, for <title> and attributes.
      def self.flat(html) = strip_tags(html.to_s).gsub('"', "&quot;").split.join(" ")

      # Tags removed until none is left: one pass over "<scr<b>ipt>" would
      # leave a new "<script>" behind.
      def self.strip_tags(html)
        loop do
          stripped = html.gsub(/<[^>]*>/, "")
          return stripped if stripped == html

          html = stripped
        end
      end

      def initialize(src, english, page, words, index_description: nil, modified: nil)
        @page, @words, @lang, @name, @modified = page, words, src.lang, src.name, modified
        front = src.front
        @nav = front["nav"] || "guides"
        raise Error, "#{src.file}: nav must be one of #{NAVS.join(", ")}, not #{@nav.inspect}" unless NAVS.include?(@nav)

        path = Links.out_path(src)
        rel = Links.out_path(english) # the page's path in any language, from the language root
        @url = BASE + path
        @up = "../" * path.count("/")
        @home = "../" * rel.count("/")
        @langs = LANGS.map do |l|
          href = @up + Links.lang_root(l) + rel
          item = %(<li><a href="#{href}" hreflang="#{HREFLANG[l]}" lang="#{HREFLANG[l]}"#{' aria-current="true"' if l == @lang}>#{LANG_NAME[l]}</a></li>)
          Lang.new(HREFLANG[l], BASE + Links.lang_root(l) + rel, item)
        end
        @title = front.key?("title") ? View.text(front["title"]) : View.flat(page.h1)
        @description = front.key?("description") ? View.text(front["description"]) : View.flat(page.intro_html)
        @description = "#{@title}: #{index_description}" if @description.empty? && index_description
        @og_title = front.key?("og_title") ? View.text(front["og_title"]) : @title
        @og_description = front.key?("og_description") ? View.text(front["og_description"]) : @description
        og = front.key?("og_image") ? front["og_image"] : "index.png"
        unless og.is_a?(String) && og.match?(OG_IMAGE)
          raise Error, "#{src.file}: og_image must be a .png file name, not #{og.inspect}"
        end
        @og_image = CGI.escapeHTML("#{BASE}assets/og/#{@lang}/#{og}")
        # After "CyberTrain": [text, href or nil]; guides sit under the Guides index.
        crumb = front.key?("crumb") ? View.text(front["crumb"]) : page.h1
        guides = w(:guides)
        @crumbs = if @nav == "tutorial" then [[crumb, nil]]
                  elsif src.name == "index" then [[guides, nil]]
                  else [[guides, "#{@home}guide/index.html"], [crumb, nil]]
                  end
        @toc_title = front.key?("toc_title") ? View.text(front["toc_title"]) : w(:contents)
        @toc_label = @nav == "tutorial" ? w(:steps_label) : @toc_title
      end

      # schema.org JSON-LD for the <head>: the page (a TechArticle, or a
      # CollectionPage for the Guides index), part of the site and about
      # CyberTrain (the @ids the home page defines), and its breadcrumbs.
      def json_ld
        plain = ->(html) { View.unescape(View.strip_tags(html.to_s)).split.join(" ") }
        home_url = BASE + Links.lang_root(@lang)
        crumbs = [["CyberTrain", home_url]] + @crumbs.map do |text, href|
          [plain.(text), href && BASE + Links.lang_root(@lang) + href.sub(/\A(\.\.\/)*/, "")]
        end
        crumbs[-1][1] = @url
        page = {
          "@type" => @name == "index" ? "CollectionPage" : "TechArticle",
          "@id" => @url,
          "url" => @url,
          "headline" => plain.(@title),
          "name" => plain.(@title),
          "description" => plain.(@description),
          "inLanguage" => html_lang,
          "image" => CGI.unescapeHTML(@og_image),
          "isPartOf" => { "@id" => "#{BASE}#website" },
          "about" => { "@id" => "#{BASE}#software" },
          "breadcrumb" => { "@id" => "#{@url}#breadcrumb" }
        }
        page.delete("headline") if @name == "index"
        page["dateModified"] = @modified if @modified
        list = {
          "@type" => "BreadcrumbList",
          "@id" => "#{@url}#breadcrumb",
          "itemListElement" => crumbs.each_with_index.map do |(name, item), i|
            { "@type" => "ListItem", "position" => i + 1, "name" => name, "item" => item }
          end
        }
        JSON.generate({ "@context" => "https://schema.org", "@graph" => [page, list] })
            .gsub("<", "\\u003c").gsub(">", "\\u003e").gsub("&", "\\u0026")
      end

      def html_lang = HREFLANG.fetch(@lang)
      def og_locale = OG_LOCALE.fetch(@lang)
      def other_locales = LANGS.reject { |l| l == @lang }.map { |l| OG_LOCALE[l] }
      def w(key) = View.text(@words.fetch(key))
      def current(nav) = nav == @nav ? ' aria-current="page"' : ""
      def toc_num(num) = View.text(num).gsub("→", "&rarr;")
      def binding_for_layout = binding
    end
  end
end
