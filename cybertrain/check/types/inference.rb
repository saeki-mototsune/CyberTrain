require "cybertrain/check/types"
require "cybertrain/check/types/models"
require "cybertrain/check/types/results"
require "cybertrain/check/types/templates"
require "cybertrain/check/types/variables"

module Cybertrain
  module Check
    module Types
      # The Type of an expression of the application's Ruby.
      #
      # It follows a value from a model's class through the framework's query
      # methods, associations and columns, through local and instance variables
      # (every assignment of them, in every class that shares them) and through
      # the application's own methods. A parameter, a value from code that is
      # not read and one it has no rule for are unknown, and so is all that is
      # made of them.
      class Inference
        # Where an expression stands. owner: the class or module, nil outside
        # one; own: whether self is the class itself; self_type: the Type of
        # self where it is a model's, nil elsewhere. method: the DefNode.
        Place = Struct.new(:owner, :own, :self_type, :method)

        # A question being answered: its answer so far, and how many were open
        # before it.
        Open = Struct.new(:type, :depth)

        # The expressions one question may lead through before it is left
        # unknown.
        MOST_STEPS = 50_000
        MOST_ROUNDS = 6
        # How deep: each takes several of Ruby's stack frames.
        MOST_DEEP = 200

        attr_reader :models, :variables

        # @param app [App]
        def initialize(app)
          @app = app
          @classes = app.classes
          @models = Models.new(app)
          @variables = Variables.new(app)
          @results = Results.new(self)
          @known = {}
          @open = {}
          @lowest = Float::INFINITY
          @steps = 0
          @deep = 0
        end

        # A call of the application's on a value of a known kind.
        # on: the Type it is called on, never nil's; implicit: it is called on
        # self.
        Use = Struct.new(:call, :place, :on, :implicit) do
          def node = call.node
          def name = call.name.to_s
          def source = call.source

          # The one model it is called on, nil when it may be another value.
          # @return [Atom, nil]
          def model = on.only&.then { |atom| atom if atom.model? }

          # nil, and "warning" where an error of the call is rescued.
          def severity = call.rescued ? "warning" : nil
        end

        # Calls whose block runs with another self.
        OTHER_SELF = Set[:instance_eval, :instance_exec, :class_eval, :class_exec, :module_eval, :module_exec,
                         :included, :extended, :class_methods, :with_options, :refine, :define_method,
                         :define_singleton_method,
                         Variables::ELSEWHERE].freeze
        # Those that may hand a block they are given to such a call.
        EVALS = %i[instance_eval instance_exec class_eval class_exec module_eval module_exec define_method
                   define_singleton_method].to_set.freeze
        # Methods of Ruby's own, whose blocks keep their self.
        PLAIN_BLOCKS = [Array, Hash, Enumerator, Enumerator::Lazy, Integer, Float, String, Range, Struct, Comparable,
                        Proc, Time, IO, File, Dir, Mutex, Thread, Process].flat_map do |ruby|
          ruby.instance_methods + ruby.singleton_methods
        end.to_set.merge(Object.private_instance_methods).subtract(OTHER_SELF).freeze

        # The Types of the templates' expressions.
        # @return [Templates]
        def templates = @templates ||= Templates.new(@app, self)

        # The calls on a model's class, a record, a relation, an Array of them
        # or another known value. Migrations are left out: they run against
        # the tables of their time.
        # @return [Array<Use>]
        def uses
          read_uses if @uses.nil?
          @uses
        end

        # Those on a value of which nothing is known.
        # @return [Array<Use>]
        def unknown
          read_uses if @uses.nil?
          @unknown
        end

        # How many calls are on such a value, or on nil alone.
        def unknown_uses
          read_uses if @uses.nil?
          @unknown_uses
        end

        # The Place of a call of Classes.
        # @param call [Classes::Call]
        def place(call)
          owner = call.owner
          return Place.new(nil, false, nil, nil) if owner.nil?

          own = call.method.nil? || !call.method.node.receiver.nil? ||
                owner.class_methods[call.method.name]&.node.equal?(call.method.node) == true
          Place.new(owner, own, self_type(owner, own), call.method&.node)
        end

        # The Type of what the node gives where it stands.
        # @param node [Prism::Node, nil]
        # @param place [Place]
        def type_of(node, place)
          read_changes if @wild.nil?
          @steps = 0 if @open.empty?
          @steps += 1
          return UNKNOWN if @steps > MOST_STEPS || @deep > MOST_DEEP

          @deep += 1
          type = read(node, place)
          @deep -= 1
          type
        end

        # Whether the application asks somewhere if there is a method, a column
        # or the like of this name: it then knows that there may be none.
        def asked?(name) = @variables.asked.include?(name.delete_suffix("="))

        # The calls on what a call gives, each on what the one before it does:
        # `limit` and `to_a` of `where(...)` in `where(...).limit(2).to_a`.
        # @return [Array<Prism::CallNode>]
        def calls_after(node)
          @on ||= @classes.calls.to_h { |call| [Inference.bare(call.node.receiver), call.node] }.compare_by_identity
          found = []
          found << node while (node = @on[node])
          found
        end

        # The node that holds the parameters and the body of `-> { }`,
        # `lambda { }` or `proc { }`, nil for anything else.
        def self.lambda(node)
          return node if node.is_a?(Prism::LambdaNode)

          made = node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[lambda proc].include?(node.name)
          node.block if made && node.block.is_a?(Prism::BlockNode)
        end

        # An expression without the parentheses around it.
        def self.bare(node)
          node = node.body.body.first while node.is_a?(Prism::ParenthesesNode) &&
                                            node.body.is_a?(Prism::StatementsNode) && node.body.body.size == 1
          node
        end

        # What a call of the name gives on a value of the type.
        # @param node [Prism::CallNode, nil] its arguments and block, nil for a
        #   call without any
        def result(type, name, node = nil, place = nil)
          return UNKNOWN if type.unknown?
          return NOTHING if type.nothing?

          on = type.present
          return plain(:nil) if on.nothing?

          Types.join(on.atoms.map { |atom| result_of(atom, name, node, place) })
        end

        # What a column of a model's record holds.
        def column(model, name) = @results.column(model, name)

        # The Type of what an instance variable holds in the methods of a class
        # and of those it shares its instances with.
        # @param name [String] "@post"
        # @param owner [Classes::Owner]
        def instance_variable(name, owner, own: false)
          return UNKNOWN if @models.model?(owner.name) || @variables.tested.include?(name) || set_by_name?(name) ||
                            shared_otherwise?(name) || evaluated?

          settle([:instance, name, owner.name, own]) do
            shared = family(owner)
            next UNKNOWN if shared.nil? || shared.any? { |one| @models.model?(one.name) } ||
                            written_outside?(name, shared)

            types = shared_writes(name, shared, own).map { |write| value_of(write) }
            types.empty? ? UNKNOWN : Types.maybe(changed(Types.join(types),
                                                                      all: instance_changed?(name, shared), name: name))
          end
        end

        # What gives an instance variable its values, in the classes that share
        # owner's instances.
        # @return [Array<Variables::Write>]
        def writes_of(name, owner)
          @writes_of ||= {}
          @writes_of[[name, owner.name]] ||= shared_writes(name, family(owner).to_a, false)
        end

        # What a method of an application's class gives.
        # @param method [Classes::Method]
        # @param self_type [Type, nil] of self in it, when a model's
        def method_result(method, self_type: nil, own: false)
          node = method.node
          return UNKNOWN if @classes.unsure.include?(method.name)

          if node.is_a?(Prism::CallNode)
            return UNKNOWN unless %i[attr_reader attr_accessor].include?(node.name) && !method.name.end_with?("=")

            return instance_variable("@#{method.name}", method.owner, own: own)
          end
          return UNKNOWN unless node.is_a?(Prism::DefNode)

          settle([:method, node.object_id, self_type]) do
            place = Place.new(method.owner, own, self_type, node)
            Types.join([type_of(node.body, place)] + returns(node).map { |given| given_back(given, place) })
          end
        end

        # What a call without a receiver reaches in a class that is no model.
        # @return [Array<Classes::Method>, nil] nil when it is not known
        def reached(owner, name, own: false)
          shared = family(owner)
          return nil if shared.nil?

          found = shared.map do |one|
            chain = @classes.chain(one)
            return nil if own && chain.owners.any? { |each| each.extends.any? }

            own ? chain.owners.filter_map { |each| each.class_methods[name] }.first : chain.method(name)
          end
          found.include?(nil) || found.any? { |method| framework?(method) } ? nil : found.uniq(&:node)
        end

        # The model a constant names where it stands, nil for anything else.
        # @return [String, nil]
        def model_named(node, place)
          return nil unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

          full = constant(node.slice, place.owner)
          full if @models.model?(full)
        end

        # The full name of the class a constant names: "" when it may be more
        # than one.
        def constant(written, owner)
          name = written.delete_prefix("::")
          return "" if !written.start_with?("::") && ambiguous?(name, owner)

          found = @classes.find(written, owner&.nesting.to_a)
          found ? found.name : name
        end

        # The Type of self in an owner's methods, nil when it is no model's.
        def self_type(owner, own)
          Types.of(own ? :class : :record, owner.name) if @models.model?(owner.name)
        end

        # The Type of a record (or relation) of any of the models below an
        # abstract class; nil for another owner.
        def any_below(owner, kind)
          return nil if owner.nil? || owner.kind != :class || @models.model?(owner.name)

          @below ||= {}
          names = @below[owner.name] ||= @models.names.select do |name|
            found = @classes.owners[name]
            found && @classes.chain(found).include?(owner)
          end
          Types.join(names.map { |name| Types.of(kind, name) }) if names.any?
        end

        # The classes whose instances run an owner's methods: itself and those
        # that inherit from it or include it. nil when one is not known in full.
        # @return [Array<Classes::Owner>, nil]
        def family(owner)
          @families ||= {}
          @families.fetch(owner.name) do
            # A class whose parent is computed may inherit from any.
            next nil if computed_parent?

            found = @classes.owners.each_value
                            .select { |one| one.kind == :class && @classes.chain(one).include?(owner) }
            found = [owner] if found.empty?
            @families[owner.name] = found.any? { |one| @classes.chain(one).beyond } ? nil : found
          end
        end

        # The answer to a question that may lead back to itself: it is taken to
        # be nothing at first, and asked again with what that gave until it
        # stays the same. One that rests on another's first guess is not kept.
        # @api private
        def settle(key)
          read_changes if @wild.nil?
          return @known[key] if @known.key?(key)

          if (open = @open[key])
            @lowest = [@lowest, open.depth].min
            return open.type
          end
          open = @open[key] = Open.new(NOTHING, @open.size)
          outer = @lowest
          rounds = 0
          loop do
            @lowest = Float::INFINITY
            type = yield
            type = UNKNOWN if (rounds += 1) > MOST_ROUNDS
            settled = @lowest > open.depth || type == open.type
            open.type = type
            break if settled || type.unknown?
          end
          @open.delete(key)
          @known[key] = open.type if @lowest >= open.depth || open.type.unknown?
          @lowest = [outer, @lowest < open.depth ? @lowest : Float::INFINITY].min
          open.type
        end

        private

        def read_uses
          @unknown_uses = 0
          @unknown = []
          @uses = @classes.calls.filter_map do |call|
            next if call.source.file.start_with?("db/migrate/")

            place = place(call)
            implicit = call.own?
            scoped = scope_of(call)
            next if scoped.nil? && other_self?(call.node.receiver || call.node)

            place = Place.new(call.owner, false, scoped, nil) if scoped
            place = Place.new(call.owner, false, self_of(call.owner, :record), nil) if in_closure?(call)
            on = implicit ? implicit_type(call, place) : type_of(call.node.receiver, place)
            next if on.nil?
            if on.unknown? || on.present.nothing?
              @unknown_uses += 1
              @unknown << Use.new(call, place, on, implicit) if on.unknown?
              next
            end

            Use.new(call, place, on.present, implicit)
          end
        end

        # The Type of self a call without a receiver is made on: nil where it
        # is no model's, or the class body's own.
        def implicit_type(call, place)
          place.self_type unless call.method.nil? && place.self_type&.only&.kind == :class
        end

        # The Type of a record or a relation of the model a class is, or of
        # those below an abstract one; nil for a class of no model.
        def self_of(owner, kind)
          @models.model?(owner.name) ? Types.of(kind, owner.name) : any_below(owner, kind)
        end

        # The Type of the relation in whose `scope` line's lambda a call stands.
        def scope_of(call)
          return nil unless call.method.nil? && call.owner

          @scoped ||= {}
          @scoped[call.owner.name] ||= lambda_calls(call.owner)
          @scoped[call.owner.name].key?(call.node) ? self_of(call.owner, :relation) : nil
        end

        def lambda_calls(owner)
          owner.declarations.each_with_object({}.compare_by_identity) do |declared, all|
            body = declared.name == :scope && Inference.lambda(declared.arguments[1])
            calls_below(body, all) if body
          end
        end

        # The declarations whose closures gen makes methods of the record
        # (Gen::ModelLift): a block or a lambda, and that of an `if:`.
        CLOSURES = (Gen::ModelCallbackScan::NAMES + %w[validate generates_token_for]).to_set(&:to_sym).freeze
        CONDITIONED = (CLOSURES + %i[validates validates! with_options] +
                       Gen::RuleScan::OF.keys.map(&:to_sym)).freeze

        # Whether a call stands in a closure of a model's declarations where
        # self is the record. One with a parameter is left out: a bare name
        # in it may be the class's.
        def in_closure?(call)
          return false unless call.method.nil? && call.owner && self_of(call.owner, :record)

          @closures ||= {}
          @closures[call.owner.name] ||= closure_calls(call.owner)
          @closures[call.owner.name].key?(call.node)
        end

        def closure_calls(owner)
          owner.declarations.each_with_object({}.compare_by_identity) do |declared, all|
            next unless CONDITIONED.include?(declared.name)

            pairs = declared.node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).flat_map(&:elements)
            pairs = pairs.grep(Prism::AssocNode).select { |pair| CONDITIONS.include?(Classes.literal(pair.key)) }
            closures = pairs.map(&:value).flat_map { |given| given.is_a?(Prism::ArrayNode) ? given.elements : [given] }
            closures += [declared.node.block, *declared.arguments] if CLOSURES.include?(declared.name)
            closures.each do |closure|
              closure = Inference.lambda(closure) unless closure.is_a?(Prism::BlockNode)
              calls_below(closure.body, all) if closure && closure.parameters.nil? && closure.body
            end
          end
        end

        CONDITIONS = %w[if unless].freeze

        def calls_below(node, all)
          all[node] = true if node.is_a?(Prism::CallNode)
          node.compact_child_nodes.each { |child| calls_below(child, all) }
        end

        def plain(kind) = Types.plain(kind)

        # --- blocks ------------------------------------------------------------------

        # Whether self is, or may be, another object at the node than in the
        # method around it: in a block that is given to `instance_eval`, or to a
        # method that may do so.
        def other_self?(node) = @variables.nests.fetch(node, []).any? { |name| shifts?(name) }

        def shifts?(name)
          @shifts ||= {}
          @shifts.fetch(name) do
            @shifts[name] = if OTHER_SELF.include?(name) then true
                            elsif %i[proc lambda new].include?(name) || defined_here?(name.to_s) then evaluates?
                            else !PLAIN_BLOCKS.include?(name) && !@app.elsewhere.framework_method?(name.to_s)
                            end
          end
        end

        def defined_here?(name)
          @defined_here ||= @classes.owners.each_value.reject { |owner| owner.name == Classes::CONTROLLER }
                                    .flat_map { |owner| owner.methods.keys + owner.class_methods.keys }.to_set
          @defined_here.include?(name) || @classes.unsure.include?(name)
        end

        # Whether the application gives blocks another self.
        def evaluates?
          return @evaluates unless @evaluates.nil?

          @evaluates = @classes.calls.any? { |call| EVALS.include?(call.name) }
        end

        # Whether code made of text, or a binding, may set any variable.
        def evaluated?
          return @evaluated unless @evaluated.nil?

          @evaluated = @classes.calls.any? do |call|
            %i[eval binding].include?(call.name) || (EVALS.include?(call.name) && call.node.block.nil?)
          end
        end

        # --- what changes an Array ------------------------------------------------------

        # What is put in Arrays that are not followed: then any Array something
        # else may hold may have it. Anything at all until that is known.
        def read_changes
          @wild = true
          @added = UNKNOWN
          calls = @classes.calls.select { |call| changing?(call) && !followed_change?(call) && !harmless?(call) }
          targets = @variables.indexed.reject { |node| followed?(node) }
          @wild_helpers = targets.any? || calls.any? { |call| call.source.file.match?(HELPERS) }
          @added = targets.any? ? UNKNOWN : Types.join(calls.map { |call| put(call) })
          @wild = calls.any? || targets.any?
          @known.clear
          @steps = 0
        end

        HELPERS = %r{\Aapp/(?:helpers|components)/}

        def changing?(call)
          return false unless call.node.receiver && Variables.changes?(call.node)
          # `session[:cart] = x`: a Hash.
          return false if call.name == :[]= && Classes.literal(call.arguments.first)

          !call.source.file.start_with?("db/migrate/")
        end

        def followed_change?(call)
          Variables::CHANGES.include?(call.name) && followed?(call.node.receiver, place(call))
        end

        def harmless?(call)
          # Of `lists.reduce(:<<)` it is an item that changes.
          return false if %i[inject reduce].include?(call.name) || call.node.block.is_a?(Prism::BlockArgumentNode)

          type = type_of(call.node.receiver, place(call))
          return true if !type.unknown? && type.atoms.none? { |atom| atom.kind == :array }

          call.name == :[]= && no_place?(call)
        end

        # Whether what stands in the brackets is no place in an Array: a
        # String, a record.
        def no_place?(call)
          given = call.arguments
          return false unless given.size == 2
          return true if given.first.is_a?(Prism::CallNode) && %i[to_s to_sym].include?(given.first.name)

          at = type_of(given.first, place(call))
          !at.unknown? && at.atoms.none? { |atom| %i[integer float decimal].include?(atom.kind) }
        end

        # The Type of what a call puts in the Array it is called on.
        def put(call)
          given = call.arguments
          case call.name
          when :<<, :push, :append, :unshift, :prepend then items = given
          when :insert then items = given.drop(1)
          when :[]= then items = given.drop(1) if given.size == 2
          end
          return UNKNOWN if items.nil? || call.node.block || call.keywords != {} || items.grep(Prism::SplatNode).any?

          type = Types.join(items.map { |item| type_of(item, place(call)) })
          return type unless %i[insert []=].include?(call.name)
          # `rows[1..2] = others`: the items of the others.
          return UNKNOWN if type.unknown? || (call.name == :[]= && type.atoms.any? { |atom| atom.kind == :array })

          # `rows[9] = x` leaves holes.
          Types.maybe(type)
        end

        # Whether an expression gives an object made there, or a variable or a
        # reader of one that holds nothing else: what changes it is known then.
        def followed?(node, place = nil)
          case node
          when Prism::ParenthesesNode, Prism::StatementsNode
            inner = Inference.bare(node.is_a?(Prism::StatementsNode) && node.body.size == 1 ? node.body.first : node)
            !inner.equal?(node) && followed?(inner, place)
          when Prism::LocalVariableReadNode
            local = @variables.locals[node]
            # `Hash.new { |hash, key| hash[key] = [] }`: the Hash itself.
            return true if local&.writes&.all? { |kind, call| kind == :split && call.receiver&.slice == "Hash" }

            !local.nil? && local.writes.any? &&
              local.writes.all? { |kind, value| %i[value memo].include?(kind) && made?(value, place) }
          when Prism::InstanceVariableReadNode then holds_made?(node.name.to_s)
          when Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::ClassVariableReadNode,
               Prism::GlobalVariableReadNode
            # One that is given no value is Ruby's or a class: no Array.
            @variables.shared.fetch(node.slice[/[@$]*\w+\z/], []).all? { |value| !value.nil? && made?(value) } &&
              !sets_shared?
          else
            (node.is_a?(Prism::CallNode) && HANDS_SELF.include?(node.name) && followed?(node.receiver, place)) ||
              made?(node, place)
          end
        end

        # Whether an expression gives an object that is made there, or no
        # Array: nothing else has it when it gets its name.
        def made?(node, place = nil)
          case node
          when Prism::ArrayNode, Prism::HashNode, Prism::StringNode, Prism::InterpolatedStringNode, Prism::NilNode,
               Prism::IntegerNode, Prism::SymbolNode, Prism::TrueNode, Prism::FalseNode
            true
          when Prism::ParenthesesNode then made?(node.body, place)
          when Prism::StatementsNode then node.body.size == 1 && made?(node.body.first, place)
          when Prism::CallNode
            fresh?(node.name) || (HANDS_SELF.include?(node.name) && made?(node.receiver, place)) ||
              (node.name == :[] && holder?(node.receiver, place)) || reads_followed?(node) || queried?(node, place)
          when Prism::IndexOrWriteNode then holder?(node.receiver, place)
          else false
          end
        end

        # Whether a call asks the database: `to_a` of a relation and the like
        # give an Array of their own each time.
        def queried?(node, place)
          return false if place.nil? || !(node.name == :to_a || Results::LISTS.key?(node.name.to_s))

          on = type_of(node.receiver, place).present unless node.receiver.nil?
          return false if on.nil? || on.nothing?

          on.unknown? ? scoped?(node.receiver) : on.atoms.all? { |atom| %i[class relation].include?(atom.kind) }
        end

        # Whether a call gives a relation whatever it is called on: by its name
        # that of a scope, and of nothing else.
        def scoped?(node)
          return false unless node.is_a?(Prism::CallNode)

          name = node.name.to_s
          return scoped?(node.receiver) if Framework.chained.include?(name)

          @scope_names ||= @classes.owners.each_value.flat_map(&:declarations).select { |each| each.name == :scope }
                                   .to_set { |each| Classes.literal(each.arguments.first) }
          @scope_names.include?(name) && !defined_here?(name) && !RUBY.include?(name) && !@variables.member?(name) &&
            !@app.elsewhere.framework_method?(name) && !@classes.answers_by_code?
        end

        HANDS_SELF = %i[<< push append concat unshift prepend freeze].to_set.freeze

        # Whether constants and the like are given values by computed names.
        def sets_shared?
          return @sets_shared unless @sets_shared.nil?

          @sets_shared = evaluated? || %i[const_set class_variable_set].any? { |name| calls_named(name).any? }
        end

        # The framework's objects that take things and are no Arrays.
        TAKERS = %w[turbo_stream errors response request headers session flash cookies params config logger
                    attachments].to_set.freeze

        # Whether a call without arguments gives no Array, or one that an
        # instance variable holds and nothing else does: whatever it is called
        # on, by all the methods there are of its name.
        def reads_followed?(node)
          return false unless node.arguments.nil? && node.block.nil?

          name = node.name.to_s
          @reads_followed ||= {}
          @reads_followed.fetch(name) do
            @reads_followed[name] = false
            @reads_followed[name] = reader_of_made?(name)
          end
        end

        def reader_of_made?(name)
          return false if @classes.unread || @variables.member?(name)
          return TAKERS.include?(name) unless defined_here?(name)
          return false if @classes.unsure.include?(name) || @classes.loose? || @classes.answers_by_code?
          return false if RUBY.include?(name) || Results::LISTS.key?(name) || Results::RECORDS.include?(name)
          return false if @models.names.any? { |model| gives?(model, name) }

          held = @classes.owners.each_value.reject { |owner| owner.name == Classes::CONTROLLER }
                         .flat_map { |owner| [owner.methods[name], owner.class_methods[name]] }.compact
                         .map { |method| held_by(method) }
          return false if held.include?(nil) || !held.all? { |variable| holds_made?(variable) }

          # The change is one of what each of them holds.
          held.each { |variable| @variables.changed[variable] << nil }
          true
        end

        # The methods of Ruby's that give what something holds.
        RUBY = [Array, Hash, Struct, Object, Enumerable].flat_map(&:instance_methods).to_set(&:to_s).freeze

        def gives?(model, name) = !@models.column_of(model, name).nil? || !@models.association(model, name).nil?

        # The instance variable a method without parameters gives, and that
        # alone: `attr_reader :rows`, `def rows = @rows ||= []`.
        def held_by(method)
          node = method.node
          if node.is_a?(Prism::CallNode)
            return "@#{method.name}" if %i[attr_reader attr_accessor].include?(node.name)
          elsif node.is_a?(Prism::DefNode) && node.body.is_a?(Prism::StatementsNode) && returns(node).empty?
            case (last = node.body.body.last)
            when Prism::InstanceVariableReadNode, Prism::InstanceVariableOrWriteNode then last.name.to_s
            end
          end
        end

        # Whether all the instance variables of a name hold objects made where
        # they are set.
        def holds_made?(name)
          writer = "#{name.delete_prefix("@")}="
          return false if @classes.unsure.include?(writer) || set_by_name?(name) || evaluated?
          return false if @classes.owners.each_value.any? do |owner|
            [owner.methods, owner.class_methods].any? { |all| all[writer]&.node.is_a?(Prism::CallNode) }
          end

          writes = @variables.instance.fetch(name, [])
          writes.any? && writes.all? { |write| write.value && made?(write.value, place_of(write)) }
        end

        # Whether an expression is a Hash made there, all the values of which
        # are too: `groups = {}`, `groups[key] = []`.
        def holder?(node, place)
          local = @variables.locals[node] if node.is_a?(Prism::LocalVariableReadNode)
          return false if local.nil? || local.handed || local.writes.empty?

          @holders ||= {}.compare_by_identity
          return @holders[local] if @holders.key?(local)

          @holders[local] = false
          @holders[local] = local.writes.all? { |kind, value| kind == :value && filled?(value, place) } &&
                            local.stored.all? { |value| !value.nil? && made?(value, place) }
        end

        def filled?(node, place)
          return node.elements.all? { |pair| pair.is_a?(Prism::AssocNode) && made?(pair.value, place) } if
            node.is_a?(Prism::HashNode)
          return false unless node.is_a?(Prism::CallNode)
          return fresh?(:group_by) if node.name == :group_by
          return false unless node.name == :new && node.receiver&.slice == "Hash"

          given = node.block.is_a?(Prism::BlockNode) ? node.block.body&.body&.last : nil
          given = given.arguments&.arguments.to_a.last if given.is_a?(Prism::CallNode) && given.name == :[]=
          node.arguments.nil? && (node.block.nil? || (!given.nil? && made?(given, place)))
        end

        def fresh?(name) = name == :new || (FRESH.include?(name) && !defined_here?(name.to_s))

        # Methods that give an object of their own.
        FRESH = %i[new map collect select filter reject sort sort_by flat_map filter_map dup clone + - & | * +@ split
                   lines chars keys values to_s join group_by partition uniq reverse zip to_h compact].to_set.freeze

        # Whether one of the classes, or what they are made of, changes the
        # Array in their variable.
        def instance_changed?(name, classes)
          by = @variables.changed.fetch(name, nil) or return false
          by.include?(nil) || classes.any? { |one| @classes.chain(one).owners.any? { |owner| by.include?(owner.name) } }
        end

        # Whether something else than the variable may hold what is in it.
        def instance_held?(name)
          @wild_helpers || @variables.escaped.include?(name) || @variables.symbols.include?(name) || reader?(name) ||
            @variables.given.fetch(name, []).any? { |method| used?(method) }
        end

        # Whether something takes what a method gives; as a callback nothing does.
        def used?(method)
          @used ||= @classes.calls.flat_map do |call|
            block = call.node.block
            sent = block.expression if block.is_a?(Prism::BlockArgumentNode)
            [call.name, (Classes.literal(call.arguments.first) if SENDING.include?(call.name)), Classes.literal(sent)]
          end.compact.to_set(&:to_sym)
          @used.include?(method) || sent?(method.to_s) || in_templates?(method.to_s)
        end

        def reader?(name)
          @readers ||= @classes.owners.each_value.flat_map { |owner| [owner.methods, owner.class_methods] }
                               .flat_map(&:values).select { |method| method.node.is_a?(Prism::CallNode) }
                               .to_set { |method| "@#{method.name.delete_suffix("=")}" }
          @readers.include?(name)
        end

        # --- expressions -----------------------------------------------------------------

        def read(node, place)
          case node
          when nil, Prism::NilNode then plain(:nil)
          when Prism::StatementsNode then type_of(node.body.last, place)
          when Prism::ParenthesesNode, Prism::ElseNode then type_of(inside(node), place)
          when Prism::TrueNode, Prism::FalseNode then plain(:bool)
          when Prism::IntegerNode then plain(:integer)
          when Prism::FloatNode then plain(:float)
          when Prism::StringNode, Prism::InterpolatedStringNode then plain(:string)
          when Prism::SymbolNode then plain(:symbol)
          when Prism::HashNode then plain(:hash)
          when Prism::ArrayNode then Types.array(UNKNOWN)
          when Prism::SelfNode then other_self?(node) ? UNKNOWN : place.self_type || UNKNOWN
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            model = model_named(node, place)
            model ? Types.of(:class, model) : UNKNOWN
          when Prism::LocalVariableReadNode then local(@variables.locals[node], place)
          when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode then type_of(node.value, place)
          when Prism::InstanceVariableReadNode
            other_self?(node) ? UNKNOWN : read_instance(node.name.to_s, place)
          when Prism::InstanceVariableOrWriteNode
            Types.join([read_instance(node.name.to_s, place).present, type_of(node.value, place)])
          when Prism::CallNode then call(node, place)
          when Prism::ReturnNode, Prism::NextNode, Prism::BreakNode then NOTHING
          else branches(node, place)
          end
        end

        def inside(node) = node.is_a?(Prism::ElseNode) ? node.statements : node.body

        def branches(node, place)
          case node
          when Prism::IfNode then Types.join([type_of(node.statements, place), type_of(after(node), place)])
          when Prism::UnlessNode then Types.join([type_of(node.statements, place), type_of(otherwise(node), place)])
          when Prism::CaseNode
            Types.join(node.conditions.map { |each| type_of(each.statements, place) } +
                       [type_of(otherwise(node), place)])
          when Prism::OrNode then Types.join([type_of(node.left, place).present, type_of(node.right, place)])
          when Prism::AndNode then Types.maybe(type_of(node.right, place))
          when Prism::BeginNode then rescued(node, place)
          when Prism::RescueModifierNode
            Types.join([type_of(node.expression, place), type_of(node.rescue_expression, place)])
          else UNKNOWN
          end
        end

        # Prism named these another way before Ruby 3.4.
        def after(node) = node.respond_to?(:subsequent) ? node.subsequent : node.consequent
        def otherwise(node) = node.respond_to?(:else_clause) ? node.else_clause : node.consequent

        def rescued(node, place)
          types = [type_of(node.else_clause || node.statements, place)]
          clause = node.rescue_clause
          while clause
            types << type_of(clause.statements, place)
            clause = after(clause)
          end
          Types.join(types)
        end

        # --- variables --------------------------------------------------------------

        def local(variable, place)
          return UNKNOWN if variable.nil? || variable.tested || variable.writes.empty? || evaluated?

          settle([:local, variable.object_id, place.self_type]) do
            types = variable.writes.map do |kind, node|
              case kind
              when :value then type_of(node, place)
              when :block then @results.block_item(node, place)
              when :split then apart(@results.block_item(node, place))
              when :record then @results.record_given(place)
              when :parameter then parameter(node, place)
              else UNKNOWN
              end
            end
            changed(Types.join(types), all: variable.changed, held: variable.escaped)
          end
        end

        # The first of several parameters: of an Array, its first item, which
        # is not known here.
        def apart(type)
          type.unknown? || type.atoms.any? { |atom| atom.kind == :array } ? UNKNOWN : type
        end

        # What every caller gives a parameter: unknown unless the method is the
        # one of its name, and is called by name alone.
        # @param about [Variables::Parameter]
        def parameter(about, place)
          name = about.method.name
          return initialized(about, place) if name == :initialize

          calls = called_by_constant(about.method, place) || calls_named(name)
          return UNKNOWN if calls.empty? || calls.size > MOST_CALLS
          return UNKNOWN if @classes.unsure.include?(name.to_s) || sent?(name.to_s)
          return UNKNOWN if calls.equal?(calls_named(name)) && called_unseen?(name.to_s)

          types = calls.map { |call| argument(call, about) }
          types << type_of(about.default, place) if about.default
          Types.join(types.map { |type| type || UNKNOWN })
        end

        # A component's, which its renders make.
        def initialized(about, place)
          info = @app.components.find do |found|
            @classes.owners[found.class_name]&.methods&.[]("initialize")&.node.equal?(about.method)
          end
          return UNKNOWN if info.nil? || family(@classes.owners[info.class_name])&.size != 1

          given = templates.component_argument(info, about)
          about.default ? Types.join([given, type_of(about.default, place)]) : given
        end

        # A method called in more places is a common word.
        MOST_CALLS = 40

        # Whether `send` and the like may call a method by a computed name.
        def sent?(name)
          @sent ||= @classes.calls.select { |call| SENDING.include?(call.name) && call.arguments.any? }
                            .filter_map { |call| computed(call.arguments.first) }
          @sent.any? { |pattern| pattern.match?(name) }
        end

        SENDING = %i[send __send__ public_send try try! method public_method instance_method].freeze

        # The names a computed one may be, nil for one that is written there.
        def computed(node)
          return nil if Classes.literal(node)
          return // unless node.is_a?(Prism::InterpolatedStringNode) || node.is_a?(Prism::InterpolatedSymbolNode)

          parts = node.parts.map { |part| part.is_a?(Prism::StringNode) ? Regexp.escape(part.unescaped) : ".*" }
          /\A#{parts.join}\z/m
        end

        # The calls of `PostSearch.run` where nothing but `PostSearch` and code
        # inside it can call it, and those of the name on what may be it; nil
        # where something else may.
        def called_by_constant(method, place)
          owner = place.owner
          return nil unless owner && method.receiver.is_a?(Prism::SelfNode) &&
                            owner.class_methods[method.name.to_s]&.node.equal?(method)

          last = owner.name[/\w+\z/]
          return nil if owner.superclass || @models.model?(owner.name) || @classes.chain(owner).beyond
          return nil if @variables.passed.include?(last) || @variables.passed.include?("") || holders(last).size > 1
          return nil if @app.elsewhere.mention?(last) || @classes.unread
          return nil if @variables.symbols.include?(method.name.to_s)

          calls_named(method.name).select do |call|
            to = call.node.receiver
            to.nil? || !constant?(to) || to.slice[/\w+\z/] == last
          end
        end

        def calls_named(name)
          @by_name ||= @classes.calls.group_by(&:name)
          @by_name.fetch(name, [])
        end

        # Whether something else than the calls of its name may run a method.
        def called_unseen?(name)
          @unseen ||= {}
          @unseen.fetch(name) do
            definers = @classes.owners.each_value.sum do |one|
              [one.methods, one.class_methods].count { |all| all.key?(name) }
            end
            @unseen[name] = definers != 1 || name.end_with?("=") || @variables.symbols.include?(name) ||
                            Framework.defines?(name) || in_templates?(name) || @app.elsewhere.mention?(name)
          end
        end

        # Whether a template says the name.
        def in_templates?(name)
          @said ||= @app.templates.select(&:valid?).flat_map { |source| source.text.scan(/\w+[?!]?/) }.to_set
          @said.include?(name) || @app.templates.any? { |source| !source.valid? }
        end

        # What a call gives the parameter; NOTHING where it takes the default,
        # nil when that cannot be read.
        def argument(call, about)
          given = call.node.arguments&.arguments.to_a
          return nil if call.node.block.is_a?(Prism::BlockArgumentNode)
          return nil if given.any? { |node| node.is_a?(Prism::SplatNode) || node.is_a?(Prism::ForwardingArgumentsNode) }

          if about.keyword
            keywords = call.keywords
            return nil if keywords == :unread

            node = keywords[about.keyword]
          else
            # Keywords given to a method without any are its last argument.
            return nil if given.last.is_a?(Prism::KeywordHashNode) && given.size - 1 <= about.at

            node = given[about.at]
          end
          return type_of(node, place(call)) if node

          about.default ? NOTHING : nil
        end

        # Whether an assignment may be of the class's own variable, or of its
        # instances': a block of the class body may run as either.
        def shares?(write, own) = write.own == own || write.method.nil?

        # The writes of an instance variable in these classes and what they are
        # made of.
        def shared_writes(name, classes, own)
          @writers ||= @variables.instance.transform_values { |writes| writes.group_by(&:owner) }
          by_owner = @writers.fetch(name, nil) or return []
          names = classes.flat_map { |one| @classes.chain(one).owners }.map(&:name).uniq
          names.flat_map { |each| by_owner.fetch(each, []) }.select { |write| shares?(write, own) }
        end

        # An Array that is changed may hold anything, and one that something
        # else holds (held, or the instance variable of the name) what is put
        # in one that is not followed.
        def changed(type, all:, name: nil, held: nil)
          return type if type.unknown? || type.atoms.none? { |atom| atom.kind == :array }
          return Types.join([type, Types.array(UNKNOWN)]) if all
          return type unless @wild

          if type.atoms.any? { |atom| nested?(atom) }
            type = Types.join(type.atoms.map { |atom| nested?(atom) ? Types.array(UNKNOWN) : Type.new([atom]) })
          end
          (held.nil? ? instance_held?(name) : held) ? Types.join([type, Types.array(@added)]) : type
        end

        # An Array of Arrays, which its items may be taken out of and changed.
        def nested?(atom)
          atom.kind == :array && !atom.of.unknown? && atom.of.atoms.any? { |item| item.kind == :array }
        end

        def read_instance(name, place)
          place.owner ? instance_variable(name, place.owner, own: place.own) : UNKNOWN
        end

        def value_of(write)
          place = place_of(write)
          write.value.nil? || place.nil? ? UNKNOWN : type_of(write.value, place)
        end

        # Where the assignment of an instance variable stands.
        def place_of(write)
          owner = @classes.owners[write.owner]
          Place.new(owner, write.own, self_type(owner, write.own), write.method) if owner
        end

        # A writer (attr_accessor), or the framework: @params of a controller.
        def written_outside?(name, shared)
          writer = "#{name.delete_prefix("@")}="
          return true if @classes.unsure.include?(writer)
          return true if shared.any? do |one|
            @classes.chain(one).owners.any? do |owner|
              [owner.methods, owner.class_methods].any? { |all| all[writer]&.node.is_a?(Prism::CallNode) }
            end
          end

          bases = shared.flat_map { |one| @classes.chain(one).owners.map { |each| each.superclass.to_s } }
          bases.any? { |base| base.include?("Cybertrain::") && Framework.instance_variables(base).include?(name) }
        end

        # Whether an instance variable of the name is set, or read, where its
        # object is not the class's: in a module that extends one, in a block
        # that is run by another.
        def shared_otherwise?(name)
          @shared_otherwise ||= {}
          @shared_otherwise.fetch(name) do
            writes = @variables.instance.fetch(name, [])
            owners = writes.map(&:owner) + @variables.reads.fetch(name, [])
            @shared_otherwise[name] = owners.any? { |owner| @classes.mixed.include?(owner) } ||
                                      writes.any? { |write| write.nest.any? { |each| shifts?(each) } }
          end
        end

        # `instance_variable_set(:@post, x)`, of any name when it is computed.
        def set_by_name?(name)
          @set_by_name ||= @classes.calls.select { |call| call.name == :instance_variable_set }
                                   .to_set { |call| Classes.literal(call.arguments.first) }
          @set_by_name.include?(nil) || @set_by_name.include?(name)
        end

        # --- calls --------------------------------------------------------------------

        def call(node, place)
          return UNKNOWN if broken?(node.block)
          return other_self?(node) ? UNKNOWN : own_call(node, place) if node.receiver.nil?

          on = type_of(node.receiver, place)
          name = node.name.to_s
          return called_on_constant(node, place) if on.unknown? && constant?(node.receiver)

          given = result(on, name, node, place)
          node.safe_navigation? ? Types.maybe(given) : given
        end

        # Whether a block ends its call with a value: `break post`.
        def broken?(block)
          return false unless block.is_a?(Prism::BlockNode)

          @broken ||= {}.compare_by_identity
          @broken.fetch(block) { @broken[block] = breaks?(block.body) }
        end

        def breaks?(node)
          return false if node.nil? || node.is_a?(Prism::DefNode)

          (node.is_a?(Prism::BreakNode) && !node.arguments.nil?) ||
            node.compact_child_nodes.any? { |child| breaks?(child) }
        end

        def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        def own_call(node, place)
          return NOTHING if node.name == :raise
          return result(place.self_type, node.name.to_s, node, place) if place.self_type
          return UNKNOWN if place.owner.nil?

          found = reached(place.owner, node.name.to_s, own: place.own)
          found ? Types.join(found.map { |method| method_result(method, own: place.own) }) : UNKNOWN
        end

        # `PostSearch.run(x)`: a class's own method. `Time.current`.
        def called_on_constant(node, place)
          known = Results::CONSTANTS.dig(node.receiver.slice.delete_prefix("::"), node.name.to_s)
          owner = @classes.owners[constant(node.receiver.slice, place.owner)]
          return known && owner.nil? ? plain(known) : UNKNOWN if known || owner.nil?

          chain = @classes.chain(owner)
          return UNKNOWN if chain.beyond || chain.owners.any? { |each| each.extends.any? }

          method = chain.owners.filter_map { |each| each.class_methods[node.name.to_s] }.first
          method.nil? || framework?(method) ? UNKNOWN : method_result(method, own: true)
        end

        def framework?(method) = method.owner&.name.to_s.start_with?("Cybertrain::")

        # What one class answers a name with: the application's method, a scope,
        # gen's or the framework's.
        def result_of(atom, name, node, place)
          return @results.plain(atom, name, node, place) unless atom.model?
          return UNKNOWN if @models.unread || @models.opened?(atom) || @classes.unsure.include?(name)

          if atom.kind == :relation
            return UNKNOWN if @models.relation_opened?(atom.of)
          else
            own = @models.own_method(atom.of, name, of_class: atom.kind == :class)
            return UNKNOWN if own == :several
            return method_result(own, self_type: Types.of(atom.kind, atom.of), own: atom.kind == :class) if own
          end
          return @results.model(atom, name, node, place) if atom.kind == :record || !@models.scope?(atom.of, name)

          scope(atom.of, name)
        end

        # What a scope gives: a relation, but where its body says otherwise.
        def scope(model, name)
          declared = @models.scope(model, name)
          return Types.of(:relation, model) if declared.nil?

          body = Inference.lambda(declared.arguments[1])
          return UNKNOWN if body.nil? || @results.leaves?(body.body, returns: true)

          settle([:scope, declared.node.object_id, model]) do
            relation = Types.of(:relation, model)
            type = type_of(body.body, Place.new(declared.owner, false, relation, nil))
            # One that answers nil gives the relation it was called on.
            type.atoms&.any? { |atom| atom.kind == :nil } ? Types.join([type.present, relation]) : type
          end
        end

        def computed_parent?
          return @computed_parent unless @computed_parent.nil?

          @computed_parent = @classes.owners.each_value.any? { |owner| owner.superclass == :unread }
        end

        # --- methods --------------------------------------------------------------------

        def given_back(node, place)
          given = node.arguments&.arguments.to_a
          case given.size
          when 0 then plain(:nil)
          when 1 then type_of(given.first, place)
          else Types.array(UNKNOWN)
          end
        end

        # The `return`s of a method, those of its blocks too.
        def returns(node)
          @returns ||= {}.compare_by_identity
          @returns[node] ||= below(node.body)
        end

        def below(node)
          return [] if node.nil? || node.is_a?(Prism::DefNode) || node.is_a?(Prism::LambdaNode)

          (node.is_a?(Prism::ReturnNode) ? [node] : []) + node.compact_child_nodes.flat_map { |child| below(child) }
        end

        # Whether another class of the application's than the one found, or a
        # constant it gives a value, may be what the name means where it stands.
        def ambiguous?(name, owner)
          held = holders(name.split("::").last)
          return false if held.empty? || held == [name]
          return true if @variables.constants.include?(name) || included_at_top?

          found = @classes.find(name, owner&.nesting.to_a)&.name || name
          scopes = owner ? owner.nesting + @classes.chain(owner).owners.map(&:name) : []
          scopes.any? { |scope| "#{scope}::#{name}" != found && held.include?("#{scope}::#{name}") }
        end

        # Every class and constant of the application's of this last name.
        def holders(last)
          @holders ||= [*@classes.owners.keys, *@models.names, *@variables.constants].uniq
                                                                                      .group_by { |full| full[/\w+\z/] }
          @holders.fetch(last, [])
        end

        # Whether every class may see a module's constants.
        def included_at_top?
          return @included_at_top unless @included_at_top.nil?

          @included_at_top = @classes.calls.any? { |call| call.name == :include && call.own? && call.owner.nil? }
        end
      end
    end
  end
end
