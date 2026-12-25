require "cybertrain/generator"
require "cybertrain/check/classes"
require "cybertrain/check/controllers"
require "cybertrain/check/elsewhere"
require "cybertrain/check/refusal"
require "cybertrain/check/render_sites"
require "cybertrain/check/rendered"
require "cybertrain/check/route_places"
require "cybertrain/check/ruby_index"
require "cybertrain/check/ruby_source"
require "cybertrain/check/template_source"
require "cybertrain/check/template_walk"
require "cybertrain/check/yaml_source"

module Cybertrain
  module Check
    # The application in the current directory as the rules see it. Its
    # declarations are read by gen's own scanners and validations, in the
    # order gen runs them (Gen::Runner.run), so that a rule and gen never
    # disagree about what the application declares. Each fact is read when
    # first asked for, once.
    #
    # Where gen would refuse a declaration, the facts that need it raise
    # Unavailable, the refusal goes to `refusals` (the rule gen-refused
    # reports it), and the rules that need other facts go on.
    #
    # A new fact is one method here with `fact(:name, "file for a refusal
    # without a place") { ... }`.
    class App
      # Raised by a fact gen refuses to give; a family lets it pass.
      Unavailable = Class.new(StandardError)

      # Every way gen says no, besides a printed line.
      REFUSALS = [ArgumentError, Gen::ComponentScan::Error, Gen::HelperScan::Error, Gen::JobScan::Error,
                  Gen::MailboxScan::Error, Gen::MailerScan::Error, Gen::ModelScan::Error, Gen::TaskScan::Error].freeze

      # What gen checks that no rule reads: gen-refused asks for each.
      OTHER_DECLARATIONS = [:view_requires, :adapter, :tasks, :jobs, :mailers, :mailboxes, :locales].freeze

      # The directories whose Ruby is the application's, gen/ not among them.
      RUBY_DIRS = %w[app lib config db bin test].freeze

      # The application's directory.
      # @return [String]
      attr_reader :root
      # @return [Array<Refusal>]
      attr_reader :refusals
      # spin.lock's state ("current" or "stale") and gen's own answer; nil
      # when only the rules were asked for.
      attr_reader :lock, :gen_check

      # @param root [String] the application's directory, absolute, and the
      #   current one
      def initialize(root, lock: nil, gen_check: nil)
        @root = root
        @lock = lock
        @gen_check = gen_check
        @facts = {}
        @refusals = []
        @sources = {}
        Gen::ControllerScan.use_root(".")
      end

      # Whether freshness was asked for too (`cybertrain check`).
      def freshness? = !@gen_check.nil?

      # --- declarations -------------------------------------------------------

      # Cybertrain::Routes once config/routes.rb is drawn: specs,
      # direct_names, resolve_keys, jobs_page_spec.
      def routes
        fact(:routes, "config/routes.rb") do
          Routes.reset!
          @route_places = RoutePlaces.note(@root) { load_data("config/routes.rb") }
          Routes
        end
      end

      # Where each of routes.specs was drawn: RouteSpec => [file, line].
      def route_places
        routes
        @route_places
      end

      # db/schema.rb's Schema::Definition, nil before the first migration.
      def schema
        fact(:schema, "db/schema.rb") do
          Schema.reset!
          load_data("db/schema.rb")
          Schema.current
        end
      end

      # The controllers' Gen::ControllerScan::ClassInfo, validated.
      def controllers
        fact(:controllers, "app/controllers") do
          found = Gen::ControllerScan.scan_dir("./app/controllers")
          Gen::ControllerValidation.validate_controllers(found, controller_concerns, helpers)
          found
        end
      end

      # The concerns of app/controllers.
      def controller_concerns
        fact(:controller_concerns, "app/controllers") { Gen::ConcernScan.scan_dir("./app/controllers") }
      end

      # The modules of app/helpers.
      def helpers
        fact(:helpers, "app/helpers") { Gen::HelperScan.scan_dir("./app/helpers") }
      end

      # The components of app/components.
      def components
        fact(:components, "app/components") { Gen::ComponentScan.scan_dir("./app/components") }
      end

      # The classes of app/mailers.
      def mailers = other_declaration(:mailers)

      # A Gen::ModelValidation::ValidatedModel per table with a model, [] with
      # no schema.
      def models
        fact(:models, "app/models") do
          infos = Gen::ModelScan.scan_dir("./app/models")
          Gen::ConcernValidation.check_model_concerns(infos, Gen::ConcernScan.scan_dir("./app/models"))
          known = Gen::ModelScan.class_names_in(["./app/validators", "./app/models"])
          next [] if schema.nil?

          Gen::ModelValidation.check_validator_classes(infos, known)
          Gen::ModelValidation.validate_all(schema, infos, Gen::SchemaPlaces.in_app("."))
        end
      end

      # The dictionaries' merged entries (Gen::LocaleYaml's), each with its
      # file and line; the framework's own are not among them.
      def locales
        fact(:locales, "config/locales") { Gen::LocaleScan.scan(".") }
      end

      # --- what the rules share -----------------------------------------------

      # The classes and modules of the application's Ruby (Classes).
      def classes
        fact(:classes, "app") { Classes.new(self) }
      end

      # The controllers the routes lead to (Controllers).
      def routed_controllers
        fact(:routed_controllers, "app/controllers") { Controllers.new(self) }
      end

      # Every place that renders a template, and what with (RenderSites).
      def render_sites
        fact(:render_sites, "app/views") { RenderSites.new(self) }
      end

      # The Ruby no other fact reads (Elsewhere).
      def elsewhere = @elsewhere ||= Elsewhere.new(@root)

      # Asks for every declaration gen reads, so that refusals has them all.
      # A refusal does not end it; anything else a scanner raises does not
      # either, and is left to the family that needs the fact.
      def read_declarations
        ([:routes, :schema, :controllers, :components, :models] + OTHER_DECLARATIONS).each do |name|
          OTHER_DECLARATIONS.include?(name) && name != :locales ? other_declaration(name) : public_send(name)
        rescue StandardError
          nil
        end
      end

      # --- sources ------------------------------------------------------------

      # The templates of app/views and app/components, those that do not parse
      # included (TemplateSource#valid?).
      # @return [Array<TemplateSource>]
      def templates
        @templates ||= [["app/views", ""], ["app/components", "__components/"]].flat_map do |dir, prefix|
          Gen::ViewsEmitter.view_files(dir).map do |name|
            TemplateSource.new("#{prefix}#{name}", "#{dir}/#{name}", File.read("#{dir}/#{name}", encoding: "UTF-8"))
          end
        end
      end

      # The paths of the application's Ruby files, sorted.
      def ruby_files
        @ruby_files ||= RUBY_DIRS.flat_map { |dir| Dir.glob("#{dir}/**/*.{rb,rake}") }.select { |f| File.file?(f) }.sort
      end

      # A Ruby file by its path in the application, parsed once.
      # @return [RubySource]
      def ruby(file)
        @sources[file] ||= RubySource.new(file, File.read(file, encoding: "UTF-8"))
      end

      # What the application's Ruby defines, names and calls.
      # @return [RubyIndex]
      def ruby_index = @ruby_index ||= RubyIndex.new(self)

      # The words of its templates that could name a local.
      # @return [TemplateNames]
      def template_names = @template_names ||= TemplateNames.new(templates)

      # Which templates something renders.
      # @return [Rendered]
      def rendered = @rendered ||= Rendered.new(self)

      # The sources that hold a disable comment, or the word at least: the
      # others are not parsed for it.
      def commented_sources
        ruby = ruby_files.select { |file| mentions?(file) }.map { |file| ruby(file) }
        yaml = Gen::LocaleScan.locale_files(".", Gen::LocaleScan::DIR).select { |file| mentions?(file) }
        templates.select { |source| source.text.b.include?(Disables::WORD) } + ruby +
          yaml.map { |file| YamlSource.new(file, File.read(file, encoding: "UTF-8")) }
      end

      private

      def mentions?(file) = File.binread(file).include?(Disables::WORD)

      # The value of the block, kept; a refusal is recorded and is Unavailable
      # from then on. Any other exception is a bug, which passes through.
      def fact(name, place)
        known = @facts[name]
        if known.nil?
          begin
            known = [yield, nil]
          rescue *REFUSALS => e
            @refusals << Refusal.read(e.message, e.backtrace.to_a, @root, place)
            known = [nil, "gen refuses #{place}"]
          end
          @facts[name] = known
        end
        raise Unavailable, known[1] if known[1]

        known[0]
      end

      # Runs one of the data files. Whatever its code raises is the
      # application's mistake, gen's to refuse.
      def load_data(file)
        load(File.join(@root, file)) if File.file?(file)
      rescue ScriptError, StandardError => e
        refused = ArgumentError.new(e.message)
        refused.set_backtrace(e.backtrace)
        raise refused
      end

      def other_declaration(name)
        fact(name, "app") do
          case name
          when :view_requires then printed(Gen::ViewRequires.problems("."))
          when :adapter
            printed([Gen::Dialect.entry_conflict_of(".")].reject(&:empty?))
            printed(Gen::Runner.partial_index_refusals(".")) if Gen::Dialect.of(".").mysql?
          when :tasks then Gen::TaskScan.outputs(".")
          when :jobs then Gen::JobScan.scan_dir("./app/jobs")
          when :mailers then Gen::MailerScan.scan_dir("./app/mailers")
          when :mailboxes then Gen::MailboxScan.scan_dir("./app/mailboxes")
          end
        end
      end

      # Refusals gen prints rather than raises: all are kept.
      def printed(lines)
        lines.each { |line| @refusals << Refusal.read(line, [], @root, "bin") }
        nil
      end
    end
  end
end
