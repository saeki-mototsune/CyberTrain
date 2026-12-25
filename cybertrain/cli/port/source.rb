require "prism"
require "strscan"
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
        # `# encoding: x` in the first comment. The text is UTF-8 by then, and
        # is read as that whatever the comment says.
        MAGIC = /\A(#!.*\n)?([ \t]*#.*?)coding(?=\s*[:=])/
        # What Prism 1.0 and later refuse outside a method or a loop, where a
        # template has them; the tree is whole.
        MISPLACED = %i[invalid_yield invalid_block_exit invalid_retry_without_rescue].freeze

        attr_reader :root, :unread

        def initialize(root)
          # In the locale C, Ruby gives a path outside ASCII as bytes.
          @root = File.realpath(root).dup.force_encoding(Encoding::UTF_8)
          @listed = {}
          @text = {}
          @lines = {}
          @starts = {}
          @ruby = {}
          @erb = {}
          @unread = {} # path => why it was not read
        end

        # The files that match +globs+, sorted. A link that leads out of the
        # application is left out.
        def files(*globs)
          @listed[globs] ||= globs.flat_map { |glob| Dir.glob(glob, base: @root) }.filter_map { |path| listed(path) }
                                  .uniq.sort.freeze
        end

        # Yields each path of #files, with a failure kept to the file.
        def each_file(*globs)
          files(*globs).each { |path| guard(path) { yield path } }
        end

        # Runs the block, which reads +path+. Where it fails, the file is said
        # to be unread and the scan goes on: nil.
        def guard(path)
          yield
        rescue StandardError, SystemStackError => e
          @unread[path] ||= "could not be analysed: #{e.class}"
          nil
        end

        def exist?(path) = File.file?(File.join(@root, path)) && inside?(path)

        # The text of +path+ as UTF-8, or "" (and an entry in #unread) for a
        # file that cannot be read as text.
        def text(path)
          @text[path] ||= load_text(path)
        end

        def lines(path) = text(path).count("\n")

        # The lines of +path+, each with its end.
        def lines_of(path) = @lines[path] ||= text(path).lines

        # The number of the line that holds byte +offset+ of #text.
        def line_at(path, offset)
          starts = @starts[path] ||= lines_of(path).inject([0]) { |list, line| list << (list.last + line.bytesize) }
          (starts.bsearch_index { |start| start > offset } || lines_of(path).size).clamp(1..)
        end

        # The Prism syntax tree of a Ruby file, or nil (and an entry in
        # #unread) when it does not parse.
        def ruby(path)
          @ruby.fetch(path) { @ruby[path] = parse(path, text(path)) }
        end

        # The syntax tree of an ERB file's tags, on the template's own lines.
        def erb(path)
          @erb.fetch(path) { @erb[path] = guard(path) { parse(path, Erb.to_ruby(text(path))) } }
        end

        # Whether Prism read all of the code.
        def self.whole?(result)
          result.success? || result.errors.all? { |error| error.respond_to?(:type) && MISPLACED.include?(error.type) }
        end

        private

        # +path+ as it is reported, or nil for one that is not the application's.
        # A name that is not UTF-8 is shown with a mark, and its file not read.
        def listed(path)
          shown = path.dup.force_encoding(Encoding::UTF_8)
          return if shown.scrub.match?(SKIP) || shown.end_with?("/.keep", "/.gitkeep") || !inside?(shown)
          return shown if shown.valid_encoding?

          shown = shown.scrub
          skip(shown, "its name is not UTF-8")
          shown
        end

        def inside?(path)
          full = File.join(@root, path)
          File.file?(full) && File.realpath(full).dup.force_encoding(Encoding::UTF_8).start_with?("#{@root}/")
        rescue SystemCallError
          false
        end

        def load_text(path)
          return "" if @unread.key?(path)

          full = File.join(@root, path)
          return skip(path, "larger than #{MAX_BYTES / 1_000_000} MB") if File.size(full) > MAX_BYTES

          text = File.binread(full).force_encoding(Encoding::UTF_8)
          text.valid_encoding? ? text.delete_prefix("\uFEFF") : skip(path, "not UTF-8")
        rescue SystemCallError => e
          skip(path, e.class.name.split("::").last)
        end

        def skip(path, why)
          @unread[path] = why
          ""
        end

        def parse(path, code)
          result = Prism.parse(code.sub(MAGIC, '\1\2c_ding'))
          return result.value if Source.whole?(result)

          error = result.errors.first
          @unread[path] ||= "line #{error.location.start_line}: #{error.message}"
          nil
        rescue SystemStackError
          @unread[path] ||= "nested too deeply"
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
          line = 0
          each_tag(source) do |kind, text, start|
            out << ("\n" * (start - line)) << code(kind, without_comment(text))
            line = start + text.count("\n")
          end
          out << ("\n" * (source.count("\n") - line))
        end

        # Yields the mark after `<%`, the code and the line, from 0, of each tag.
        def self.each_tag(source)
          scanner = StringScanner.new(source)
          line = 0
          pos = 0
          while scanner.scan_until(TAG)
            line += source.byteslice(pos, scanner.pos - scanner.matched_size - pos).count("\n")
            yield scanner[1].to_s, scanner[2], line
            line += scanner[2].count("\n")
            pos = scanner.pos
          end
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
          literal(node) || node.slice
        end

        def self.receiver(call) = call.receiver&.slice

        def self.block?(call) = call.block.is_a?(Prism::BlockNode)

        # The value of a literal Symbol or String, or nil.
        def self.literal(node)
          unescaped(node) if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
        end

        # The value of a Symbol or String node as UTF-8, which `"\xff"` is not.
        def self.unescaped(node) = node.unescaped.dup.force_encoding(Encoding::UTF_8).scrub

        # The first line of the node's source, short enough for a table.
        def self.snippet(node, limit = 90)
          line = node.slice.lines.first.to_s.strip
          line.length > limit ? "#{line[0, limit - 3]}..." : line
        end
      end

      # What the scans share: `hit` records a finding. A scan is made with the
      # Source and answers #run with its findings.
      class Scan
        attr_reader :findings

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
