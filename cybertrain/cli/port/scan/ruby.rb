require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/models"
require "cybertrain/cli/port/rules/ruby"

module Cybertrain
  module CLI
    module Port
      # Plain Ruby of the application's classes and of lib/: what Spinel or
      # the missing core extensions of Active Support make a line to change
      # or to check. What a class does as a model, a controller or a job is
      # the other scans'. A receiver has no type here, so only a name that
      # Ruby itself does not have decides.
      class RubyScan < Scan
        FILES = ["app/**/*.rb", "lib/**/*.rb"].freeze

        # Methods that Active Support adds to Ruby's own classes and that
        # neither Ruby nor the framework (cybertrain/core_ext) has.
        EXTENSIONS = %w[
          symbolize_keys! stringify_keys! deep_symbolize_keys! deep_stringify_keys!
          with_indifferent_access extract_options! instance_values duplicable? multiple_of? next_weekday prev_weekday
          last_weekday on_weekend? on_weekday?
        ].to_h { |name| [name, "ruby.core_extension"] }.freeze

        METHODS = {
          "constantize" => "ruby.metaprogramming", "safe_constantize" => "ruby.metaprogramming",
          "instance_eval" => "ruby.metaprogramming", "instance_exec" => "ruby.metaprogramming",
          "class_eval" => "ruby.metaprogramming", "class_exec" => "ruby.metaprogramming",
          "module_eval" => "ruby.metaprogramming",
          "unicode_normalize" => "ruby.unicode_normalize", "unicode_normalize!" => "ruby.unicode_normalize",
          "popen" => "ruby.process", "mktmpdir" => "ruby.tempfile", "to_csv" => "ruby.csv"
        }.merge(EXTENSIONS).freeze

        # Calls without a receiver.
        MACROS = {
          "delegate" => "ruby.delegate", "delegate_missing_to" => "ruby.delegate",
          "class_attribute" => "ruby.class_macro", "mattr_accessor" => "ruby.class_macro",
          "mattr_reader" => "ruby.class_macro", "mattr_writer" => "ruby.class_macro",
          "cattr_accessor" => "ruby.class_macro", "cattr_reader" => "ruby.class_macro",
          "cattr_writer" => "ruby.class_macro", "thread_mattr_accessor" => "ruby.class_macro",
          "eval" => "ruby.eval", "refine" => "ruby.refinement", "using" => "ruby.refinement"
        }.freeze

        # The macros gen writes out, with their options.
        ACCESSORS = %w[instance_accessor instance_reader instance_writer default].freeze
        CLASS_MACROS = {
          "delegate" => %w[to prefix allow_nil private], "class_attribute" => ACCESSORS + %w[instance_predicate],
          "mattr_accessor" => ACCESSORS, "mattr_reader" => ACCESSORS, "mattr_writer" => ACCESSORS,
          "cattr_accessor" => ACCESSORS, "cattr_reader" => ACCESSORS, "cattr_writer" => ACCESSORS
        }.freeze
        SWITCH = [Prism::TrueNode, Prism::FalseNode, Prism::NilNode].freeze

        # A call that asks for a method, a constant or a variable by name: a
        # literal name can be written out, a computed one cannot.
        BY_NAME = {
          "send" => "ruby.computed_send", "public_send" => "ruby.computed_send", "__send__" => "ruby.computed_send",
          "const_get" => "ruby.metaprogramming", "instance_variable_get" => "ruby.metaprogramming",
          "instance_variable_set" => "ruby.metaprogramming"
        }.freeze

        CONSTANTS = {
          "Tempfile" => "ruby.tempfile", "Timeout" => "ruby.timeout", "IPAddr" => "ruby.ipaddr",
          "CSV" => "ruby.csv", "YAML" => "ruby.yaml", "Psych" => "ruby.yaml", "URI" => "ruby.uri",
          "Open3" => "ruby.process", "HashWithIndifferentAccess" => "ruby.active_support"
        }.freeze

        # Reported by the scan of the class that uses it: a concern is
        # a model's or a controller's, a test case is the tests'.
        ACTIVE_SUPPORT_ELSEWHERE = /\AActiveSupport::(Concern|TestCase|Testing)\b/

        RAILS = /\A(::)?(Rails|Turbo|Active(Record|Model|Support|Storage|Job)|
                         Action(Controller|Dispatch|View|Text|Mailer|Cable|Pack|Mailbox))\b/x

        CORE_CLASSES = %w[Array Hash String Struct].freeze
        # What a Cybertrain::TimeZone does not answer.
        ZONE_PARTS = %w[name tzinfo strptime rfc3339 formatted_offset utc_offset].freeze
        # What answers a UTC Time where Rails has a time in the zone.
        ZONE_TIMES = %w[now local parse at iso8601].freeze
        # What a Cybertrain::ZonedTime does not answer.
        ZONED_MATH = %w[+ - ago since].freeze
        # What it answers in its zone, without arguments but advance's
        # keywords, as a UTC Time where Rails has a time in the zone.
        ZONED_BOUNDARIES = %w[advance beginning_of_day end_of_day beginning_of_week end_of_week beginning_of_month
                              end_of_month beginning_of_year end_of_year beginning_of_quarter end_of_quarter
                              beginning_of_hour end_of_hour change].freeze
        # What a UTC Time answers in UTC.
        WALL_PARTS = %w[strftime year month day hour min sec wday yday zone utc_offset to_date].freeze
        # What that UTC Time answers in UTC or in Time.zone, or not at all.
        OF_THE_ZONE = (ZONED_BOUNDARIES + WALL_PARTS).freeze

        private

        def scan
          @source.each_file(*FILES) do |path|
            tree = @source.ruby(path)
            next unless tree

            walk(tree, path, in_method: false)
          end
        end

        # The names the application defines itself: a call of one of them may
        # reach that method.
        def own_methods
          @own_methods ||= @source.files(*FILES).flat_map do |path|
            Ast.each(@source.ruby(path)).grep(Prism::DefNode).map { |node| node.name.to_s }
          end.uniq
        end

        def walk(node, path, in_method:)
          visit(node, path, in_method)
          # The path of a constant is one name.
          return if node.is_a?(Prism::ConstantPathNode) && !node.parent.is_a?(Prism::CallNode)

          in_method ||= node.is_a?(Prism::DefNode)
          node.compact_child_nodes.each { |child| walk(child, path, in_method: in_method) }
        end

        def visit(node, path, in_method)
          case node
          when Prism::CallNode then call(node, path, in_method)
          when Prism::BlockArgumentNode then symbol_block(node, path)
          when Prism::ClassNode then core_subclass(node, path)
          when Prism::DefNode then method_definition(node, path)
          when Prism::ConstantReadNode, Prism::ConstantPathNode then constant(node, path)
          when Prism::SingletonClassNode then class_self(node, path)
          when Prism::DefinedNode
            hit("ruby.defined_variable", path, node) if node.value.is_a?(Prism::InstanceVariableReadNode)
          when Prism::XStringNode, Prism::InterpolatedXStringNode then hit("ruby.process", path, node)
          when Prism::NumberedReferenceReadNode, Prism::BackReferenceReadNode
            hit("ruby.match_globals", path, node)
          when Prism::GlobalVariableReadNode then hit("ruby.match_globals", path, node) if node.name == :$~
          when Prism::RegularExpressionNode, Prism::InterpolatedRegularExpressionNode
            hit("ruby.lookbehind", path, node) if node.slice.match?(/\(\?<[!=]/)
          when Prism::LocalVariableReadNode
            hit("ruby.block_it", path, node) if node.name.match?(/\A_[1-9]\z/)
          else
            # Prism has a node of its own for `it` from the syntax of Ruby 3.4.
            hit("ruby.block_it", path, node) if node.type == :it_local_variable_read_node
          end
        end

        def call(node, path, in_method)
          name = node.name.to_s
          rule = node.receiver ? METHODS[name] : MACROS[name]
          rule = nil if %w[ruby.core_extension ruby.csv].include?(rule) && own_methods.include?(name)
          rule ||= by_name(node, name) || other_call(node, name, in_method)
          hit(rule, path, node, name_or_line(rule, node, name)) if rule && !written_out?(rule, path, node)
        end

        # A `delegate` or `class_attribute` that gen writes out as methods: in
        # a file under app/, with names and options it can read (D284). The
        # gem has no generator: test/cruby/port_gen_agreement.rb compares the two.
        def written_out?(rule, path, node)
          name = node.name.to_s
          options = CLASS_MACROS[name]
          return false unless options && path.start_with?("app/") && node.block.nil? && !after?(node, path)
          # A concern of the jobs or the mailers is loaded as a plain module.
          return false if name != "delegate" && path.start_with?("app/jobs/concerns/", "app/mailers/concerns/")

          given = (node.arguments&.arguments || []).reject { |argument| argument.is_a?(Prism::KeywordHashNode) }
          pairs = Ast.keywords(node)
          return false if name == "delegate" && !target?(pairs["to"], pairs["prefix"])

          given.any? && given.all? { |argument| names?(argument, path) } && (pairs.keys - options).empty? &&
            (pairs.keys - %w[to prefix default]).all? { |key| SWITCH.any? { |kind| pairs[key].is_a?(kind) } }
        end

        # A modifier after the statement (`delegate :a, to: :b if x`).
        def after?(node, path)
          line = @source.text(path).lines[node.location.end_line - 1].to_s.byteslice(node.location.end_column..).to_s
          line.match?(/\A\s*(?:if|unless)\b/)
        end

        def target?(target, prefix)
          case target
          when Prism::ConstantReadNode, Prism::ConstantPathNode then !prefix.is_a?(Prism::TrueNode)
          when Prism::SymbolNode, Prism::StringNode
            return false if prefix.is_a?(Prism::TrueNode) && !Ast.literal(target).match?(/\A[a-z_]\w*\z/)

            prefix.nil? || Ast.literal(prefix) || SWITCH.any? { |kind| prefix.is_a?(kind) }
          end
        end

        # `:a`, `*%i[a b]`, or `*NAMES` of a constant that the file sets.
        def names?(argument, path)
          return !Ast.literal(argument).nil? unless argument.is_a?(Prism::SplatNode)

          list = argument.expression
          if list.is_a?(Prism::ConstantReadNode)
            sets = Ast.each(@source.ruby(path)).grep(Prism::ConstantWriteNode)
            list = sets.find { |set| set.name == list.name }&.value
            list = list.receiver if list.is_a?(Prism::CallNode) && list.name == :freeze
          end
          list.is_a?(Prism::ArrayNode) && list.elements.any? && list.elements.all? { |item| Ast.literal(item) }
        end

        # `names.reject(&:blank?)`
        def symbol_block(node, path)
          name = node.expression && Ast.literal(node.expression)
          rule = METHODS[name]
          hit(rule, path, node, name) if rule && !own_methods.include?(name)
        end

        def name_or_line(rule, node, name)
          rule == "ruby.core_extension" ? name : Ast.snippet(node)
        end

        def by_name(node, name)
          argument = Ast.positional(node).first
          BY_NAME[name] if argument && !Ast.literal(argument)
        end

        def other_call(node, name, in_method)
          case name
          when "it" then "ruby.block_it" if node.variable_call?
          when "try", "try!" then "ruby.try" unless own_methods.include?(name) || table_try?(node)
          when "define_method" then "ruby.metaprogramming" if in_method
          when "method" then "ruby.method_object" if node.receiver.nil? && Ast.positional(node).any?
          when "spawn" then "ruby.process" if [nil, "Process"].include?(Ast.receiver(node)) && node.arguments
          when "define" then "ruby.data_define" if Ast.receiver(node) == "Data"
          when "use_zone", "zone=" then "ruby.use_zone" if Ast.receiver(node)&.delete_prefix("::") == "Time"
          when "on_load" then "ruby.rails_patch" if Ast.receiver(node) == "ActiveSupport"
          when "prepend", "include" then "ruby.rails_patch" if Ast.receiver(node)&.match?(RAILS)
          else zoned(node, name)
          end
        end

        # Whether gen's table answers the `try` (Gen::TryEmitter): a name
        # written out with plain arguments, or a block alone.
        def table_try?(node)
          name, *rest = node.arguments&.arguments
          return true if name.nil?

          node.block.nil? && name.is_a?(Prism::SymbolNode) &&
            rest.none? { |argument| argument.is_a?(Prism::SplatNode) || argument.is_a?(Prism::KeywordHashNode) }
        end

        def zoned(node, name)
          receiver = node.receiver
          return unless receiver.is_a?(Prism::CallNode)

          "ruby.zoned_time" if (ZONE_PARTS.include?(name) && receiver.slice == "Time.zone") ||
                               (WALL_PARTS.include?(name) && zone_time?(receiver)) ||
                               (receiver.name == :in_time_zone && not_zoned?(node, name)) ||
                               (OF_THE_ZONE.include?(name) && !Ast.keywords(node).key?("zone") && boundary?(receiver))
        end

        # `Time.zone.now`
        def zone_time?(call) = ZONE_TIMES.include?(call.name.to_s) && call.receiver&.slice == "Time.zone"

        def not_zoned?(node, name)
          ZONED_MATH.include?(name) || (ZONED_BOUNDARIES.include?(name) && Ast.positional(node).any?)
        end

        # `x.in_time_zone(zone).beginning_of_day`
        def boundary?(call)
          ZONED_BOUNDARIES.include?(call.name.to_s) && call.receiver.is_a?(Prism::CallNode) &&
            call.receiver.name == :in_time_zone
        end

        def core_subclass(node, path)
          parent = node.superclass or return
          parent = parent.receiver if parent.is_a?(Prism::CallNode) && parent.name == :new
          hit("ruby.core_subclass", path, node) if CORE_CLASSES.include?(parent&.slice)
        end

        def method_definition(node, path)
          hit("ruby.metaprogramming", path, node) if %i[method_missing respond_to_missing?].include?(node.name)
          frozen_literals(node, path)
        end

        # `s = ""` followed by `s << x` in one method.
        def frozen_literals(definition, path)
          nodes = Ast.each(definition.body).to_a
          writes = nodes.grep(Prism::LocalVariableWriteNode).group_by(&:name)
          nodes.grep(Prism::CallNode).each do |call|
            next unless call.name == :<< && call.receiver.is_a?(Prism::LocalVariableReadNode)

            values = writes.fetch(call.receiver.name, []).map(&:value)
            next unless values.any? && values.all?(Prism::StringNode)

            hit("ruby.frozen_literal", path, writes[call.receiver.name].first)
            writes.delete(call.receiver.name)
          end
        end

        # In app/models it is ModelScan's.
        def class_self(node, path)
          hit("ruby.class_self", path, node) unless path.start_with?("app/models/")
        end

        # In app/models it is ModelScan's.
        def current_attributes(node, path)
          hit("models.current", path, node) unless path.start_with?("app/models/")
        end

        def constant(node, path)
          name = node.slice.delete_prefix("::")
          return current_attributes(node, path) if name == "ActiveSupport::CurrentAttributes"
          return if name.match?(ACTIVE_SUPPORT_ELSEWHERE)

          rule = name.start_with?("ActiveSupport::") ? "ruby.active_support" : CONSTANTS[name[/\A\w+/]]
          # An error class follows the call that raises it.
          hit(rule, path, node) if rule && !name.match?(/Error\z/)
        end
      end
    end
  end
end
