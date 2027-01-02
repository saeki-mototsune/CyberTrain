require "set"
require "cybertrain/check/classes"
require "cybertrain/check/template_uses"

module Cybertrain
  module Check
    # Every place that renders a template, in templates and in Ruby (tests
    # aside), and from them what each template is rendered with: which
    # controllers, which directory its partials are looked up in, which names
    # it has.
    #
    # Instance variables go from a page to its partials and to its layout;
    # a partial has no local but those it is given (Template::Helpers#partial_env),
    # a layout those the page was given. Every set here may hold too much,
    # never too little, unless unread or Context#names_read says so: a rule
    # that finds a name in none of them, or a file in no directory of them,
    # knows that it is missing.
    class RenderSites
      T = Cybertrain::Template

      # One render.
      #
      # way: :partial, :template (a controller's `render :x`), :layout or
      # :component. name: the literal name, nil for a computed one; prefix:
      # the literal text a computed one starts with. locals: name => value
      # node; locals_read: whether those are all. as: the local each item of
      # a collection has, nil without a collection. records: it may render
      # records (`render @comments`).
      #
      # source, target, node: where the name stands, its node and the call's
      # (the template's nodes or Prism's). from: the calling template's key;
      # nil in Ruby, where controllers are those whose code calls it and
      # detached says that it renders with no request (Views.render_partial,
      # a broadcast). format: of the `format.x` block it stands in, :html
      # outside one, nil when unknown; of a controller's partial :any when
      # unknown or outside one (Rendering.named_format looks for the
      # request's), and nil where only HTML is looked for. judged: whether the
      # framework itself takes the name.
      #
      # sure: whether something surely runs it, for a controller's code a
      # routed action (ActionRuns); running: those of controllers with one,
      # nil when that is not known.
      Site = Struct.new(:way, :name, :prefix, :locals, :locals_read, :as, :records, :source, :target, :node, :from,
                        :controllers, :detached, :format, :judged, :sure, :running, keyword_init: true) do
        def ruby? = from.nil?

        # The controllers a fault is judged for.
        def judged_for = running || controllers
      end

      # What a template is rendered with, over every site that reaches it.
      #
      # dirs: the pairs [directory, format] a partial's bare name is looked
      # up in, the format "text" in a mail's text part. controllers: the
      # names of those whose requests render it; detached: whether it is also
      # rendered without one. names: what it may have as locals, and the
      # instance variables with their `@`; names_read: whether those are all.
      # certain: some chain of literal names leads to it.
      Context = Struct.new(:dirs, :controllers, :detached, :names, :names_read, :certain)

      BROADCAST = /\Abroadcast_(?:replace|update|append|prepend|before|after)_to\z/
      STREAM_ACTIONS = %i[replace update append prepend before after
                          replace_all update_all append_all prepend_all before_all after_all].freeze
      # The methods of the framework's classes that, defined by a class of the
      # application's on top of them, change what renders what: a mailer's
      # `mail`, and no action of that name.
      OVERRIDES = {
        controller: %w[render render_template default_render view_assigns view_env controller_path controller_layout
                       partial_body render_partial respond_to process helper_method? call_helper_method turbo_stream],
        component: %w[render view_assigns render_with component_template view_method? call_view_method
                      view_method_with_args? call_view_method_with],
        mailer: %w[render view_assigns mail]
      }.freeze
      # Calls that render below what is read here.
      INNER = %i[partial_html render_partial_scope render_helper render_component_helper render_detached
                 render_mailer_view configured_engine render_with_layout render_records render_item render_items
                 render_collection partial_body page_body render_template default_render helper_call app_helper_call
                 call_helper_method helpers_builder= component_builder= views_root= view_assigns view_env].freeze
      PAGE_NAMES = %w[flash params].freeze

      # @return [Array<Site>]
      attr_reader :sites
      # Why no set here is complete, nil when they are. One file that does not
      # parse is enough: what it renders, and with what, is not known.
      attr_reader :unread
      # The layouts named by a `layout` line, `render layout:`, a mailer or
      # the framework, as "admin"; nil when one is computed.
      # @return [Set<String>, nil]
      attr_reader :layout_names

      # @param app [App]
      def initialize(app)
        @app = app
        @classes = app.classes
        @routed = app.routed_controllers
        @runs = app.action_runs
        @templates = app.templates.to_h { |source| [source.key, source] }
        valid = @templates.select { |_, source| source.valid? }
        @uses = valid.transform_values { |source| TemplateUses.new(source.nodes) }
        @components = app.components.to_h { |info| [info.component_name, info] }
        @contexts = {}
        @sites = []
        @broken = broken_file
        @changed = changes
        @unread = @broken || @changed
        read_ruby
        @uses.each { |key, uses| read_template(key, uses) }
        @layout_names = named_layouts
        spread
      end

      # A template's Context, nil when nothing renders it.
      def context(key) = @contexts[key]

      # The severity of a fault in a template that is otherwise an error: nil,
      # and "warning" where no chain of literal names leads to it, or the
      # application changes how one would.
      def severity(key) = context(key)&.certain && !@changed ? nil : "warning"

      # Leaves alone what these rules would judge by the sets here, which are
      # not complete, and says so.
      # @param rules [Array<Rules::Rule>]
      def leave(findings, rules)
        findings.leave_unjudged(@sites.size)
        findings.incomplete(rules.map(&:id), @unread, lasting: @broken.nil?)
      end

      # A valid template's TemplateUses, nil for one that does not parse.
      def uses(key) = @uses[key]

      def template?(key) = @templates.key?(key)

      # @return [TemplateSource]
      def template(key) = @templates[key]

      # The keys of all, sorted.
      def keys = @templates.keys

      # Those of one directory.
      def keys_in(dir)
        @by_dir ||= keys.group_by { |key| File.dirname(key) }
        @by_dir.fetch(dir, [])
      end

      # The component whose template key is, nil for another.
      # @return [Gen::ComponentInfo]
      def component_of(key) = @components.each_value.find { |info| info.template == key }

      # The files a partial's name may mean, one per pair of dirs.
      # @return [Array<String>]
      def self.partial_keys(name, dirs)
        dirs.map do |dir, format|
          path = partial_path(dir, name)
          path.end_with?(".erb") ? path : "#{path}#{format == "text" ? ".text.erb" : ".html.erb"}"
        end.uniq
      end

      # The partials of another format than HTML that are there and that the
      # site's name may mean.
      # @return [Array<String>]
      def format_files(site, dirs)
        return [] if [nil, :html].include?(site.format) || site.name.end_with?(".erb")

        RenderSites.partial_keys(site.name, dirs).flat_map do |key|
          path = key.delete_suffix(".html.erb")
          next keys_in(File.dirname(key)).select { |own| own.start_with?("#{path}.") } - [key] if site.format == :any

          ["#{path}.#{site.format}.erb"].select { |own| template?(own) }
        end
      end

      # Template::Helpers.partial_path: "form" => "posts/_form", "comments/comment"
      # => "comments/_comment".
      def self.partial_path(dir, name)
        slash = name.rindex("/")
        slash ? "#{name[0, slash]}/_#{name[slash + 1..]}" : "#{dir}/_#{name}"
      end

      # The locals a partial has of a collection's item, by the name of the item.
      def self.item_names(name) = [name, "#{name}_counter", "#{name}_iteration"]

      # The dirs a site's partial name is looked up in.
      def dirs_of(site)
        return @contexts[site.from]&.dirs.to_a unless site.ruby?
        return [[detached_dir(site.name), ""]] if site.detached

        site.judged_for.map { |name| [Controllers.path(name), ""] }
      end

      # Rendering.template_path: a name with a "/" is its own directory's.
      def self.page_path(dir, name) = name.include?("/") ? name.delete_prefix("/") : "#{dir}/#{name}"

      # A template's files of any format for a controller's `render :name`; a
      # name that ends in .erb is the file's own (Template::Engine#file_name).
      def page_keys(dir, name)
        path = RenderSites.page_path(dir, name)
        return template?(path) ? [path] : [] if name.end_with?(".erb")

        keys_in(File.dirname(path)).select { |key| key.start_with?("#{path}.") }
      end

      # Whether key is where `render @comments` looks for a Comment, or for an
      # Account::Comment in account/comments.
      def record?(key, name)
        dir = File.dirname(key)
        File.basename(dir) == Inflector.pluralize(name) &&
          ["", "#{File.dirname(dir)}/"].any? { |place| File.file?("app/models/#{place}#{name}.rb") }
      end

      # The key of the layout a name means.
      def self.layout_key(name)
        path = "layouts/#{name.delete_prefix("layouts/")}"
        path.end_with?(".erb") ? path : "#{path}.html.erb"
      end

      # Whether all that renders the template gives it the instance variable
      # (its name without the `@`).
      def variable?(key, name)
        return true if @uses[key].given.include?("@#{name}")

        component = component_of(key)
        return component.ivars.include?(name) if component

        found = context(key)
        return false if found.nil? || found.detached || found.controllers.empty?

        found.controllers.all? { |controller| page_names(controller).first.include?("@#{name}") }
      end

      # Whether some mail may be of another action's view.
      def moved_mails?
        return @moved_mails unless @moved_mails.nil?

        moving = %w[Template-Name Template-Path]
        @moved_mails = @app.mailers.any? { |info| moving.any? { |name| info.mailer_body.mailer_defaults.key?(name) } }
        @moved_mails ||= @classes.calls.any? do |call|
          # `render "other"` in the block of a `mail`.
          next true if call.name == :render && call.owner && kinds(call.owner).include?(:mailer)
          next false unless call.name == :mail && (call.owner.nil? || call.stray || kinds(call.owner).include?(:mailer))

          given = call.keywords
          given == :unread || given.key?("template_name") || given.key?("template_path")
        end
      end

      # Whether some action surely runs a controller's call, and the names of
      # the controllers with one, nil when they are not known. Of code that is
      # no controller's nothing says that it does not run.
      # @return [Array(Boolean, Array<String>)]
      def surely(call)
        return [true, nil] unless call.owner && (@classes.controller?(call.owner) || concern?(call.owner))

        names = @runs.controllers(call)
        [!names.nil?, names]
      end

      # The controllers whose code a call is, nil when it is none's: it is
      # made on self, or on the parameter of a callback's block.
      def controllers_of(call)
        return nil if call.owner.nil?

        running = running(call.owner)
        return nil if running.empty? && !@classes.controller?(call.owner) && !concern?(call.owner)

        call.own? || callback_parameter?(call) ? running : nil
      end

      # Whether a module is a concern of the controllers.
      def concern?(owner) = owner.kind == :module && @app.controller_concerns.any? { |c| c.concern_name == owner.name }

      private

      # --- what cannot be read ----------------------------------------------

      def broken_file
        broken = @classes.broken.first || @templates.each_value.find { |source| !source.valid? }&.file
        broken && "#{broken} does not parse"
      end

      # What the application does to the framework's rendering, nil for nothing.
      def changes
        return "the application changes the framework's classes" if @classes.framework_changed?

        @classes.owners.each_value do |owner|
          next if owner.name == Classes::CONTROLLER

          name = (OVERRIDES.values_at(*kinds(owner)).flatten & owner.methods.keys).first or next
          return "#{owner.name} defines #{name}"
        end
        call = @classes.calls.find { |found| inner?(found) }
        call && "#{call.source.file} calls #{call.name}"
      end

      # What owner's instances may be: controllers, components, mailers. Gen
      # refuses a helper with the name of one of its own.
      def kinds(owner)
        classes = owner.kind == :class ? [owner] : includers(owner)
        return OVERRIDES.keys if classes.nil?

        classes.flat_map do |one|
          [(:controller if @classes.controller?(one)), (:component if of?(one, "Component")),
           (:mailer if of?(one, "Mailer"))].compact
        end.uniq
      end

      # Whether a class is one of the framework's Component or Mailer.
      def of?(owner, base)
        @classes.chain(owner).owners.any? do |each|
          each.name.end_with?(base) || each.superclass.to_s.include?("Cybertrain::#{base}")
        end
      end

      # The classes a module is part of, nil when that may be any.
      def includers(owner)
        return nil if @classes.owners.each_value.any? { |one| one.mixins.include?(:unread) } ||
                      @classes.mixed.include?(owner.name)

        @classes.owners.each_value.select { |one| one.kind == :class && @classes.chain(one).include?(owner) }
      end

      # Whether a call is of what the framework renders with; a method of the
      # application's own may have such a name too (`render_item`).
      def inner?(call)
        return !@classes.defines?(call.name.to_s) if INNER.include?(call.name)
        return true if %i[configure engine].include?(call.name) && call.node.receiver&.slice.to_s.end_with?("Views")
        return false unless %i[send __send__ public_send method].include?(call.name)

        name = Classes.literal(call.arguments.first)
        !name.nil? && (name == "render" || (name.start_with?("render") || INNER.include?(name.to_sym)) &&
                                          !@classes.defines?(name))
      end

      # --- Ruby ---------------------------------------------------------------

      def read_ruby
        @classes.calls.each do |call|
          case call.name
          when :render then render_call(call)
          when :render_partial, :render_mail then detached_call(call)
          when :new, :with_collection then component_call(call)
          else partial_keyword(call)
          end
        end
      end

      def running(owner)
        @running ||= {}
        @running[owner.name] ||= @routed.running(owner).map(&:name)
      end

      def callback_parameter?(call)
        receiver = call.node.receiver
        outer = call.blocks.first
        return false unless receiver.is_a?(Prism::LocalVariableReadNode) && call.method.nil? && outer
        return false unless Controllers::CALLBACKS.key?(outer.name) || outer.name == :rescue_from

        first = outer.block.parameters
        first = first.parameters if first.is_a?(Prism::BlockParametersNode)
        first.is_a?(Prism::ParametersNode) && first.requireds.first&.slice == receiver.slice
      end

      def render_call(call)
        controllers = controllers_of(call)
        return other_render(call) if controllers.nil?

        given = call.keywords
        return @unread ||= "#{call.source.file} gives render computed options" if given == :unread

        locals, read = ruby_locals(given["locals"])
        sure, running = surely(call)
        # `formats:` may name any format, and `object:` and `collection:` give
        # the partial a local of their own.
        other = given.key?("formats")
        read &&= !given.key?("object") && !given.key?("collection")
        base = { source: call.source, node: call.node, controllers: controllers, detached: false, judged: !other,
                 format: other ? nil : format_of(call), locals: locals, locals_read: read, sure: sure,
                 running: running }
        add(:partial, given["partial"], base.merge(format: partial_format(call, other))) if given.key?("partial")
        add(:layout, given["layout"], base) if given.key?("layout") && layout_name?(given["layout"])
        first = call.arguments.first || given["action"]
        return add(:template, first, base) if first
        return unless given.key?("template")

        # A name without a directory is a file of app/views itself.
        path = Classes.literal(given["template"])
        add(:template, given["template"], base.merge(judged: base[:judged] && path.to_s.include?("/")))
      end

      # `render` on another object: a controller perhaps, whose template
      # then has locals no one reads here.
      def other_render(call)
        partial_keyword(call)
        first = call.arguments.first
        given = call.keywords
        return if first.nil? || call.own? || (given != :unread && !given.key?("locals"))

        add(:template, first, source: call.source, node: call.node, controllers: @routed.all.map(&:name),
                              detached: false, judged: false, format: nil, locals: {}, locals_read: false, sure: false)
      end

      def layout_name?(node)
        ![Prism::TrueNode, Prism::FalseNode, Prism::NilNode].include?(node.class)
      end

      # The format of the `format.x` block a call stands in.
      def format_of(call)
        inside = call.blocks.drop_while { |block| block.name != :respond_to }
        return :html if inside.empty?

        declared = inside.drop(1).find do |block|
          block.receiver.is_a?(Prism::LocalVariableReadNode) && !block.arguments
        end
        %i[html json turbo_stream csv xml text].include?(declared&.name) ? declared.name : nil
      end

      def partial_format(call, chosen)
        return :any if chosen || call.blocks.none? { |block| block.name == :respond_to }

        format_of(call) || :any
      end

      # Views.render_partial(name, locals) and render_mail.
      def detached_call(call)
        name, given = call.node.arguments&.arguments.to_a
        locals, read = ruby_locals(given)
        controllers = call.own? && call.name == :render_partial ? controllers_of(call) : nil
        sure, running = surely(call)
        add(:partial, name, source: call.source, node: call.node, controllers: controllers || [],
                            detached: controllers.nil?, judged: !controllers.nil? || views?(call),
                            locals: locals, locals_read: read, sure: sure, running: controllers && running)
      end

      def views?(call) = call.node.receiver&.slice.to_s.match?(/(?:\A|::)Views\z/)

      # `turbo_stream.replace(x, partial: "y", locals: {})` in a controller,
      # a broadcast, and any other call that takes a `partial:`.
      def partial_keyword(call)
        given = call.keywords
        return if given == :unread || !given.key?("partial")

        locals, read = ruby_locals(given["locals"])
        receiver = call.node.receiver
        controllers = stream_builder?(receiver) && STREAM_ACTIONS.include?(call.name) ? running_of(call) : nil
        broadcast = call.name.match?(BROADCAST) && receiver&.slice.to_s.match?(/(?:\A|::)Stream\z/)
        known = broadcast || !controllers.nil?
        sure, running = surely(call)
        base = { source: call.source, node: call.node, locals: locals, locals_read: read && known, judged: known,
                 sure: sure, running: controllers && running }
        add(:partial, given["partial"], **base, controllers: controllers || [], detached: controllers.nil?)
        # Some method of the application's: it may render in a request too.
        add(:partial, given["partial"], **base, controllers: @routed.all.map(&:name), detached: false) unless known
      end

      def running_of(call)
        return nil if call.owner.nil? || !(@classes.controller?(call.owner) || concern?(call.owner))

        running(call.owner)
      end

      def stream_builder?(receiver)
        receiver.is_a?(Prism::CallNode) && receiver.name == :turbo_stream &&
          (receiver.receiver.nil? || receiver.receiver.is_a?(Prism::SelfNode))
      end

      def component_call(call)
        receiver = call.node.receiver
        return unless receiver.is_a?(Prism::ConstantReadNode) || receiver.is_a?(Prism::ConstantPathNode)

        written = receiver.slice.delete_prefix("::")
        @components.each_value do |info|
          next unless info.class_name == written || info.class_name.end_with?("::#{written}")

          @sites << Site.new(way: :component, name: info.component_name, prefix: "", locals: {}, locals_read: false,
                             source: call.source, target: receiver, node: call.node, controllers: [], detached: true,
                             sure: surely(call).first)
        end
      end

      # The value of `locals:` as name => node, and whether that is all.
      def ruby_locals(node)
        return [{}, true] if node.nil? || node.is_a?(Prism::NilNode)
        return [{}, false] unless node.is_a?(Prism::HashNode) || node.is_a?(Prism::KeywordHashNode)

        found = Classes.pairs(node)
        found == :unread ? [{}, false] : [found, true]
      end

      def add(way, target, base)
        name = Classes.literal(target)
        prefix = ""
        if target.is_a?(Prism::InterpolatedStringNode) && target.parts.first.is_a?(Prism::StringNode)
          prefix = target.parts.first.unescaped
        end
        @sites << Site.new(way: way, name: name, prefix: prefix, target: target, **base)
      end

      # --- templates ----------------------------------------------------------

      def read_template(key, uses)
        uses.calls.each do |call|
          given = call.kwarg_names.zip(call.kwarg_values).to_h
          if call.recv.nil? && call.name == "render" then template_render(key, call, given, uses.block?(call))
          elsif given.key?("partial")
            locals, read = template_locals(given["locals"])
            known = call.recv && stream_name(call.recv) == "turbo_stream" && STREAM_ACTIONS.include?(call.name.to_sym)
            add_partial(key, call, given["partial"], locals: locals, locals_read: read && known, judged: known)
          end
        end
      end

      def stream_name(node) = (node.is_a?(T::LVar) || (node.is_a?(T::Call) && node.recv.nil?)) && node.name

      def template_render(key, call, given, block)
        first = call.args.first
        if first.is_a?(T::HashLit) && call.args.size == 1
          # Its options in a Hash.
          return unless first.plain?

          given = first.key_names.zip(first.value_nodes).to_h
          first = nil
        end
        if first
          return if first.is_a?(T::NilLit)

          if call.args.size > 1
            locals, read = template_locals(call.args[1])
            return add_partial(key, call, first, locals: locals, locals_read: read, judged: true)
          end

          read = !given.key?("**")
          records = TemplateUses.literal(first).nil? && !first.is_a?(T::Splat)
          return add_partial(key, call, first, locals: given.except("**"), locals_read: read, judged: true,
                                               records: records)
        end
        return add_component(key, call, given) if given.key?("component")
        # `render(**options)` may be of any partial.
        return add_partial(key, call, given["**"], locals: {}, locals_read: false, judged: false) if given.key?("**")
        named_partials(key, call, given, block)
      end

      # `render partial:` and `render layout: "x" do`, with their options.
      def named_partials(key, call, given, wrapping)
        locals, read = template_locals(given["locals"])
        format = :any if given.key?("formats")
        about = { judged: true, format: format }
        target = wrapping ? given["layout"] : given["partial"]
        return if target.nil?

        # A partial's own name is the local's only where it is written out.
        as = given["as"].is_a?(T::NilLit) ? nil : given["as"]
        local = as ? TemplateUses.literal(as) : TemplateUses.literal(target)&.split("/")&.last&.[](/\A[^.]*/)
        if given.key?("collection")
          spacer = given["spacer_template"]
          add_partial(key, call, spacer, **about, locals: locals, locals_read: read) if spacer
          item = local
          read &&= !local.nil?
        elsif given.key?("object")
          locals = locals.merge(local => given["object"]) if local
          read &&= !local.nil?
        elsif !text?(target)
          # `render partial: @post`, if it is a record: it is a local too.
          read = false
        end
        about = about.merge(locals: locals, locals_read: read, as: item)
        layout = given["layout"]
        if !wrapping && layout && ![T::NilLit, T::FalseLit].include?(layout.class)
          add_partial(key, call, layout, **about)
        end
        add_partial(key, call, target, **about)
      end

      # Whether it can only be a text, and so no record.
      def text?(node)
        case node
        when T::StrLit, T::SymLit, T::Interp then true
        when T::Ternary then text?(node.then_expr) && text?(node.else_expr)
        when T::BinOp then node.op.to_s == "+" && text?(node.left)
        else false
        end
      end

      def template_locals(node)
        return [{}, true] if node.nil? || node.is_a?(T::NilLit)

        return [{}, false] unless node.is_a?(T::HashLit)

        pairs = node.key_names.zip(node.value_nodes, node.key_texts).reject { |_, _, text| %w[node **].include?(text) }
        [pairs.to_h { |name, value, _| [name, value] }, node.plain?]
      end

      def add_partial(key, call, target, **about)
        @sites << Site.new(way: :partial, name: TemplateUses.literal(target), prefix: prefix_of(target), target: target,
                           node: call, source: @templates[key], from: key, **about)
      end

      def add_component(key, call, given)
        target = given["component"]
        @sites << Site.new(way: :component, name: TemplateUses.literal(target), prefix: prefix_of(target),
                           target: target, node: call, source: @templates[key], from: key,
                           locals: given.except("**"), locals_read: !given.key?("**"))
      end

      def prefix_of(node)
        first = node.is_a?(T::Interp) ? node.parts.first : nil
        first.is_a?(T::StrLit) ? first.str_value : ""
      end

      # --- layouts ------------------------------------------------------------

      def named_layouts
        return nil if @app.mailers.any?(&:mailer_layout_method?)

        names = Set.new(%w[application mail mailer])
        @app.mailers.each { |info| names << info.mailer_layout_name }
        targets = @sites.select { |site| site.way == :layout }.map(&:target)
        @classes.owners.each_value do |owner|
          owner.declarations.each { |found| targets.concat(found.arguments.first(1)) if found.name == :layout }
        end
        @classes.calls.each { |call| targets.concat(call.arguments) if %i[layout= layout_name=].include?(call.name) }
        targets.each do |target|
          next unless layout_name?(target)
          # `layout :choose` names a method.
          return nil unless target.is_a?(Prism::StringNode)

          names << self.class.layout_key(target.unescaped).delete_prefix("layouts/")[/\A[^.]*/]
        end
        names
      end

      # --- contexts -----------------------------------------------------------

      def spread
        start_pages
        start_mails
        @sites.select(&:ruby?).each { |site| start_site(site) }
        left = @contexts.keys
        until left.empty?
          key = left.shift
          callers[key].to_a.each { |site| left |= call_from(@contexts[key], site) }
          left |= to_layouts(key)
        end
      end

      def callers = @callers ||= @sites.reject(&:ruby?).group_by(&:from)

      def start_pages
        renders = @sites.select { |site| site.way == :template }
        (@app.controllers.map(&:class_name) | @routed.all.map(&:name)).each do |name|
          dir = Controllers.path(name)
          controller = @routed.all.find { |found| found.name == name }
          names, read = page_names(name)
          own = renders.select { |site| site.controllers.include?(name) }
          here = { dirs: [[dir, ""]], controllers: [name] }
          layouts.each { |key| merge(key, **here, names: names, names_read: read) } if controller
          keys_in(dir).each do |key|
            next if File.basename(key).start_with?("_")

            base = File.basename(key)[/\A[^.]*/]
            sites = own.select { |site| site.name.nil? || site.name[/\A[^.]*/] == base }
            certain = controller&.actions.to_a.include?(base) ||
                      sites.any? { |site| site.name && site.judged && surely_for?(site, name) }
            next unless certain || sites.any?

            merge(key, **here, names: names + sites.flat_map { |site| site.locals.keys },
                       names_read: read && sites.all?(&:locals_read), certain: certain)
          end
        end
      end

      def surely_for?(site, name) = site.sure && (site.running.nil? || site.running.include?(name))

      # The names a controller's templates have, and whether those are all.
      def page_names(controller)
        @page_names ||= {}
        @page_names[controller] ||= begin
          info = @app.controllers.find { |found| found.class_name == controller }
          own = info ? Gen::ControllersEmitter.visible_ivars(info, @app.controllers, @app.controller_concerns) : []
          [own.map { |name| "@#{name}" } + PAGE_NAMES, !info.nil?]
        end
      end

      def start_mails
        infos = @app.mailers
        return if infos.empty?

        named = moved_mails?
        names = infos.flat_map(&:mailer_ivars).uniq.map { |name| "@#{name}" }
        views = {}
        infos.each do |info|
          Gen::MailerScan.view_paths(info, infos).each { |path| views[path] = info.mailer_actions.map(&:action_name) }
        end
        @templates.each_key do |key|
          dir = File.dirname(key)
          base = File.basename(key)
          next if base.start_with?("_") || key.start_with?("layouts/", "__components/")
          next unless named || views.key?(dir)

          merge(key, dirs: [[dir, key.end_with?(".text.erb") ? "text" : "html"]], detached: true, names: names,
                     certain: views[dir].to_a.include?(base[/\A[^.]*/]))
        end
      end


      def start_site(site)
        case site.way
        when :partial
          about = { locals: site.locals.keys, read: site.locals_read }
          if site.detached
            reach(site, Context.new(dirs_of(site).to_set, Set.new, true, Set.new, true, site.sure), **about)
          else
            site.controllers.each do |name|
              names, read = page_names(name)
              dirs = Set[[Controllers.path(name), ""]]
              reach(site, Context.new(dirs, Set[name], false, names.to_set, read, surely_for?(site, name)), **about)
            end
          end
        when :component then reach_component(site, Context.new(Set.new, Set.new, true, Set.new, true, site.sure))
        end
      end

      def detached_dir(name) = name&.include?("/") ? name[0, name.rindex("/")] : ""

      # @return [Array<String>] the keys whose context grew
      def call_from(context, site)
        return reach_component(site, context) if site.way == :component

        full = context.dup
        full.names = (context.names | @uses[site.from].given).select { |name| everywhere?(name) }.to_set
        added = site.locals.keys + (site.as ? RenderSites.item_names(site.as) : [])
        reach(site, full, locals: added, read: site.locals_read)
      end

      # Whether a partial has its caller's.
      def everywhere?(name) = name.start_with?("@") || PAGE_NAMES.include?(name)

      def reach(site, context, locals:, read:)
        targets = computed_partials(site) if site.name.nil?
        targets ||= (self.class.partial_keys(site.name, context.dirs).select { |key| template?(key) } +
                     format_files(site, context.dirs)).uniq
        targets.select do |key|
          own = File.basename(key)[/\A_?([^.]*)/, 1]
          names = context.names | locals
          names |= RenderSites.item_names(own) if site.name.nil?
          dirs = context.dirs
          dirs |= [[File.dirname(key), ""]] if site.detached
          merge(key, dirs: dirs, controllers: context.controllers, detached: context.detached, names: names,
                     names_read: context.names_read && read,
                     certain: context.certain && (!site.name.nil? || (site.records && record?(key, own))))
        end
      end

      # The partials a computed name may be: those of the directory its
      # literal start names, else all.
      def computed_partials(site)
        dir = site.prefix.include?("/") ? site.prefix[0, site.prefix.rindex("/") + 1] : ""
        @templates.keys.select { |key| File.basename(key).start_with?("_") && key.start_with?(dir) }
      end

      def reach_component(site, context)
        infos = site.name ? [@components[site.name]].compact : @components.values
        infos.filter_map do |info|
          grown = merge(info.template, dirs: [["__components", ""]], controllers: context.controllers,
                                       detached: context.detached,
                                       names: info.ivars.map { |name| "@#{name}" } + ["content"],
                                       certain: context.certain && !site.name.nil?)
          grown ? info.template : nil
        end
      end

      def layouts = @layouts ||= keys.select { |key| key.start_with?("layouts/") && !key.include?("/_") }

      def mail_layouts = @mail_layouts ||= ["mail"] + @app.mailers.map(&:mailer_layout_name)

      # A page's own names reach its layout; so do a mail's.
      def to_layouts(key)
        return [] if key.start_with?("layouts/", "__components/")

        context = @contexts[key]
        partial = File.basename(key).start_with?("_")
        return [] if partial && !context.detached

        # Rendered with no request, only a mail has one: mail's own
        # (Views::MAIL_LAYOUT) or its mailer's.
        reached = layouts
        reached = reached.select { |name| mail_layouts.include?(name[%r{/([^.]*)}, 1]) } if context.detached
        reached.select do |layout|
          merge(layout, dirs: context.dirs, controllers: context.controllers, detached: context.detached,
                        names: context.names | @uses[key]&.given.to_a.select { |name| name.start_with?("@") },
                        names_read: context.names_read)
        end
      end

      # Adds to a template's context; whether that changed it.
      def merge(key, dirs: [], controllers: [], detached: false, names: [], names_read: true, certain: false)
        return false unless @templates.key?(key)

        if layouts.include?(key)
          certain = @layout_names.nil? || @layout_names.include?(key.delete_prefix("layouts/")[/\A[^.]*/])
        end
        known = @contexts[key]
        return false if known && holds?(known, dirs, controllers, names) && (known.detached || !detached) &&
                        (names_read || !known.names_read) && (known.certain || !certain)

        known ||= Context.new(Set.new, Set.new, false, Set.new, true, false).tap { @contexts[key] = nil }
        grown = Context.new(known.dirs | dirs, known.controllers | controllers, known.detached || detached,
                            known.names | names, known.names_read && names_read, known.certain || certain)
        return false if grown == @contexts[key]

        @contexts[key] = grown
        true
      end

      # Whether there is nothing to add: an application's every page leads to
      # its layouts, which soon have all there is.
      def holds?(known, dirs, controllers, names)
        controllers.all? { |name| known.controllers.include?(name) } &&
          dirs.all? { |dir| known.dirs.include?(dir) } && names.all? { |name| known.names.include?(name) }
      end
    end
  end
end
