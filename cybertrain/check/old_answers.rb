require "prism"
require "cybertrain/generator/model_naming"
require "cybertrain/generator/session_stores"

module Cybertrain
  module Check
    module Rules
      # What rules/old_answers.rb reads of the sources. A file of its own, loaded
      # with the application (check/app.rb): the rules' list loads on a Ruby
      # without prism too, whose absence the command answers in words.
      module OldAnswers
        # What the application stores under each name of the session, and the
        # constants it gives a list or a Hash of Symbols.
        class Stores < Prism::Visitor
          attr_reader :kinds, :symbols

          # @param records [Array<String>] the application's model classes
          def initialize(records)
            super()
            @kinds = Hash.new { |all, name| all[name] = [] }
            @symbols = Set.new
            # gen's own knowledge of what is a record.
            @records = Gen::SessionStores.new(records)
            @view = nil
          end

          def read(sources)
            sources.each { |source| @records.note_classes(source.text) }
            sources.each do |source|
              @view = view_of(source)
              source.tree.accept(self)
            end
            self
          end

          def visit_call_node(node)
            given = node.arguments&.arguments.to_a
            if node.name == :[]= && OldAnswers.session?(node.receiver) && given.size == 2
              key = Classes.literal(given.first)
              @kinds[key] << kind(given.last) if key
            end
            super
          end

          def visit_index_or_write_node(node)
            key = Classes.literal(node.arguments&.arguments.to_a.first)
            @kinds[key] << kind(node.value) if key && OldAnswers.session?(node.receiver)
            super
          end

          def visit_constant_write_node(node)
            @symbols << node.name if OldAnswers.symbols?(node.value)
            super
          end

          private

          # What an expression surely is: :text, :other, or nil.
          def kind(node)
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

              node.name == :id && from && record?(from) ? :other : nil
            end
          end

          # Whether the receiver of an `id` is a record of the application.
          def record?(node)
            case node
            when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode
              !@view.nil? && @records.record?(@view, node.location.start_line - 1, node.slice)
            when Prism::CallNode then @records.record_value?(node.slice)
            else false
            end
          end

          # nil for a file gen cannot read.
          def view_of(source)
            Gen::SourceView.of(source.file, source.text)
          rescue ArgumentError
            nil
          end
        end

        def self.session?(node)
          node.is_a?(Prism::CallNode) && node.name == :session && node.receiver.nil? && node.arguments.nil?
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
            cuts
            sources = @app.ruby_files.grep(%r{\Aapp/}).map { |file| @app.ruby(file) }.reject(&:refused?)
            stores = Stores.new(records).read(sources)
            sources.each do |source|
              next unless source.file.start_with?("app/controllers/")

              source.tree.accept(Lines.new(@app, @findings, source, stores))
            end
          end

          private

          def cuts
            sources = @app.ruby_files.grep(%r{\A(?:app|lib)/}).map { |file| @app.ruby(file) }.reject(&:refused?)
            # The application's own String#truncate_bytes, or another class's.
            return if sources.any? { |source| source.text.include?("def truncate_bytes") }

            sources.each do |source|
              source.tree.accept(Cuts.new(@findings, source)) if source.text.include?("truncate_bytes")
            end
          end

          # The classes of the tables; none where gen refuses the schema.
          def records
            schema = @app.schema
            return [] if schema.nil?

            Gen::ModelNaming.modelled_tables(schema).map { |table| Gen::ModelNaming.model_class_name(table.name) }
          rescue App::Unavailable
            []
          end
        end

        # The `truncate_bytes` of one file that name no omission.
        class Cuts < Prism::Visitor
          def initialize(findings, source)
            super()
            @findings = findings
            @source = source
          end

          def visit_call_node(node)
            if node.name == :truncate_bytes && node.receiver && node.arguments&.arguments&.size == 1 && node.block.nil?
              @findings.add(OMISSION, @source.span(node.message_loc),
                            "a text that is cut ends with \"…\" now, 3 of the bytes, as in Rails",
                            fixes: [Fix.hint("write omission: \"…\", or omission: \"\" for a cut without a mark")])
            end
            super
          end
        end

        # The lines of one file of app/controllers.
        class Lines < Prism::Visitor
          Place = Struct.new(:node)
          LISTS = %i[include? member? index find_index].freeze
          # A call that only writes the text down, or raises with it.
          LOGS = %i[debug info warn error fatal puts p raise].freeze
          # A header's value and a content type are MIME types.
          HEADERS = %i[header headers set_header].freeze
          TYPES = %w[content_type type].freeze
          # Text asked of a MIME type's.
          ASKING = %i[start_with? end_with? match? match =~ include?].freeze
          # A key that only has to differ from one format to another.
          CACHES = /(?:\A|::|\.)cache\z/i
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
            # The Strings in which a MIME type is right.
            @typed = Set.new.compare_by_identity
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
            typed(node.predicate, conditions)
            matched(node.predicate, conditions)
            super
          end

          def visit_interpolated_string_node(node)
            node.parts.grep(Prism::EmbeddedStatementsNode).each do |part|
              value = part.statements&.body.to_a
              next if @quiet || @typed.include?(node)
              next unless value.size == 1 && (format?(value.first) || held?(value.first))

              shown = value.first.slice
              report(FORMAT, value.first, "\#{#{shown}} is the MIME type now, \"application/json\", not \"json\"",
                     "write \#{#{shown}.to_sym}, or \#{#{shown}.to_s} for the MIME type")
            end
            super
          end

          def visit_call_node(node)
            compared(node) if %i[== !=].include?(node.name)
            looked_up(node)
            pieced(node.receiver) if ASKING.include?(node.name)
            node.arguments&.arguments.to_a.each { |given| pieced(given) } if cached?(node)
            quietly(LOGS.include?(node.name) || header?(node)) { super }
          end

          # `content_type: "#{request.format}; charset=utf-8"`.
          def visit_assoc_node(node)
            named = node.key.is_a?(Prism::SymbolNode) ? node.key.unescaped : ""
            pieced(node.value) if named == "etag"
            quietly(TYPES.include?(named)) { super }
          end

          private

          def quietly(quiet)
            before = @quiet
            @quiet ||= quiet
            yield
          ensure
            @quiet = before
          end

          # `response.headers["X-Type"] = ...`, `response.header("X-Type", ...)`
          # and `response.content_type = ...`.
          def header?(node)
            return true if HEADERS.include?(node.name) || node.name == :content_type=

            node.name == :[]= && node.receiver.is_a?(Prism::CallNode) && HEADERS.include?(node.receiver.name)
          end

          # `Rails.cache.fetch(...)`, `Cybertrain::Cache.write(...)` and
          # `response.etag = ...`.
          def cached?(node)
            node.name == :etag= || (!node.receiver.nil? && node.receiver.slice.match?(CACHES))
          end

          # Notes the String, or those of an Array, as right.
          def pieced(node)
            node.is_a?(Prism::ArrayNode) ? node.elements.each { |each| pieced(each) } : @typed << node
          end

          # Notes a String beside others of which one is a MIME type's text.
          def typed(node, others)
            @typed << node if others.any? { |other| other.is_a?(Prism::StringNode) && other.unescaped.include?("/") }
          end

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
              typed(read, [text])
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
            return unless asked && (LISTS + %i[[] fetch]).include?(node.name)

            list = node.receiver
            typed(asked, list.elements) if list.is_a?(Prism::ArrayNode)
            matched(asked, list.elements) if list.is_a?(Prism::ArrayNode) && LISTS.include?(node.name)
            return unless held?(asked) || format?(asked)

            named = list.is_a?(Prism::ConstantReadNode) && @stores.symbols.include?(list.name)
            return unless named || OldAnswers.symbols?(list)

            report(FORMAT, asked, "#{asked.slice} is an object now, which no Symbol of #{named ? list.name : "the list"} equals",
                   "write #{asked.slice}.to_sym")
          end

          # `["true", "1"].include?(session[:admin])` and `case session[:admin]`
          # over `when "true"`. Silent when something beside the texts may
          # match the value as it is now.
          def matched(read, texts)
            key = session_key(read) or return
            return unless texts.any? && texts.all?(Prism::StringNode)

            was = texts.map(&:unescaped).grep(WAS_TEXT).first
            kinds = @stores.kinds.fetch(key, [])
            return if was.nil? || (kinds.any? && kinds.all?(:text))

            report(SESSION, read, "#{read.slice} keeps the type it was stored with now, and #{shown_text(was)}",
                   "write #{read.slice}.to_s where the texts are compared")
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
