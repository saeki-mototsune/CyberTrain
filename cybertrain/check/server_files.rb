require "prism"

module Cybertrain
  module Check
    # Which files of the application its binaries load: what bin/*.rb require,
    # from file to file, and what gen/app.rb loads of app/. The tests are not
    # among them, nor what gen alone runs (config/routes.rb).
    class ServerFiles
      # The directories of app/ whose files gen/app.rb requires
      # (Gen::Manifest), whether or not gen/ is up to date.
      LOADED = %w[helpers components validators models jobs mailers controllers].freeze
      REQUIRES = %i[require require_relative load autoload].freeze
      # What may call one of them by its name (`method(:require)`), and what
      # runs text, where a require may stand too: Ruby can, Spinel cannot.
      BY_NAME = %i[method instance_method public_send send __send__].freeze
      TEXTS = %i[eval instance_eval class_eval module_eval].freeze

      # @return [Set<String>, nil] their paths in the application; nil where
      #   one of them requires a file by a name that is not written there
      attr_reader :files

      # @param app [App]
      def initialize(app)
        @app = app
        @files = Set.new
        @endings = app.ruby_files.group_by { |file| File.basename(file, ".*") }
        catch(:unread) do
          starts.each { |file| visit(file) }
          return
        end
        @files = nil
      end

      # Whether one of files is loaded; nil when that is not known.
      def any?(files) = @files && files.any? { |file| @files.include?(file) }

      private

      def starts
        found = Dir.glob("bin/*.rb") - ["bin/gen.rb"]
        found += Dir.glob("app/{#{LOADED.join(",")}}/**/*.rb") + Dir.glob("lib/tasks/**/*.rake")
        found + Gen::Extensions.loads(".").map { |file| inside(File.expand_path(file, "gen")) }.compact + ["gen/app.rb"]
      end

      def inside(path)
        root = "#{File.expand_path(".")}/"
        path.start_with?(root) ? path.delete_prefix(root) : nil
      end

      def visit(file)
        file = "#{file}.rb" unless File.file?(file)
        return if !File.file?(file) || @files.include?(file)

        @files << file
        source = @app.ruby(file)
        throw :unread unless source.valid?

        pending = [source.tree]
        until pending.empty?
          node = pending.pop
          called(node, file) if node.is_a?(Prism::CallNode)
          pending.concat(node.compact_child_nodes)
        end
      end

      def called(node, file)
        first = node.arguments&.arguments&.first
        case node.name
        when *REQUIRES then required(node, file)
        when *BY_NAME
          word = first.unescaped.to_sym if first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)
          throw :unread if REQUIRES.include?(word)
        when *TEXTS then throw :unread if first
        end
      end

      def required(node, file)
        return unless node.receiver.nil? || node.receiver.is_a?(Prism::ConstantReadNode) || node.receiver.slice == "::Kernel"

        given = node.arguments&.arguments.to_a[node.name == :autoload ? 1 : 0]
        # A method of the application's own by such a name.
        return if given.nil?
        throw :unread unless given.is_a?(Prism::StringNode)

        name = given.unescaped
        return visit_inside(File.expand_path(name, File.dirname(file))) if node.name == :require_relative

        # By the load path, which may have any directory of the application's.
        word = name.delete_suffix(".rb").sub(%r{\A(?:\.{0,2}/)+}, "")
        @endings.fetch(File.basename(word), []).each do |other|
          visit(other) if "/#{other.delete_suffix(".rb")}".end_with?("/#{word}")
        end
      end

      def visit_inside(path)
        file = inside(path)
        visit(file) if file
      end
    end
  end
end
