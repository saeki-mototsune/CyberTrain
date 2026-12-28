require "prism"

module Cybertrain
  module Check
    module Rules
      # What rules/answers.rb reads of the sources; a file of its own, as
      # check/old_answers.rb is.
      module Answers
        # One run over an application.
        class Run
          CONTROLLERS = %r{\Aapp/controllers/(?:.*_controller\.rb|(?:.*/)?concerns/.*\.rb)\z}

          def initialize(app, findings)
            @app = app
            @findings = findings
          end

          def run
            sources = @app.ruby_files.grep(%r{\A(?:app|lib|config)/}).map { |file| @app.ruby(file) }.reject(&:refused?)
            names = Names.new
            sources.each { |source| names.read(source) }
            own = names.of_controllers
            hosts = own_hosts(sources)
            guards = guards(own)
            sources.each do |source|
              if source.file.match?(CONTROLLERS)
                source.tree.accept(Lines.new(@findings, source, own, hosts))
                source.tree.accept(Sequences.new(@findings, source, own))
                source.tree.accept(Guards.new(@findings, source, guards))
              end
              next if names.defined?(:as_json) || !source.file.start_with?("app/")

              source.tree.accept(Columns.new(@findings, source))
            end
          end

          private

          # The calls of a method that surely answers true, by node: where all
          # that the class or concern takes methods from was read, by every
          # definition a controller may have of the name.
          def guards(own)
            classes = @app.classes
            sure = Hash.new { |all, name| all[name] = answers_true?(classes, name, own) }
            classes.calls.each_with_object({}.compare_by_identity) do |call, found|
              next unless call.own? && call.owner && call.source.file.match?(CONTROLLERS)

              name = call.name.to_s
              next if classes.chain(call.owner).method(name).nil? || !sure[name] || !classes.settled?(call.owner)

              found[call.node] = true
            end
          end

          def answers_true?(classes, name, own)
            return false if classes.object_methods.include?(name) || classes.unsure.include?(name)

            owners = classes.owners.each_value.select do |owner|
              owner.methods.key?(name) && (owner.kind == :module || classes.controller?(owner))
            end
            nodes = owners.map { |owner| owner.methods[name].node }
            nodes.any? && nodes.all? { |node| node.is_a?(Prism::DefNode) && Guards.answers?(node, own) }
          end

          # Every host named in config/: the application's own may be among
          # them, whatever sets it.
          def own_hosts(sources)
            texts = sources.select { |source| source.file.start_with?("config/") }.map(&:text)
            texts.flat_map { |text| text.downcase.scan(/[a-z0-9_-]+(?:\.[a-z0-9_-]+)+|localhost/) }.to_set
          end
        end

        # The methods the application defines, by the class or module they
        # stand in. A `render` or a `head` that a controller may have of the
        # application's own is not the framework's.
        class Names < Prism::Visitor
          def initialize
            super
            @found = Hash.new { |all, name| all[name] = Set.new }
            @used = Set.new
            @inside = [""]
            @controllers = false
          end

          def read(source)
            @controllers = source.file.start_with?("app/controllers/")
            source.tree.accept(self)
          end

          def defined?(name) = @found.each_value.any? { |names| names.include?(name) }

          # Those written in app/controllers, and in what its classes inherit
          # from or include, by its last word.
          def of_controllers
            @used.inject(Set.new(@found["app/controllers"])) { |all, name| all | @found.fetch(name, []) }
          end

          def visit_class_node(node)
            use(node.superclass) if node.superclass
            within(node.constant_path) { super }
          end

          def visit_module_node(node) = within(node.constant_path) { super }

          def visit_def_node(node)
            note(node.name)
            super
          end

          def visit_alias_method_node(node)
            note(node.new_name.unescaped) if node.new_name.is_a?(Prism::SymbolNode)
            super
          end

          def visit_call_node(node)
            given = node.arguments&.arguments.to_a
            case node.name
            when :define_method, :alias_method then note(Classes.literal(given.first)) if Classes.literal(given.first)
            when :include, :extend, :prepend then given.each { |each| use(each) }
            end
            super
          end

          private

          def within(path)
            @inside << last_word(path)
            yield
            @inside.pop
          end

          def use(node) = (@used << last_word(node) if @controllers)
          def last_word(node) = node.slice[/\w*\z/]
          def note(name) = @found[@controllers ? "app/controllers" : @inside.last] << name.to_sym
        end

        # `x.as_json(only: [])`, of anything but a Hash.
        class Columns < Prism::Visitor
          def initialize(findings, source)
            super()
            @findings = findings
            @source = source
          end

          def visit_call_node(node)
            only = %i[as_json to_json].include?(node.name) ? Answers.keywords(node)["only"] : nil
            if node.receiver && !node.receiver.is_a?(Prism::HashNode) && only.is_a?(Prism::ArrayNode) &&
               only.elements.empty?
              @findings.add(COLUMNS, @source.span(only), "#{node.name}(only: []) writes every column, not none",
                            fixes: [Fix.hint("write render json: record, only: [], methods: [...], which writes none, or " \
                                             "a Hash of what is meant")])
            end
            super
          end
        end

        # `return unless require_admin`, where require_admin ends in a
        # redirect_to: that is true, so the action goes on for whom it turned
        # away. It was nil up to 0.6.1. Only where the line leaves for a false
        # value: one that goes on for it may mean what the method answers now.
        class Guards < Prism::Visitor
          ANSWERS = %i[render redirect_to redirect_back redirect_back_or_to redirect_to_blob head send_data send_file
                       send_blob stream request_http_basic_authentication request_http_token_authentication].freeze

          # Whether every way out of the method answers true, one at least by
          # an answer it gives: one with false, nil or a value not known may
          # tell its callers something.
          def self.answers?(node, own)
            ways = ends(node.body, own) + returns(node.body, own)
            ways.include?(:answer) && (ways - %i[answer true]).empty?
          end

          def self.answer?(node, own)
            node.is_a?(Prism::CallNode) && node.receiver.nil? && ANSWERS.include?(node.name) && !own.include?(node.name)
          end

          # What the value of a piece of code may be: :answer, :true or :other.
          def self.ends(node, own)
            case node
            when Prism::IfNode then ends(node.statements, own) + ends(following(node), own)
            when Prism::UnlessNode then ends(node.statements, own) + ends(otherwise(node), own)
            when Prism::CaseNode then (node.conditions + [otherwise(node)]).flat_map { |each| ends(each, own) }
            when Prism::ElseNode, Prism::WhenNode then ends(node.statements, own)
            when Prism::ParenthesesNode then ends(node.body, own)
            when Prism::StatementsNode then ends(node.body.last, own)
            when Prism::BeginNode then ends(node.else_clause || node.statements, own) + rescued(node.rescue_clause, own)
            when Prism::TrueNode then [:true]
            # Where the method is left, returns has the value.
            when Prism::ReturnNode then []
            else [answer?(node, own) ? :answer : :other]
            end
          end

          def self.rescued(clause, own)
            clause.nil? ? [] : ends(clause.statements, own) + rescued(following(clause), own)
          end

          # The `elsif`, `else` or next `rescue`, whose name depends on Prism's
          # version.
          def self.otherwise(node) = node.respond_to?(:else_clause) ? node.else_clause : node.consequent
          def self.following(node) = node.respond_to?(:subsequent) ? node.subsequent : node.consequent

          # The same of every `return`. An answer in a block may be another
          # method's (define_method).
          def self.returns(node, own, block: false)
            return [] if node.nil? || node.is_a?(Prism::DefNode) || node.is_a?(Prism::LambdaNode)

            block ||= node.is_a?(Prism::BlockNode)
            found = node.compact_child_nodes.flat_map { |each| returns(each, own, block: block) }
            return found unless node.is_a?(Prism::ReturnNode)

            given = node.arguments&.arguments.to_a
            ways = given.size == 1 ? ends(given.first, own) : [:other]
            found + (block ? ways - [:answer] : ways)
          end

          def initialize(findings, source, calls)
            super()
            @findings = findings
            @source = source
            @calls = calls
          end

          def visit_unless_node(node)
            guard(node.predicate) if leaves?(node)
            super
          end

          def visit_if_node(node)
            turned = node.predicate
            turned = turned.body.body.first if turned.is_a?(Prism::ParenthesesNode) && turned.body
            guard(turned.receiver) if turned.is_a?(Prism::CallNode) && turned.name == :! && leaves?(node)
            super
          end

          def visit_or_node(node)
            guard(node.left) if node.right.is_a?(Prism::ReturnNode)
            super
          end

          private

          # `return`, alone in the branch.
          def leaves?(node)
            body = node.statements&.body.to_a
            body.size == 1 && body.first.is_a?(Prism::ReturnNode)
          end

          def guard(node)
            node = node.body.body.first if node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode)
            return unless @calls.key?(node) && node.block.nil?

            @findings.add(GUARD, @source.span(node.message_loc),
                          "#{node.name} answers true once it has rendered or redirected, so the action goes on",
                          fixes: [Fix.hint("write #{node.name}, then return if performed?, " \
                                           "or make it a before_action")])
          end
        end

        # The keywords of a call by name: `"**"` for a splat.
        def self.keywords(node)
          given = node.arguments&.arguments.to_a.grep(Prism::KeywordHashNode).first
          return {} if given.nil?

          given.elements.to_h do |pair|
            next ["**", pair] unless pair.is_a?(Prism::AssocNode)

            [Classes.literal(pair.key) || "**", pair.value]
          end
        end

        # `render` and `redirect_to`, a line at a time.
        class Lines < Prism::Visitor
          REFUSED = {
            "inline" => "put the template in a file under app/views and name it",
            "file" => "give File.read(path) to html:, plain: or body:, or send the file with send_file",
            "variants" => "name the template: render :show_phone",
            "callback" => "answer JSON, with a CORS header where another site reads it",
            "nothing" => "write head :ok"
          }.freeze
          SCHEME = /\A[a-z][a-z0-9+.-]*:/i
          HOST = %r{\A(?:https?:)?//([a-z0-9_.-]+)(?::\d+)?(?=[/?#]|\z)}i

          def initialize(findings, source, own, hosts)
            super()
            @findings = findings
            @source = source
            @own = own
            @hosts = hosts
          end

          def visit_call_node(node)
            if node.receiver.nil? && !@own.include?(node.name)
              case node.name
              when :render, :render_to_string then options(node)
              when :redirect_to then address(node)
              end
            end
            super
          end

          private

          def options(node)
            Answers.keywords(node).each do |name, value|
              next unless REFUSED.key?(name)

              @findings.add(OPTION, @source.span(value), "#{node.name} #{name}: raises: it is not supported",
                            fixes: [Fix.hint(REFUSED[name])])
            end
          end

          def address(node)
            given = node.arguments&.arguments.to_a
            target = given.first
            text, whole = literal(target)
            # A second argument that is no keyword may hold any option.
            return if text.nil? || text.empty? || given.grep_v(Prism::KeywordHashNode).size > 1

            allowed = Answers.keywords(node)
            allows = allowed.key?("**") || (allowed.key?("allow_other_host") &&
                                            !allowed["allow_other_host"].is_a?(Prism::FalseNode))
            return no_address(target, text) if relative?(text, whole)

            leaves(target, text, whole) unless allows
          end

          # The text of a String, and whether that is all of it.
          def literal(node)
            case node
            when Prism::StringNode then [node.unescaped, true]
            when Prism::InterpolatedStringNode
              first = node.parts.first
              first.is_a?(Prism::StringNode) ? [first.unescaped, false] : nil
            end
          end

          # Neither a path nor a URL, whatever follows the text.
          def relative?(text, whole)
            return false if text.start_with?("/", "?") || text.match?(SCHEME)

            whole || text.match?(%r{\A[^:]*[/?#]})
          end

          def no_address(target, text)
            @findings.add(REDIRECT, @source.span(target), "redirect_to raises for \"#{text}\": it is neither a path nor a URL",
                          severity: "error", fixes: [Fix.hint("start the path with /, or use the path helper")])
          end

          def leaves(target, text, whole)
            if text.match?(SCHEME) && !text.match?(%r{\Ahttps?://}i)
              return @findings.add(REDIRECT, @source.span(target),
                                   "redirect_to raises for #{text[SCHEME]} without allow_other_host: true",
                                   severity: "error", fixes: [Fix.hint("add allow_other_host: true")])
            end
            found = text.match(HOST)
            # `"https://example.co#{tld}"`: the host goes on.
            return if found.nil? || (!whole && found.end(0) == text.size)

            host = found[1].downcase
            return if @hosts.include?(host)

            @findings.add(REDIRECT, @source.span(target),
                          "redirect_to raises for #{host} unless the request came to that host",
                          fixes: [Fix.hint("add allow_other_host: true, or a path where the page is " \
                                           "this application's")])
          end
        end

        # Two answers of which the second runs whenever the first did.
        class Sequences < Prism::Visitor
          ANSWERS = %i[render redirect_to redirect_back redirect_back_or_to redirect_to_blob head send_data send_file
                       send_blob stream respond_to].freeze
          # What leaves the method, or takes the answer back.
          JUMPS = %i[raise throw exit exit! abort fail response_body= performed?].freeze
          # Calls that surely come back.
          QUIET = %i[[] []= flash session cookies params request response headers logger now notice= alert= info debug
                     warn error to_s to_i id t l].freeze
          # The blocks that run once, as the controller.
          BLOCKS = %i[respond_to before_action after_action around_action prepend_before_action append_before_action
                      rescue_from class_methods included].freeze

          def initialize(findings, source, own)
            super()
            @findings = findings
            @source = source
            @own = own
            @formats = []
          end

          def visit_statements_node(node)
            sequence(node.body)
            super
          end

          # Another block may run its code later, twice, or as another object.
          def visit_block_node(node) = nil
          def visit_lambda_node(node) = nil

          def visit_call_node(node)
            visit(node.receiver) if node.receiver
            visit(node.arguments) if node.arguments
            block = node.block
            return unless block.is_a?(Prism::BlockNode)
            return unless (node.receiver.nil? && BLOCKS.include?(node.name)) || format?(node)

            names = node.name == :respond_to ? parameters_of(block) : []
            @formats.push(*names)
            visit(block.body) if block.body
            @formats.pop(names.size)
          end

          private

          def parameters_of(block)
            given = block.parameters
            return [] unless given.is_a?(Prism::BlockParametersNode)

            given.parameters&.requireds.to_a.grep(Prism::RequiredParameterNode).map(&:name)
          end

          def format?(node) = node.receiver.is_a?(Prism::LocalVariableReadNode) && @formats.include?(node.receiver.name)

          def sequence(statements)
            first = nil
            sure = true
            statements.each do |statement|
              if first
                return twice(first, statement, sure) if answer?(statement)
                return if jumps?(statement)

                sure &&= quiet?(statement)
              else
                first, sure = answer?(statement) ? [statement, true] : branch(statement)
              end
            end
          end

          # A call that surely answers: `render x and return` is none.
          def answer?(node)
            node.is_a?(Prism::CallNode) && node.receiver.nil? && ANSWERS.include?(node.name) &&
              !@own.include?(node.name) && !jumps?(node) &&
              (node.name != :respond_to || node.block.is_a?(Prism::BlockNode))
          end

          # The answer that a branch of an `if` or a `case` ends with, and
          # whether what follows it there surely comes back.
          def branch(node)
            branches_of(node).each do |statements|
              at = statements.index { |each| answer?(each) }
              found, sure = at ? [statements[at], true] : (statements.empty? ? nil : branch(statements.last))
              next if found.nil?

              rest = at ? statements.drop(at + 1) : []
              next if rest.any? { |each| jumps?(each) || answer?(each) }

              return [found, sure && rest.all? { |each| quiet?(each) }]
            end
            [nil, true]
          end

          def branches_of(node)
            case node
            when Prism::IfNode, Prism::UnlessNode
              otherwise = following(node)
              rest = otherwise.is_a?(Prism::IfNode) ? branches_of(otherwise) : body_of(otherwise)
              [node.statements&.body.to_a] + rest
            when Prism::CaseNode then node.conditions.flat_map { |each| body_of(each) } + body_of(following(node))
            else []
            end
          end

          # The `else` or `elsif`, by the names the versions of Prism have for it.
          def following(node)
            name = %i[subsequent else_clause consequent].find { |each| node.respond_to?(each) }
            node.public_send(name)
          end

          def body_of(node) = node.nil? ? [] : [node.statements&.body.to_a]

          def jumps?(node)
            case node
            when Prism::ReturnNode, Prism::BreakNode, Prism::NextNode, Prism::RedoNode, Prism::RetryNode
              return true
            when Prism::CallNode then return true if JUMPS.include?(node.name)
            when Prism::DefNode then return false
            end
            node.compact_child_nodes.any? { |child| jumps?(child) }
          end

          def quiet?(node)
            case node
            when Prism::CallNode
              return false unless QUIET.include?(node.name) || node.name.end_with?("_path", "_url")
            when Prism::YieldNode, Prism::SuperNode, Prism::ForwardingSuperNode, Prism::WhileNode, Prism::UntilNode
              return false
            end
            node.compact_child_nodes.all? { |child| quiet?(child) }
          end

          def twice(first, second, sure)
            line = first.location.start_line
            may = sure ? "" : ", if what stands between them comes back"
            @findings.add(TWICE, @source.span(second.message_loc),
                          "#{second.name} raises#{may}: #{first.name} has answered already (line #{line})",
                          severity: sure ? nil : "warning",
                          fixes: [Fix.hint("end the action there: #{first.name} ... and return, or a return on its own line")])
          end
        end
      end
    end
  end
end
