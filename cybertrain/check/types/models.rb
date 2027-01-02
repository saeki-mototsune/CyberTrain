require "cybertrain/check/types/framework"

module Cybertrain
  module Check
    module Types
      # The application's models as they will run: each class gen writes, made
      # here in memory by the same emitter, with what app/models adds. A model
      # is named by its class ("Article"); a subclass on its parent's table is
      # one too.
      class Models
        # The methods of a template's view of a record that ask the names gen
        # wrote (Template::Interpreter#model_method).
        VIEWED = %w[read_attribute read_association call_view_method attribute_or_method?].freeze

        # @param app [App]
        def initialize(app)
          @app = app
          @classes = app.classes
          @tables = app.models.to_h { |found| [found.model, found] }
          @parents = {}
          @subclasses = app.models.flat_map(&:sti_subclasses).to_h { |sub| [sub.name, sub] }
          @subclasses.each { |name, sub| @parents[name] = sub.parent }
          @roots = {}
          @selected = app.selected_names
          @names = @tables.keys + @parents.keys
        end

        # @return [Array<String>]
        attr_reader :names

        def model?(name) = @tables.key?(name) || @parents.key?(name)

        # Why nothing can be said of any model, nil when something can.
        def unread = @classes.unread

        # The model and those it inherits from, itself first.
        def line(name)
          found = [name]
          found << @parents[found.last] while @parents.key?(found.last)
          found
        end

        # Those that inherit from it.
        def heirs(name) = @parents.keys.select { |each| each != name && line(each).include?(name) }

        # Gen's reading of the model's table.
        # @return [Gen::ModelValidation::ValidatedModel]
        def table(name) = @tables[line(name).last]

        # The generated classes, the model's table's among them.
        # @return [Definitions]
        def generated(name)
          @generated ||= Definitions.new(Framework.definitions)
          root = line(name).last
          @roots[root] ||= begin
            @generated.read(Gen::ModelsEmitter.emit_validated(table(name), dialect))
            abstract(@generated.made(root).superclass)
          end
          @generated
        end

        # An abstract class (ApplicationRecord), whose own methods are Classes'
        # to know: the framework's model, by another name.
        def abstract(name)
          @generated.open(name).superclass ||= framework_base(name) if @generated[name].nil?
          true
        end

        # ActiveRecord::Base when the application's class comes from it: it has
        # methods of its own (connected_to).
        def framework_base(name)
          owner = @classes.owners[name]
          chained = owner ? @classes.chain(owner).owners : []
          rails = chained.any? { |each| each.superclass.to_s.delete_prefix("::") == "ActiveRecord::Base" }
          rails ? "ActiveRecord::Base" : "Cybertrain::Model"
        end
        private :abstract, :framework_base

        # --- the table --------------------------------------------------------------

        # The columns' types by the names SQL knows them by, the key among
        # them, which a query also takes as `id`.
        # @return [Hash{String => Symbol}]
        def columns(name)
          @columns ||= {}
          @columns[line(name).last] ||= begin
            source = table(name).source_table
            { "id" => source.key_type, source.key_name => source.key_type }.merge(
              source.columns.to_h { |column| [column.name, column.type] }
            )
          end
        end

        # The names `alias_attribute` gives the model's attributes, with what
        # each stands for. A query takes them as it takes the columns'.
        # @return [Hash{String => String}]
        def aliases(name)
          @aliases ||= {}
          @aliases[name] ||= line(name).reverse.flat_map do |each|
            @subclasses.key?(each) ? @subclasses[each].sti_lines.attribute_aliases : table(each).attribute_aliases
          end.to_h { |given| [given.alias_name, given.alias_target] }
        end

        # The column a query means by the name.
        def unaliased(name, column) = aliases(name).fetch(column, column)

        # The names a query may give the model's columns.
        # @return [Array<String>]
        def column_names(name)
          columns(name).keys + aliases(name).select { |_, target| columns(name).key?(target) }.keys
        end

        # The column a reader of the model answers, nil for another method.
        # @return [String, nil]
        def column_of(name, reader)
          columns(name).keys.find { |column| Gen::ModelNaming.reader_name(column) == reader }
        end

        # @return [Gen::ModelValidation::AssociationPlan, nil]
        def association(name, called) = table(name).plans.find { |plan| plan.name == called }

        # The names `includes` takes, then those `joins` does.
        def included(name) = keys("#{name}Relation", "check_include_path")
        def joined(name) = keys("#{name}Relation", "join_path")

        # The keys `new`, `update` and the like give the record; nil when a
        # method of the application's takes them itself.
        # @return [Set<String>, nil]
        def assignable(name)
          return nil if own?(name, *%w[write_attribute assign_attributes initialize])

          (line(name) + heirs(name)).flat_map { |each| instance_keys(each, "write_attribute").to_a }.to_set
        end

        # The names of `read_attribute`: columns and declared attributes, no
        # associations and no methods. nil when a method of the application's
        # answers them.
        # @return [Set<String>, nil]
        def attributes(name)
          return nil if own?(name, "read_attribute")

          (line(name) + heirs(name)).flat_map { |each| instance_keys(each, "read_attribute").to_a }.to_set |
            @selected
        end

        # Whether the application defines one of these methods for the model's
        # records, its class or its relation, which then does as it likes.
        def own?(name, *methods)
          # Many a Struct made in a block has an initialize.
          return true if methods.any? { |method| method != "initialize" && @classes.unsure.include?(method) }

          kin(name).any? do |owner|
            methods.any? { |method| owner.methods.key?(method) || owner.class_methods.key?(method) }
          end
        end

        # --- what answers a name ----------------------------------------------------

        # Whether an object answers the name: true, false, or nil when
        # something of it was not read.
        # @param atom [Atom] a :class, :record or :relation
        # @param loosely [Boolean] whether the call is on self, where a subclass
        #   may stand for the class
        def answers?(atom, name, loosely: false)
          @answers ||= {}
          @answers.fetch([atom.kind, atom.of, name, loosely]) do |key|
            @answers[key] = answer(atom, name, loosely)
          end
        end

        def answer(atom, name, loosely)
          case atom.kind
          when :record then record?(atom.of, name)
          when :relation then relation?(atom.of, name) || (loosely && IN_SCOPE.include?(name))
          when :class
            return true if class?(atom.of, name)

            loosely ? nil_or(heirs(atom.of).any? { |heir| class?(heir, name) }) : false
          end || (@classes.unsure.include?(name) || opened?(atom) || added?(atom, name) ? nil : false)
        end
        private :answer

        # What the body of a scope may call besides the relation's methods: gen
        # calls these on the class, or puts the relation in their place.
        IN_SCOPE = ["all", *Gen::ScopeScan::CLASS_WORDS].freeze
        private_constant :IN_SCOPE

        # As answers?, of an Array.
        def array_answers?(name)
          return true if [].methods.include?(name.to_sym) || Framework.object?(name) ||
                         Framework.added(%w[Enumerable]).include?(name) ||
                         @classes.object_methods.include?(name)

          opened = %w[Array Enumerable].filter_map { |each| @classes.owners[each] }
          return nil if unread || framework_opened? || opened.any? || @classes.loose?

          @app.elsewhere.adds?(name, %w[Array Enumerable Object Kernel]) ? nil : false
        end

        # Every name an object answers that a call may have meant.
        # @return [Array<String>]
        def dictionary(atom)
          name = atom.of
          own = kin(name)
          found = case atom.kind
                  when :record then names_of(name, :record) + own.flat_map { |owner| owner.methods.keys }
                  when :class
                    names_of(name, :class) + own.flat_map { |owner| owner.class_methods.keys } + ["new"]
                  else names_of(name, :relation)
                  end
          found.uniq.reject { |each| each.match?(/__|\A(?:initialize|load_row|to_row|set_|add_|take_|check_)/) }
        end

        # What a template may read from a record: the columns, associations and
        # public methods without arguments gen saw. nil when the application
        # changes how.
        # @return [Set<String>, nil]
        def viewed(name)
          return nil if own?(name, *VIEWED)

          @viewed ||= {}
          @viewed[name] ||= (line(name) + heirs(name)).flat_map do |each|
            VIEWED.flat_map { |method| instance_keys(each, method).to_a }
          end.to_set | Framework.arms("template/interpreter.rb", "model_method") | Framework.universal | @selected
        end

        # The definition of a method of the application's, for its records (or
        # with of_class for the class): what a call runs, unless gen's is
        # called. :several when that depends on the record's class.
        # @return [Classes::Method, Symbol, nil]
        def own_method(name, method, of_class: false)
          return :several if heirs(name).any? { |heir| direct(heir, method, of_class) }

          line(name).each do |each|
            found = direct(each, method, of_class)
            return found if found
            made = generated(name)[each]
            return nil if made && (of_class ? made.class_methods : made.methods).key?(method)
          end
          nil
        end

        # The framework's or gen's definition of a method an object answers,
        # nil when the application's comes first.
        # @return [Prism::DefNode, nil]
        def definition(atom, name)
          return nil if own?(atom.of, name)

          made = generated(atom.of)
          case atom.kind
          when :record then made.method(atom.of, name)
          when :relation then made.method("#{atom.of}Relation", name)
          else
            found = made.class_method(atom.of, name)
            # `def where(...) = all.where(...)`
            handed = found.is_a?(Prism::DefNode) && found.parameters&.keyword_rest.is_a?(Prism::ForwardingParameterNode)
            handed || found.nil? && Framework.delegated.include?(name) ? made.method("#{atom.of}Relation", name) : found
          end
        end

        # Whether the model's relation has the scope, the application's or one
        # gen adds (an enum's).
        def scope?(name, method)
          generated(name)["#{name}Relation"].methods.key?(method) &&
            line(name).any? { |each| generated(name)[each].class_methods.key?(method) }
        end

        # The `scope` line that declares it, nil for gen's own.
        # @return [Classes::Declaration, nil]
        def scope(name, method)
          line(name).flat_map { |each| owners(each) }.uniq(&:name).flat_map(&:declarations).find do |declared|
            declared.name == :scope && Classes.literal(declared.arguments.first) == method
          end
        end

        # Whether the application reopens the model's relation.
        def relation_opened?(name) = line(name).any? { |each| @classes.owners.key?("#{each}Relation") }

        private

        def dialect = @dialect ||= Gen::Dialect.of(".")

        def nil_or(value) = value || nil

        def record?(name, method)
          @selected.include?(method) || Framework.object?(method) || @classes.object_methods.include?(method) ||
            ([name] + heirs(name)).any? { |each| names_of(each, :record).include?(method) } ||
            kin(name).any? { |owner| owner.methods.key?(method) }
        end

        def class?(name, method)
          Framework.class?(method) || @classes.object_methods.include?(method) ||
            names_of(name, :class).include?(method) ||
            line(name).flat_map { |each| owners(each) }.any? do |owner|
              owner.class_methods.key?(method) || extended(owner).to_a.any? { |other| other.methods.key?(method) }
            end
        end

        def relation?(name, method)
          Framework.object?(method) || @classes.object_methods.include?(method) ||
            names_of(name, :relation).include?(method) ||
            owners("#{name}Relation").any? { |owner| owner.methods.key?(method) }
        end

        # The names gen's class and the framework give an object.
        def names_of(name, kind)
          @names_of ||= {}
          @names_of[[name, kind]] ||= begin
            made = generated(name)
            case kind
            when :record then made.names(name)
            when :class then made.class_names(name)
            else made.names("#{name}Relation")
            end
          end
        end

        public

        # Whether methods may be there that nothing here holds: gen's classes
        # and the framework's opened by name, a macro of a package's.
        def opened?(atom)
          return true if unread

          names = line(atom.of)
          names += heirs(atom.of) if atom.kind == :record
          names = names.map { |each| "#{each}Relation" } if atom.kind == :relation
          owners = names.filter_map { |each| @classes.owners[each] }
          owners.any? do |owner|
            !@classes.chain(owner).beyond.nil? || extended(owner).nil?
          end || framework_opened?
        end

        private

        def framework_opened?
          return @framework_opened unless @framework_opened.nil?

          @framework_opened = @classes.owners.each_value.any? do |owner|
            OPENED.include?(owner.name) && (owner.methods.any? || owner.class_methods.any? || owner.mixins.any? ||
                                            owner.extends.any? || owner.unread)
          end
        end

        # The classes every model takes methods from.
        OPENED = %w[Cybertrain::Model Cybertrain::Relation Cybertrain::TypedRelation Cybertrain::TypedRecord
                    Cybertrain::RelationDelegation ActiveRecord::Base Object BasicObject Kernel Module Class].freeze
        private_constant :OPENED

        # Whether a package or a file no rule reads may add the name, or an
        # object is given a module's while it runs.
        def added?(atom, name)
          return true if @classes.loose? && @classes.words.any? { |word| word.include?(name) }

          constants = line(atom.of).flat_map { |each| [each, "#{each}Relation"] }
          @app.elsewhere.adds?(name, constants + OPENED + %w[Model Relation])
        end

        # The application's classes and modules the model, its parents and its
        # heirs are made of.
        def kin(name)
          (line(name) + heirs(name)).flat_map { |each| owners(each) + owners("#{each}Relation") }.uniq(&:name)
        end

        # Those of one class: itself and its mixins.
        def owners(name)
          owner = @classes.owners[name]
          owner ? @classes.chain(owner).owners : []
        end

        # The modules a class is extended with, nil when one is not known.
        def extended(owner)
          @extended ||= {}
          @extended.fetch(owner.name) do
            found = owner.extends.map { |written| written == :unread ? nil : @classes.find(written, owner.nesting) }
            found = found.include?(nil) || found.any? { |other| @classes.chain(other).beyond } ? nil : found
            @extended[owner.name] = found&.flat_map { |other| @classes.chain(other).owners }
          end
        end

        def direct(name, method, of_class)
          owners(name).each do |owner|
            break if model?(owner.name) && owner.name != name

            found = of_class ? owner.class_methods[method] : owner.methods[method]
            found ||= extended(owner).to_a.filter_map { |other| other.methods[method] }.first if of_class
            return found if found
          end
          nil
        end

        def instance_keys(name, method)
          node = generated(name)[name]&.methods&.[](method)
          node ? Framework.names_of(node) : []
        end

        def keys(relation, method)
          node = generated(relation.delete_suffix("Relation"))[relation].class_methods[method]
          node ? Framework.names_of(node) : Set.new
        end
      end
    end
  end
end
