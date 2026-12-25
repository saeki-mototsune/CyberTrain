require "prism"
require "set"

module Cybertrain
  module Check
    module Types
      # The classes and modules of the framework's sources and of the models
      # gen writes, by their full names, with the methods each defines. (The
      # application's own are Classes'.)
      class Definitions
        # methods, class_methods: name => the DefNode, or the call that
        # defines it. includes, extends: the modules, as written.
        Module = Struct.new(:name, :superclass, :methods, :class_methods, :includes, :extends)

        # @param base [Definitions, nil] where what is not here is looked up
        def initialize(base = nil)
          @modules = {}
          @base = base
        end

        # Adds what one source defines.
        def read(text)
          Prism.parse(text).value.accept(Reader.new(self))
          self
        end

        def [](name) = @modules[name] || @base&.[](name)

        # The one of the name among those read into this.
        def made(name) = @modules[name]

        # The Module of the name, made when it is not there.
        def open(name)
          @modules[name] ||= Module.new(name, nil, {}, {}, [], [])
        end

        # The definition of a method of name's instances: its own, then those
        # of what it includes and inherits from.
        # @return [Prism::Node, nil]
        def method(name, method) = up(name) { |found| found.methods[method] }

        # That of a method of the class itself.
        def class_method(name, method)
          above = self[name]
          while above
            found = above.class_methods[method] || extended(above, method)
            return found if found

            above = resolve(above.superclass, above.name)
          end
          nil
        end

        # The names of all the methods of name's instances.
        # @return [Set<String>]
        def names(name)
          all = Set.new
          up(name) { |found| all.merge(found.methods.keys) && nil }
          all
        end

        def class_names(name)
          all = Set.new
          above = self[name]
          while above
            all.merge(above.class_methods.keys)
            above.extends.filter_map { |written| resolve(written, above.name) }
                 .each { |found| all.merge(names(found.name)) }
            above = resolve(above.superclass, above.name)
          end
          all
        end

        private

        def extended(owner, method)
          owner.extends.reverse_each do |written|
            found = resolve(written, owner.name)&.then { |extending| method(extending.name, method) }
            return found if found
          end
          nil
        end

        def up(name, &block)
          found = self[name] or return nil
          answer = yield(found)
          return answer if answer

          (found.includes.reverse + [found.superclass].compact).each do |written|
            above = resolve(written, name)
            answer = above && up(above.name, &block)
            return answer if answer
          end
          nil
        end

        # The Module a constant written in the class `inside` names.
        def resolve(written, inside)
          return nil if written.nil?

          scopes = inside.split("::")
          scopes.size.downto(0) do |size|
            full = [*scopes.first(size), written.delete_prefix("::")].join("::")
            found = full == inside ? nil : self[full]
            return found if found
          end
          nil
        end

        # Fills a Definitions from a tree.
        class Reader < Prism::Visitor
          def initialize(definitions)
            super()
            @definitions = definitions
            @scope = []
            @singleton = false
          end

          def visit_class_node(node)
            enter(node) { |found| found.superclass ||= node.superclass&.slice }
          end

          def visit_module_node(node) = enter(node)

          def visit_singleton_class_node(node)
            saved = @singleton
            @singleton = true
            super
            @singleton = saved
          end

          def visit_def_node(node)
            found = @definitions.made(@scope.join("::")) or return
            table(found, node.receiver.is_a?(Prism::SelfNode))[node.name.to_s] = node
          end

          def visit_alias_method_node(node)
            found = @definitions.made(@scope.join("::")) or return
            table(found)[node.new_name.unescaped] = node if node.new_name.is_a?(Prism::SymbolNode)
          end

          def visit_call_node(node)
            found = @definitions.made(@scope.join("::"))
            return super if found.nil? || node.receiver

            given = node.arguments&.arguments.to_a
            names = given.grep(Prism::SymbolNode).map(&:unescaped)
            case node.name
            when :include then found.includes.concat(given.map(&:slice))
            when :extend then found.extends.concat(given.map(&:slice))
            when :attr_reader then names.each { |name| table(found)[name] = node }
            when :attr_writer then names.each { |name| table(found)["#{name}="] = node }
            when :attr_accessor then names.each { |name| table(found)[name] = table(found)["#{name}="] = node }
            when :alias_method, :define_method then names.first(1).each { |name| table(found)[name] = node }
            end
            super
          end

          private

          def table(found, own = false) = own || @singleton ? found.class_methods : found.methods

          def enter(node)
            saved = @singleton
            @scope.push(node.constant_path.slice)
            @singleton = false
            found = @definitions.open(@scope.join("::"))
            yield(found) if block_given?
            visit(node.body)
            @scope.pop
            @singleton = saved
          end
        end
      end
    end
  end
end
