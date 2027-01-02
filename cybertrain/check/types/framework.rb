require "json"
require "cybertrain/check/elsewhere"
require "cybertrain/check/types/definitions"

module Cybertrain
  module Check
    module Types
      # What the framework itself answers, read from its own sources when it is
      # first asked: a method added there is known here from then on.
      #
      # A name a table here gives a meaning to (what a call returns, which of
      # its arguments are columns) is held to the framework by
      # test/cruby/check_types.rb.
      module Framework
        ROOT = File.expand_path("../..", __dir__)
        RELATION = "Cybertrain::Relation"
        TYPED = "Cybertrain::TypedRelation"
        DELEGATION = "Cybertrain::RelationDelegation"

        # The framework's classes and modules, each read, from every file that
        # opens it, when it is first asked for.
        class Sources < Definitions
          def initialize
            super
            @asked = Set.new
          end

          def [](name)
            last = name.split("::").last
            if @asked.add?(last)
              Framework.openers.fetch(last, []).each { |at| read(Framework.texts[at]) if @asked.add?(at) }
            end
            super
          end
        end

        # The places in texts of the files that open a class or module, by its
        # last name.
        def self.openers
          @openers ||= texts.each_with_index.with_object(Hash.new { |all, name| all[name] = [] }) do |(text, at), found|
            text.scan(/^\s*(?:class|module) ([\w:]+)/) { |(name)| found[name.split("::").last] |= [at] }
          end
        end

        # @return [Definitions]
        def self.definitions = @definitions ||= Sources.new

        # The names every object, and every class, answers besides: Ruby's, and
        # those the framework adds. Private ones are among them.
        OBJECT = (Object.instance_methods + Object.private_instance_methods).to_set(&:to_s).freeze
        CLASS = (Class.instance_methods + Class.private_instance_methods).to_set(&:to_s).freeze

        def self.object?(name) = OBJECT.include?(name) || added(%w[Object Kernel]).include?(name)
        def self.class?(name) = object?(name) || CLASS.include?(name) || added(%w[Class Module]).include?(name)

        def self.added(names)
          @added ||= {}
          @added[names] ||= names.map { |name| definitions.names(name) }.reduce(:|)
        end

        # The query methods a model's class passes on to `all`.
        def self.delegated = @delegated ||= definitions.names(DELEGATION)

        # The relation's methods that answer a relation of the same model: the
        # copy they changed (`rel = chained__copy; ...; rel`), the relation
        # itself, or what another of them answers.
        def self.chained
          @chained ||= begin
            methods = definitions[TYPED].methods.reject { |name, _| name.include?("__") || name == "all" }
            ends = methods.transform_values { |node| last_of(node) }
            found = ends.select { |_, last| relation?(last) }.keys
            (found + ends.select { |_, last| own_call(last)&.then { |name| found.include?(name) } }.keys).to_set.freeze
          end
        end

        # The relation's methods that read its records and answer as an Array of
        # them does: those of the base class in relation/records.rb.
        def self.listing
          @listing ||= begin
            text = File.read("#{ROOT}/relation/records.rb", encoding: "UTF-8")
            made = Definitions.new.tap { |found| found.read(text) }
            (made["Cybertrain::Relation"].methods.keys - ["to_a"]).to_set.freeze
          end
        end

        # The last expression of a method.
        def self.last_of(node)
          last = node.body.is_a?(Prism::StatementsNode) ? node.body.body.last : nil
          last = last.body.body.last while last.is_a?(Prism::ParenthesesNode)
          last
        end

        def self.relation?(node)
          return true if node.is_a?(Prism::SelfNode) || own_call(node) == "chained__copy"

          node.is_a?(Prism::LocalVariableReadNode) && node.name == :rel
        end

        def self.own_call(node) = node.is_a?(Prism::CallNode) && node.receiver.nil? ? node.name.to_s : nil
        private_class_method :last_of, :relation?, :own_call

        # --- the arguments of the query methods -------------------------------------

        # Those that are columns of the model's table: name => their places, or
        # :all.
        COLUMNS = {
          "pluck_str" => [0], "pluck_int" => [0], "pluck_float" => [0], "pluck_decimal" => [0], "pluck" => :all,
          "pick" => :all, "select" => :all, "reselect" => :all, "async_pluck" => :all, "async_pick" => :all,
          "async_count" => [0], "async_sum" => [0], "async_minimum" => [0], "async_maximum" => [0],
          "async_average" => [0],
          "in_order_of" => [0], "where_like" => [0], "where_between" => [0], "count_by" => [0],
          "count" => [0], "sum" => [0], "minimum" => [0], "maximum" => [0], "group" => :all, "calculate" => [1], "touch_all" => :all,
          "sum_int" => [0], "sum_float" => [0], "sum_decimal" => [0], "average" => [0], "increment" => [0],
          "minimum_int" => [0], "minimum_float" => [0], "minimum_time" => [0], "minimum_decimal" => [0],
          "maximum_int" => [0], "maximum_float" => [0], "maximum_time" => [0], "maximum_decimal" => [0],
          "sum_int_by" => [0, 1], "sum_float_by" => [0, 1], "sum_decimal_by" => [0, 1], "average_by" => [0, 1],
          "minimum_int_by" => [0, 1], "minimum_float_by" => [0, 1], "minimum_time_by" => [0, 1],
          "maximum_int_by" => [0, 1], "maximum_float_by" => [0, 1], "maximum_time_by" => [0, 1]
        }.freeze
        CLASS_COLUMNS = { "increment_counter" => [0], "decrement_counter" => [0] }.freeze
        # A record's methods that raise for a name that is no column.
        RECORD_COLUMNS = { "update_column" => [0], "increment!" => [0], "decrement!" => [0], "touch" => :all }.freeze

        # The places of a call's columns among its arguments, of which it has
        # count.
        # @param kind [Symbol] of the Atom it is called on
        # @return [Array<Integer>]
        def self.columns(name, kind, count)
          places = case kind
                   when :record then RECORD_COLUMNS[name]
                   when :class then COLUMNS[name] || CLASS_COLUMNS[name]
                   else COLUMNS[name]
                   end
          places == :all ? (0...count).to_a : places.to_a.select { |at| at < count }
        end

        # Whether a method is one whose arguments a rule reads.
        def self.query?(name, kind)
          return RECORD_COLUMNS.key?(name) || name == "update_columns" if kind == :record

          definitions[TYPED].methods.key?(name) || COLUMNS.key?(name) ||
            %w[update_all update_counters].include?(name) ||
            delegated.include?(name)
        end

        # Whether a class of the framework has a method of the name, which it
        # may then call itself.
        def self.defines?(name)
          @defines ||= texts.flat_map { |text| text.scan(/\bdef (?:self\.)?([a-zA-Z_]\w*[?!=]?)/).flatten }.to_set
          @defines.include?(name)
        end

        # The framework's sources, its packages' among them, but for those that
        # run no application.
        def self.texts
          @texts ||= Dir.glob("#{ROOT}/**/*.rb").sort
                        .reject { |file| file.start_with?("#{ROOT}/check/", "#{ROOT}/cli/") }
                        .concat(Elsewhere.framework_package_files)
                        .map { |file| File.read(file, encoding: "UTF-8") }
        end

        # The instance variables of a class of the framework's, by its name.
        # @return [Set<String>]
        def self.instance_variables(name)
          @instance_variables ||= {}
          @instance_variables[name] ||= begin
            opens = /^\s*class #{Regexp.escape(name.split("::").last)}\b/
            texts.select { |text| text.match?(opens) }.flat_map { |text| text.gsub(/^\s*#.*$/, "").scan(/@\w+/) }.to_set
          end
        end

        # --- the template interpreter ---------------------------------------------

        # The methods of Template::Interpreter whose `when` arms are the names
        # it answers on a value, by the kind of value.
        TABLES = {
          string: %w[string_method safe_string_method], safe: %w[string_method safe_string_method],
          integer: %w[integer_method], float: %w[float_method], time: %w[time_method],
          array: %w[array_method array_block_method], hash: %w[hash_method hash_block_method],
          errors: %w[errors_method array_block_method], error: %w[record_error_method], params: %w[params_method]
        }.freeze
        # Those of other classes: file, class and method.
        OTHER_TABLES = {
          form: ["template/form_builder.rb", "call_method"], page: ["template/helpers.rb", "page_method"],
          keyset_page: ["template/helpers.rb", "keyset_page_method"],
          nil: ["template/value_methods.rb", "nil_method"], bool: ["template/value_methods.rb", "truth_method"]
        }.freeze
        # The actions `turbo_stream` answers in a template, in the package
        # cybertrain-hotwire (Template::TurboStreamBuilder#build): its files
        # are not the framework's to read. A test of the package holds this
        # list to that method.
        TURBO_STREAM = %w[replace update append prepend before after remove
                          replace_all update_all append_all prepend_all before_all after_all
                          remove_all refresh].to_set.freeze

        # The names the interpreter answers on a value of the kind, `nil?` and
        # the like that it answers on any among them. nil for a kind it has no
        # table for.
        # @return [Set<String>, nil]
        def self.template_methods(kind)
          @template_methods ||= {}
          @template_methods[kind] ||= read_table(kind)
        end

        def self.read_table(kind)
          return arms("template/interpreter.rb", "call_method") if kind == :symbol
          return TURBO_STREAM | universal if kind == :turbo_stream

          if OTHER_TABLES.key?(kind)
            file, method = OTHER_TABLES[kind]
            found = arms(file, method) | universal
            return kind == :form ? found.add("fields_for") : found
          end
          names = TABLES[kind] or return nil
          names.map { |method| arms("template/interpreter.rb", method) }.reduce(:|) | universal
        end
        private_class_method :read_table

        # What it answers on every value.
        def self.universal = @universal ||= arms("template/interpreter.rb", "call_method") - %w[to_s]

        # The Symbols and Strings of a method's `when` arms.
        def self.arms(file, method)
          @arms ||= {}
          @arms[file] ||= Defs.new.tap do |defs|
            Prism.parse(File.read("#{ROOT}/#{file}", encoding: "UTF-8")).value.accept(defs)
          end.found
          node = @arms[file][method] or raise "#{file} has no #{method}"
          names_of(node)
        end

        # The names the `when` lines of a method compare with.
        def self.names_of(node) = Arms.new.tap { |reader| node.accept(reader) }.names

        # Every def of a file, by its name.
        class Defs < Prism::Visitor
          attr_reader :found

          def initialize = (super; @found = {})
          def visit_def_node(node) = @found[node.name.to_s] = node
        end

        # The names of the `when` lines, and of comparisons with a Symbol
        # (`name == :each`).
        class Arms < Prism::Visitor
          attr_reader :names

          def initialize = (super; @names = Set.new)

          def visit_when_node(node)
            node.conditions.each { |found| add(found) }
            super
          end

          def visit_call_node(node)
            add(node.arguments.arguments.first) if node.name == :== && node.arguments
            super
          end

          private

          def add(node)
            @names << node.unescaped if node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
          end
        end
      end
    end
  end
end
