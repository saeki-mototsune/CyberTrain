require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/views"
require "cybertrain/cli/port/scan/template_helpers"

module Cybertrain
  module CLI
    module Port
      # app/helpers: the signatures a template can call, and what the methods
      # use of Action View, which is not there for Ruby code.
      class ViewHelperScan < Scan
        T = TemplateHelpers

        MAX_OPTIONAL = 3 # Gen::HelperScan::MAX_OPTIONAL
        CAPTURE = %w[concat capture content_for content_for? provide].freeze
        RICH_TEXT = /\A(::)?(Nokogiri|Loofah|ActionText|Rails::HTML5?)\b/
        PREVIEWS = %w[preview previewable? representation representable?].freeze

        def initialize(source, names)
          super(source)
          @names = names
        end

        # Whether a template can fill the parameters +list+ of a method:
        # Gen::HelperScan takes these of a helper and of a `helper_method`.
        def self.callable?(list)
          return true if list.nil?

          named_block = list.block.nil? || !list.block.name.nil?
          optional = list.optionals.size + list.keywords.grep(Prism::OptionalKeywordParameterNode).size
          named_block && list.rest.nil? && list.keyword_rest.nil? && list.posts.empty? && optional <= MAX_OPTIONAL
        end

        private

        def scan
          @defined = {}
          @read = constants_of_views
          @source.each_file("app/helpers/**/*.rb") do |path|
            tree = @source.ruby(path)
            next if tree.nil?

            helper_defs(tree).each { |node| signature(path, node) }
            own = Ast.each(tree).grep(Prism::DefNode).to_h { |node| [node.name.to_s, true] }
            Ast.calls(tree).each { |node| call(path, node, own) }
            others(path, tree)
          end
        end

        # The last names of the constants that templates read.
        def constants_of_views
          @source.files("app/views/**/*.erb").flat_map { |path| Ast.each(@source.erb(path)).to_a }
                 .grep(Prism::ConstantPathNode).map { |node| node.slice[/\w+\z/] }.uniq
        end

        # The public `def`s of the modules; those of a class, of the module
        # itself and the private ones are not helpers.
        def helper_defs(node, found = [])
          hidden = false
          node.compact_child_nodes.each do |child|
            case child
            when Prism::ClassNode, Prism::SingletonClassNode then nil
            when Prism::DefNode then found << child unless hidden || child.receiver
            when Prism::CallNode
              next unless child.receiver.nil? && %i[private protected public].include?(child.name)

              hidden = child.name != :public if child.arguments.nil?
            else helper_defs(child, found)
            end
          end
          found
        end

        def signature(path, node)
          name = node.name.to_s
          return if name.end_with?("=")

          text = node.slice.lines.first.strip
          if T::BUILT_IN.key?(name) || T::RESERVED.include?(name) || name.match?(/_(path|url)\z/)
            hit("helpers.name", path, node, text)
          elsif @defined.key?(name) then hit("helpers.duplicate", path, node, text)
          end
          @defined[name] = true
          hit("helpers.parameters", path, node, text) unless ViewHelperScan.callable?(node.parameters)
        end

        def call(path, node, own)
          name = node.name.to_s
          return hit("views.representation", path, node) if node.receiver && PREVIEWS.include?(name)
          return if node.receiver || own.key?(name)

          rule = call_rule(name, node)
          hit(rule, path, node) if rule
        end

        def call_rule(name, node)
          return "helpers.controller_method" if @names.of_controllers.key?(name)
          return "helpers.capture" if CAPTURE.include?(name)
          return "helpers.rich_text" if %w[auto_link render_action_text_attachment].include?(name)
          return "helpers.request_objects" if T::REQUEST_NAMES.include?(name) || T::MISSING[name] == "views.request_objects"
          return if node.variable_call? && !%w[tag turbo_stream].include?(name)
          return "helpers.tag_builder" if T::ELEMENTS.include?(name)

          return "helpers.template_helper" if T::ROUTED_ADDRESSES.include?(name) && !@names.asset_route?(name)

          "helpers.template_helper" if T::BUILT_IN.key?(name) && !T::WORKS_IN_RUBY.include?(name)
        end

        def others(path, tree)
          nodes = Ast.each(tree).to_a
          written = nodes.select { |node| node.type.match?(/\Ainstance_variable.*write/) }.map(&:name)
          inner = {}.compare_by_identity
          nodes.each do |node|
            case node
            when Prism::InstanceVariableReadNode
              hit("helpers.instance_variable", path, node) unless written.include?(node.name)
            when Prism::ConstantWriteNode then hit("helpers.constant", path, node) if @read.include?(node.name.to_s)
            when Prism::YieldNode then hit("helpers.yield_argument", path, node) if node.arguments
            when Prism::ConstantPathNode, Prism::ConstantReadNode
              inner[node.parent] = true if node.is_a?(Prism::ConstantPathNode) && node.parent
              constant(path, node) unless inner.key?(node)
            end
          end
        end

        def constant(path, node)
          hit("helpers.rich_text", path, node) if node.slice.match?(RICH_TEXT)
          hit("views.action_cable_meta", path, node) if node.slice.start_with?("ActionCable")
        end
      end
    end
  end
end
