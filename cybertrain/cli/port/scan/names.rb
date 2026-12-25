require "cybertrain/cli/port/source"

module Cybertrain
  module CLI
    module Port
      # The names the application itself gives, read from its Ruby: what a
      # view may call without it being Rails' or a gem's.
      class Names
        def initialize(source)
          @source = source
        end

        # Every `def` of app/helpers, and the controllers' and mailers'
        # `helper_method` names.
        def helpers = @helpers ||= defs("app/helpers/**/*.rb").keys.to_h { |name| [name, true] }.merge(helper_methods)

        # Names a view may read on a record or on an object of the
        # application: methods, columns, and what a macro was given
        # (`enum :status, %i[past]` answers `past?`).
        def readers
          @readers ||= begin
            names = objects.keys.to_h { |name| [name, true] }.merge(columns)
            trees("app/models/**/*.rb", "app/components/**/*.rb", "lib/**/*.rb").each { |tree| symbols(tree, names) }
            names
          end
        end

        # The methods, columns and associations of the records.
        def own = @own ||= objects.merge(columns, associations)

        ASSOCIATIONS = %w[belongs_to has_one has_many has_and_belongs_to_many has_one_attached has_many_attached
                          has_rich_text].freeze

        # The scopes that share their name with none of these.
        def scopes
          @scopes ||= calls("app/models/**/*.rb", "scope")
                      .filter_map { |call| Ast.literal(Ast.positional(call).first) }
                      .reject { |name| own.key?(name) }.to_h { |name| [name, true] }
        end

        # Model methods whose parameters are all optional: a template reaches
        # only methods without any, also when the call gives none.
        def with_parameters
          @with_parameters ||= defs("app/models/**/*.rb").except(*columns.keys).select do |_, nodes|
            nodes.all?(&:parameters) && nodes.any? { |node| optional?(node.parameters) }
          end
        end

        private

        def objects = @objects ||= defs("app/models/**/*.rb", "app/components/**/*.rb", "lib/**/*.rb")

        def columns
          @columns ||= trees("db/schema.rb").flat_map { |tree| Ast.calls(tree) }
                                            .select { |call| Ast.receiver(call) == "t" }
                                            .filter_map { |call| Ast.literal(Ast.positional(call).first) }
                                            .to_h { |name| [name, true] }
        end

        def associations
          @associations ||= ASSOCIATIONS.flat_map { |macro| calls("app/models/**/*.rb", macro) }
                                        .filter_map { |call| Ast.literal(Ast.positional(call).first) }
                                        .to_h { |name| [name, true] }
        end

        def optional?(list)
          list.requireds.empty? && list.posts.empty? && list.keywords.none?(Prism::RequiredKeywordParameterNode)
        end

        def helper_methods
          found = {}
          calls("app/**/*.rb", "helper_method").each do |call|
            Ast.positional(call).each do |arg|
              name = arg.is_a?(Prism::DefNode) ? arg.name.to_s : Ast.literal(arg)
              found[name] = true if name
            end
          end
          found
        end

        def symbols(tree, names)
          keys = {}.compare_by_identity
          Ast.each(tree) do |node|
            keys[node.key] = true if node.is_a?(Prism::AssocNode)
            next unless node.is_a?(Prism::SymbolNode)

            names[node.unescaped] = true unless keys.key?(node)
            names["#{node.unescaped}?"] = true
          end
        end

        def defs(*globs)
          found = Hash.new { |hash, name| hash[name] = [] }
          trees(*globs).each { |tree| Ast.each(tree).grep(Prism::DefNode).each { |d| found[d.name.to_s] << d } }
          found.default = nil
          found
        end

        def calls(glob, name)
          trees(glob).flat_map { |tree| Ast.calls(tree) }.select { |call| call.receiver.nil? && call.name.to_s == name }
        end

        def trees(*globs) = @source.files(*globs).filter_map { |path| @source.ruby(path) }
      end
    end
  end
end
