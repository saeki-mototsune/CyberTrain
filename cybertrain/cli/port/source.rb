require "prism"
require "cybertrain/cli/port/rule"

module Cybertrain
  module CLI
    module Port
      # A Rails application on disk, read as text: nothing of it is loaded or
      # run. Every path is relative to the application's root.
      class Source
        # The directories of the root only: app/models/storage/ is code.
        SKIP = %r{\A(vendor/bundle|tmp|log|storage|coverage|\.git)/|(\A|/)node_modules/}
        # A file larger than this is generated or data, not code to port.
        MAX_BYTES = 2_000_000

        attr_reader :root, :unread

        def initialize(root)
          @root = File.realpath(root)
          @text = {}
          @ruby = {}
          @erb = {}
          @unread = {} # path => why it was not read
        end

        # The files that match +globs+, sorted. A link that leads out of the
        # application is left out.
        def files(*globs)
          globs.flat_map { |glob| Dir.glob(glob, base: @root) }.uniq.sort.select do |path|
            next false if path.match?(SKIP) || path.end_with?("/.keep", "/.gitkeep")

            inside?(path)
          end
        end

        def exist?(path) = File.file?(File.join(@root, path)) && inside?(path)

        # The text of +path+ as UTF-8, or "" (and an entry in #unread) for a
        # file that cannot be read as text.
        def text(path)
          @text[path] ||= load_text(path)
        end

        def lines(path) = text(path).count("\n")

        # The Prism syntax tree of a Ruby file, or nil (and an entry in
        # #unread) when it does not parse.
        def ruby(path)
          @ruby.fetch(path) { @ruby[path] = parse(path, text(path)) }
        end

        # The syntax tree of an ERB file's tags, on the template's own lines.
        def erb(path)
          @erb.fetch(path) { @erb[path] = parse(path, Erb.to_ruby(text(path))) }
        end

        private

        def inside?(path)
          full = File.join(@root, path)
          File.file?(full) && File.realpath(full).start_with?("#{@root}/")
        rescue SystemCallError
          false
        end

        def load_text(path)
          full = File.join(@root, path)
          return skip(path, "larger than #{MAX_BYTES / 1_000_000} MB") if File.size(full) > MAX_BYTES

          text = File.binread(full).force_encoding(Encoding::UTF_8)
          text.valid_encoding? ? text : skip(path, "not UTF-8")
        rescue SystemCallError => e
          skip(path, e.class.name.split("::").last)
        end

        def skip(path, why)
          @unread[path] = why
          ""
        end

        def parse(path, code)
          result = Prism.parse(code)
          return result.value if result.success?

          error = result.errors.first
          @unread[path] ||= "line #{error.location.start_line}: #{error.message}"
          nil
        end
      end

      # ERB as the Ruby that Action View compiles it to, every tag on the
      # line it has in the template. Output goes to `@erb.append`.
      module Erb
        TAG = /<%(==|=|-|#|%)?(.*?)(-)?%>/m
        BLOCK = /((\s|\))do|\{)(\s*\|[^|]*\|)?\s*\z/
        BUFFER = "@erb"

        def self.to_ruby(source)
          out = +""
          pos = 0
          while (tag = TAG.match(source, pos))
            out << ("\n" * source[pos...tag.begin(0)].count("\n"))
            out << code(tag[1].to_s, without_comment(tag[2]))
            pos = tag.end(0)
          end
          out << ("\n" * source[pos..].count("\n"))
        end

        # A comment that ends a tag would hide the code that follows the tag
        # on its line.
        def self.without_comment(text)
          return text unless text.include?("#")

          last = Prism.parse(text).comments.last
          return text unless last && text.byteslice(last.location.end_offset..).strip.empty?

          text.byteslice(0, last.location.start_offset) + ("\n" * text.byteslice(last.location.start_offset..).count("\n"))
        end

        def self.code(kind, text)
          case kind
          when "=", "==" then text.match?(BLOCK) ? "#{BUFFER}.append= #{text};" : "#{BUFFER}.append=(#{text});"
          when "", "-" then "#{text};"
          else "\n" * text.count("\n")
          end
        end
      end

      # What every scan asks of a Prism node.
      module Ast
        # Every node of the tree under +node+, itself first, in source order.
        def self.each(node, &block)
          return enum_for(:each, node) unless block
          return if node.nil?

          stack = [node]
          while (current = stack.pop)
            yield current
            stack.concat(current.compact_child_nodes.reverse)
          end
        end

        def self.calls(node) = each(node).grep(Prism::CallNode)

        # The positional arguments of a call.
        def self.positional(call)
          (call.arguments&.arguments || []).reject { |arg| arg.is_a?(Prism::KeywordHashNode) }
        end

        # The keyword arguments of a call: name => value node; "**" for a splat.
        def self.keywords(call)
          hash = (call.arguments&.arguments || []).find { |arg| arg.is_a?(Prism::KeywordHashNode) }
          return {} unless hash

          hash.elements.to_h { |pair| pair.is_a?(Prism::AssocNode) ? [key(pair.key), pair.value] : ["**", pair] }
        end

        def self.key(node)
          node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode) ? node.unescaped : node.slice
        end

        def self.receiver(call) = call.receiver&.slice

        def self.block?(call) = call.block.is_a?(Prism::BlockNode)

        # The value of a literal Symbol or String, or nil.
        def self.literal(node)
          node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
        end

        # The first line of the node's source, short enough for a table.
        def self.snippet(node, limit = 90)
          line = node.slice.lines.first.to_s.strip
          line.length > limit ? "#{line[0, limit - 3]}..." : line
        end
      end

      # What the scans share: `hit` records a finding. A scan is made with the
      # Source and answers #run with its findings.
      class Scan
        def initialize(source)
          @source = source
          @findings = []
        end

        def run
          scan
          @findings
        end

        private

        # +node+ is a Prism node or a line number.
        def hit(id, path, node, text = nil)
          line = node.is_a?(Integer) ? node : node.location.start_line
          text ||= node.is_a?(Integer) ? "" : Ast.snippet(node)
          @findings << Finding.new(rule: Rules[id], path: path, line: line, text: text)
        end
      end
    end
  end
end
