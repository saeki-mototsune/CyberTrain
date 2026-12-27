require "cybertrain/check/pending_migrations"

module Cybertrain
  module Check
    module Rules
      # What a form sends beside what the action it is sent to reads of it
      # (Forms, ParamsReads): a field no list and no code names, a level the
      # action requires and the form never sends, a field for an attribute the
      # record does not have, and, with --enable, a listed name no form sends.
      #
      # Silent where a form's routes, a field's name or the use an action
      # makes of its parameters is not followed.
      module Submissions
        RULES = [
          Rule.new("form-field-dropped", "warning", "a form's field that the action it is sent to does not read"),
          Rule.new("form-missing-scope", "warning", "a form without the level of parameters its action requires"),
          Rule.new("form-unknown-field", "warning", "a form's field for an attribute its record does not have"),
          Rule.new("params-never-sent", "warning", "a permitted parameter that no form of the application sends",
                   on: false)
        ].freeze

        # What every form or every request may send.
        IGNORED = %w[commit _method authenticity_token utf8 button locale format].freeze

        def self.run(app, findings)
          return app.render_sites.leave(findings, RULES) if app.render_sites.unread

          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @forms = app.forms.all
            @reads = app.params_reads
            @models = app.types.models
            @routed = app.routed_controllers.all.to_h { |controller| [controller.name, controller] }
          end

          def run
            @forms.each { |form| form(form) }
            never_sent if @findings.enabled?("params-never-sent")
          end

          private

          def form(form)
            answers = answers(form)
            open = answers.nil? || answers.any? { |_, reads| reads.open }
            missing = open ? false : missing_scope(form, answers)
            form.fields.each do |field|
              next if field.node.nil? || field.idle
              next if unknown?(field, form, open ? nil : answers)
              next if missing
              next @findings.leave_unjudged if open || @reads.outside.nil?

              dropped(form, field, answers)
            end
          end

          # Its routes, each with what its action reads; nil when one is not
          # known.
          def answers(form)
            return nil if form.targets.empty?

            form.targets.uniq { |spec| [spec.controller, spec.action] }.map do |spec|
              controller = @routed[spec.controller_class]
              method = controller&.action_method(spec)
              return nil if method.nil? || method.owner.name == Classes::CONTROLLER

              [spec, @reads.of(controller, spec.action)]
            end
          end

          def actions(answers) = answers.map { |spec, _| "#{spec.controller}##{spec.action}" }.uniq.join(" and ")

          def add(rule, form, at, text, message, near: [], fixes: [])
            source = @app.render_sites.template(form.key)
            span = source.name_span(at, text) || source.span(at)
            @findings.add(rule, span, message, did_you_mean: near, fixes: fixes.map { |fix| fix.call(span) }.compact)
          end

          def hint(text) = ->(_) { Fix.hint(text) }

          def replace(name) = ->(span) { span.from == span.to ? nil : Fix.replace("use #{name}", span, name) }

          # --- a field no action reads --------------------------------------------------

          def dropped(form, field, answers)
            first, *rest = field.path
            return if IGNORED.include?(first) || @reads.outside.include?(first)
            return if answers.any? { |spec, reads| reads?(spec, reads, first, rest, field) }

            level = answers.filter_map { |_, reads| reads.levels[first] }.first
            listed = rest.size == 1 && level ? level.listed : answers.flat_map { |_, reads| reads.top.to_a }
            return elsewhere(form, field, answers, first, level) if rest.size == 1 && listed.include?(field.name)

            near = Check.similar(field.name, listed)
            close = Check.nearest(field.name, near)
            place = place(level)
            fixes = close && !attribute?(field) ? [replace(close)] : []
            fixes << hint(place ? "add #{rest.size > 1 ? "it" : written(field)} to the list at #{place}" : "read it there")
            add("form-field-dropped", form, at(field), field.name,
                "this field sends #{field.written} to #{actions(answers)}, and nothing there reads it",
                near: near, fixes: fixes)
          end

          def reads?(spec, reads, first, rest, field)
            return true if spec.pattern.match?(/[:*]#{Regexp.escape(first)}(?!\w)/)
            return reads.top.include?(first) if rest.empty?

            level = reads.levels[first]
            level ? level.takes?(rest, field.list) : reads.top.include?(first)
          end

          # The action reads the name, but not from there or not as that.
          def elsewhere(form, field, answers, first, level)
            return other_kind(form, field, answers, level) if level

            add("form-field-dropped", form, at(field), field.name,
                "this field sends #{field.written} to #{actions(answers)}, which reads #{field.name} by itself",
                fixes: [hint("read it from #{first}, or give the form no scope")])
          end

          # `permit(:tag_ids)` for several boxes, `permit(tag: [])` for one.
          def other_kind(form, field, answers, level)
            words = field.list ? "as a list, and it is permitted as one value" : "as one value, and it is permitted as a list"
            add("form-field-dropped", form, at(field), field.name,
                "this field sends #{field.written} to #{actions(answers)} #{words}: it is dropped",
                fixes: [hint("write #{written(field)} in the list at #{place(level)}")])
          end

          def written(field) = field.list ? "#{field.name}: []" : ":#{field.name}"

          def attribute?(field) = field.model && known(field.model)&.include?(field.name)

          def place(level)
            site = level&.sites&.first
            site&.source && "#{site.source.file}:#{site.source.span(site.node.message_loc).from.line}"
          end

          def at(field) = field.node.args.first.src_at

          # --- a level that is not sent ---------------------------------------------------

          def missing_scope(form, answers)
            return false if form.partial || rescued?

            sent = form.fields.select { |field| field.path.size > 1 }.map { |field| field.path.first }.uniq
            spec, name, node, source = required(answers, sent)
            return false if name.nil?

            # As one value: only `expect` answers that itself.
            raises = node.name != :expect && form.fields.any? { |field| field.path == [name] }

            scope = keyword_at(form, "scope")
            line = "#{source.file}:#{source.span(node.message_loc).from.line}"
            what = sent.empty? ? "no #{name}[...]" : "#{sent.map { |each| "#{each}[...]" }.join(", ")} alone"
            fixes = [hint("give the form scope: :#{name}, or read what it sends")]
            fixes.unshift(replace(name)) if scope && sent == [form.scope]
            add("form-missing-scope", form, scope || form.node.src_at, scope ? form.scope : "form_with",
                "#{spec.controller}##{spec.action} requires #{name} (#{line}), and this form sends #{what}: " \
                "it is answered #{raises ? 500 : 400}",
                fixes: fixes)
            true
          end

          # The first level an action requires that is not among those sent. A
          # required name of which nothing is read may be one value.
          def required(answers, sent)
            answers.each do |spec, reads|
              name, place = reads.required.find do |key, _|
                level = reads.levels[key]
                level && (level.sites.any? || level.read.any?) && !sent.include?(key)
              end
              return [spec, name, *place] if name
            end
            nil
          end

          def keyword_at(form, name)
            value = TemplateUses.keyword(form.node, name)
            value.src_at if value && TemplateUses.literal(value)
          end

          # Whether some code answers the error in its own way.
          def rescued?
            return @rescued unless @rescued.nil?

            @rescued = @app.ruby_files.any? do |file|
              !file.start_with?("test/") && File.read(file, encoding: "BINARY").include?("ParameterMissing")
            end
          end

          # --- a field its record does not have ----------------------------------------------

          def known(model)
            viewed = @models.viewed(model)
            taken = @models.assignable(model)
            viewed && taken && viewed | taken
          end

          # answers: nil when they are not known.
          def unknown?(field, form, answers)
            return false unless field.builder && field.model
            return false if @app.types.asked?(field.name)

            names = known(field.model)
            return false if names.nil? || names.include?(field.name)

            record = Types::Atom.new(:record, field.model)
            return false if [field.name, "#{field.name}="].any? { |name| @models.answers?(record, name) != false }
            return false if named?(field, answers)

            near = Check.similar(field.name, names.to_a.grep_v(/__/))
            close = Check.nearest(field.name, near)
            fixes = PendingMigrations.fixes(@app, field.name).map { |fix| ->(_) { fix } }
            fixes << replace(close) if close
            fixes << hint("name an attribute it has, or declare it: attribute :#{field.name}, :string")
            empty = TemplateUses.keyword(field.node, "value") ? "" : "the field is always empty, and "
            add("form-unknown-field", form, at(field), field.name,
                "#{field.model} has no attribute \"#{field.name}\": #{empty}nothing reads it",
                near: near, fixes: fixes)
            true
          end

          # Whether the code that gets the field names it.
          def named?(field, answers)
            return @app.classes.words.include?(field.name) if answers.nil?

            answers.any? do |_, reads|
              level = reads.levels[field.path.first]
              reads.words.include?(field.name) || (level && level.takes?(field.path.drop(1), nil))
            end
          end

          # --- a listed name no form sends ------------------------------------------------------

          def never_sent
            return if @app.templates.any? { |source| source.text.match?(/<form\b/) }

            by_action = Hash.new { |all, key| all[key] = [] }
            @forms.each { |form| form.targets.each { |spec| by_action[[spec.controller_class, spec.action]] << form } }
            lists = {}.compare_by_identity
            by_action.each do |(name, action), forms|
              controller = @routed[name] or next
              @reads.of(controller, action).levels.each do |level, reads|
                reads.sites.each { |site| (lists[site.node] ||= [site, []]).last.concat(forms.map { |f| [f, level] }) }
              end
            end
            lists.each_value { |site, forms| unsent(site, forms.map(&:first).uniq) }
          end

          def unsent(site, forms)
            others = @forms.select { |form| form.targets.empty? && [nil, site.level].include?(form.scope) }
            return @findings.leave_unjudged if site.filters.nil? || others.any? || forms.any?(&:partial)

            paths = forms.flat_map(&:fields).map(&:path)
            sent = paths.select { |path| path.first == site.level }.map { |path| path[1] }
            (site.filters.keys - sent).each do |name|
              node = listed(site.node, name) or next
              @findings.add("params-never-sent", site.source.span(node),
                            "no form sends #{site.level}[#{name}], which is permitted here",
                            fixes: [Fix.hint("drop it from the list, unless another client sends it")])
            end
          end

          def listed(node, name)
            found = [node.arguments]
            while (each = found.pop)
              return each if Classes.literal(each) == name

              found.concat(each.compact_child_nodes.reverse)
            end
          end
        end
      end
    end
  end
end
