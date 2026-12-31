require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/scan/declaration_forms"
require "cybertrain/cli/port/scan/model_index"

module Cybertrain
  module CLI
    module Port
      # The form objects: plain classes with `include ActiveModel::Model` or
      # its kin, and the classes below them. What stays as it is written is no
      # finding (cybertrain/generator/forms_emitter.rb); what gen refuses in
      # one is, and so is one where gen does not read it.
      # test/cruby/port_gen_agreement.rb asks both about the same lines.
      class FormObjectScan < Scan
        FOLDERS = ["app/models/**/*.rb", "app/forms/**/*.rb"].freeze
        ELSEWHERE = ["app/**/*.rb", "lib/**/*.rb", "config/**/*.rb"].freeze
        MARKER = /\A(?:::)?ActiveModel::(Model|API|Validations|Attributes|Validations::Callbacks)\z/
        ACTIVE_MODEL = /\A(?:::)?ActiveModel::/
        # Rails' other callbacks are those of a record that is saved.
        CALLBACK = /\A(before|after|around)_(save|create|update|destroy|commit|rollback|touch|find|initialize)|
                    _commit\z/x
        TABLE = (ModelIndex::ASSOCIATIONS +
                 %w[scope enum encrypts has_secure_token has_secure_password has_one_attached has_many_attached
                    has_rich_text accepts_nested_attributes_for normalizes store_accessor store serialize
                    alias_attribute attr_readonly validates_uniqueness_of validates_associated
                    delegated_type]).freeze
        TYPES = %w[string immutable_string binary integer big_integer float decimal boolean date datetime].freeze
        ATTR = %w[attr_accessor attr_reader attr_writer].freeze
        # The methods of the class, and of its objects, that belong to the
        # validations.
        CLASS_METHODS = %i[model_name i18n_scope lookup_ancestors].freeze
        METHODS = %i[errors model_name validation_context read_attribute write_attribute
                     read_attribute_for_validation run_validations!].freeze
        DECLARATIONS = (%w[validates validate attribute normalizes before_validation after_validation] +
                        DeclarationForms::VALIDATES_OF).freeze

        private

        def scan
          @index = ModelIndex.new(@source, FOLDERS)
          @forms = forms
          @index.entries.each { |entry| @source.guard(entry.path) { entry(entry) } }
          (@source.files(*ELSEWHERE) - @source.files(*FOLDERS)).each do |path|
            @source.guard(path) { elsewhere(path) }
          end
        end

        # The classes with a marker, and those below one.
        def forms
          classes = @index.entries.select { |entry| entry.kind == :plain && entry.node.is_a?(Prism::ClassNode) }
          marked = classes.select { |entry| modules(entry).any? { |node| marker?(node) } }
          marked + classes.select { |entry| !marked.include?(entry) && (@index.ancestors(entry) & marked).any? }
        end

        def modules(entry, *names)
          names = %w[include] if names.empty?
          entry.calls(*names).flat_map { |call| Ast.positional(call) }
        end

        def marker?(node) = node.slice.match?(MARKER)

        def entry(entry)
          return form(entry) if @forms.include?(entry)

          strange = %i[model sti base].include?(entry.kind) ? "models.active_model" : "models.form_place"
          modules(entry, "include", "extend", "prepend").each do |node|
            next unless node.slice.match?(ACTIVE_MODEL)
            # Rails' models have these modules already, and so have ours.
            next if marker?(node) && strange == "models.active_model"

            hit(marker?(node) ? strange : "models.active_model", entry.path, node)
          end
          return unless entry.kind == :plain && entry.node.is_a?(Prism::ClassNode)

          entry.calls(*DECLARATIONS).each { |call| hit("models.active_model", entry.path, call) }
        end

        def form(entry)
          place(entry)
          known = modules(entry).select { |node| marker?(node) }
          (modules(entry, "include", "extend", "prepend") - known).each do |node|
            hit("models.active_model", entry.path, node) if node.slice.match?(ACTIVE_MODEL)
          end
          (entry.declarations - entry.calls("include", "extend", "prepend")).each do |call|
            rule = refused(entry, call)
            hit(rule, entry.path, call) if rule
          end
          methods(entry)
        end

        # gen reads one form object a file, outside of the body of a class.
        def place(entry)
          around = @index.entries.find { |other| other.name == entry.scope && other.path == entry.path }
          inside = around && around.node.is_a?(Prism::ClassNode)
          first = @forms.find { |other| other.path == entry.path && other.scope == entry.scope }
          hit("models.form_place", entry.path, entry.node) if inside || !first.equal?(entry)
        end

        def refused(entry, call)
          name = call.name.to_s
          return "models.active_model" if TABLE.include?(name) || name.match?(CALLBACK)
          return ("models.active_model" unless names?(entry, call)) if ATTR.include?(name)
          return attribute(call) if name == "attribute"
          return unless DeclarationForms::VALIDATIONS.include?(name) || name.end_with?("_validation")
          return "models.active_model" if Ast.keywords(call).key?("uniqueness") || !names?(entry, call)

          DeclarationForms.new(call, @index.options(call), {}).refused
        end

        def attribute(call)
          name, type = Ast.positional(call)
          return "models.active_model" if Ast.literal(name).nil?
          return "models.active_model" if type && !TYPES.include?(Ast.literal(type))

          DeclarationForms.new(call, @index.options(call), {}).refused
        end

        # The names written out, or a literal list of the same file. A rule may
        # take its names from a loop, on a line of its own.
        def names?(entry, call)
          Ast.positional(call).all? do |node|
            next list?(entry, node.expression) if node.is_a?(Prism::SplatNode)

            next true unless Ast.literal(node).nil?

            !ATTR.include?(call.name.to_s) &&
              (!node.is_a?(Prism::LocalVariableReadNode) || call.location.start_line_slice.strip.empty?)
          end
        end

        def list?(entry, node)
          return true if node.is_a?(Prism::ArrayNode)
          return false unless node.is_a?(Prism::ConstantReadNode)

          written = Ast.each(@source.ruby(entry.path)).grep(Prism::ConstantWriteNode).find { |w| w.name == node.name }
          value = written&.value
          value = value.receiver if value.is_a?(Prism::CallNode) && value.name == :freeze
          value.is_a?(Prism::ArrayNode) && value.elements.all? { |element| !Ast.literal(element).nil? }
        end

        # Methods of the validations, and names made while the class loads.
        def methods(entry)
          body = entry.node.body
          nodes = body.nil? ? [] : body.compact_child_nodes
          nodes.each do |node|
            case node
            when Prism::DefNode
              own = node.receiver ? CLASS_METHODS : METHODS
              hit("models.active_model", entry.path, node) if own.include?(node.name)
            when Prism::SingletonClassNode
              Ast.each(node.body).grep(Prism::DefNode).each do |inner|
                hit("models.active_model", entry.path, inner) if CLASS_METHODS.include?(inner.name)
              end
            when Prism::CallNode then computed(entry, node)
            end
          end
        end

        # `KEYS.each { |key| define_method(key) { ... } }`
        def computed(entry, call)
          return if entry.declarations.include?(call) && !call.block.is_a?(Prism::BlockNode)

          Ast.calls(call).each do |inner|
            next unless inner.receiver.nil? && ["define_method", *ATTR].include?(inner.name.to_s)
            next if entry.declarations.include?(inner) && ATTR.include?(inner.name.to_s)
            next if Ast.positional(inner).all? { |node| !Ast.literal(node).nil? }

            hit("models.active_model", entry.path, inner)
          end
        end

        # A form object where gen reads none.
        def elsewhere(path)
          tree = @source.ruby(path)
          return unless tree

          Ast.calls(tree).each do |call|
            next unless call.receiver.nil? && call.name == :include

            Ast.positional(call).each { |node| hit("models.form_place", path, node) if marker?(node) }
          end
          Ast.each(tree).grep(Prism::ClassNode).each do |node|
            parent = node.superclass&.slice&.delete_prefix("::")
            hit("models.form_place", path, node) if @forms.any? { |form| form.name == parent }
          end
        end
      end
    end
  end
end
