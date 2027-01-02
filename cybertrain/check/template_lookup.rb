module Cybertrain
  module Check
    # What a name without a receiver means in a template, looked up as the
    # runtime does (Template::Helpers#helper_call): a local, the framework's
    # helpers, the component's own methods, the controller's `helper_method`s,
    # app/helpers. A route's helper comes after all of them.
    class TemplateLookup
      UNDEFINED = :undefined
      # Defined by the application (a Cybertrain::Feature of its own), these
      # answer a template's names themselves.
      ANSWERS = %w[feature_helper? helper_call app_helper_call call_helper_method].freeze

      # The names the framework answers itself, from its own sources: the
      # list gen refuses as helpers' names, the subsystems' table (which has
      # those of a package too), and the `when "name"` arms of the files that
      # dispatch, so that a helper added there is known here at once.
      module Framework
        DIR = File.expand_path("..", __dir__)

        def self.helper?(name)
          Gen::HelperScan::RESERVED_HELPER_NAMES.include?(name) || FeatureCatalog.view_helpers.include?(name) ||
            dispatched.include?(name)
        end

        def self.dispatched
          @dispatched ||= sources.flat_map do |text|
            text.scan(/^\s*when ((?:"[^"\n]+"(?:,\s*)?)+)/).flat_map { |(list)| list.scan(/"([^"]+)"/).flatten } +
              text[/def feature_helper\?.*?\n    end\n/m].to_s.scan(/"([a-z_]\w*[?!]?)"/).flatten
          end.to_set
        end

        # The helpers and every feature with some (Feature#feature_helper?).
        def self.sources
          files = Dir.glob("#{DIR}/template/{helpers,interpreter}.rb")
          files += Dir.glob("#{DIR}/{*,*/*}.rb").select { |file| File.binread(file).include?("def feature_helper?") }
          files.uniq.map { |file| File.read(file, encoding: "UTF-8") }
        end
        private_class_method :sources
      end

      # The methods of app/helpers by name (Gen::HelperDef).
      attr_reader :helpers

      # @param app [App]
      def initialize(app)
        @app = app
        @sites = app.render_sites
        @routed = app.routed_controllers
        @helpers = app.helpers.flat_map(&:defs).to_h { |found| [found.name, found] }
        @components = app.components
        @answered = ANSWERS.any? { |name| app.classes.defines?(name) }
      end

      # Whether the application answers a template's names itself.
      def answered? = @answered

      # Whether name is a local of the template: nil when its locals are not
      # all known.
      def local?(key, name)
        context = @sites.context(key)
        component = @sites.component_of(key)
        return true if @sites.uses(key).given.include?(name) || context&.names&.include?(name) ||
                       @sites.template(key).strict_locals.to_a.include?(name)
        return name == "content" if component

        context&.names_read ? false : nil
      end

      # Whether the template may have an instance variable of the name (given
      # without the `@`).
      def variable?(key, name)
        known = @sites.uses(key).given.include?("@#{name}") || @sites.context(key)&.names&.include?("@#{name}") ||
                @sites.component_of(key)&.ivars&.include?(name)
        known == true
      end

      # What the name of a TemplateUses::Use may mean where the template is
      # rendered, when it is no local and none of the framework's: a
      # HelperDef, :any for a method called whatever it is given, or
      # UNDEFINED; one for each controller, and one for no controller. nil
      # when unknown.
      def meanings(key, use)
        return nil if @answered

        unless use.block
          own = component_meaning(@sites.component_of(key), use)
          return own if own.nil? || own != UNDEFINED
        end
        context = @sites.context(key)
        # A mailer's `helper_method`, where no request renders the template.
        return nil if (context.nil? || context.detached) && mailer_helper?(use.name)

        above = @helpers[use.name] || UNDEFINED
        tables = controllers(key).map { |name| @routed.helper_methods(name) }
        return nil if tables.include?(nil)

        found = tables.map { |table| table[use.name] || above }
        found << above if context.nil? || context.detached || found.empty?
        found.uniq
      end

      # Whether a name that is none of the framework's first answers (`request`,
      # `controller`) is the framework's in the template: neither a local nor
      # a method of the application's.
      def frameworks_own?(key, name)
        return false if @answered || @helpers.key?(name) || local?(key, name) != false
        return false if @sites.component_of(key) || @components.any? { |info| method_of?(info, name) }

        tables = controllers(key).map { |controller| @routed.helper_methods(controller) }
        tables.none? { |table| table.nil? || table.key?(name) }
      end

      # The names of the controllers that render it; every one for a template
      # nothing renders.
      def controllers(key)
        context = @sites.context(key)
        context ? context.controllers.to_a : @routed.all.map(&:name)
      end

      private

      def mailer_helper?(name) = @app.mailers.any? { |info| info.mailer_body.mailer_helpers.include?(name) }

      def component_meaning(info, use)
        # A block given to a component, or a partial it renders: whose
        # method the name is depends on where it runs.
        return @components.any? { |other| method_of?(other, use.name) } ? nil : UNDEFINED if info.nil?
        return [:any] if use.argument_count&.zero? && info.view_methods.include?(use.name)

        found = info.arg_methods.find { |method| method.name == use.name }
        return [found] if found

        # A public method given arguments it has no parameters for falls
        # through to the helpers; one gen did not list is not judged.
        inherited?(info, use.name) ? nil : UNDEFINED
      end

      def method_of?(info, name) = info.view_methods.include?(name) || info.arg_methods.any? { |d| d.name == name }

      # Whether a class above the component defines the name, or may.
      def inherited?(info, name)
        owner = @app.classes.find(info.class_name)
        return true if owner.nil?

        owners = @app.classes.chain(owner).owners
        owners.drop(1).any? { |other| other.methods.key?(name) } || !owner.unread.nil?
      end
    end
  end
end
