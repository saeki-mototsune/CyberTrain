require "prism"

module Cybertrain
  module Check
    module Rules
      # What a line of before D266 may still take `request.format` and a
      # session value for: a Symbol, and text. The format is an object now,
      # which no Symbol on the left equals, and `session[:admin] = true` reads
      # back as true, not "true"; such a comparison is false without a word.
      # gen refuses the lines that surely mean the old answer
      # (Gen::AnswerScan). These may be right, or are out of its sight (a
      # local variable, a constant of another file), so they are warnings.
      module OldAnswers
        FORMAT = "request-format-symbol"
        SESSION = "session-value-text"
        RULES = [
          Rule.new(FORMAT, "warning", "`request.format` in a local variable or a String, used as the Symbol it was"),
          Rule.new(SESSION, "warning", "a session value compared with text, when what was stored may be no String")
        ].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # What the application stores under each name of the session, and the
        # constants it gives a list or a Hash of Symbols.
        class Stores < Prism::Visitor
          attr_reader :kinds, :symbols

          def initialize
            super
            @kinds = Hash.new { |all, name| all[name] = [] }
            @symbols = Set.new
          end

          def visit_call_node(node)
            given = node.arguments&.arguments.to_a
            if node.name == :[]= && OldAnswers.session?(node.receiver) && given.size == 2
              key = Classes.literal(given.first)
              @kinds[key] << OldAnswers.kind(given.last) if key
            end
            super
          end

          def visit_index_or_write_node(node)
            key = Classes.literal(node.arguments&.arguments.to_a.first)
            @kinds[key] << OldAnswers.kind(node.value) if key && OldAnswers.session?(node.receiver)
            super
          end

          def visit_constant_write_node(node)
            @symbols << node.name if OldAnswers.symbols?(node.value)
            super
          end
        end

        def self.session?(node)
          node.is_a?(Prism::CallNode) && node.name == :session && node.receiver.nil? && node.arguments.nil?
        end

        # What an expression surely is: :text, :other, or nil.
        def self.kind(node)
          case node
          when Prism::StringNode, Prism::InterpolatedStringNode, Prism::SymbolNode then :text
          when Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode, Prism::FalseNode then :other
          when Prism::ParenthesesNode
            body = node.body
            body.is_a?(Prism::StatementsNode) && body.body.size == 1 ? kind(body.body.first) : nil
          when Prism::CallNode
            from = node.receiver
            return :text if node.name == :[] && from.is_a?(Prism::CallNode) && from.name == :params
            return :text if %i[to_s hex strip].include?(node.name)
            return :other if %i[to_i to_f ! == != > <].include?(node.name) || node.name.end_with?("?")

            # A session's id and a request's are text.
            named = from.is_a?(Prism::CallNode) && %i[session request].include?(from.name)
            node.name == :id && from && !named ? :other : nil
          end
        end

        # `%i[json xml]`, `{ json: 1 }`, frozen or not.
        def self.symbols?(node)
          node = node.receiver if node.is_a?(Prism::CallNode) && node.name == :freeze && node.receiver
          case node
          when Prism::ArrayNode then node.elements.any? && node.elements.all?(Prism::SymbolNode)
          when Prism::HashNode
            node.elements.any? && node.elements.all? do |pair|
              pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode)
            end
          else false
          end
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
          end

          def run
            sources = @app.ruby_files.grep(%r{\Aapp/}).map { |file| @app.ruby(file) }.reject(&:refused?)
            stores = Stores.new
            sources.each { |source| source.tree.accept(stores) }
            sources.each do |source|
              next unless source.file.start_with?("app/controllers/")

              source.tree.accept(Lines.new(@app, @findings, source, stores))
            end
          end
        end

        # The lines of one file of app/controllers.
        class Lines < Prism::Visitor
          Place = Struct.new(:node)
          LISTS = %i[include? member? index find_index].freeze
          # A call that only writes the text down.
          LOGS = %i[debug info warn error fatal puts p].freeze
          WORD = /\A\w+\z/
          # What true, false and a number were read back as.
          WAS_TEXT = /\A(?:true|false|\d+)\z/

          def initialize(app, findings, source, stores)
            super()
            @app = app
            @findings = findings
            @source = source
            @stores = stores
            @method = nil
            @quiet = false
          end

          def visit_def_node(node)
            outer = @method
            @method = Place.new(node)
            super
            @method = outer
          end

          def visit_case_node(node)
            conditions = node.conditions.grep(Prism::WhenNode).flat_map(&:conditions)
            if held?(node.predicate) && conditions.any?(Prism::SymbolNode)
              shown = node.predicate.slice
              report(FORMAT, node.predicate, "#{shown} is request.format, an object now: no `when :json` matches it",
                     "write case #{shown}.to_sym")
            end
            super
          end

          def visit_interpolated_string_node(node)
            node.parts.grep(Prism::EmbeddedStatementsNode).each do |part|
              value = part.statements&.body.to_a
              next unless value.size == 1 && (format?(value.first) || held?(value.first)) && !@quiet

              shown = value.first.slice
              report(FORMAT, value.first, "\#{#{shown}} is the MIME type now, \"application/json\", not \"json\"",
                     "write \#{#{shown}.to_sym}, or \#{#{shown}.to_s} for the MIME type")
            end
            super
          end

          def visit_call_node(node)
            compared(node) if %i[== !=].include?(node.name)
            looked_up(node)
            quiet = @quiet
            @quiet = true if LOGS.include?(node.name)
            super
            @quiet = quiet
          end

          private

          def report(rule, node, message, hint)
            @findings.add(rule, @source.span(node), message, fixes: [Fix.hint(hint)])
          end

          # `request.format` itself.
          def format?(node)
            node.is_a?(Prism::CallNode) && node.name == :format && node.arguments.nil? &&
              node.receiver.is_a?(Prism::CallNode) && node.receiver.name == :request && node.receiver.arguments.nil?
          end

          # The local variable that is given it, in one line of the method.
          def held?(node)
            node.is_a?(Prism::LocalVariableReadNode) && format?(@app.params_reads.written(node.name, @method))
          end

          def compared(node)
            other = node.arguments&.arguments.to_a.first
            return if other.nil? || node.receiver.nil?

            if node.receiver.is_a?(Prism::SymbolNode) && held?(other)
              report(FORMAT, node, "no Symbol on the left equals request.format, an object now",
                     "write #{other.slice} #{node.name} #{node.receiver.slice}")
            end
            [[node.receiver, other], [other, node.receiver]].each do |read, text|
              texted(node, read, text)
              held_value(node, read, text)
            end
          end

          # `kind.to_s == "json"`.
          def texted(node, read, text)
            return unless text.is_a?(Prism::StringNode) && text.unescaped.match?(WORD) && read.is_a?(Prism::CallNode) &&
                          read.name == :to_s && held?(read.receiver)

            report(FORMAT, node, "#{read.slice} is the MIME type now, \"application/json\"",
                   "write #{read.receiver.slice} #{node.name} :#{text.unescaped}")
          end

          def looked_up(node)
            asked = node.arguments&.arguments.to_a.first
            return unless asked && (LISTS + %i[[] fetch]).include?(node.name) && (held?(asked) || format?(asked))

            list = node.receiver
            named = list.is_a?(Prism::ConstantReadNode) && @stores.symbols.include?(list.name)
            return unless named || OldAnswers.symbols?(list)

            report(FORMAT, asked, "#{asked.slice} is an object now, which no Symbol of #{named ? list.name : "the list"} equals",
                   "write #{asked.slice}.to_sym")
          end

          # `session[:admin] == "true"`, and with what the client sent.
          def held_value(node, read, text)
            key = session_key(read) or return
            kinds = @stores.kinds.fetch(key, [])
            if text.is_a?(Prism::StringNode) && text.unescaped.match?(WAS_TEXT)
              return if kinds.any? && kinds.all?(:text)

              shown = text.unescaped
              hint = "write #{read.slice} #{node.name} #{shown}, or .to_s after it where an old session still holds the text"
            elsif sent?(text) && kinds.include?(:other)
              shown = "text, as every parameter is"
              hint = "write #{read.slice}.to_s #{node.name} #{text.slice}"
            else
              return
            end
            report(SESSION, node, "#{read.slice} keeps the type it was stored with now, and #{shown_text(shown)}", hint)
          end

          def shown_text(shown)
            shown.start_with?("text") ? "this is #{shown}" : "#{shown} is not \"#{shown}\""
          end

          # The name of `session[:x]` or `session.fetch(:x)`, or of the local
          # variable that is given it.
          def session_key(node)
            node = @app.params_reads.written(node.name, @method) if node.is_a?(Prism::LocalVariableReadNode)
            return nil unless node.is_a?(Prism::CallNode) && %i[[] fetch].include?(node.name) &&
                              OldAnswers.session?(node.receiver)

            first = node.arguments&.arguments.to_a.first
            first && Classes.literal(first)
          end

          # `params[:id]`.
          def sent?(node)
            node.is_a?(Prism::CallNode) && node.name == :[] && node.receiver.is_a?(Prism::CallNode) &&
              node.receiver.name == :params && node.receiver.receiver.nil?
          end
        end
      end
    end
  end
end
