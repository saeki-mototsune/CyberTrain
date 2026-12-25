require "json"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/views"

module Cybertrain
  module CLI
    module Port
      # app/assets, app/javascript, vendor/javascript, config/importmap.rb
      # and package.json: the files the build digests, and what they need.
      class AssetScan < Scan
        IMPORT = %r{(?:\bfrom\s*|\bimport\s*\(?\s*)["']([^"']+)["']}
        IMPORT_RULES = { "@hotwired/turbo-rails" => "assets.turbo_rails", "@rails/actioncable" => "assets.action_cable",
                         "actioncable" => "assets.action_cable", "@rails/actiontext" => "assets.action_text",
                         "lexxy" => "assets.lexxy" }.freeze
        CABLE = /\bimport\s*\{[^}]*\bcable\b[^}]*\}\s*from\s*["']@hotwired\/turbo-rails["']/
        BUNDLERS = %w[esbuild vite webpack webpack-cli rollup parcel shakapacker @rails/webpacker bun-types @rspack/core
                      vite-plugin-ruby].freeze
        COMPILED = /\.(ts|tsx|jsx|vue|svelte|coffee)\z/
        SASS = /\.(scss|sass|less)(\.erb)?\z/
        TAILWIND = /^\s*@(tailwind\s+(base|utilities|components)|import\s+["']tailwindcss)/
        DIRECTIVE = %r{^\s*(?://|\*|\#|/\*)=\s*(require|link|stub)}

        private

        def scan
          @assets = @source.files("app/assets/*/**/*", "app/javascript/**/*", "vendor/javascript/**/*")
          @logical = @assets.group_by { |path| logical(path) }
          names
          @assets.each { |path| @source.guard(path) { asset(path) } }
          @source.files("vendor/assets/**/*", "lib/assets/**/*").group_by { |path| path[%r{\A\w+/assets}] }
                 .each_value { |paths| hit("assets.vendor", paths.first, 1, File.basename(paths.first)) }
          @source.guard("config/importmap.rb") { import_map } if @source.exist?("config/importmap.rb")
          package if @source.exist?("package.json")
        end

        # A file's name below its root (docs/guide/assets.md).
        def logical(path) = path.sub(%r{\A(app/assets/[^/]+|app/javascript|vendor/javascript)/}, "")

        def names
          @logical.each do |name, paths|
            paths.drop(1).each { |path| hit("assets.duplicate", path, 1, "#{name} is also #{paths.first}") }
          end
          @assets.each { |path| hit("assets.name", path, 1, File.basename(path)) if logical(path).match?(/[\s\\]/) }
        end

        def asset(path)
          base = File.basename(path)
          if path.start_with?("app/assets/builds/") then nil
          elsif base.match?(COMPILED) then hit("assets.compiled_script", path, 1, base)
          elsif base.match?(SASS) then hit("assets.sass", path, 1, base)
          elsif base.match?(/\.(js|css)\.erb\z/) then hit("assets.sprockets", path, 1, base)
          elsif base.match?(/\.(js|mjs)\z/) then script(path)
          elsif base.end_with?(".css") then stylesheet(path)
          end
        end

        def stylesheet(path)
          text = @source.text(path)
          first(path, text, DIRECTIVE, "assets.sprockets")
          first(path, text, TAILWIND, "assets.tailwind")
        end

        def script(path)
          return first(path, @source.text(path), DIRECTIVE, "assets.sprockets") if path.start_with?("app/assets/")
          return if path.start_with?("vendor/")

          text = @source.text(path)
          cable = first(path, text, CABLE, "assets.action_cable")
          each_import(path, text) do |name, line, code|
            rule = IMPORT_RULES[name]
            hit(rule, path, line, code) if rule && !(cable && rule == "assets.turbo_rails")
          end
          # Listeners and selectors for the editor's elements, without an import.
          return if text.match?(/["']lexxy["']/)

          first(path, text, %r{^(?!\s*(?://|\*|/\*)).*?\blexxy\b}i, "assets.lexxy")
        end

        def each_import(path, text)
          text.scan(IMPORT) do |(name)|
            line = @source.line_at(path, Regexp.last_match.byteoffset(1).first)
            code = @source.lines_of(path)[line - 1].strip
            yield name, line, code unless code.start_with?("//", "*")
          end
        end

        def first(path, text, pattern, rule)
          found = text.match(pattern)
          return false if found.nil?

          line = text[0...(found.begin(0) + found[0][/\A\s*/].size)].count("\n")
          hit(rule, path, line + 1, text.lines[line].strip[0, 90])
        end

        # --- the import map ----------------------------------------------------

        def import_map
          path = "config/importmap.rb"
          tree = @source.ruby(path)
          return if tree.nil?

          tree.statements.body.each do |node|
            if !readable_pin?(node) then hit("assets.importmap_line", path, node)
            elsif node.name == :pin && !served?(node) then hit("assets.importmap_pin", path, node)
            end
          end
        end

        PIN_KEYWORDS = { pin: { "to" => Prism::StringNode, "preload" => nil },
                         pin_all_from: { "under" => Prism::StringNode, "preload" => nil } }.freeze

        # `pin "name", to: "file.js", preload: false` with literals only.
        def readable_pin?(node)
          return false unless node.is_a?(Prism::CallNode) && node.receiver.nil? && PIN_KEYWORDS.key?(node.name)
          return false unless Ast.positional(node).map(&:class) == [Prism::StringNode]

          known = PIN_KEYWORDS[node.name]
          Ast.keywords(node).all? do |name, value|
            known.key?(name) && (known[name] ? value.is_a?(known[name]) : %w[true false].include?(value.slice))
          end
        end

        def served?(node)
          to = Ast.literal(Ast.keywords(node)["to"])
          target = to || "#{Ast.literal(Ast.positional(node).first)}.js"
          target.match?(%r{\A(https?:)?//}) || @logical.key?(target)
        end

        # --- package.json --------------------------------------------------------

        def package
          json = JSON.parse(@source.text("package.json"))
          return @source.unread["package.json"] ||= "not a JSON object" unless json.is_a?(Hash)

          packages = %w[dependencies devDependencies].flat_map { |key| json[key].is_a?(Hash) ? json[key].keys : [] }
          name = (packages & BUNDLERS).first
          return if name.nil?

          line = @source.text("package.json").lines.index { |text| text.include?("\"#{name}\"") }.to_i
          hit("assets.bundler", "package.json", line + 1, name)
        rescue JSON::ParserError
          @source.unread["package.json"] ||= "not JSON"
        end
      end
    end
  end
end
