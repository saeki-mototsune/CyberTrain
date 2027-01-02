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

        # Every method of the modules in app/helpers, and the controllers'
        # and mailers' `helper_method` names.
        def helpers
          @helpers ||= modules.merge(helper_methods("app/**/*.rb"))
        end

        # Those `helper_method` names of the controllers, and of the mailers,
        # that no module in app/helpers has too.
        def of_controllers = @of_controllers ||= helper_methods("app/controllers/**/*.rb").except(*modules.keys)
        def of_mailers = @of_mailers ||= helper_methods("app/mailers/**/*.rb").except(*modules.keys)

        # Names a view may read on a record or on an object of the
        # application: methods, columns, and what a macro was given
        # (`enum :status, %i[past]` answers `past?`).
        def readers
          @readers ||= begin
            names = objects.keys.to_h { |name| [name, true] }.merge(columns)
            columns.each_key { |name| names["#{name}?"] = true }
            trees("app/models/**/*.rb", "app/components/**/*.rb", "lib/**/*.rb").each do |tree|
              symbols(tree, names)
              enum_words(tree).each { |name| names[name] = names["#{name}?"] = true }
            end
            names
          end
        end

        # Whether a route may have the name of an asset's address (`image_path`
        # of `resources :images`): a word of config/routes.rb has it.
        def asset_route?(name)
          @route_words ||= @source.files("config/routes.rb", "config/routes/**/*.rb")
                                  .flat_map { |path| @source.text(path).scan(/[a-z]+/) }.uniq
          type = name.delete_suffix("_path").delete_suffix("_url")
          @route_words.include?(type) || @route_words.include?("#{type}s")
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

        # Whether a file says what the tables hold.
        def columns? = columns.any?

        # The names of the layouts that mail is wrapped in.
        def mail_layouts
          @mail_layouts ||= ["mailer"] + calls("app/mailers/**/*.rb", "layout").filter_map do |call|
            Ast.literal(Ast.positional(call).first)&.split("/")&.last
          end
        end

        # The partials (`users/mention`) that Action Text draws for a record.
        def attachment_partials
          @attachment_partials ||= (objects["to_attachable_partial_path"] || []).flat_map do |node|
            Ast.each(node.body).grep(Prism::StringNode).map { |part| Ast.literal(part) }
          end
        end

        private

        def modules
          @modules ||= trees("app/helpers/**/*.rb").flat_map { |tree| module_methods(tree) }
                                                   .to_h { |name| [name, true] }
        end

        # A class in app/helpers is no helper, and its methods are not either.
        def module_methods(node)
          node.compact_child_nodes.flat_map do |child|
            case child
            when Prism::ClassNode, Prism::SingletonClassNode then []
            when Prism::DefNode then child.receiver ? [] : [child.name.to_s]
            else module_methods(child)
            end
          end
        end

        def objects = @objects ||= defs("app/models/**/*.rb", "app/components/**/*.rb", "lib/**/*.rb")

        def columns
          @columns ||= [schema_columns("db/*_schema.rb"), main_columns].flatten.to_h { |name| [name, true] }
        end

        def main_columns
          return schema_columns("db/schema.rb") if @source.exist?("db/schema.rb")

          structure_columns || migrated_columns
        end

        def schema_columns(glob)
          trees(glob).flat_map { |tree| Ast.calls(tree) }.select { |call| Ast.receiver(call) == "t" }
                     .filter_map { |call| Ast.literal(Ast.positional(call).first) }
        end

        # Every name that starts a line of the SQL.
        def structure_columns
          return unless @source.exist?("db/structure.sql")

          @source.text("db/structure.sql").scan(/^\s*["`]?(\w+)["`]?\s+\S/).flatten.uniq
        end

        # Every name a migration gives.
        def migrated_columns
          trees("db/migrate/**/*.rb").flat_map { |tree| words(tree) }.uniq
        end

        def words(node) = Ast.each(node).filter_map { |part| Ast.literal(part) }

        def associations
          @associations ||= ASSOCIATIONS.flat_map { |macro| calls("app/models/**/*.rb", macro) }
                                        .filter_map { |call| Ast.literal(Ast.positional(call).first) }
                                        .to_h { |name| [name, true] }
        end

        def optional?(list)
          list.requireds.empty? && list.posts.empty? && list.keywords.none?(Prism::RequiredKeywordParameterNode)
        end

        def helper_methods(glob)
          found = {}
          calls(glob, "helper_method").each do |call|
            Ast.positional(call).each do |arg|
              name = arg.is_a?(Prism::DefNode) ? arg.name.to_s : Ast.literal(arg)
              found[name] = true if name
            end
          end
          found
        end

        # `enum :status, %w[draft], prefix: :was` answers `was_draft?`. Where the
        # values are in a constant, every text of the file counts.
        def enum_words(tree)
          Ast.calls(tree).select { |call| call.receiver.nil? && call.name == :enum }.flat_map do |call|
            constant = Ast.each(call).any? { |node| node.is_a?(Prism::ConstantReadNode) }
            values = words(constant ? tree : call).uniq
            affixes = Ast.keywords(call).slice("prefix", "_prefix", "suffix", "_suffix").values
                         .map { |node| Ast.literal(node) || Ast.literal(Ast.positional(call).first) }
            values + affixes.product(values).flat_map { |affix, value| ["#{affix}_#{value}", "#{value}_#{affix}"] }
          end
        end

        def symbols(tree, names)
          keys = {}.compare_by_identity
          Ast.each(tree) do |node|
            keys[node.key] = true if node.is_a?(Prism::AssocNode)
            next unless node.is_a?(Prism::SymbolNode)

            name = Ast.literal(node)
            names[name] = true unless keys.key?(node)
            names["#{name}?"] = true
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
