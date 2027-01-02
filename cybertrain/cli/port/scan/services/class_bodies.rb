require "cybertrain/cli/port/source"

module Cybertrain
  module CLI
    module Port
      # One class (or concern) of a file: its declarations and its methods.
      #
      #   name         as written after `class`, with the enclosing names
      #   superclass   as written, or ""
      #   macros       the calls in its body with no receiver, or on self
      #   methods      every `def` in its body
      #   public       the names of its public methods
      ClassBody = Struct.new(:node, :name, :superclass, :macros, :methods, :public, keyword_init: true)

      module ClassBodies
        VISIBILITY = %i[private protected public].freeze

        # The classes and modules of a file, the outer ones first. A module's
        # `included do` counts as its body.
        def self.of(node, scope = [])
          each_statement(node).flat_map do |child|
            next [] unless child.is_a?(Prism::ClassNode) || child.is_a?(Prism::ModuleNode)

            names = scope + [child.constant_path.slice]
            [body_of(child, names.join("::"))] + of(child.body, names)
          end
        end

        def self.body_of(node, name)
          macros = []
          methods = []
          shown = []
          visible = true
          body_statements(node).each do |child|
            case child
            when Prism::DefNode
              methods << child
              shown << child.name if visible && child.receiver.nil?
            when Prism::CallNode
              visible = child.name == :public if VISIBILITY.include?(child.name) && child.arguments.nil?
              macros << child if child.receiver.nil? || child.receiver.is_a?(Prism::SelfNode)
            end
          end
          superclass = node.is_a?(Prism::ClassNode) ? node.superclass&.slice.to_s : ""
          ClassBody.new(node: node, name: name, superclass: superclass.delete_prefix("::"),
                        macros: macros, methods: methods, public: shown)
        end

        def self.body_statements(node)
          each_statement(node.body).flat_map do |child|
            included = child.is_a?(Prism::CallNode) && child.name == :included && Ast.block?(child)
            included ? each_statement(child.block.body) : [child]
          end
        end

        def self.each_statement(node)
          case node
          when nil then []
          when Prism::ProgramNode then node.statements.body
          when Prism::StatementsNode then node.body
          else node.is_a?(Prism::BeginNode) ? each_statement(node.statements) : [node]
          end
        end
      end

      # A scan of the classes under some folders.
      class ClassScan < Scan
        # Gen::JobScan::CORE_ERRORS.
        CORE_ERRORS = %w[Exception NotImplementedError StandardError ArgumentError EncodingError EOFError
                         FloatDomainError FrozenError IndexError IOError KeyError NameError NoMethodError RangeError
                         RegexpError RuntimeError StopIteration ThreadError TypeError ZeroDivisionError].freeze

        private

        def each_class(*globs)
          @source.each_file(*globs) do |path|
            tree = @source.ruby(path) or next
            ClassBodies.of(tree).each { |body| yield path, body }
          end
        end

        # The classes of a policy that no file here defines, unless CyberTrain
        # has them: those of a gem, and of Ruby's own network library.
        def scan_errors(path, call)
          foreign = Ast.positional(call).select { |arg| constant?(arg) && !known_error?(arg.slice.delete_prefix("::")) }
          hit("jobs.error_class", path, call, foreign.map(&:slice).join(", ")) unless foreign.empty?
        end

        def known_error?(name)
          return true if CORE_ERRORS.include?(name) || name.match?(/\A(?:Cybertrain|ActiveJob|ActiveRecord)::/)

          last = name.split("::").last
          @source.files("app/**/*.rb", "lib/**/*.rb").any? do |path|
            @source.text(path).match?(/^\s*(?:class\s+(?:\w+::)*#{last}\b|#{last}\s*=)/)
          end
        end

        def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        # Looks each call up by name in +table+: name => rule, or name => a
        # method of the scan that answers the rule (or nil) for the call.
        def scan_calls(path, calls, table)
          calls.each do |call|
            rule = table[call.name] or next
            rule = send(rule, call) if rule.is_a?(Symbol)
            hit_call(rule, path, call) if rule
          end
        end

        # A chain over several lines is reported where the call's name is.
        def hit_call(rule, path, call)
          line = call.message_loc&.start_line || call.location.start_line
          return hit(rule, path, call) if line == call.location.start_line

          hit(rule, path, line, source_line(path, line))
        end

        def source_line(path, line) = @source.lines_of(path)[line - 1].strip[0, 90]

        def scan_files(table, *globs)
          @source.each_file(*globs) { |path| scan_calls(path, Ast.calls(@source.ruby(path)), table) }
        end
      end
    end
  end
end
