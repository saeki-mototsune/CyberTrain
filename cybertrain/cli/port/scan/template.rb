require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/views"
require "cybertrain/cli/port/scan/template_helpers"
require "cybertrain/cli/port/scan/view_files"

module Cybertrain
  module CLI
    module Port
      # The ERB files: what their tags hold that the template language
      # (docs/guide/template-language.md) does not read, and calls that its
      # helpers, form builder and values answer in another way or not at all.
      class TemplateScan < Scan
        T = TemplateHelpers

        # Prism node types outside the template grammar => rule. The types
        # that are partly inside it have a method of their own below.
        SYNTAX = {
          "views.next" => %i[next_node break_node return_node],
          "views.destructuring" => %i[multi_write_node],
          "views.implicit_parameter" => %i[numbered_parameters_node it_local_variable_read_node],
          "views.lambda" => %i[lambda_node],
          "views.symbol_to_proc" => %i[block_argument_node],
          "views.shorthand" => %i[implicit_node],
          "views.regexp" => %i[regular_expression_node interpolated_regular_expression_node],
          "views.range" => %i[range_node],
          "views.quoted_symbol" => %i[interpolated_symbol_node],
          "views.operator_assignment" => %i[local_variable_operator_write_node local_variable_or_write_node
                                            local_variable_and_write_node],
          "views.ivar_set" => %i[instance_variable_write_node instance_variable_or_write_node
                                 instance_variable_operator_write_node instance_variable_and_write_node],
          "views.syntax" => %i[while_node until_node for_node begin_node rescue_modifier_node def_node class_node
                               module_node defined_node splat_node assoc_splat_node x_string_node
                               interpolated_x_string_node rational_node imaginary_node case_match_node
                               match_predicate_node match_required_node self_node super_node forwarding_super_node
                               global_variable_read_node global_variable_write_node class_variable_read_node
                               index_operator_write_node index_or_write_node index_and_write_node
                               call_operator_write_node call_or_write_node source_file_node source_line_node
                               back_reference_read_node numbered_reference_read_node constant_write_node
                               class_variable_write_node global_variable_operator_write_node redo_node retry_node
                               alias_method_node undef_node singleton_class_node embedded_variable_node]
        }.flat_map { |rule, types| types.map { |type| [type, rule] } }.to_h.freeze

        BY_TYPE = {
          if_node: :condition, unless_node: :condition, case_node: :subject, and_node: :word_operator,
          or_node: :word_operator, local_variable_write_node: :assignment, constant_read_node: :constant,
          constant_path_node: :constant, symbol_node: :symbol, string_node: :string, interpolated_string_node: :string,
          array_node: :array, hash_node: :trailing_comma, integer_node: :number, float_node: :number,
          block_node: :block, call_node: :call
        }.freeze

        OPERATORS = %w[== != < > <= >= + - * / % ! -@ []].freeze
        # A backslash in "..." followed by a letter or digit the template
        # language gives no meaning to.
        ESCAPE = /(?<!\\)(?:\\\\)*\\[abcfuvxCM1-7]/
        LOCALS_WITH_DEFAULT = /\A\s*<%#-?\s*locals:\s*\(.*?(?:\w+:\s*[^\s,)]|\*)/

        attr_reader :bare, :readers

        def initialize(source, names)
          super(source)
          @names = names
          @bare = 0
          @readers = 0
        end

        private

        def scan
          @files = @source.files("app/views/**/*.erb", "app/components/**/*.erb")
          @locals = passed_locals
          @file_partials = file_partials
          @multipart_helper = @source.files("app/helpers/**/*.rb").any? { |p| @source.text(p).include?("multipart") }
          @mail = mail_views
          @files.each { |path| @source.guard(path) { template(path) } }
        end

        def template(path)
          @path = path
          text = @source.text(path)
          hit("views.strict_locals_default", path, 1, text.lines.first.strip) if text.match?(LOCALS_WITH_DEFAULT)
          tags(text)
          tree = @source.erb(path)
          return if tree.nil?

          prepare(tree)
          Ast.each(tree) { |node| visit(node) }
        end

        # Each tag is read alone for what the joined tree no longer shows:
        # where a tag ends.
        def tags(text)
          Erb.each_tag(text) do |kind, code, line|
            next if ["#", "%"].include?(kind)

            tag_code(code, line)
            split = code.lines.index { |part| part.end_with?("\\\n") }
            hit("views.punctuation", @path, line + split + 1, code.lines[split].strip) if split
          end
        end

        def tag_code(code, line)
          parsed = Prism.parse(code)
          whole = Source.whole?(parsed)
          parsed = Prism.parse("#{code}\nend") unless whole
          read = Source.whole?(parsed)
          body = read ? parsed.value.statements.body : []
          comment = parsed.comments.first
          if comment && !(read && body.empty?)
            hit("views.trailing_comment", @path, line + comment.location.start_line, comment.location.slice.strip)
          end
          extra = body[1] || (whole_block(body[0]) if whole)
          hit("views.statements", @path, line + extra.location.start_line, Ast.snippet(extra)) if extra
        end

        # A `do ... end` that begins and ends in the tag.
        def whole_block(node) = Ast.calls(node).find { |call| Ast.block?(call) && call.block.opening == "do" }

        # Marks, before the walk, the nodes whose place in the tree decides
        # what is said of them.
        def prepare(tree)
          @skip = {}.compare_by_identity      # said already with a node around it
          @statement = {}.compare_by_identity # stands alone in a tag
          @inner = {}.compare_by_identity     # an argument of another call
          @builders = {}                      # form builder => whether its form has a record
          Ast.each(tree) { |node| place(node) }
        end

        def place(node)
          case node
          when Prism::StatementsNode
            node.body.each { |child| @statement[child] = true } unless @skip.key?(node)
          when Prism::ParenthesesNode then @skip[node.body] = true
          when Prism::ImplicitNode then @skip[node.value] = true # `title:`
          when Prism::BlockNode then brace_body(node) if node.opening == "{" && node.body
          when Prism::CallNode
            return if buffer?(node)

            node.arguments&.arguments&.each { |arg| inside(arg) }
            builder(node)
          end
        end

        # `{ |x| ... }` within one tag; one that holds markup spans several.
        def brace_body(block)
          @skip[block.body] = true
          return unless block.body.is_a?(Prism::StatementsNode) && block.body.body.size > 1 && !markup?(block)

          found("views.statements", block)
          block.body.body.each { |statement| @skip[statement] = true }
        end

        def markup?(block) = Ast.calls(block).any? { |call| buffer?(call) }

        # A block's body and `#{ }` are read on their own.
        def apart?(node) = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::EmbeddedStatementsNode)

        # The calls inside an argument.
        def inside(node)
          @inner[node] = true if node.is_a?(Prism::CallNode)
          node.compact_child_nodes.each { |child| inside(child) unless apart?(child) }
        end

        # `form_with(...) do |form|`: `form` is a builder. So is the one
        # parameter of a call named like it (`f.fields_for`, an application's
        # `profile_form_with`).
        def builder(call)
          return unless call.name.match?(/(\A|_)form(_|\z)|fields_for/)

          name = block_names(call).first
          return if name.nil?

          keywords = Ast.keywords(call)
          @builders[name] = !(call.name == :form_with && call.receiver.nil? && !keywords.key?("model"))
        end

        def block_names(call)
          return [] unless Ast.block?(call)

          parameters = call.block.parameters
          return [] unless parameters.is_a?(Prism::BlockParametersNode) && parameters.parameters

          parameters.parameters.requireds.grep(Prism::RequiredParameterNode).map { |node| node.name.to_s }
        end

        def buffer?(call) = call.name == :append= && Ast.receiver(call) == Erb::BUFFER

        # The snippet ends where the joined tree leaves the tag.
        def found(id, node)
          hit(id, @path, node, Ast.snippet(node).sub(/\s*;\s*(@erb.*)?\z/, ""))
        end

        def visit(node)
          rule = SYNTAX[node.type]
          if rule
            found(rule, node) unless @skip.key?(node)
          elsif (reader = BY_TYPE[node.type])
            send(reader, node)
          end
        end

        # --- syntax ------------------------------------------------------------

        # An `if` without `end` is a modifier, one without the word a ternary.
        def condition(node)
          word = node.is_a?(Prism::IfNode) ? node.if_keyword_loc&.slice : "unless"
          return if word.nil? || word == "elsif"

          if node.end_keyword_loc.nil?
            found("views.modifier", node)
          elsif !@statement.key?(node)
            found("views.syntax", node)
          end
        end

        def subject(node)
          found("views.case_without_subject", node) if node.predicate.nil?
        end

        def word_operator(node)
          found("views.word_operator", node) if %w[and or].include?(node.operator_loc.slice)
        end

        def assignment(node)
          found("views.nested_assignment", node) unless @statement.key?(node) || @skip.key?(node)
        end

        def constant(node)
          found("views.constant", node) unless @skip.key?(node)
          # `A::B` is one finding, not one for each part.
          node.compact_child_nodes.each { |part| @skip[part] = true }
        end

        def symbol(node)
          return if node.opening_loc.nil? || node.opening_loc.slice == ":" && Ast.literal(node).match?(/\A[a-z_]/i)

          # `"data-id": 1` opens with the quote alone.
          found("views.quoted_symbol", node) if node.opening_loc.slice.start_with?(":")
        end

        def string(node)
          opening = node.opening_loc&.slice
          if opening&.start_with?("%", "<<")
            found("views.percent_literal", node)
          elsif node.is_a?(Prism::InterpolatedStringNode)
            found("views.syntax", node) if opening.nil? # "a" "b"
          elsif opening != "'" && node.content_loc.slice.match?(ESCAPE)
            found("views.string_escape", node)
          end
        end

        def array(node)
          if node.opening_loc&.slice&.start_with?("%")
            found("views.percent_literal", node)
          elsif node.elements.any?(Prism::KeywordHashNode)
            found("views.syntax", node)
          else
            trailing_comma(node)
          end
        end

        # `[a, b,]`, `{ a: 1, }`, `f(1,)`
        def trailing_comma(node)
          closing = node.closing_loc
          return if closing.nil?

          upto = node.slice.byteslice(0, closing.end_offset - node.location.start_offset)
          found("views.punctuation", node) if upto.match?(/,\s*[\])}]\z/)
        end

        def number(node)
          found("views.syntax", node) unless node.slice.match?(/\A-?\d[\d_]*(\.\d[\d_]*)?\z/)
        end

        def block(node)
          parameters = node.parameters
          return unless parameters.is_a?(Prism::BlockParametersNode) && (list = parameters.parameters)

          if list.requireds.any?(Prism::MultiTargetNode)
            found("views.destructuring", node)
          elsif list.requireds.size > 2 || list.optionals.any? || list.rest || list.keywords.any? || list.block
            found("views.block_parameters", node)
          end
        end

        # --- calls ---------------------------------------------------------------

        def call(node)
          return if buffer?(node)

          name = node.name.to_s
          return operator(node, name) unless name.match?(/\A[a-z_]\w*[?!]?\z/i)

          call_syntax(node, name)
          return if @skip.key?(node)

          node.receiver ? method(node, name) : helper(node, name)
        end

        def operator(node, name)
          if name == "!" && node.message == "not"
            found("views.word_operator", node)
          elsif !OPERATORS.include?(name) || (name == "[]" && node.arguments&.arguments&.size != 1)
            found("views.syntax", node)
          elsif %w[% *].include?(name) && string?(node.receiver)
            found("views.format_operator", node)
          end
        end

        def string?(node) = node.is_a?(Prism::StringNode) || node.is_a?(Prism::InterpolatedStringNode)

        def call_syntax(node, name)
          trailing_comma(node)
          block_syntax(node, name) if Ast.block?(node)
          return if node.arguments.nil? || node.opening_loc

          first = node.arguments.arguments.first
          return unless @inner.key?(node) || first.slice.match?(/\A(?:[(\[{!]|-\D)/)
          return if name.match?(/\Acache(_if|_unless)?\z/) && first.is_a?(Prism::ArrayNode) && !@inner.key?(node)

          found("views.command_argument", node)
        end

        def block_syntax(node, name)
          loop = name.match?(/\Aeach(_with_index|_slice)?\z/) && node.receiver
          if node.block.opening == "{"
            found("views.brace_block", node) if node.receiver.nil? || loop || markup?(node.block)
          elsif loop && node.block.parameters.nil?
            found("views.block_parameters", node)
          end
        end

        # --- a call without a receiver ----------------------------------------

        def helper(node, name)
          mailer = @mail.key?(@path) && @names.of_mailers.key?(name) && !local?(name)
          return found("views.mailer_method", node) if mailer

          # A form of the application's own needs `multipart:` as well.
          return (multipart(node) unless @multipart_helper) if @names.helpers.key?(name)
          return found("views.mail_url", node) if @mail.key?(@path) && request_bound?(node, name)

          if node.variable_call? && (local?(name) || !(T::BUILT_IN.key?(name) || bare_rails_name?(name)))
            return if name.match?(/_(path|url)\z/)
            return found("views.implicit_parameter", node) if name == "it" && !local?("it")

            @bare += 1
          elsif T::BUILT_IN.key?(name) then built_in(node, name)
          elsif T::MISSING.key?(name) then found(T::MISSING[name], node)
          elsif T::FLASH.include?(name) then nil
          elsif T::KERNEL.include?(name) then found("views.syntax", node)
          elsif name.match?(/_(path|url)\z/) || @path.start_with?("app/components/") then nil
          else found("views.unknown_helper", node)
          end
        end

        def request_bound?(node, name)
          return false if T::MISSING.key?(name) || (node.variable_call? && local?(name))

          T::REQUEST_BOUND.include?(name)
        end

        # Rails' names that are called without arguments; any other bare name
        # is taken for a partial's local.
        def bare_rails_name?(name)
          rule = T::MISSING[name]
          name == "csrf_meta_tag" || T::FLASH.include?(name) ||
            %w[views.request_objects views.local_assigns views.turbo_tag views.action_cable_meta].include?(rule)
        end

        # Whether this file is a partial that is given `name`.
        def local?(name)
          base = File.basename(@path)
          base.start_with?("_") && (@locals.key?(name) || base.delete_prefix("_").split(".").first == name)
        end

        def built_in(node, name)
          return render(node) if name == "render"
          return if name == "tag" && node.arguments && found("views.tag_call", node)
          return if name == "content_for" && content_for_read(node)
          return if url_options(node, name)
          return found("views.stylesheet", node) if name == "stylesheet_link_tag" && app_stylesheet?(node)
          return found("views.link_block", node) if %w[link_to button_to].include?(name) && Ast.block?(node)

          if Ast.block?(node) && !T::TAKES_BLOCK.include?(name)
            found("views.dropped_block", node)
          else
            arguments(node, name)
          end
          multipart(node) if name == "form_with"
          keyword_values(node, name)
        end

        # `:app` is Propshaft's name for every stylesheet.
        def app_stylesheet?(node)
          first = Ast.positional(node).first
          first.is_a?(Prism::SymbolNode) && first.unescaped == "app"
        end

        def hash_keys(node)
          node.is_a?(Prism::HashNode) ? node.elements.grep(Prism::AssocNode).map { |pair| Ast.key(pair.key) } : []
        end

        def content_for_read(node)
          return false if Ast.block?(node) || node.block || Ast.positional(node).size > 1

          found("views.content_for_read", node)
        end

        # A URL written as `action: "x"` without braces, or `:back`.
        def url_options(node, name)
          return false unless name.match?(/\A(link_to|button_to|url_for|current_page\?)/)

          target = Ast.positional(node).last
          back = target.is_a?(Prism::SymbolNode) && target.unescaped == "back"
          bare = name != "url_for" && (Ast.keywords(node).keys & %w[controller action]).any?
          return false unless back || bare

          found("views.url_options", node)
        end

        # Too many or too few arguments, and keywords the helper does not know.
        def arguments(node, name)
          least, most, known = T::BUILT_IN[name]
          positional = Ast.positional(node)
          return if positional.any?(Prism::SplatNode)

          unknown = known ? Ast.keywords(node).keys - known : []
          unknown.delete("**") # a splat's names are not known
          unknown.delete("only_path") if name == "rails_blob_path" # what it does anyway
          if name.start_with?("link_to") && unknown.delete("method")
            found("views.link_method", node)
          elsif name == "turbo_stream_from" && other_channel?(Ast.keywords(node)["channel"])
            found("views.stream_channel", node)
          elsif positional.size < least || (!T::IGNORES.include?(name) && (positional.size > most || unknown.any?))
            found(raising_rule(name), node)
          elsif positional.size > most || unknown.any?
            found(T::ARGUMENT_RULES.fetch(name, "views.dropped_options"), node)
          end
        end

        # Turbo's own channel is what every stream has here.
        def other_channel?(node)
          return false if node.nil? || node.slice.delete_prefix("::") == "Turbo::StreamsChannel"

          !(node.is_a?(Prism::StringNode) && node.unescaped == "Turbo::StreamsChannel")
        end

        # A silent rule does not fit a call that raises.
        def raising_rule(name)
          rule = T::ARGUMENT_RULES.fetch(name, "views.helper_options")
          Rules[rule].silent? ? "views.helper_options" : rule
        end

        def keyword_values(node, name)
          keywords = Ast.keywords(node)
          found("views.translate_scope", node) if %w[t translate].include?(name) && keywords.key?("scope")
          data_array(node, keywords["data"]) if name == "content_tag"
        end

        def data_array(node, data)
          return unless data.is_a?(Prism::HashNode)

          values = data.elements.grep(Prism::AssocNode).map(&:value)
          found("views.data_array", node) if values.any? { |v| v.is_a?(Prism::ArrayNode) || v.is_a?(Prism::HashNode) }
        end

        def render(node)
          first = Ast.positional(node).first
          keywords = Ast.keywords(node)
          return component_render(node, first) if component?(first)
          return if keywords.key?("component")

          if first.nil? && keywords.key?("layout") && !keywords.key?("partial")
            found("views.render_layout", node)
          elsif Ast.block?(node) || (first.nil? && keywords.key?("layout"))
            found("views.render_block", node)
          elsif first.nil? && !keywords.key?("partial") && !keywords.key?("**")
            found("views.render_other", node)
          elsif first.nil? && (keywords.keys & %w[cached formats variants handlers object]).any?
            found("views.render_options", node)
          end
        end

        # `CardComponent.new(...)`, also `.with_collection(...)`.
        def component?(node)
          node.is_a?(Prism::CallNode) && %i[new with_collection].include?(node.name) &&
            constant?(node.receiver)
        end

        def component_render(node, component)
          @skip[component] = true
          @skip[component.receiver] = true
          found("views.component_render", node)
        end

        # --- a call on a value ---------------------------------------------------

        def method(node, name)
          receiver = node.receiver
          subject = simple_name(receiver)
          if builder?(receiver, subject) then form_field(node, name, subject)
          elsif subject == "tag" then tag_element(node, name)
          elsif subject == "turbo_stream" then stream_action(node, name)
          elsif subject == "params" then found("views.params_method", node) unless T::PARAMS.include?(name)
          elsif subject == "request" && !local?(subject) then nil # said of `request` itself
          elsif subject == "flash" && !local?(subject) && T::FLASH.include?(name) then nil
          elsif receiver.is_a?(Prism::CallNode) && receiver.receiver && receiver.name == :errors then errors(node, name)
          else value(node, name)
          end
        end

        # The name of a local, or of a call without a receiver and arguments.
        def simple_name(node)
          case node
          when Prism::LocalVariableReadNode then node.name.to_s
          when Prism::CallNode then node.name.to_s if node.arguments.nil? && node.receiver.nil?
          end
        end

        # A builder made in this file, or a partial's local named like one.
        def builder?(node, name)
          return false if name.nil?
          return true if node.is_a?(Prism::LocalVariableReadNode) && @builders.key?(name)

          node.is_a?(Prism::CallNode) && (name == "f" || name == "form" || name.end_with?("_form")) &&
            !@names.helpers.key?(name)
        end

        def errors(node, name)
          if name == "each" && pair?(node.block) then found("views.errors_each", node)
          elsif !T::ERRORS.include?(name) then found("views.errors_method", node)
          else @readers += 1
          end
        end

        # A block of two parameters.
        def pair?(block)
          names = block.parameters if block.is_a?(Prism::BlockNode)
          names.is_a?(Prism::BlockParametersNode) && names.parameters&.requireds.to_a.size == 2
        end

        def tag_element(node, name)
          return found("views.tag_attributes", node) if name == "attributes"
          return found("views.helper_options", node) if Ast.positional(node).size > 1

          data_array(node, Ast.keywords(node)["data"])
        end

        def stream_action(node, name)
          return found("views.stream_action", node) unless T::STREAM_ACTIONS.include?(name)

          return unless T::STREAM_CONTENTS.include?(name)

          known = Ast.positional(node).size <= 2 && (Ast.keywords(node).keys - T::STREAM_KEYWORDS - ["**"]).empty?
          found("views.stream_arguments", node) unless known
        end

        def value(node, name)
          return found("views.attachment", node) if T::ATTACHABLE.include?(name)
          return if constant?(node.receiver) # reported itself, with what is called on it

          rule = value_rule(node, name)
          if rule
            found(rule, node)
            skip_chain(node.receiver) if %w[views.relation views.core_method].include?(rule)
          elsif !constant?(root(node))
            @readers += 1
            found("views.unknown_reader", node) unless known_reader?(name)
          end
        end

        def known_reader?(name)
          # Of each of `errors`.
          return true if %w[full_message message attribute type options variant].include?(name)

          [T::VALUES, T::RECORDS].any? { |names| names.include?(name) } || @names.readers.key?(name) || !@names.columns?
        end

        def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

        def root(node)
          node = node.receiver while node.is_a?(Prism::CallNode) && node.receiver
          node
        end

        def value_rule(node, name)
          arguments = node.arguments
          known = T::VALUES.include?(name)
          return "views.first_n" if %w[first last].include?(name) && arguments
          return "views.relation" if query?(node, name)
          return "views.representation" if %w[representation preview previewable? representable?].include?(name)
          return ("views.variant" if Ast.positional(node).any?) if name == "variant"

          unless @names.readers.key?(name)
            return "views.core_method" if T::CORE.include?(name)
            return "views.core_method" if name.start_with?("each") && node.block.nil? && arguments.nil?
          end
          return if known && (arguments.nil? || T::WITH_ARGUMENTS.include?(name))

          "views.method_arguments" if arguments || (!known && @names.with_parameters.key?(name))
        end

        # A name the application may have given to something else, unless it is
        # called as only a query is.
        def query?(node, name)
          return false if T::VALUES.include?(name)

          own = node.arguments ? @names.own : @names.readers
          @names.scopes.key?(name) || (T::QUERIES.include?(name) && !own.key?(name))
        end

        # The calls just before this one belong to the same change.
        def skip_chain(node)
          while node.is_a?(Prism::CallNode) && node.receiver
            name = node.name.to_s
            break unless query?(node, name) || (T::CORE.include?(name) && !@names.readers.key?(name))

            @skip[node] = true
            node = node.receiver
          end
        end

        # --- the form builder ------------------------------------------------------

        def form_field(node, name, builder)
          return found(T::FORM_MISSING.fetch(name, "views.form_method"), node) unless T::FORM.key?(name)
          return rich_text(node) if name.start_with?("rich_text")

          block = Ast.block?(node) && name != "fields_for"
          return found("views.form_block", node) if block

          extra = Ast.positional(node).size - T::FORM[name]
          keywords = Ast.keywords(node)
          if extra.positive?
            found(positional_rule(name, extra), node)
          elsif (T::FORM_WRITES[name] & keywords.keys).any? { |key| written_twice?(key, keywords[key], builder) }
            found("views.form_attribute", node)
          end
        end

        def positional_rule(name, extra)
          return "views.select_options" if T::FORM_STRICT.include?(name)

          name == "check_box" && extra > 1 ? "views.check_box_values" : "views.form_positional"
        end

        # `value:` and `checked:` meet one of the record's only when the form
        # has a record; `id: nil` writes nothing.
        def written_twice?(key, value, builder)
          return false if value.is_a?(Prism::NilNode)

          !T::FROM_RECORD.include?(key) || @builders.fetch(builder, true)
        end

        def rich_text(node)
          if Ast.block?(node) then found("views.rich_text_editor", node)
          elsif (Ast.keywords(node).keys - %w[class **]).any? then found("views.rich_text_options", node)
          end
        end

        # --- file fields --------------------------------------------------------

        # A form whose block has a file field, itself or in a partial it hands
        # its builder to.
        def multipart(node)
          builder = block_names(node).first
          return if builder.nil? || !@builders.key?(builder) || Ast.keywords(node).key?("multipart")

          calls = Ast.calls(node.block)
          file = calls.any? { |call| file_field?(call) && simple_name(call.receiver) == builder }
          found("views.multipart", node) if file || calls.any? { |call| renders_file_partial?(call, builder) }
        end

        # Rails' direct uploads send the file on their own.
        def file_field?(call)
          call.name == :file_field && call.receiver && !Ast.keywords(call).key?("direct_upload")
        end

        def renders_file_partial?(call, builder)
          return false unless call.name == :render && call.receiver.nil?

          name = partial_name(call, @path)
          !name.nil? && @file_partials.key?(name) && Ast.each(call).any? { |node| simple_name(node) == builder }
        end

        # The partial a `render` names, from the directory of +path+.
        def partial_name(call, path)
          name = Ast.literal(Ast.positional(call).first || Ast.keywords(call)["partial"])
          return name if name.nil? || name.include?("/")

          "#{File.dirname(path).delete_prefix("app/views/")}/#{name}"
        end

        # The views of the mailers, their layouts, and the partials those draw.
        def mail_views
          mailers = @source.files("app/mailers/**/*.rb").map { |path| path[%r{\Aapp/mailers/(.*)\.rb\z}, 1] }
          partials = @files.group_by { |path| ViewFileScan.partial(path) }
          list = @files.select { |path| mail_view?(path, mailers) }
          list.each do |path|
            Ast.calls(@source.erb(path)).each do |call|
              next unless call.name == :render && call.receiver.nil?

              list.concat(partials.fetch(partial_name(call, path), []) - list)
            end
          end
          list.to_h { |path| [path, true] }
        end

        def mail_view?(path, mailers)
          directory = File.dirname(path)
          return @names.mail_layouts.include?(File.basename(path).split(".").first) if directory == "app/views/layouts"

          mailers.any? { |name| directory.end_with?("/#{name}") }
        end

        # Partials with a file field on a builder they are given.
        def file_partials
          @files.grep(%r{/_[^/]+\z}).each_with_object({}) do |path, found|
            tree = @source.erb(path)
            next if tree.nil? || Ast.calls(tree).none? { |c| file_field?(c) && c.receiver.is_a?(Prism::CallNode) }

            found[ViewFileScan.partial(path)] = true
          end
        end

        # Every name some `render` passes as a local.
        def passed_locals
          @files.filter_map { |path| @source.erb(path) }.each_with_object({}) do |tree, found|
            Ast.calls(tree).each do |call|
              next unless call.name == :render

              keywords = Ast.keywords(call)
              keywords.each_key { |key| found[key] = true }
              hash_keys(keywords["locals"]).each { |key| found[key] = true }
              as = Ast.literal(keywords["as"])
              found[as] = true if as
            end
          end
        end
      end
    end
  end
end
