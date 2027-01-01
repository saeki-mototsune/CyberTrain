require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/generator/inflector"

module Cybertrain
  module CLI
    module Port
      # The classes and modules under app/models (FormObjectScan reads those of
      # app/forms too), each with what it is:
      #
      #   :base     ApplicationRecord, an abstract class
      #   :model    a class with a table
      #   :sti      a subclass of a model
      #   :current  ActiveSupport::CurrentAttributes
      #   :concern  a module whose declarations count in the models
      #   :module   a namespace, a module of functions
      #   :plain    any other class
      class ModelIndex
        # +scope+: the full name of the class or module it is written in, or "".
        Entry = Struct.new(:name, :path, :node, :parent, :scope, :kind, :declarations, keyword_init: true) do
          # The declarations called +names+: call nodes.
          def calls(*names) = declarations.select { |call| names.include?(call.name.to_s) }
        end

        FILES = ["app/models/**/*.rb"].freeze
        FRAMEWORK_BASE = %w[ActiveRecord::Base ApplicationRecord].freeze
        COLLECTIONS = %w[has_many has_and_belongs_to_many].freeze
        ASSOCIATIONS = (COLLECTIONS + %w[has_one belongs_to]).freeze

        attr_reader :entries

        # +files+: the patterns of the files that are read.
        def initialize(source, files = FILES)
          @source = source
          @around = {}.compare_by_identity
          @entries = source.files(*files).flat_map { |path| source.guard(path) { entries_in(path) } || [] }
          @by_name = @entries.group_by(&:name)
          @entries.each { |entry| entry.kind = source.guard(entry.path) { kind(entry) } || :plain }
          included = models.flat_map { |entry| concerns_of(entry) }
          included.each { |entry| entry.kind = :concern if entry.kind == :module }
        end

        def models = @entries.select { |entry| %i[model sti].include?(entry.kind) }

        # The entry that +name+ means inside +scope+ ("Room::Direct"), looked
        # up from the innermost namespace out, as Ruby does. +except+ is a full
        # name that does not count.
        def find(name, scope = "", except: nil)
          return @by_name[name.delete_prefix("::")]&.first if name.start_with?("::")

          parts = scope.split("::")
          parts.size.downto(0) do |size|
            full = [*parts.first(size), name].join("::")
            return @by_name[full].first if full != except && @by_name.key?(full)
          end
          nil
        end

        # The superclass's entry. Ruby reads the name where the `class` line
        # stands, before the class exists: in `class Account::Export < Export`
        # it is the Export outside Account.
        def superclass(entry) = entry.parent && find(entry.parent, entry.scope, except: entry.name)

        # The classes a model is a kind of, the nearest first.
        def ancestors(entry)
          list = []
          while (entry = superclass(entry)) && !list.include?(entry)
            list << entry
          end
          list
        end

        # The modules of app/models that +entry+ includes, and theirs.
        def concerns_of(entry, seen = [])
          names = entry.calls("include").flat_map { |call| Ast.positional(call) }.map(&:slice)
          direct = names.filter_map { |name| find(name, entry.name) } - seen
          direct.flat_map { |found| [found, *concerns_of(found, seen + direct)] }.uniq
        end

        # The declarations of a model with those of its concerns.
        def all_calls(entry, *names)
          [entry, *concerns_of(entry)].flat_map { |part| part.calls(*names) }
        end

        # The models that the declarations of +entry+ count in: itself, or
        # those that include it.
        def owners(entry)
          entry.kind == :concern ? models.select { |model| concerns_of(model).include?(entry) } : [entry]
        end

        # The entry of the class at the other end of an association of
        # +owner+, by `class_name:` or by the name; nil when there is none.
        def other_end(owner, call)
          named = options(call)["class_name"]
          name = first_name(call).to_s
          name = Inflector.singularize(name) if COLLECTIONS.include?(call.name.to_s)
          name = named.nil? || named.is_a?(Prism::NilNode) ? Inflector.camelize(name) : Ast.literal(named)
          name && find(name, owner.name)
        end

        # The names of every association the application declares with one of
        # +macros+.
        def association_names(*macros)
          @entries.flat_map { |entry| entry.calls(*macros) }.filter_map { |call| first_name(call) }.uniq
        end

        def first_name(call)
          Ast.positional(call).first&.then { |argument| Ast.literal(argument) }
        end

        # The keywords of a declaration, with those of the `with_options`
        # around it: name => value node.
        def options(call) = (@around[call] || {}).merge(Ast.keywords(call))

        # A constant that names a model, seen from +scope+.
        def model?(name, scope = "") = %i[base model sti].include?(find(name, scope)&.kind)

        def namespace(entry) = entry.name.include?("::") ? entry.name[0, entry.name.rindex("::")] : ""

        private

        def entries_in(path)
          tree = @source.ruby(path)
          tree ? collect(tree.statements, path, "") : []
        end

        def collect(node, path, scope)
          statements(node).flat_map do |child|
            next [] unless child.is_a?(Prism::ClassNode) || child.is_a?(Prism::ModuleNode)

            name = [scope, child.constant_path.slice.delete_prefix("::")].reject(&:empty?).join("::")
            parent = child.superclass&.slice if child.is_a?(Prism::ClassNode)
            [Entry.new(name: name, path: path, node: child, parent: parent, scope: scope,
                       declarations: declarations(child.body)),
             *collect(child.body, path, name)]
          end
        end

        def statements(node)
          case node
          when Prism::StatementsNode then node.body
          when Prism::BeginNode then statements(node.statements)
          else []
          end
        end

        # The receiverless calls of a class body, and of the blocks and the
        # conditions that hold declarations of their own.
        def declarations(body, around = {}, options = nil)
          statements(body).flat_map do |child|
            case child
            when Prism::IfNode, Prism::UnlessNode
              next [child.statements, child.respond_to?(:subsequent) ? child.subsequent : nil]
                   .flat_map { |part| declarations(part, around, options) }
            when Prism::CallNode then calls_in(child, around, options)
            else []
            end
          end
        end

        # +options+: the parameter of the `with_options` block around the call,
        # which it may name (`with_options(if: :x) { |posts| posts.has_many :a }`).
        def calls_in(call, around, options)
          return declarations(call.block.body, around, options) if loop?(call)
          return [] unless call.receiver.nil? || (options && call.receiver.slice == options)

          @around[call] = around if around.any?
          return [call] unless Ast.block?(call) && %i[included with_options].include?(call.name)

          inside = call.name == :with_options ? around.merge(Ast.keywords(call)) : around
          list = call.block.parameters
          name = list.parameters&.requireds&.first&.slice if list.is_a?(Prism::BlockParametersNode)
          [call, *declarations(call.block.body, inside, name)]
        end

        def loop?(call) = Ast.block?(call) && call.receiver && call.name.start_with?("each")

        def kind(entry, seen = [])
          return module_kind(entry) if entry.node.is_a?(Prism::ModuleNode)
          return :plain if entry.parent.nil? || seen.include?(entry)
          return :base if entry.name == "ApplicationRecord" || abstract?(entry)
          return :current if entry.parent.match?(/\A(::)?ActiveSupport::CurrentAttributes\z/)

          above = superclass(entry)
          return FRAMEWORK_BASE.include?(entry.parent.delete_prefix("::")) ? :model : :plain unless above

          { base: :model, model: :sti, sti: :sti, current: :current }.fetch(kind(above, seen + [entry]), :plain)
        end

        def module_kind(entry)
          concern = entry.calls("extend").any? { |call| call.slice.include?("ActiveSupport::Concern") }
          concern || entry.calls("included").any? ? :concern : :module
        end

        def abstract?(entry)
          return true if entry.calls("primary_abstract_class").any?

          statements(entry.node.body).any? do |node|
            node.is_a?(Prism::CallNode) && node.name == :abstract_class= && node.arguments.slice == "true"
          end
        end
      end
    end
  end
end
