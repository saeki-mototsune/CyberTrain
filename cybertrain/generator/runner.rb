require "cybertrain/generator/source_text"
require "cybertrain/generator/routes_dsl"
require "cybertrain/generator/routes_emitter"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/controller_validation"
require "cybertrain/generator/controllers_emitter"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/concerns_emitter"
require "cybertrain/generator/extension"
require "cybertrain/generator/lifted_files"
require "cybertrain/generator/rescue_names"
require "cybertrain/generator/expect_scan"
require "cybertrain/generator/answer_scan"
require "cybertrain/generator/rails_errors"
require "cybertrain/generator/manifest"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require "cybertrain/generator/forms_emitter"
require "cybertrain/generator/migrations_emitter"
require "cybertrain/generator/environments_emitter"
require "cybertrain/generator/views_emitter"
require "cybertrain/generator/public_emitter"
require "cybertrain/generator/view_requires"
require "cybertrain/generator/helpers_emitter"
require "cybertrain/generator/components_emitter"
require "cybertrain/generator/console_emitter"
require "cybertrain/generator/jobs_emitter"
require "cybertrain/generator/recurring_emitter"
require "cybertrain/generator/mailers_emitter"
require "cybertrain/generator/assets_emitter"
require "cybertrain/generator/locale_scan"
require "cybertrain/generator/locales_emitter"
require "cybertrain/generator/test_scan"
require "cybertrain/generator/tests_emitter"
require "cybertrain/generator/test_data_emitter"
require "cybertrain/generator/dialect"
require "cybertrain/generator/task_scan"
require "cybertrain/generator/try_emitter"
require "cybertrain/generator/inquiry_emitter"

module Cybertrain
  module Gen
    # `spin run gen`: regenerates gen/ from the drawn routes and app/.
    # A file whose content would not change is left alone (its mtime too).
    # With --check nothing is written; each out-of-date file is reported as
    # "stale: <path>" and the exit code is 1.
    # `--embed-views` writes gen/views.rb with the app/views tree instead
    # of an empty table. `--embed-public` does the same with gen/public.rb
    # and the files of public/, read once public/assets is written, so that
    # they are this run's; with --check it is ignored (the empty table is
    # what is compared). gen/concerns/** holds one file per concern of
    # app/controllers and app/models (ConcernsEmitter.module_files); a file
    # there whose concern is gone is removed. gen/lifted/** holds the copy
    # the application loads of each controller whose declarations have
    # closures (LiftedFiles); one whose file is gone or has none any more is
    # removed. A jobs page drawn without before_action: prints a
    # warning line first. gen/assets.rb holds the asset manifest and the
    # import map (AssetsEmitter); without --check the digested files are
    # also written to public/assets (AssetsEmitter.sync_public), which
    # --check never reads: it compares gen/assets.rb only. gen/locales.rb
    # holds config/locales/**/*.yml (LocaleScan, LocalesEmitter), written
    # with empty tables when the application has no dictionary. First of
    # all, a view calling a helper of a subsystem bin/NAME.rb does not
    # require stops it with exit 1 and nothing written (ViewRequires).
    # gen/test/** holds the rewritten copy of each file of test/ that holds
    # a class-form test class (TestScan.copies: the helper and support
    # files included); a copy whose file is gone or no longer class form is
    # removed, as are the directories that leaves empty. Only gen's own
    # copies (their last line names the file they came from) are swept:
    # gen/test/data.rb, the fixtures' file, and anything else are left.
    # While the rewrite refuses a test file, gen/tests.rb is the refused
    # program (path:line), no copy is written and none is swept; gen still
    # succeeds.
    # gen/forms/** holds the generated half of each form object (FormsEmitter);
    # one whose class is gone is removed.
    # gen/tasks/** holds each lib/tasks/*.rake rewritten (TaskScan, D141); a
    # copy whose .rake file is gone is removed. A .rake file gen cannot read
    # stops it (TaskScan::Error, with the file and line) before anything is
    # written.
    # An extension a package registered (Extension) adds files of its own,
    # as the package cybertrain-agent's does gen/agent.rb; its refusal is
    # printed with exit 1 and nothing written, and a file it no longer wants
    # is removed, as is one a package's extension left when the application
    # no longer loads it (Extensions::PACKAGE_FILES). A route with `agent:`,
    # or a mailbox, without the extension of its package stops gen the same
    # way (Extensions.missing).
    # gen/test/data.rb itself (TestDataEmitter: the tables cleared before
    # each test, test/fixtures/*.yml's rows and accessors) is written from
    # the schema branch whenever test/ exists, and removed once it is gone.
    module Runner
      def self.run(root, argv)
        # An application's files are UTF-8, whatever the locale CRuby runs in.
        Encoding.default_external = Encoding::UTF_8 unless Encoding.default_external == Encoding::UTF_8
        ControllerScan.use_root(root)
        ValidatedRead.use_root(root)
        # Of a gen that draws files of config/routes: built from them as they
        # are now, or built again.
        held = Mapper.new(Array.new(0) { RouteSpec.new("", "", "", "", "") }).route_files_stamp
        RouteFiles.refresh(root, held, argv) unless held.empty?
        # A view calling a helper of a subsystem bin/NAME.rb does not
        # require: refused before anything is read further or written, with
        # or without --check.
        refusals = ViewRequires.problems(root)
        unless refusals.empty?
          refusals.each { |line| puts line }
          return 1
        end
        # The adapter the app is built with (bin/NAME.rb's entry require;
        # SQLite without a MySQL one). Both a SQLite and a MySQL entry:
        # refused, nothing written.
        conflict = Dialect.entry_conflict_of(root)
        unless conflict.empty?
          puts conflict
          return 1
        end
        # An `agent:` route or a mailbox, and no extension to write its part.
        missing = Extensions.missing(root)
        unless missing.empty?
          puts missing
          return 1
        end
        dialect = Dialect.of(root)
        # MySQL has no partial index: an add_index with where: stops gen,
        # nothing written, before `db migrate` would run it.
        if dialect.mysql?
          partial = Runner.partial_index_refusals(root)
          unless partial.empty?
            partial.each { |line| puts line }
            return 1
          end
        end
        # Environment files that would never run, or whose name cannot be
        # an environment's.
        environments = EnvironmentsEmitter.problem(root)
        unless environments.empty?
          puts environments
          return 1
        end
        # Which class of app/models reads each table: what follows asks for the
        # models by name.
        unless Cybertrain::Schema.current.nil?
          ModelPlaces.name_tables(Cybertrain::Schema.current, ModelPlaces.scan_dir("#{root}/app/models"))
        end
        # A `try(:name)` its table cannot write out.
        refused_tries = Array.new(0) { "" }
        tries = TryEmitter.scan(root, refused_tries)
        unless refused_tries.empty?
          refused_tries.each { |line| puts line }
          return 1
        end
        # The tasks are read first: a refused .rake file writes nothing.
        task_outputs = TaskScan.outputs(root)
        check = argv.include?("--check")
        embed = argv.include?("--embed-views")
        embed_public = argv.include?("--embed-public") && !check
        stale_files = 0
        jobs_page = Cybertrain::Routes.jobs_page_spec
        warning = ControllersEmitter.jobs_page_warning(jobs_page)
        puts warning unless warning.empty?
        Cybertrain::Routes.notices.each { |text| puts "note: config/routes.rb: #{text}" }
        views = ViewsEmitter.emit(root, embed)
        # Written to public/assets only with the outputs, below, so a
        # refusal in between leaves that directory alone too (D218).
        asset_files = AssetScan.scan(root)
        outputs = [
          ["gen/routes.rb", RoutesEmitter.emit(Cybertrain::Routes.specs)],
          # An embedded build's views go into its build digest (the ETags).
          ["gen/assets.rb", assets_output(root, asset_files, embed ? views : "")],
          ["gen/locales.rb", Runner.locales_source(root)]
        ]
        # The copies of config/routes/**/*.rb this gen has loaded; a compiled
        # one was built from them (RouteFiles.refresh).
        if RUBY_ENGINE == "ruby" && !held.empty?
          route_files = RouteFiles.outputs(root)
          route_files.each { |rel, source| outputs << [rel, source] }
          wanted = route_files.map { |rel, _| rel }
          RouteFiles.copies(root).each do |rel|
            stale_files += remove_file(root, rel, check) unless wanted.include?(rel)
          end
        end
        # Each tree is scanned once, right before the first emitter that
        # reads it, and validated before that emitter runs (D218). The helper
        # modules go to the controllers too: a helper_method may not shadow one.
        controllers = ControllerScan.scan_dir("#{root}/app/controllers")
        controller_concerns = ConcernScan.scan_dir("#{root}/app/controllers")
        ExpectScan.check_dirs("#{root}/app", Runner.model_names)
        AnswerScan.check_dirs("#{root}/app", Runner.model_names)
        RailsErrors.check(root)
        # Before a file goes: what an extension cannot work from.
        no_models = Array.new(0) { ValidatedModel.placeholder }
        refused = Extensions.refusal(AppTree.new(root, Cybertrain::Routes.specs, controllers, controller_concerns,
                                                 no_models))
        unless refused.empty?
          puts refused
          return 1
        end
        helper_modules = HelperScan.scan_dir("#{root}/app/helpers")
        validated_controllers =
          ControllerValidation.validate_controllers(controllers, controller_concerns, helper_modules)
        OldOpening.warnings(controllers).each { |line| puts line }
        if RescueNames.any?(controllers, controller_concerns)
          RescueNames.warnings(controllers, controller_concerns, RescueNames.defined_in(root)).each { |line| puts line }
        end
        outputs << ["gen/controllers.rb",
                    ControllersEmitter.emit_validated(validated_controllers, jobs_page, controller_concerns)]
        model_concerns = FormScan.concerns(root)
        FormScan.elsewhere(root).each { |line| puts "warning: #{line}" }
        infos = ModelScan.scan_dir("#{root}/app/models", model_concerns)
        # The form objects (docs/design.md D274), which are no models: what
        # follows about tables is not theirs.
        forms = FormsEmitter.read_forms(root, model_concerns, Runner.model_names)
        declared = FormsEmitter.declared(infos, forms)
        infos = FormsEmitter.models_only(infos, forms)
        ConcernValidation.check_model_concerns(declared, model_concerns)
        outputs << ["gen/concerns.rb", ConcernsEmitter.emit(controllers, controller_concerns, declared, model_concerns,
                                                            CurrentScan.scan_dir("#{root}/app/models"))]
        outputs << ["gen/views.rb", views]
        named = RoutesEmitter.named_routes(Cybertrain::Routes.specs)
        recalls = named.any? { |spec| spec.recalls? }
        names = named.map { |spec| spec.helper_name } + Cybertrain::Routes.direct_names
        asset_routes = HelpersEmitter.asset_route_names(names)
        outputs << ["gen/helpers.rb", HelpersEmitter.emit(helper_modules, recalls, asset_routes)]
        outputs << ["gen/components.rb", ComponentsEmitter.emit(ComponentScan.scan_dir("#{root}/app/components"))]
        jobs = JobScan.scan_dir("#{root}/app/jobs")
        records = job_records(infos)
        scoped = records.select { |name| ModelValidation.default_scope?(name, infos) }
        outputs << ["gen/jobs.rb", JobsEmitter.emit(jobs, records, exact_decimals?, scoped)]
        # gen/recurring.rb while there is a config/recurring.yml (D291).
        recurring_rb = "#{root}/#{RecurringEmitter::PATH}"
        if RecurringEmitter.recurring_file?(root)
          recurring = File.read("#{root}/#{RecurringFile::PATH}")
          outputs << [RecurringEmitter::PATH, RecurringEmitter.recurring_source(recurring, JobScan.queued_names(jobs))]
        elsif File.exist?(recurring_rb) && File.read(recurring_rb).start_with?(RecurringEmitter::HEADER)
          stale_files += remove_file(root, RecurringEmitter::PATH, check)
        end
        # gen/mailers.rb only while app/mailers has a mailer class (D98); a
        # file gen wrote is removed once none is left.
        mailers = MailerScan.scan_dir("#{root}/app/mailers")
        mailers_rb = "#{root}/#{MailersEmitter::PATH}"
        if !mailers.empty?
          arguments = ""
          if !records.empty? && jobs.all? { |info| JobScan.base_only?(info, jobs) }
            arguments = JobsEmitter.arguments_source(records, exact_decimals?, scoped)
          end
          outputs << [MailersEmitter::PATH, MailersEmitter.emit(mailers, MailerPreviewScan.scan_root(root), arguments)]
        elsif File.exist?(mailers_rb) && File.read(mailers_rb).start_with?(MailersEmitter::HEADER)
          stale_files += remove_file(root, MailersEmitter::PATH, check)
        end
        concern_files = Array.new(0) { "" }
        concerns = controller_concerns + model_concerns
        form_files = Array.new(0) { "" }
        FormsEmitter.outputs(root, forms).each do |rel, source|
          outputs << [rel, source]
          form_files << rel
        end
        loaded = LiftedFiles.sources(root, controllers, declared, concerns)
        lifted = LiftedFiles.copied_paths(loaded, concerns)
        LiftedFiles.check_requires(root, lifted, concerns)
        concern_files_of(controller_concerns, model_concerns, lifted).each do |rel, source|
          outputs << [rel, source]
          concern_files << rel
        end
        lifted_files = Array.new(0) { "" }
        LiftedFiles.copies_by_path(loaded, concerns).each do |rel, source|
          outputs << [rel, source]
          lifted_files << rel
        end
        # gen/environments.rb while there are environment files or
        # config/app.rb requires it.
        environments_rb = "#{root}/#{EnvironmentsEmitter::PATH}"
        if EnvironmentsEmitter.wanted?(root)
          outputs << [EnvironmentsEmitter::PATH, EnvironmentsEmitter.emit(root)]
        elsif File.exist?(environments_rb) && File.read(environments_rb).start_with?(EnvironmentsEmitter::HEADER)
          stale_files += remove_file(root, EnvironmentsEmitter::PATH, check)
        end
        # gen/try.rb while the application calls try(:name).
        try_rb = "#{root}/#{TryEmitter::PATH}"
        if !tries.empty?
          outputs << [TryEmitter::PATH, TryEmitter.emit(tries)]
        elsif File.exist?(try_rb) && File.read(try_rb).start_with?(TryEmitter::HEADER)
          stale_files += remove_file(root, TryEmitter::PATH, check)
        end
        # gen/inquiry.rb while it calls `inquiry`.
        inquiry_rb = "#{root}/#{InquiryEmitter::PATH}"
        inquiry = InquiryEmitter.called?(root)
        if inquiry
          outputs << [InquiryEmitter::PATH, InquiryEmitter.emit(InquiryEmitter.scan(root))]
        elsif File.exist?(inquiry_rb) && File.read(inquiry_rb).start_with?(InquiryEmitter::HEADER)
          stale_files += remove_file(root, InquiryEmitter::PATH, check)
        end
        stale = stale_files
        # The schema db/schema.rb loaded, nil without one: gen/test/data.rb
        # and gen/models/<model>.rb per table are written only with it.
        schema = Cybertrain::Schema.current
        # gen/tests.rb, the program `cybertrain test` compiles, whenever
        # test/ exists (a refused bundle is a program that only aborts with
        # the reason: gen itself still succeeds, docs/design.md D83).
        # With a loaded schema gen/test/data.rb is written too (below), and
        # the bundle requires it and clears and loads before every test. A
        # fixture gen cannot load refuses the bundle the same way: a
        # scaffold's test/fixtures/articles.yml comes before the migration
        # that creates its table, and `cybertrain db migrate` runs gen first.
        # So does a test file the class-form rewrite refuses (a broken test
        # must not stop the dev server, db migrate or a build): no copy is
        # written then, and gen/test's copies are left as they are until
        # the file is fixed.
        tests_rb = "#{root}/#{TestsEmitter::PATH}"
        fixture_problem = ""
        test_problem = ""
        test_copies = Array.new(0) { "" }
        # The rows of test/fixtures/*.yml (none while they are refused),
        # scanned once here and used again below, as the models' infos are.
        fixture_rows = Array.new(0) { FixtureScan.empty_row }
        if File.directory?("#{root}/test")
          copy_sources = Array.new(0) { "" }
          test_files = Array.new(0) { TestFile.new("", :top_level, [], [], [], "") }
          test_problem = Runner.test_problem(root, test_copies, copy_sources, test_files)
          test_copies.each_with_index { |rel, k| outputs << [rel, copy_sources[k]] }
          fixture_problem = Runner.fixture_problem(root, infos, test_files, fixture_rows) unless schema.nil?
          bundle = if !test_problem.empty?
                     TestsEmitter.refused_program(test_problem)
                   elsif fixture_problem.empty?
                     TestsEmitter.emit(root, test_files, !schema.nil?, dialect, infos)
                   else
                     TestsEmitter.refused_program(fixture_problem)
                   end
          outputs << [TestsEmitter::PATH, bundle]
        elsif File.exist?(tests_rb) && File.read(tests_rb).start_with?(TestsEmitter::HEADER)
          stale += remove_file(root, TestsEmitter::PATH, check)
        end
        # gen/migrations.rb only once an app has a db/migrate directory (a
        # fixture or test tree with no db/ at all skips it entirely).
        outputs << ["gen/migrations.rb", MigrationsEmitter.emit(root)] if File.directory?("#{root}/db/migrate")
        MigrationsEmitter.passed_over(root).each { |line| puts "warning: #{line}" }
        migration_copies = Array.new(0) { "" }
        RailsMigration.outputs(root).each do |rel, source|
          outputs << [rel, source]
          migration_copies << rel
        end
        task_files = Array.new(0) { "" }
        task_outputs.each do |rel, source|
          outputs << [rel, source]
          task_files << rel
        end
        stale += sweep_concerns(root, concern_files, check)
        stale += sweep_lifted(root, lifted_files, check)
        stale += sweep_forms(root, form_files, check)
        stale += sweep_migrations(root, migration_copies, check)
        stale += sweep_tasks(root, task_files, check)
        stale += sweep_test_copies(root, test_copies, test_problem, check)
        if schema.nil?
          ModelValidation.check_validator_classes(forms.map { |form| form.form_info }, FormsEmitter.class_names(root))
          stale += add_extension_outputs(root, controllers, controller_concerns, no_models, outputs, check)
          outputs << ["gen/console.rb", ConsoleEmitter.emit(Array.new(0) { "" })]
          sync_assets(root, asset_files, check)
          outputs << [PublicEmitter::PATH, PublicEmitter.emit(root, embed_public)]
          outputs.each { |pair| stale += sync_file(root, pair[0], pair[1], check) }
          on_disk = Manifest.rb_files(root, "gen/models")
          stale += sync_file(root, "gen/app.rb", Manifest.emit_with_models(root, on_disk, lifted, infos, model_concerns,
                                                                       controller_concerns, forms, !tries.empty?,
                                                                       inquiry),
                             check)
        else
          # Scan, then the semantic validation, then the emitter (D69): a
          # model that cannot be generated raises before anything is written.
          ModelValidation.check_validator_classes(declared,
                                                  FormsEmitter.class_names(root))
          validated = ModelValidation.validate_all(schema, infos, SchemaPlaces.in_app(root))
          SqlUse.mark(validated, SqlUse.sources(root))
          stale += add_extension_outputs(root, controllers, controller_concerns, validated, outputs, check)
          if File.directory?("#{root}/test")
            # No rows while the fixtures are refused (gen/tests.rb aborts).
            outputs << [TestScan::DATA_FILE, TestDataEmitter.emit(schema, fixture_rows, dialect)]
          end
          models = Array.new(0) { "" }
          ModelsEmitter.outputs_for(validated, dialect).each do |rel, source|
            outputs << [rel, source]
            models << rel.delete_suffix(".rb")
          end
          models = models.sort
          names = Array.new(0) { "" }
          ModelsEmitter.modelled_tables(schema).each { |t| names << ModelsEmitter.class_of(t) }
          joined = ModelValidation.habtm_tables(validated)
          schema.tables.each do |t|
            next if !t.without_id? || joined.include?(t.name)

            puts "skipped #{t.name}: no id column, so no model (reach it with Cybertrain::DB.with)"
          end
          outputs << ["gen/console.rb", ConsoleEmitter.emit(names.sort)]
          sync_assets(root, asset_files, check)
          outputs << [PublicEmitter::PATH, PublicEmitter.emit(root, embed_public)]
          outputs.each { |pair| stale += sync_file(root, pair[0], pair[1], check) }
          stale += sweep_models(root, models, check)
          # The manifest lists the models the schema calls for, not the
          # files on disk, so --check reports it stale alongside them.
          stale += sync_file(root, "gen/app.rb", Manifest.emit_with_models(root, models, lifted, infos, model_concerns,
                                                                       controller_concerns, forms, !tries.empty?,
                                                                       inquiry),
                             check)
        end
        stale > 0 ? 1 : 0
      end

      # Adds the extensions' files to outputs, and removes those gen wrote
      # for them that they no longer want, or that are left of a package's
      # extension that is no longer loaded. Returns the stale count.
      def self.add_extension_outputs(root, controllers, concerns, models, outputs, check)
        # The files that stay, and below those already counted: a path may be
        # listed under two headers.
        seen = Array.new(0) { "" }
        tree = AppTree.new(root, Cybertrain::Routes.specs, controllers, concerns, models)
        Extensions.outputs(tree).each do |rel, source|
          outputs << [rel, source]
          seen << rel
        end
        stale = 0
        Extensions.files.each do |rel, header|
          path = "#{root}/#{rel}"
          next if header == "" || seen.include?(rel) || !File.exist?(path)
          next unless File.read(path).start_with?(header)

          seen << rel
          stale += remove_file(root, rel, check)
        end
        stale
      end

      # The model classes db/schema.rb calls for, none without one.
      def self.model_names
        names = Array.new(0) { "" }
        schema = Cybertrain::Schema.current
        return names if schema.nil?

        ModelNaming.modelled_tables(schema).each { |t| names << ModelNaming.class_of(t) }
        names
      end

      # The classes a job may be given a record of: those of the tables and
      # those that share a table with one (STI).
      def self.job_records(infos)
        names = model_names
        infos.each { |info| names << info.class_name unless info.superclass == "" || names.include?(info.class_name) }
        names
      end

      def self.exact_decimals?
        schema = Cybertrain::Schema.current
        return false if schema.nil?

        schema.tables.any? { |table| table.columns.any? { |column| column.type == :exact_decimal } }
      end

      # "<path>:<line>: partial indexes (where:) are not supported on
      # MySQL" for each add_index with a where: in db/migrate/*.rb and
      # db/schema.rb (paths relative to `root`).
      def self.partial_index_refusals(root)
        paths = Array.new(0) { "" }
        SourceText.ruby_files("#{root}/db/migrate").each { |path| paths << path }
        paths << "#{root}/db/schema.rb" if File.file?("#{root}/db/schema.rb")
        refusals = Array.new(0) { "" }
        paths.each do |path|
          rel = path.delete_prefix("#{root}/")
          Dialect.partial_index_lines(File.read(path)).each do |line|
            refusals << "#{rel}:#{line}: #{Dialect::PARTIAL_INDEX}"
          end
        end
        refusals
      end

      # A gen/concerns file whose concern is gone, and the directories
      # that leaves empty; returns the stale count.
      def self.sweep_concerns(root, concern_files, check)
        stale = 0
        Manifest.rb_files(root, "gen/concerns").each do |f|
          next if concern_files.include?(f + ".rb")

          stale += remove_file(root, f + ".rb", check)
          remove_empty_dirs(root, File.dirname(f), "gen/concerns") unless check
        end
        stale
      end

      # A gen/lifted copy whose file is gone or has nothing to lift any more
      # (only gen's own, by their last line), and the directories that
      # leaves empty; returns the stale count.
      def self.sweep_lifted(root, lifted_files, check)
        stale = 0
        Manifest.rb_files(root, LiftedFiles::DIR).each do |f|
          next if lifted_files.include?(f + ".rb")
          next unless File.read("#{root}/#{f}.rb").include?("#{LiftedFiles::FOOTER}app/")

          stale += remove_file(root, f + ".rb", check)
          remove_empty_dirs(root, File.dirname(f), LiftedFiles::DIR) unless check
        end
        stale
      end

      # A gen/forms file whose form object is gone (only gen's own, by their
      # first line), and the directories that leaves empty; returns the stale
      # count.
      def self.sweep_forms(root, form_files, check)
        stale = 0
        Manifest.rb_files(root, FormsEmitter::DIR).each do |f|
          next if form_files.include?(f + ".rb")
          next unless File.read("#{root}/#{f}.rb").start_with?(FormsEmitter::HEADER)

          stale += remove_file(root, f + ".rb", check)
          remove_empty_dirs(root, File.dirname(f), FormsEmitter::DIR) unless check
        end
        stale
      end

      # A gen/migrate copy whose migration is gone or is no longer one of
      # Rails' (only gen's own, by their last line), and the directory when that leaves it empty; returns the stale
      # count.
      def self.sweep_migrations(root, migration_copies, check)
        stale = 0
        Manifest.rb_files(root, RailsMigration::DIR).each do |f|
          next if migration_copies.include?(f + ".rb")
          next unless File.read("#{root}/#{f}.rb").include?(RailsMigration::FOOTER)

          stale += remove_file(root, f + ".rb", check)
          remove_empty_dirs(root, File.dirname(f), RailsMigration::DIR) unless check
        end
        stale
      end

      # A gen/tasks copy whose .rake file is gone (only gen's own: their last
      # line is TaskScan::FOOTER), and the directories that leaves empty;
      # returns the stale count.
      def self.sweep_tasks(root, task_files, check)
        stale = 0
        Manifest.rb_files(root, TaskScan::OUT_DIR).each do |f|
          next if task_files.include?(f + ".rb")
          next unless File.read("#{root}/#{f}.rb").include?(TaskScan::FOOTER)

          stale += remove_file(root, f + ".rb", check)
          remove_empty_dirs(root, File.dirname(f), TaskScan::OUT_DIR) unless check
        end
        stale
      end

      # A gen/test copy whose test file is gone or no longer class form
      # (none is swept while the rewrite refuses test/, and only gen's own
      # copies are), then gen/test/data.rb once test/ itself is gone;
      # returns the stale count.
      def self.sweep_test_copies(root, test_copies, test_problem, check)
        stale = 0
        Manifest.rb_files(root, "gen/test").each do |f|
          next unless test_problem.empty?
          next if test_copies.include?(f + ".rb") || f + ".rb" == TestScan::DATA_FILE
          next unless File.read("#{root}/#{f}.rb").include?("#{TestScan::FOOTER}test/")

          stale += remove_file(root, f + ".rb", check)
          remove_empty_dirs(root, File.dirname(f), "gen/test") unless check
        end
        if !File.directory?("#{root}/test") && File.exist?("#{root}/#{TestScan::DATA_FILE}")
          stale += remove_file(root, TestScan::DATA_FILE, check)
          remove_empty_dirs(root, "gen/test", "gen/test") unless check
        end
        stale
      end

      # A gen/models file whose table is gone from the schema; returns the
      # stale count.
      def self.sweep_models(root, models, check)
        stale = 0
        Manifest.rb_files(root, "gen/models").each do |f|
          stale += remove_file(root, f + ".rb", check) unless models.include?(f)
        end
        stale
      end

      # Why the class-form rewrite refuses root's test/ ("<path>:<line>:
      # ...", "" when it does not). The tree is read once (TestScan.prepare)
      # for both: when it is not refused, the copies go into rels and
      # sources ("gen/test/..." and its text, in scan order) and the
      # scanned files into files; when it is, all three stay empty.
      # @return [String]
      def self.test_problem(root, rels, sources, files)
        problem = ""
        begin
          tree = TestScan.prepare(root)
          copies = TestScan.copies_of(tree)
          found = TestScan.scan_tree(tree)
          copies.each do |rel, source|
            rels << rel
            sources << source
          end
          found.each { |f| files << f }
        rescue ArgumentError => e
          problem = e.message
        end
        problem
      end

      # Why test/fixtures/*.yml cannot be loaded, "<path>:<line>: ..." ("" when
      # they can): FixtureScan's refusals and its accessor clashes. The schema
      # is loaded (Schema.current). When they can, their rows are appended to
      # `rows` (one scan for the check and for gen/test/data.rb).
      # @return [String]
      def self.fixture_problem(root, infos, files, rows)
        problem = ""
        begin
          found = FixtureScan.scan(root, Cybertrain::Schema.current, infos)
          FixtureScan.refuse_accessor_clashes(found, files)
          found.each { |r| rows << r }
        rescue ArgumentError => e
          problem = e.message
        end
        problem
      end

      # gen/concerns.rb from root's own scans. run does not go through
      # here: it scans app/controllers, their concerns, app/helpers and
      # app/models once each and hands the results to every emitter that
      # reads them. This and concern_modules are what the tests call for
      # one output.
      def self.concerns_source(root)
        ControllerScan.use_root(root)
        model_concerns = FormScan.concerns(root)
        infos = ModelScan.scan_dir("#{root}/app/models", model_concerns)
        forms = FormsEmitter.read_forms(root, model_concerns, Runner.model_names)
        infos = FormsEmitter.declared(infos, forms)
        ConcernValidation.check_model_concerns(infos, model_concerns)
        ConcernsEmitter.emit(ControllerScan.scan_dir("#{root}/app/controllers"), ConcernScan.scan_dir("#{root}/app/controllers"),
                             infos, model_concerns,
                             CurrentScan.scan_dir("#{root}/app/models"))
      end

      # gen/assets.rb's source from root's scanned assets; public/assets is
      # left alone (sync_assets). `views` is the embedded gen/views.rb of an
      # --embed-views run, "" otherwise.
      def self.assets_output(root, files, views)
        AssetsEmitter.emit(files, importmap_pins(root, files), views)
      end

      # Without check, brings public/assets up to date, its log lines
      # printed.
      def self.sync_assets(root, files, check)
        return nil if check

        AssetsEmitter.sync_public(root, files).each { |line| puts line }
        nil
      end

      # gen/locales.rb's source: root/config/locales merged.
      def self.locales_source(root)
        LocalesEmitter.emit(LocaleScan.scan(root), "Gen::Locales", true)
      end

      # gen/assets.rb's source, public/assets left alone.
      def self.assets_source(root)
        assets_output(root, AssetScan.scan(root), "")
      end

      # The pins of root/config/importmap.rb (none without the file).
      def self.importmap_pins(root, files)
        path = "#{root}/#{ImportmapReader::PATH}"
        return Array.new(0) { ImportmapPin.new("", "", false) } unless File.exist?(path)

        ImportmapReader.read(File.read(path), files)
      end

      # gen/concerns/<path under app/> => source, for the concerns of
      # app/controllers then those of app/models.
      def self.concern_files_of(controller_concerns, model_concerns, lifted)
        out = ConcernsEmitter.module_files(controller_concerns, lifted)
        ConcernsEmitter.module_files(model_concerns, lifted).each { |rel, source| out[rel] = source }
        out
      end

      # concern_files_of from root's own scans (see concerns_source).
      def self.concern_modules(root)
        ControllerScan.use_root(root)
        concern_files_of(ConcernScan.scan_dir("#{root}/app/controllers"), FormScan.concerns(root),
                         Manifest.lifted_files(root))
      end

      # Deletes a generated file that should no longer exist (with `check`,
      # reports it); returns 1 when stale.
      def self.remove_file(root, rel, check)
        if check
          puts "stale: #{rel}"
          1
        else
          File.delete("#{root}/#{rel}")
          puts "removed #{rel}"
          0
        end
      end

      # Removes root/rel and each parent of it that is left empty, up to
      # and including root/stop (gen/concerns goes too when no concern is
      # left).
      def self.remove_empty_dirs(root, rel, stop)
        dir = rel
        while dir == stop || dir.start_with?("#{stop}/")
          path = "#{root}/#{dir}"
          break unless File.directory?(path) && Dir.children(path).empty?

          Dir.rmdir(path)
          puts "removed #{dir}/"
          dir = File.dirname(dir)
        end
        nil
      end

      # Writes (or with `check`, compares) one generated file; returns 1 when stale.
      def self.sync_file(root, rel, source, check)
        path = "#{root}/#{rel}"
        current = File.exist?(path) ? File.read(path) : ""
        if current == source
          puts "identical #{rel}" unless check
          0
        elsif check
          puts "stale: #{rel}"
          1
        else
          SourceText.make_dirs(File.dirname(path))
          File.write(path, source)
          puts "wrote #{rel}"
          0
        end
      end
    end
  end
end
