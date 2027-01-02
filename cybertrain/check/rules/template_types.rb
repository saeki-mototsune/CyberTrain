require "cybertrain/check/pending_migrations"
require "cybertrain/template/ast"
require "cybertrain/cli/port/scan/template_helpers"

module Cybertrain
  module Check
    module Rules
      # A method a template calls on a value of a known kind that the
      # interpreter has no such name for: `@post.titel`, `@post.created_at.ago`,
      # `f.text_feild`, or an `each` over a relation, which a template never
      # reads. What a value is comes from App#types, what may be called on it
      # from the interpreter's own tables.
      module TemplateTypes
        RULES = [
          Rule.new("template-unknown-method", "error", "a method in a template that its value does not have there")
        ].freeze
        RULE = "template-unknown-method"
        T = Cybertrain::Template
        Names = CLI::Port::TemplateHelpers
        # The words for the kinds, and what a template calls on the value
        # instead of a method it lacks.
        KINDS = {
          string: "a String", safe: "a SafeString", integer: "an Integer", float: "a Float", decimal: "a BigDecimal",
          symbol: "a Symbol", bool: "a truth value", time: "a Time", date: "a Date", array: "an Array", hash: "a Hash",
          errors: "a record's errors", error: "an error", params: "the params", page: "a Page", keyset_page: "a KeysetPage",
          form: "a form builder", turbo_stream: "turbo_stream", nil: "nil"
        }.freeze
        INSTEAD = {
          time: "use strftime, or l(value, format: :short)", date: "use l(value)",
          decimal: "use a number helper: number_with_precision(value, precision: 2)",
          form: "use a method it has, such as text_field, label or submit",
          turbo_stream: "use replace, update, append, prepend, before, after or remove"
        }.freeze

        def self.run(app, findings)
          sites = app.render_sites
          return sites.leave(findings, RULES) if sites.unread

          sites.keys.each { |key| Run.new(app, findings, key).run if sites.uses(key) }
        end

        # One template.
        class Run
          def initialize(app, findings, key)
            @app = app
            @findings = findings
            @key = key
            @types = app.types.templates
            @models = app.types.models
            @source = app.render_sites.template(key)
          end

          def run = walk(@source.nodes)

          private

          def walk(value)
            return value.each { |item| walk(item) } if value.is_a?(Array)
            return unless value.is_a?(T::Node)

            case value
            when T::Call then value.recv ? call(value) : render(value)
            when T::EachNode, T::ForNode then each(value)
            end
            value.instance_variables.each { |name| walk(value.instance_variable_get(name)) }
          end

          def type(node) = @types.type_of(node, @key).present

          # --- calls --------------------------------------------------------------------

          def call(node)
            subject = request_name(node.recv)
            return of_request(node, subject) if subject

            on = type(node.recv)
            return @findings.leave_unjudged if on.unknown? || on.nothing?

            name = node.name
            return if @app.types.asked?(name) || message?(node)

            answers = on.atoms.map { |atom| answers?(atom, name) }
            return if answers.all?(true)
            return @findings.leave_unjudged unless answers.all?(false)

            unknown(node, on.atoms.first, several: on.atoms.size > 1)
          end

          # "request", "response", "controller" or "request.format", when the
          # value is the framework's own.
          def request_name(node)
            name = node.name if node.is_a?(T::LVar) || (node.is_a?(T::Call) && node.args.empty?)
            if name == "format" && node.is_a?(T::Call) && node.recv
              return request_name(node.recv) == "request" ? "request.format" : nil
            end
            return nil if node.is_a?(T::Call) && node.recv
            return nil unless Names::REQUEST_METHODS.key?(name)

            name if @app.template_lookup.frameworks_own?(@key, name)
          end

          # What raises there: the names `cybertrain port` has too.
          def of_request(node, subject)
            name = node.name
            return if Names.request_answers?(subject, name) || @app.types.asked?(name)

            known = Names::REQUEST_METHODS.fetch(subject, Names::FORMAT_METHODS)
            span = @source.name_span(node.src_at, name) || @source.span(node.src_at)
            near = Check.similar(name, known)
            close = Check.nearest(name, near)
            fixes = close && span.from != span.to ? [Fix.replace("use #{close}", span, close)] : []
            add(span, "#{subject} has no method \"#{name}\" in a template", near,
                fixes + [Fix.hint("read it in the controller, and give the template the value")])
          end

          # `flash.notice`, which the interpreter reads as flash[:notice].
          def message?(node)
            from = node.recv
            %w[notice alert].include?(node.name) && (from.is_a?(T::LVar) || (from.is_a?(T::Call) && from.recv.nil?)) &&
              from.name == "flash"
          end

          # Whether the interpreter answers the name on a value of the kind;
          # nil when it is not known.
          def answers?(atom, name)
            return true if %w[nil? present? blank?].include?(name)

            case atom.kind
            when :record then record?(atom.of, name)
            when :relation then @models.opened?(atom) ? nil : false
            when :date, :decimal then false
            # `tag.article`: an element of any name.
            when :tag then true
            else Types::Framework.template_methods(atom.kind)&.include?(name)
            end
          end

          def record?(model, name)
            return true if name == "variant"

            known = @models.viewed(model)
            return true if known&.include?(name)

            known.nil? || @models.opened?(Types::Atom.new(:record, model)) ? nil : false
          end

          # several: the value may be of other kinds too, which no edit fits.
          def unknown(node, atom, several:)
            span = @source.name_span(node.src_at, node.name) || @source.span(node.src_at)
            near = Check.similar(node.name, dictionary(atom))
            near = [] if atom.kind == :relation
            close = Check.nearest(node.name, near) unless several
            fixes = atom.kind == :record ? PendingMigrations.fixes(@app, node.name) : []
            fixes << Fix.replace("use #{close}", span, close) if close && span.from != span.to
            add(span, message(node.name, atom), near,
                fixes + remedies(node, atom).reject { |fix| several && fix.edits.any? })
          end

          def add(span, message, near, fixes)
            @findings.add(RULE, span, message,
                          severity: @app.render_sites.severity(@key), did_you_mean: near, fixes: fixes)
          end

          def dictionary(atom)
            case atom.kind
            when :record then @models.viewed(atom.of).to_a.grep_v(/__/)
            else Types::Framework.template_methods(atom.kind).to_a
            end
          end

          def message(name, atom)
            case atom.kind
            when :relation then "a relation of #{atom.of} answers nothing in a template, \"#{name}\" neither"
            when :record
              if defined_there?(atom.of, name)
                "#{atom.of}'s \"#{name}\" is not for templates, which read columns, associations and public methods " \
                  "without parameters"
              else
                "#{atom.of} has no column, association or method \"#{name}\""
              end
            else "#{KINDS.fetch(atom.kind)} has no method \"#{name}\" in a template"
            end
          end

          def defined_there?(model, name) = @models.answers?(Types::Atom.new(:record, model), name) == true

          def remedies(node, atom)
            case atom.kind
            when :relation then to_array(node.recv)
            when :record
              file = "app/models/#{Inflector.underscore(atom.of)}.rb"
              [Fix.hint("define a public #{node.name} without parameters in #{file}")]
            else [Fix.hint(INSTEAD.fetch(atom.kind, "work the value out in app/helpers, or in the controller"))]
            end
          end

          # Where the value is made an Array: the one assignment of the
          # instance variable, when there is one.
          def to_array(node)
            write = write_of(node)
            if write
              edit = appended(write)
              return [edit] if edit
            end
            [Fix.hint("call to_a on it before the template gets it")]
          end

          def write_of(node)
            return nil unless node.is_a?(T::IVar)

            writes = @app.render_sites.context(@key).controllers.flat_map do |name|
              owner = @app.classes.owners[name]
              owner ? @app.types.writes_of("@#{node.name}", owner) : []
            end.uniq
            writes.first if writes.size == 1 && writes.first.value && !used_elsewhere?(node.name)
          end

          # Whether something else than this template reads the variable, which
          # may want the relation.
          def used_elsewhere?(name)
            return true if @app.types.variables.reads.key?("@#{name}")

            texts = @app.templates.select(&:valid?).map(&:text)
            texts.sum { |text| text.scan(/@#{name}(?!\w)/).size } != 1
          end

          # `.to_a` after a call, where the text shows its end.
          def appended(write)
            value = write.value
            return nil unless value.is_a?(Prism::CallNode) && value.block.nil? &&
                              (value.closing_loc || value.arguments.nil?)

            at = write.source.span(value).to
            Fix.replace("make it an Array where it is set", Span.new(write.source.file, at, at), ".to_a")
          end

          # --- loops and renders ----------------------------------------------------------

          # `x.each do |item|`, a tag of its own: Arrays and Hashes alone.
          def each(node)
            on = type(node.iter_expr)
            return @findings.leave_unjudged if on.unknown? || on.nothing?

            others = on.atoms.reject { |atom| %i[array hash errors].include?(atom.kind) }
            return if others.empty?
            return @findings.leave_unjudged if others.size < on.atoms.size || others.any? { |atom| opened?(atom) }

            atom = others.first
            what = case atom.kind
                   when :relation then "a relation of #{atom.of}"
                   when :record then "one #{atom.of}"
                   else KINDS.fetch(atom.kind, "it")
                   end
            fixes = atom.kind == :relation ? to_array(node.iter_expr) : [Fix.hint("loop over an Array or a Hash")]
            add(place(node.iter_expr), "each loops over an Array or a Hash, not #{what}", [], fixes)
          end

          def opened?(atom) = atom.model? && @models.opened?(atom)

          # `render @posts` and `collection: @posts`, of a relation.
          def render(node)
            return unless node.name == "render"

            given = node.args.first || TemplateUses.keyword(node, "collection")
            return if given.nil? || TemplateUses.literal(given)

            atom = type(given).only
            return unless atom&.kind == :relation && !opened?(atom)

            add(place(given), "render takes an Array of records, not a relation of #{atom.of}", [], to_array(given))
          end

          def place(node)
            name = node.respond_to?(:name) ? node.name : ""
            at = node.respond_to?(:src_at) ? node.src_at : -1
            return @source.span(0) if at.negative?

            (name.empty? ? nil : @source.name_span(at, name)) || @source.span(at)
          end
        end
      end
    end
  end
end
