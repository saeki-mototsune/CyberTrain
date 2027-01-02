require "cybertrain/feature_catalog"
require "cybertrain/generator/code_view"
require "cybertrain/generator/dialect"
require "cybertrain/generator/source_text"
require "cybertrain/template/expr_lexer"

module Cybertrain
  module Gen
    # Cybertrain::Gen::ViewRequires -- `spin run gen` refuses a view that
    # calls a helper of a subsystem bin/NAME.rb does not require
    # (docs/design.md D85, "What a missing line does"). Without the line the helper is not compiled in, and the
    # page would fail only when rendered; gen says it first:
    #
    #   app/views/articles/show.html.erb:3: turbo_stream_from needs require "cybertrain/streams" in bin/blog.rb,
    #   from the package cybertrain-hotwire (cybertrain spin add cybertrain-hotwire --git ... --ref ...)
    #
    # NAME is spin.toml's [package] name. bin/NAME.rb is read lexically: a
    # line that is, after its indentation, `require "LINE"` (or 'LINE', or
    # require("LINE")) adds what FeatureCatalog.loaded_by(LINE) loads;
    # `require "cybertrain"` (or "cybertrain/mysql") loads every
    # subsystem but a package's. A require written another way, or in a file
    # bin/NAME.rb requires, is not seen. With no spin.toml name or no bin/NAME.rb (a fixture tree,
    # an app laid out otherwise) nothing is refused: the check needs the file to say what is loaded.
    #
    # The views are app/views/**/*.erb and app/components/**/*.erb. In each
    # `<% %>`, `<%= %>` and `<%== %>` tag (not `<%# %>` nor a literal `<%%`)
    # a helper counts where Ruby would call it: a bare name (not after `.`,
    # `::`, `@` or `:`, nor a `name:` key) or the one in `method(:name)`,
    # outside string literals and `#` comments; inside a "#{...}" interpolation it counts. The tokens are
    # those of the templates themselves (Template::ExprLexer).
    #
    # A `rate_limit` line of a controller or a controller concern is refused
    # the same way without cybertrain/rate_limit (docs/design.md D219):
    # Spinel compiles it against the no-op of ActiveSupport::Concern, with
    # no warning, and the binary would limit nothing.
    module ViewRequires
      # Among the missing helpers, `cached:` of `render partial:, collection:`,
      # which needs the cache.
      KEPT = "cached:"

      # Every refusal for the application at `root`, in file and line
      # order; empty when the views need nothing bin/NAME.rb lacks.
      # @param root [String]
      # @return [Array<String>]
      def self.problems(root)
        out = Array.new(0) { "" }
        name = package_name(root)
        return out if name.empty?

        bin = "#{root}/bin/#{name}.rb"
        return out unless File.file?(bin)

        loaded = loaded_subsystems(File.read(bin))
        rate_limit_problems(root, name, out) unless loaded.include?("rate_limit")
        missing = Array.new(0) { "" }
        FeatureCatalog.view_helpers.each do |helper|
          missing << helper unless loaded.include?(FeatureCatalog.helper_subsystem(helper))
        end
        missing << KEPT unless loaded.include?("cache")
        return out if missing.empty?

        %w[app/views app/components].each do |dir|
          ViewsEmitter.view_files("#{root}/#{dir}").each do |rel|
            path = "#{dir}/#{rel}"
            scan_template(File.read("#{root}/#{path}"), path, missing, name, out)
          end
        end
        out
      end

      # Appends a refusal for each `rate_limit` line under app/controllers.
      # @return [nil]
      def self.rate_limit_problems(root, name, out)
        needs = FeatureCatalog.require_line("rate_limit")
        SourceText.ruby_files("#{root}/app/controllers").each do |path|
          CodeView.of(File.read(path)).codes.each_with_index do |code, i|
            words = code.strip
            next unless words.start_with?("rate_limit ") || words.start_with?("rate_limit(")

            rel = path[root.length + 1, path.length].to_s
            out << "#{rel}:#{i + 1}: rate_limit needs require \"#{needs}\" in bin/#{name}.rb"
          end
        end
        nil
      end

      # spin.toml's [package] name; "" without one.
      # @param root [String]
      # @return [String]
      def self.package_name(root)
        path = "#{root}/spin.toml"
        return "" unless File.file?(path)

        section = ""
        File.read(path).split("\n").each do |raw|
          line = raw.strip
          if line.start_with?("[")
            section = line
          elsif section == "[package]" && line.start_with?("name")
            rest = line[4, line.size - 4].strip
            if rest.start_with?("=")
              value = rest[1, rest.size - 1].strip
              return value[1, value.size - 2] if value.size >= 2 && value.start_with?("\"") && value.end_with?("\"")
            end
          end
        end
        ""
      end

      # The subsystems the require lines of `source` (bin/NAME.rb) load.
      # @param source [String]
      # @return [Array<String>]
      def self.loaded_subsystems(source)
        out = Array.new(0) { "" }
        source.split("\n").each do |raw|
          spec = Dialect.required_spec(raw.strip)
          FeatureCatalog.loaded_by(spec).each { |s| out << s } unless spec.empty?
        end
        out
      end

      # Appends a refusal to `out` for each call of a `missing` helper in
      # the tags of the template `source` (at `path`).
      # @return [nil]
      def self.scan_template(source, path, missing, name, out)
        i = 0
        line = 1
        n = source.size
        while i < n
          open = source.index("<%", i)
          break if open.nil?

          line += newlines(source, i, open)
          if source[open + 2] == "%"
            i = open + 3
            next
          end
          start = open + 2
          comment = source[start] == "#"
          start += 1 while start < n && (source[start] == "=" || source[start] == "-")
          close = tag_end(source, start)
          close = n if close < 0
          scan_code(source[start, close - start], line, path, missing, name, out) unless comment
          line += newlines(source, open, close)
          i = close + 2
        end
        nil
      end

      # The index of the `%>` that closes a tag whose code starts at
      # `from` (a `%%>` is a literal `%>`, as Template::Lexer reads it); -1
      # when the tag is not closed.
      # @return [Integer]
      def self.tag_end(source, from)
        j = from
        while true
          k = source.index("%>", j)
          return -1 if k.nil?
          return k unless k > from && source[k - 1] == "%"

          j = k + 2
        end
      end

      # How many newlines source[from...to] has.
      # @return [Integer]
      def self.newlines(source, from, to)
        count = 0
        k = from
        while k < to
          count += 1 if source[k] == "\n"
          k += 1
        end
        count
      end

      # Appends a refusal for each call of a `missing` helper in a tag's
      # Ruby `code`, whose first line is the template's line `line`. Code
      # that is no template's is read up to where it stops being one: what
      # is wrong there the page's own error says.
      # @return [nil]
      def self.scan_code(code, line, path, missing, name, out)
        lexer = Template::ExprLexer.new(code, path, line, 0, Template::LocalNames.new)
        before = ""
        named = false # behind `method(`
        render = KeptRender.new
        while true
          token = next_token(lexer)
          kind = token.tok_kind
          at = line + newlines(code, 0, token.tok_at)
          text = token.tok_text
          if render.keeps?(kind, text, before, at) && missing.include?(KEPT)
            out << "#{path}:#{render.line}: cached: of render needs #{FeatureCatalog.requirement("cache", name)}"
          end
          return nil if kind == :eof

          if kind == :ident || (kind == :sym && named)
            if before != "." && before != "&." && missing.include?(text)
              out << FeatureCatalog.missing_helper_message(path, at, text, name)
            end
          elsif INTERPOLATED.include?(kind)
            scan_interpolations(text, line + newlines(code, 0, token.body_at), path, missing, name, out)
          end
          named = text == "(" && before == "method"
          before = kind == :op || text == "method" ? text : ""
        end
      end

      # Follows the tokens of a tag for `render partial: "x", collection: list,
      # cached: true` and `render partial: @posts, cached: true`. Options in
      # another order, in parentheses or not, count; those of another call, of
      # `locals:` or behind a name do not.
      class KeptRender
        # The line of the `cached:`.
        attr_reader :line

        def initialize
          @line = 0
          @state = :outside # then :called, :options
          @depth = 0
          @list = false
          @named = false # behind `partial:`
          @value = false # behind the name of a variable there
          @asked = false
          @cached = false
        end

        # Whether the token ends the options that keep the items' partials:
        # said once, at the value of the last of the two or behind it.
        # @return [Boolean]
        def keeps?(kind, text, before, at)
          if kind == :ident && text == "render" && before != "." && before != "&."
            @state = :called
            @depth = 0
            @list = false
            @named = false
            @value = false
            @asked = false
            @cached = false
            return false
          end
          return false if @state == :outside

          if @state == :called
            return false if kind == :op && text == "("

            @state = kind == :label ? :options : :outside
            return false if @state == :outside
          end
          option(kind, text, at)
          return false unless @list && @cached

          @state = :outside
          true
        end

        private

        def option(kind, text, at)
          # What is no text may be a list of records; `wide ? "a" : "b"` says
          # no more than that the first is a condition.
          @list = true if @value && text != "?"
          @value = false
          if @named && !(kind == :op && text == "(")
            @named = false
            @value = kind == :ivar || (kind == :ident && text != "nil")
            @list = true if kind == :op && text == "["
          end
          if @asked
            @asked = false
            @cached = text != "false" && text != "nil"
          end
          if kind == :op
            @depth += 1 if ["(", "[", "{"].include?(text)
            @depth -= 1 if [")", "]", "}"].include?(text)
            @state = :outside if @depth < 0
          elsif kind == :label && @depth == 0
            @list = true if text == "collection"
            @named = true if text == "partial"
            if text == "cached"
              @asked = true
              @line = at
            end
          end
          nil
        end
      end

      # The tokens whose text may hold "#{...}".
      INTERPOLATED = %i[dstr dsym dlabel dwords dsymbols regex].freeze

      # The lexer's next token, :eof where the code cannot be read.
      def self.next_token(lexer)
        lexer.next_token
      rescue Cybertrain::Template::SyntaxError
        Template::ExprToken.new(:eof, "", false, 0, 0, "", false, 0, "")
      end

      # Scans the "#{...}" interpolations of a literal's `text` as code.
      # @return [nil]
      def self.scan_interpolations(text, line, path, missing, name, out)
        j = 0
        while j < text.size
          if text[j] == "\\"
            j += 2
          elsif text[j] == "#" && text[j + 1] == "{"
            close = Template::ExprLexer.interpolation_end(text, j + 2, path, line, 0)
            return nil if close < 0

            inner = text[j + 2, close - j - 3].to_s
            scan_code(inner, line + newlines(text, 0, j), path, missing, name, out)
            j = close
          else
            j += 1
          end
        end
        nil
      end
    end
  end
end
