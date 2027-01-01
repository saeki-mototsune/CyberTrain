# Cybertrain::AllowBrowser -- which browser a User-Agent names and whether
# it is older than a controller's `allow_browser` line takes
# (Controller.allow_browser, docs/design.md D256). It answers as Rails'
# allow_browser with the useragent gem does for the browsers a set can
# name; a browser no set names, a bot, and a client that says neither its
# name nor its version are let in.
require "cybertrain/public_files"

module Cybertrain
  # @api private
  module AllowBrowser
    # Rails' `versions: :modern`: import maps, CSS nesting and :has, web
    # push, badges and WebP images. A method, not a constant: Spinel
    # refuses the constant Hash once Errors is in the program.
    def self.modern = { "safari" => "17.2", "chrome" => "120", "firefox" => "121", "opera" => "106", "ie" => "" }

    PAGE = "406-unsupported-browser.html"
    FALLBACK = "This browser is not supported. Please update it to continue.\n"

    PRODUCT = %r{([A-Za-z][\w.\-]*)/([\d.]+)}
    IOS = /(?:iPhone |CPU )OS (\d+(?:_\d+)*) like Mac/
    TRIDENT = /Trident\/.*rv:([\d.]+)/
    MSIE = /MSIE ([\d.]+)/

    # One `allow_browser` line: the least version of each browser it names
    # ("" for one it refuses whatever its version), and the method to
    # answer with, nil for the page.
    class Rule
      attr_reader :least_versions, :block_method

      def initialize(least_versions, block_method)
        @least_versions = least_versions
        @block_method = block_method
      end
    end

    # Every rule, in declaration order; a callback keeps its index.
    ALL = Array.new(0) { Rule.new(modern, nil) }

    # `versions:` as {Rule} keeps it.
    def self.least_versions_of(versions)
      case versions
      when Symbol
        return modern if versions == :modern

        message = "allow_browser: versions: takes :modern or a Hash of browsers, not #{versions.inspect}"
        raise ArgumentError, message
      when Hash
        out = { "" => "" }
        out.delete("")
        versions.each { |name, least| out[name.to_s] = least == false ? "" : least.to_s }
        out
      else
        message = "allow_browser: versions: takes :modern or a Hash of browsers"
        raise ArgumentError, message
      end
    end

    # Whether `agent` is a browser the rule names, in a version older than
    # it takes.
    def self.refused?(agent, least_versions)
      found = AllowBrowser.identify(agent)
      name = found[0]
      version = found[1]
      return false if name.empty? || version.empty? || !least_versions.key?(name)

      least = least_versions[name].to_s
      least.empty? || AllowBrowser.older?(version, least)
    end

    # The browser and its version: ["chrome", "120.0.6099.71"]; two empty
    # Strings for a bot and for an agent that names no product.
    def self.identify(agent)
      text = agent.to_s
      names = Array.new(0) { "" }
      versions = Array.new(0) { "" }
      # The products stand outside the parentheses of the comments.
      AllowBrowser.without_comments(text).scan(PRODUCT) do |pair|
        names << pair[0].to_s.downcase
        versions << pair[1].to_s
      end
      return ["", ""] if names.empty? || AllowBrowser.bot?(text, names)

      at = AllowBrowser.product_at(names, %w[edge edg edga edgios])
      return ["edge", versions[at]] if at >= 0

      m = text.match(MSIE)
      m = text.match(TRIDENT) if m.nil?
      return ["ie", m[1].to_s] unless m.nil?

      if names[0] == "opera" || names[names.size - 1] == "opr"
        at = names.index("version")
        at = names.index("opr") if at.nil?
        return ["opera", at.nil? ? versions[0] : versions[at]]
      end
      return ["vivaldi", versions[names.index("vivaldi").to_i]] if names.include?("vivaldi")

      at = AllowBrowser.product_at(names, %w[crios chrome])
      return ["chrome", versions[at]] if at >= 0
      return AllowBrowser.webkit(text, names, versions) if names.include?("applewebkit")

      at = AllowBrowser.product_at(names, ["firefox"])
      return ["firefox", versions[at]] if at >= 0

      [names[0], versions[0]]
    end

    # Safari, and every other browser on an iPhone or iPad, whose engine is
    # Safari's and as old as the system.
    def self.webkit(text, names, versions)
      return ["android", ""] if text.include?("Android")

      at = AllowBrowser.product_at(names, ["version"])
      return ["safari", versions[at]] if at >= 0

      m = text.match(IOS)
      m.nil? ? ["safari", ""] : ["safari", m[1].to_s.tr("_", ".")]
    end

    def self.bot?(text, names)
      text.match?(/\([^)]*bot/i) || names[0].include?("bot") || names.include?("chrome-lighthouse")
    end

    # The first of `wanted` among the products, -1 for none.
    def self.product_at(names, wanted)
      i = 0
      while i < wanted.size
        at = names.index(wanted[i])
        return at.to_i unless at.nil?

        i += 1
      end
      -1
    end

    def self.without_comments(text) = text.gsub(/\([^)]*\)/, " ")

    # Number by number, "17" being older than "17.2".
    def self.older?(version, least)
      a = version.split(".")
      b = least.split(".")
      i = 0
      while i < b.size
        return true if i >= a.size

        x = a[i].to_i
        y = b[i].to_i
        return x < y unless x == y

        i += 1
      end
      false
    end

    # public/406-unsupported-browser.html, "" when there is none.
    def self.page_html(root)
      return PublicFiles.read(root, PAGE) if PublicFiles.embedded?(root, PAGE)

      path = "#{root}/#{PAGE}"
      File.file?(path) ? File.read(path) : ""
    end
  end
end
