require "cybertrain/template/ast"
require "cybertrain/template/form_parts"

module Cybertrain
  module Check
    module Rules
      # What a template names and gets nothing for: an instance variable that
      # nothing which renders it assigns, and an option its helper does not
      # read.
      module TemplateNames
        RULES = [
          Rule.new("template-unassigned-ivar", "warning", "an instance variable nothing gives the template"),
          Rule.new("template-ignored-argument", "warning", "an option that a template's helper does not read")
        ].freeze
        T = Cybertrain::Template
        # What a form reads. Any other name is an attribute of its tag.
        FORM = (T::FormParts::OWN - %w[as remote] +
                %w[method multipart authenticity_token enforce_utf8 class id data]).freeze
        FORMS = {
          "form_with" => FORM,
          "form_for" => (FORM - %w[model scope local class id] + %w[as remote]).freeze
        }.freeze
        ADDRESS = %w[host protocol port only_path].freeze

        def self.run(app, findings)
          sites = app.render_sites
          return sites.leave(findings, RULES) if sites.unread

          sites.keys.each do |key|
            next unless sites.uses(key)

            Unassigned.new(app, findings, key).run
            options(app, findings, key) unless app.template_lookup.answered?
          end
        end

        # --- options ------------------------------------------------------------------

        def self.options(app, findings, key)
          source = app.render_sites.template(key)
          app.render_sites.uses(key).calls.each do |call|
            # A local, a component's method: the name is not the helper's.
            next if !call.recv.nil? || app.render_sites.component_of(key)&.view_methods&.include?(call.name)

            address(findings, source, call)
            next rendered(findings, source, call) if call.name == "render"
            next form(findings, source, call, FORMS[call.name]) if FORMS.key?(call.name)

            taken = HelperOptions.taken_by(call.name)
            next refused(findings, source, call, taken) if taken

            known = HelperOptions.of(call.name) or next
            call.kwarg_names.each_with_index do |name, at|
              value = call.kwarg_values[at]
              next if known.include?(name) || name == "**" || value.is_a?(T::NilLit) || value.is_a?(T::FalseLit)

              unread(findings, source, call, name, call.kwarg_ats[at], known, "ignores")
            end
          end
        end

        # The helper raises for an option of another name, nil or not. Beside
        # a `**hash` or a computed key, which may hold anything, nothing is said.
        def self.refused(findings, source, call, taken, remedy = "drop it, or write the tag itself")
          return unless call.kwarg_names.all? { |name| name.is_a?(String) && name.match?(/\A[a-z_]\w*\z/) }

          call.kwarg_names.each_with_index do |name, at|
            next if taken.include?(name.downcase)

            unread(findings, source, call, name, call.kwarg_ats[at], taken, "does not take", remedy)
          end
        end

        # `form_with modle: @post` writes an attribute, as in Rails: only a
        # name that is a slip of an option is reported.
        def self.form(findings, source, call, known)
          call.kwarg_names.each_with_index do |name, at|
            value = call.kwarg_values[at]
            next if known.include?(name) || value.is_a?(T::NilLit) || value.is_a?(T::FalseLit)
            next if Check.nearest(name, known).nil?

            unread(findings, source, call, name, call.kwarg_ats[at], known, "writes", "write an attribute in html: { ... }",
                   as: " as an attribute")
          end
        end

        # `render partial: "x", post: @post`: what is no option of it is no local
        # of the partial either.
        def self.rendered(findings, source, call)
          names = call.kwarg_names
          return unless call.args.empty? && names.include?("partial") && !names.include?("component")

          refused(findings, source, call, Template::Helpers::RENDER_OPTIONS, "put it into locals: { ... }")
        end

        # `link_to "x", { action: :index, "host" => "a.example" }`: a key
        # written as text names an action, its segments and its parameters,
        # never the host, where Rails takes it for one (docs/design.md D271).
        def self.address(findings, source, call)
          return unless call.name.start_with?("link_to", "button_to")

          call.args.grep(T::HashLit).each do |hash|
            next unless hash.key_names.include?("action")

            hash.key_names.each_with_index do |name, at|
              next unless ADDRESS.include?(name) && hash.key_texts[at] == "text"

              span = source.name_span(hash.key_ats[at], name) || source.span(hash.key_ats[at])
              findings.add("template-ignored-argument", span,
                           "#{call.name} takes \"#{name}\" for a parameter of the page, ?#{name}=...",
                           fixes: [Fix.hint("write the key as a Symbol, #{name}: ...")])
            end
          end
        end

        def self.unread(findings, source, call, name, at, known, verb, remedy = "drop it, or write the tag itself", as: "")
          span = source.name_span(at, name) || source.span(at)
          near = Check.similar(name, known)
          near = [Check.nearest(name, known)].compact if near.empty?
          close = Check.nearest(name, near)
          fixes = []
          replaces = close && span.from != span.to && !call.kwarg_names.include?(close)
          fixes << Fix.replace("use #{close}:", span, close) if replaces
          fixes << Fix.hint(known.empty? ? "drop it" : remedy)
          takes = known.empty? ? "it takes none" : "it takes #{known.sort.map { |each| "#{each}:" }.join(", ")}"
          findings.add("template-ignored-argument", span, "#{call.name} #{verb} #{name}:#{as} (#{takes})",
                       did_you_mean: near, fixes: fixes)
        end

        private_class_method :options, :address, :unread, :refused, :rendered, :form

        # template-unassigned-ivar, in one template.
        class Unassigned
          def initialize(app, findings, key)
            @app = app
            @findings = findings
            @key = key
            @source = app.render_sites.template(key)
          end

          def run
            return unless @source.text.include?("@")

            read = Hash.new { |all, name| all[name] = [] }
            walk(@source.nodes, read)
            return if read.empty?

            known, who = given
            return @findings.leave_unjudged(read.size) if known.nil?

            asked = @app.render_sites.uses(@key).asked
            read.each do |name, nodes|
              next if known.include?(name) || asked.include?("@#{name}") || in_template?(name)

              unassigned(name, nodes, known, who)
            end
          end

          private

          # Whether some template assigns it, which the layout, its partials
          # and the page around them then have.
          def in_template?(name)
            sites = @app.render_sites
            sites.keys.any? { |key| sites.uses(key)&.given&.include?("@#{name}") }
          end

          def walk(value, read)
            return value.each { |item| walk(item, read) } if value.is_a?(Array)
            return unless value.is_a?(T::Node)

            read[value.name] << value if value.is_a?(T::IVar)
            value.instance_variables.each { |name| walk(value.instance_variable_get(name), read) }
          end

          # The variables it is given, as gen passes them, and by whom; nil
          # when they are not known.
          def given
            component = @app.render_sites.component_of(@key)
            return component(component) if component

            context = @app.render_sites.context(@key)
            return nil if context.nil?
            return mail if mail?
            return nil if context.detached || context.controllers.to_a.empty? || @app.classes.unread

            infos = context.controllers.map { |name| Gen::ConcernScan.controller_named(@app.controllers, name) }
            return nil if infos.include?(nil)

            names = infos.flat_map do |info|
              Gen::ControllersEmitter.visible_ivars(info, @app.controllers, @app.controller_concerns)
            end
            # A component has its own, which go on to the partials it renders.
            names += context.names.grep(/\A@/) { |name| name.delete_prefix("@") }
            [names.to_set, wearing(infos.map(&:class_name))]
          end

          # Of a layout's possible controllers those that name it; all when none
          # does, as a method may choose it.
          def wearing(names)
            return names unless @key.start_with?("layouts/")

            layout = File.basename(@key)[/\A[^.]+/]
            routed = @app.routed_controllers
            some = routed.all.select do |controller|
              next unless names.include?(controller.name)

              lines = routed.declarations(controller).select { |each| each.name == :layout }
              given = lines.map { |each| Classes.literal(each.arguments.first) }
              (given.empty? ? ["application"] : given).include?(layout)
            end
            some.empty? ? names : some.map(&:name)
          end

          def component(info)
            owner = @app.classes.owners[info.class_name] or return nil
            above = @app.classes.chain(owner).owners.flat_map do |each|
              @app.components.select { |other| other.class_name == each.name }.flat_map(&:ivars)
            end
            [(info.ivars + above + info.view_methods).to_set, [info.class_name]]
          end

          def mail? = !mailer.nil?

          def mailer
            @app.mailers.find { |info| Gen::MailerScan.view_paths(info, @app.mailers).include?(File.dirname(@key)) }
          end

          def mail
            info = mailer
            [info.mailer_ivars.to_set, [info.mailer_name]]
          end

          # Every place at once: they are one mistake.
          def unassigned(name, nodes, known, who)
            near = Check.similar(name, known.to_a)
            close = Check.nearest(name, near)
            spans = nodes.map { |node| @source.name_span(node.src_at, name) }
            fixes = [Fix.hint("assign @#{name} in #{who.first(3).join(", ")}, or drop it")]
            if close && spans.none?(&:nil?)
              fixes.unshift(Fix.new("use @#{close}", nil, spans.uniq.map { |span| Edit.new(span, close) }))
            end
            @findings.add("template-unassigned-ivar", @source.span(nodes.first.src_at, name.length + 1),
                          "nothing assigns @#{name} for this template (#{who.first(3).join(", ")}" \
                          "#{", ..." if who.size > 3}): it is always nil",
                          did_you_mean: near.map { |each| "@#{each}" }, fixes: fixes)
          end
        end
      end
    end
  end
end
