begin
  require "prism"
rescue LoadError
  raise LoadError, "running CyberTrain beside Rails needs Prism, which Ruby has from 3.3 on: " \
                   "add gem \"prism\" to the Gemfile"
end
require_relative "core_extensions"

module Cybertrain
  module Preview
    module Embedded
      # Rewrites a source file of CyberTrain (the framework, a spin package or
      # the application) so that it can live in a process that has Rails:
      #
      # - A constant of the rename table gets its new name, everywhere the name
      #   is written: `I18n.t` and `::I18n.t` become `CybertrainI18n.t`.
      # - The file starts with `using CoreExtensions`, and a top-level `class
      #   Integer` (or another core class) is inside CoreExtensions.capture; a
      #   `class << Integer` or `def Integer.x` inside capture_singleton. A
      #   class of Ruby's own that has no refinement there is refused.
      # - A class or module with a renamed name in its path extends
      #   {OriginalName}.
      #
      # All of it stays on the line it was on, so a backtrace has the source's
      # line numbers, and nothing goes before the first statement, so magic
      # comments keep working.
      #
      # A name is renamed at every place or at none. An application may define
      # one of the names inside a module too (Admin::ApplicationController):
      # that constant gets the prefix as well, so `ApplicationController`
      # inside `module Admin` finds what it finds in the compiled program,
      # whichever of the two that is. A path (`Foo::I18n`) is renamed only when
      # one of CyberTrain's files defines I18n in a Foo; any other belongs to a
      # library. {Definitions} is where the nested ones come from.
      class Source
        EMBEDDED = "::Cybertrain::Preview::Embedded".freeze

        # @param renamed [Hash{Symbol => Symbol}]
        # @param nested [Array<Array(Array<Symbol>, Symbol)>] the nested
        #   definitions of a name of `renamed`: [namespace, name]
        def initialize(renamed, nested)
          @renamed = renamed
          @scopes = nested.map { |namespace, name| [namespace.last, name] }.uniq
        end

        # @param text [String] a file's source
        # @param path [String] the file, for the error
        # @return [String]
        # @raise [Error] when the file reopens a class or module of Ruby's own
        #   that CoreExtensions cannot keep apart
        def rewrite(text, path = "(source)")
          result = Prism.parse(text)
          # Ruby's own compiler reports it, with the file's path.
          return text if result.errors.any?

          first = result.value.statements.body.first
          return text if first.nil?

          rewriter = Rewriter.new(@renamed, @scopes, path)
          rewriter.insert(first.location.start_offset, "using #{EMBEDDED}::CoreExtensions; ")
          rewriter.visit(result.value)
          rewriter.apply(text)
        end

        # A file's source, in the encoding its magic comment names.
        # @return [String]
        def self.text_of(path)
          text = File.binread(path).force_encoding(Encoding::UTF_8)
          name = text.b[/\A(?:#!.*\n)?#.*?coding[:=]\s*([\w.-]+)/n, 1]
          name.nil? ? text : text.force_encoding(name)
        end

        # The constant a path node or a constant node ends with; nil for the
        # part of a path that is not a constant (`self.class::NAME`).
        # @return [Symbol, nil]
        def self.last_name(node)
          case node
          when Prism::ConstantReadNode then node.name
          # `child` is Prism's before 0.25 (Ruby 3.3 has 0.19).
          when Prism::ConstantPathNode then node.respond_to?(:name) ? node.name : node.child.name
          end
        end

        # The names of a path node, outermost first; nil when it does not start
        # with a constant.
        # @return [Array<Symbol>, nil]
        def self.path_names(node)
          case node
          when Prism::ConstantReadNode then [node.name]
          when Prism::ConstantPathNode
            return [last_name(node)] if top_level?(node)

            parent = path_names(node.parent)
            parent && parent + [last_name(node)]
          end
        end

        # Whether a path is `::NAME` or `Object::NAME`.
        def self.top_level?(node)
          node.is_a?(Prism::ConstantPathNode) &&
            (node.parent.nil? || (node.parent.is_a?(Prism::ConstantReadNode) && node.parent.name == :Object))
        end

        # The namespace a class or module body is in, as the names around it.
        module Nesting
          def nesting = (@nesting ||= [])

          def visit_class_node(node) = visit_definition(node, node.superclass)
          def visit_module_node(node) = visit_definition(node, nil)

          private

          # The full name a definition at `path` has here.
          def full_name(path)
            names = Source.path_names(path)
            return nil if names.nil?

            absolute?(path) ? names : nesting + names
          end

          def absolute?(path)
            return false unless path.is_a?(Prism::ConstantPathNode)

            Source.top_level?(path) || absolute?(path.parent)
          end

          def visit_body(node)
            outer = nesting
            @nesting = full_name(node.constant_path) || outer
            visit(node.body)
          ensure
            @nesting = outer
          end
        end

        # Collects the edits of one file.
        class Rewriter < Prism::Visitor
          include Nesting

          EXTENSION_FILES = %w[.so .bundle].freeze

          def initialize(renamed, scopes, file)
            super()
            @file = file
            @renamed = renamed
            @scopes = scopes
            @edits = []
          end

          def insert(offset, text) = edit(offset, offset, text)

          # `text` with the edits applied. Prism's offsets are bytes.
          def apply(text)
            bytes = text.b
            out = "".b
            at = 0
            @edits.each_with_index.sort_by { |(from, to, _), i| [from, to, i] }.each do |(from, to, new), _|
              out << bytes[at...from] << new.b
              at = to
            end
            (out << bytes[at..]).force_encoding(text.encoding)
          end

          def visit_constant_read_node(node)
            rename(node.name, node.location) if @renamed.key?(node.name)
          end

          def visit_constant_target_node(node) = visit_constant_read_node(node)

          def visit_constant_path_node(node)
            visit(node.parent)
            name = Source.last_name(node)
            return unless @renamed.key?(name) && renamed_path?(node, name)

            rename(name, node.respond_to?(:name_loc) ? node.name_loc : node.child.location)
          end

          def visit_constant_path_target_node(node) = visit_constant_path_node(node)

          %i[write or_write and_write operator_write].each do |kind|
            define_method(:"visit_constant_#{kind}_node") do |node|
              rename(node.name, node.name_loc) if @renamed.key?(node.name)
              visit(node.value)
            end
          end

          # `f(I18n:)` is `f(I18n: I18n)`: the key keeps its name.
          def visit_assoc_node(node)
            value = node.value
            return super unless value.is_a?(Prism::ImplicitNode)

            name = value.value.is_a?(Prism::ConstantReadNode) ? value.value.name : nil
            insert(node.location.end_offset, " #{@renamed[name]}") if @renamed.key?(name)
          end

          def visit_singleton_class_node(node)
            capture_singleton(node, node.expression)
            super
          end

          def visit_def_node(node)
            capture_singleton(node, node.receiver) unless node.receiver.nil?
            super
          end

          private

          # `class << Time` and `def Time.now`. Which class that is, in a
          # module that has a Time too, is known when it runs.
          def capture_singleton(node, receiver)
            receiver = receiver.body while receiver.is_a?(Prism::ParenthesesNode)
            receiver = receiver.body.first while receiver.is_a?(Prism::StatementsNode)
            names = Source.path_names(receiver)
            return if names.nil? || names.any? { |name| @renamed.key?(name) }
            return unless (names.size == 1 && CoreExtensions::NAMES.include?(names[0])) || ruby_constant?(names)

            insert(node.location.start_offset, "#{EMBEDDED}::CoreExtensions.capture_singleton" \
                                               "(#{receiver.slice}, #{names.join("::").inspect}) { ")
            insert(node.location.end_offset, " }")
          end

          def visit_definition(node, superclass)
            path = node.constant_path
            visit(path)
            visit(superclass)
            names = full_name(path)
            if names&.any? { |name| @renamed.key?(name) }
              extend_original_name(superclass || path)
            elsif names&.size == 1 && CoreExtensions::NAMES.include?(names[0])
              capture(node, names[0])
            elsif names && ruby_constant?(names)
              refuse(node, names.join("::"))
            end
            visit_body(node)
          end

          # Whether the process has a constant of this full name that no Ruby
          # file defined: a class of Ruby itself (one Ruby writes in Ruby is at
          # "<main>" or "<internal:...>") or of a C extension (at the .so or
          # .bundle, or nowhere). Nothing is autoloaded.
          def ruby_constant?(names)
            scope = Object
            names[0..-2].each do |part|
              return false if !scope.const_defined?(part, false) || scope.autoload?(part, false)

              scope = scope.const_get(part, false)
              return false unless scope.is_a?(Module)
            end
            return false unless scope.const_defined?(names.last, false)

            file = scope.const_source_location(names.last, false).first
            file.nil? || file.start_with?("<") || file.end_with?(*EXTENSION_FILES)
          end

          def refuse(node, name)
            raise Error, "#{@file}:#{node.location.start_line}: #{name} #{CoreExtensions::REFUSED}"
          end

          def capture(node, name)
            insert(node.location.start_offset, "#{EMBEDDED}::CoreExtensions.capture(:#{name}) { ")
            insert(node.location.end_offset, " }")
          end

          def extend_original_name(header)
            insert(header.location.end_offset, "; extend #{EMBEDDED}::OriginalName;")
          end

          def renamed_path?(node, name)
            return true if Source.top_level?(node)

            parent = Source.last_name(node.parent)
            @scopes.any? { |scope, nested| nested == name && (parent.nil? || scope == parent) }
          end

          def rename(name, location)
            edit(location.start_offset, location.end_offset, @renamed.fetch(name).to_s)
          end

          def edit(from, to, text)
            @edits << [from, to, text]
            nil
          end
        end

        # The constants a file defines, read without loading it.
        class Definitions < Prism::Visitor
          include Nesting

          # What makes a class or module: `Point = Struct.new(:x, :y)`.
          MAKERS = { Class: :new, Module: :new, Struct: :new, Data: :define }.freeze

          # The full names (Array<Array<Symbol>>) of the classes and modules a
          # file defines or reopens, and of the other constants it sets.
          attr_reader :classes, :others

          def initialize
            super
            @classes = []
            @others = []
          end

          # @param path [String]
          # @return [Definitions]
          def self.of(path)
            new.tap { |found| found.visit(Prism.parse(Source.text_of(path)).value) }
          end

          def visit_constant_write_node(node)
            (class_maker?(node.value) ? @classes : @others) << (nesting + [node.name])
            super
          end

          def visit_constant_or_write_node(node)
            @others << (nesting + [node.name])
            super
          end

          def visit_constant_target_node(node)
            @others << (nesting + [node.name])
          end

          def visit_constant_path_write_node(node)
            names = full_name(node.target)
            (class_maker?(node.value) ? @classes : @others) << names unless names.nil?
            super
          end

          private

          def visit_definition(node, superclass)
            names = full_name(node.constant_path)
            @classes << names unless names.nil?
            visit(superclass)
            visit_body(node)
          end

          def class_maker?(value)
            value.is_a?(Prism::CallNode) && MAKERS[Source.last_name(value.receiver)] == value.name
          end
        end
      end

      # `name` as the compiled program has it, on a class or module whose
      # constant is renamed: the framework finds a controller's templates, a
      # rescue_from handler and the text of a job's error by it. `to_s` and
      # `inspect` show the constant there is here.
      module OriginalName
        def name = Embedded.original_name(super)
      end
    end
  end
end
