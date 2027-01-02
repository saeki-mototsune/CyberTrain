require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/ruby"
require "cybertrain/cli/port/scan/controllers"
require "cybertrain/cli/port/scan/form_objects"

module Cybertrain
  module CLI
    module Port
      # The last scan: a line of app/ or lib/ that names a class of Rails and
      # that no other scan has a finding on. Without it a name that no rule
      # knows would leave its file as it is. In config/ and in the tasks it
      # looks for the exceptions that gen refuses there, and for those alone.
      class LeftoverScan < Scan
        FILES = ["app/**/*.rb", "lib/**/*.rb"].freeze
        LOADED = ["config/**/*.rb", "lib/tasks/**/*.rake"].freeze
        RAILS = /\A(Rails|Turbo|Active(Record|Model|Support|Storage|Job)|AbstractController|(Signed)?GlobalID|
                    Action(Controller|Dispatch|View|Text|Mailer|Cable|Pack|Mailbox))(::|\z)/x
        # What the framework defines under Rails' names.
        DEFINED = %w[ActiveSupport::Concern ActiveSupport::TestCase ActionDispatch::IntegrationTest
                     ActionDispatch::SystemTestCase ActionMailer::TestCase ActionView::TestCase].freeze
        # The classes that a class of the application may inherit from here.
        BASES = %w[ActionController::Base ActionController::API ActionMailer::Base ActiveRecord::Base ActiveModel::Validator
                   ActiveModel::EachValidator].freeze
        # What `Rails` answers here too.
        ANSWERS = %i[env logger].freeze
        # What `ActiveRecord::Base` does (Cybertrain::RawConnection).
        CONNECTIONS = %i[connection lease_connection with_connection].freeze
        # How many calls after the constant the text names (`Rails.application.name`).
        CALLS = 2

        # +findings+: those of the other scans.
        def initialize(source, findings)
          super(source)
          @told = findings.to_h { |finding| [[finding.path, finding.line], true] }
        end

        private

        def scan
          @own = {}
          paths = @source.files(*FILES)
          paths.each { |path| @source.guard(path) { define(@source.ruby(path), "") } }
          paths.each do |path|
            @path = path
            @source.guard(path) { walk(@source.ruby(path), []) }
          end
          @source.files(*LOADED).each { |path| @source.guard(path) { exceptions(path) } }
        end

        def exceptions(path)
          Ast.each(@source.ruby(path)).grep(Prism::ConstantPathNode).each do |node|
            next unless Constants.missing?(node.slice.delete_prefix("::"))

            hit("models.error_class", path, node) unless @told.key?([path, node.location.start_line])
          end
        end

        # The application's own classes inside a module of Rails' name
        # (`module ActionPack; module Passkey`); the module alone stays Rails'.
        def define(node, scope)
          if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
            scope = [scope, node.constant_path.slice.delete_prefix("::")].reject(&:empty?).join("::")
            @own[scope] = true if scope.include?("::")
          end
          node&.compact_child_nodes&.each { |child| define(child, scope) }
        end

        # +around+: the nodes that +node+ is in, the outermost first.
        def walk(node, around)
          case node
          when nil, Prism::DefinedNode then return
          when Prism::ConstantReadNode, Prism::ConstantPathNode then return constant(node, around)
          when Prism::ClassNode then return [parent(node), node.body].each { |part| walk(part, [*around, node]) }
          when Prism::CallNode
            if CONNECTIONS.include?(node.name) && Ast.receiver(node)&.delete_prefix("::") == "ActiveRecord::Base"
              return [node.arguments, node.block].each { |part| walk(part, [*around, node]) }
            end
            return walk(node.arguments, [*around, node]) if ANSWERS.include?(node.name) && Ast.receiver(node) == "Rails"
          when Prism::ModuleNode then return walk(node.body, [*around, node])
          end
          node.compact_child_nodes.each { |child| walk(child, [*around, node]) }
        end

        # The class a ClassNode inherits from, nil for one that exists here.
        def parent(node)
          node.superclass unless BASES.include?(node.superclass&.slice&.delete_prefix("::"))
        end

        def constant(node, around)
          name = node.slice.delete_prefix("::")
          place = [@path, node.location.start_line]
          return if @told.key?(place) || !name.match?(RAILS) || exists?(name) || own?(name)

          @told[place] = true
          return hit("models.error_class", @path, node) if Constants.missing?(name)

          hit("ruby.rails_name", @path, node, phrase(node, around))
        end

        def exists?(name)
          DEFINED.include?(name) || Constants.has?(name) || name.match?(ControllerScan::OWN_ERRORS) ||
            name.match?(FormObjectScan::MARKER)
        end

        def own?(name)
          parts = name.split("::")
          (2..parts.size).any? { |size| @own.key?(parts.first(size).join("::")) }
        end

        def phrase(node, around)
          text = node.slice
          around.last(CALLS).reverse_each do |outer|
            break unless outer.is_a?(Prism::CallNode) && outer.receiver.equal?(node) && outer.name.match?(/\A\w/)

            text += ".#{outer.name}"
            node = outer
          end
          text
        end
      end
    end
  end
end
