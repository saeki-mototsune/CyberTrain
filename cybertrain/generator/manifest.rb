require "cybertrain/generator/source_text"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/lifted_files"
require "cybertrain/generator/recurring_emitter"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_places"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/mailer_lift"
require "cybertrain/generator/mailer_scan"
require "cybertrain/generator/task_scan"
require "cybertrain/generator/try_emitter"
require "cybertrain/generator/inquiry_emitter"
require "cybertrain/generator/mailer_preview_scan"
require "cybertrain/generator/extension"
require "cybertrain/generator/forms_emitter"
require "cybertrain/generator/rails_errors"
require "cybertrain/generator/sql_use"

module Cybertrain
  module Gen
    # Writes gen/app.rb, the one file an app's binaries require to load
    # everything: Object#try (gen/try.rb, TryEmitter, while the application
    # calls `try(:name)`), the questions of `inquiry` (gen/inquiry.rb,
    # InquiryEmitter, while it calls that), the classes above the models (ApplicationRecord), generated
    # models, routes, assets, the embedded public/ and
    # locales, the app's helpers and components with their generated tables,
    # the console tables, the generated controllers, then the app's
    # validators (app/validators, and those of app/models) and own models, jobs
    # (application_job first) with their generated half (gen/jobs.rb),
    # mailers (app/mailers, application_mailer first, then gen/mailers.rb
    # when there is a mailer class) and controllers (application_controller
    # first), then gen/concerns.rb, what the extensions load (Extension)
    # and last the tasks, gen/tasks/*.rb
    # (TaskScan: lib/tasks/*.rake, rewritten), and gen/recurring.rb
    # (RecurringEmitter: config/recurring.yml), which may call any of them.
    # The other concerns (app/models/concerns, app/controllers/concerns) come
    # before the models and the controllers that include them, loaded from
    # gen/concerns/<path under app/> (ConcernsEmitter.module_files: their
    # `included` and `class_methods` blocks blanked, spikes/NOTES.md rule
    # 92); a file of a concerns directory that opens no module is loaded
    # from app/ after them. A controller or a model with a rewritten copy
    # is loaded from it, gen/lifted/** (LiftedFiles). When a job's retry_on /
    # discard_on names a framework exception class, the file defining it
    # is required first (the job's class body evaluates the constant, and
    # `require "cybertrain/core"` loads neither the mailer nor the HTTP
    # client; `require "cybertrain"` loads both, the HTTP client through
    # the telemetry sender, cybertrain/telemetry).
    # When a model declares `encrypts`, it
    # first sets Config.encryption_required, so boot fails without
    # CYBERTRAIN_ENCRYPTION_KEY (cybertrain/encryptor, and with it openssl,
    # is in every program: `require "cybertrain"` loads it for the
    # encrypted session).
    module Manifest
      def self.emit(root)
        emit_with_models(root, rb_files(root, "gen/models"))
      end

      # The same manifest, listing `model_files` ("gen/models/post", sorted)
      # instead of whatever gen/models holds on disk: Runner passes the
      # files the schema calls for, so --check sees a manifest change for a
      # table that was added or dropped before gen/models is rewritten.
      # `lifted`: the controllers, models ("app/models/x.rb") and jobs that have a
      # copy under gen/lifted. `models` and the two lists of concerns: what
      # the scans of app/ answer, which Runner has. `tries`, `inquiry`:
      # whether there is a gen/try.rb and a gen/inquiry.rb.
      def self.emit_with_models(root, model_files, lifted = lifted_files(root),
                                models = ModelScan.scan_dir("#{root}/app/models"),
                                concerns_of_models = FormScan.concerns(root),
                                concerns_of_controllers = ConcernScan.scan_dir("#{root}/app/controllers"),
                                forms = FormsEmitter.read_forms(root, concerns_of_models, model_names(model_files)),
                                tries = !TryEmitter.scan(root, Array.new(0) { "" }).empty?,
                                inquiry = InquiryEmitter.called?(root))
        lines = []
        places = ModelPlaces.scan_dir("#{root}/app/models")
        # Object#try, which any file below may call while it loads.
        lines << "try" if tries
        lines << "inquiry" if inquiry
        model_concerns = concern_files(root, concerns_of_models)
        form_paths = forms.map { |form| relative(root, form.form_file.form_path) }
        # The abstract classes (ModelBases) before the generated models that
        # inherit from them, each after the concerns it includes.
        base_files(root, models, concerns_of_models).each do |f|
          lines << (model_concerns.include?(f) ? "concerns/#{f.delete_prefix("app/")}" : app_line(f, lifted))
        end
        bases = lines.dup
        # Written between the abstract classes and the models.
        opened = ModelPlaces.classes_opened(places, model_names(model_files)).join
        model_files.each { |f| lines << f.delete_prefix("gen/") }
        forms.each { |form| lines << FormsEmitter.path_of(root, form).delete_prefix("gen/").delete_suffix(".rb") }
        lines << "routes"
        lines << "assets"
        lines << "public"
        lines << "locales"
        # The helper modules before gen/helpers (ApplicationHelpers
        # includes them), the component classes before gen/components
        # (which reopens them), ApplicationComponent first.
        rb_files(root, "app/helpers").each { |f| lines << "../#{f}" }
        lines << "helpers"
        components = rb_files(root, "app/components")
        base = "app/components/application_component"
        lines << "../#{base}" if components.include?(base)
        components.each { |f| lines << "../#{f}" unless f == base }
        lines << "components"
        lines << "console"
        lines << "controllers"
        # The app's validator classes (Rails' app/validators), which the
        # generated models call by name (D145).
        # A validator that subclasses another app validator loads after it.
        validators = validator_files(root)
        validators.each { |f| lines << "../#{f}" }
        model_concerns.each do |f|
          line = "concerns/#{f.delete_prefix("app/")}"
          lines << line unless bases.include?(line)
        end
        loose = loose_files(root, "app/models", model_concerns)
        loose.each { |f| lines << "../#{f}" }
        rb_files(root, "app/models").each do |f|
          next if model_concerns.include?(f) || loose.include?(f) || validators.include?(f) || form_paths.include?(f)

          line = app_line(f, lifted)
          lines << line unless bases.include?(line)
        end
        # app/forms once it has a form object, the other files first; then the
        # form objects, each after the one it inherits from.
        if FormScan.forms_folder?(root, forms.map { |form| form.form_file })
          rb_files(root, "app/forms").each do |f|
            lines << "../#{f}" unless form_paths.include?(f) || model_concerns.include?(f)
          end
        end
        form_paths.each { |f| lines << app_line(f, lifted) }
        jobs = rb_files(root, "app/jobs")
        job_base = "app/jobs/application_job"
        jobs.each { |f| lines << app_line(f, lifted) if JobLift.concern?(f) }
        lines << app_line(job_base, lifted) if jobs.include?(job_base)
        jobs.each { |f| lines << app_line(f, lifted) unless f == job_base || JobLift.concern?(f) }
        lines << "jobs"
        # The mailers (app/mailers, as Rails lays them out): modules whose
        # methods build a Cybertrain::MailMessage, and mailer classes
        # (application_mailer first) with their generated half
        # (gen/mailers.rb, written while there is one, D98), called from
        # controllers and jobs.
        mailers = rb_files(root, "app/mailers")
        mailer_base = "app/mailers/application_mailer"
        mailers.each { |f| lines << app_line(f, lifted) if MailerLift.concern?(f) }
        lines << app_line(mailer_base, lifted) if mailers.include?(mailer_base)
        mailers.each { |f| lines << app_line(f, lifted) unless f == mailer_base || MailerLift.concern?(f) }
        mailer_classes = mailer_classes?(root)
        # The mailer previews (test/mailers/previews, D156), whose
        # registrations end gen/mailers.rb.
        MailerPreviewScan.files(root).each { |f| lines << "../#{f}" } if mailer_classes
        lines << "mailers" if mailer_classes
        # The concerns before the classes that include them, each after
        # the concerns it includes.
        concerns = concern_files(root, concerns_of_controllers)
        concerns.each { |f| lines << "concerns/#{f.delete_prefix("app/")}" }
        loose_controllers = loose_files(root, "app/controllers", concerns)
        loose_controllers.each { |f| lines << "../#{f}" }
        controllers = rb_files(root, "app/controllers")
        first = "app/controllers/application_controller"
        lines << app_line(first, lifted) if controllers.include?(first)
        controllers.each do |f|
          next if f == first || concerns.include?(f) || loose_controllers.include?(f)

          lines << app_line(f, lifted)
        end
        # Last: it reopens the application's classes (concerns, plan
        # decision 8).
        lines << "concerns"
        # What the extensions add: their files may name any class above.
        Extensions.loads(root).each { |file| lines << file }
        # The tasks (lib/tasks/*.rake as gen/tasks/*.rb, TaskScan, D141):
        # their bodies call the models and the jobs.
        TaskScan.rake_files(root).each do |rel|
          lines << TaskScan.output_path(rel).delete_prefix("gen/").delete_suffix(".rb")
        end
        lines << "recurring" if RecurringEmitter.recurring_file?(root)

        out = +"# Generated by `spin run gen`. Do not edit.\n"
        if models.any? { |info| !info.encrypted.empty? }
          out << "# A model declares `encrypts`: boot requires CYBERTRAIN_ENCRYPTION_KEY.\n"
          out << "Cybertrain::Config.encryption_required = true\n"
        end
        framework_specs(root, models).each { |spec| out << "require \"#{spec}\"\n" }
        out << "require \"cybertrain/form_object\"\n" unless forms.empty?
        out << SqlUse.readers(SqlUse.selected_names(SqlUse.sources(root)))
        # The models name it, and no file of the application defines it.
        if ModelBases.missing_application?(models)
          out << "class ApplicationRecord < Cybertrain::Model\nend\n"
        end

        JobScan.missing_namespaces(root, JobScan.class_names(root) + MailerScan.class_names(root)).each do |name|
          out << "module #{name}\nend\n"
        end
        ModelPlaces.modules_opened(places, model_names(model_files)).each { |text| out << text }
        lines.each_with_index do |l, n|
          out << opened if n == bases.size
          l = app_line(l.delete_prefix("../"), lifted) if l.start_with?("../app/")
          out << "require_relative \"#{l}\"\n"
        end
        out
      end

      # The file a controller or a model is loaded from, as gen/app.rb writes
      # it.
      def self.app_line(file, lifted)
        return "../#{file}" unless lifted.include?("#{file}.rb")

        LiftedFiles.path_of(file).delete_prefix("gen/")
      end

      # The files under root that have a copy, from root's own scan.
      def self.lifted_files(root)
        controllers = "#{root}/app/controllers"
        models = "#{root}/app/models"
        concerns = FormScan.concerns(root)
        infos = ModelScan.scan_dir(models, concerns)
        forms = FormsEmitter.read_forms(root, concerns, model_names(rb_files(root, "gen/models")))
        infos = FormsEmitter.declared(infos, forms)
        concerns = ConcernScan.scan_dir(controllers) + concerns
        LiftedFiles.copied_paths(LiftedFiles.sources(root, ControllerScan.scan_dir(controllers), infos, concerns),
                                 concerns)
      end

      # The classes of "gen/models/post".
      def self.model_names(model_files)
        model_files.map { |f| Inflector.camelize(f.delete_prefix("gen/models/")) }
      end

      # The framework files gen/app.rb requires, whatever bin/NAME.rb does:
      # the jobs' exception classes' and the mailer classes' base, then what
      # the extensions name.
      # @param root [String]
      # @param models [Array<ModelInfo>] those of root/app/models
      # @return [Array<String>]
      def self.framework_specs(root, models = ModelScan.scan_dir("#{root}/app/models"))
        out = Array.new(0) { "" }
        JobScan.framework_files(JobScan.scan_dir("#{root}/app/jobs")).each { |file| out << "cybertrain/#{file}" }
        # Mailer classes inherit Cybertrain::Mailer::Base, which renders
        # views and so is not part of cybertrain/mailer (D98).
        mailers = MailerScan.scan_dir("#{root}/app/mailers")
        out << "cybertrain/mailer/base" unless mailers.empty?
        out << "cybertrain/action_mailer" if mailers.any? { |info| info.mailer_super.delete_prefix("::") == "ActionMailer::Base" }
        MailerScan.framework_files(mailers).each { |file| out << "cybertrain/#{file}" unless out.include?("cybertrain/#{file}") }
        RailsErrors.framework_specs(root).each { |spec| out << spec }
        SqlUse.framework_specs(SqlUse.sources(root)).each { |spec| out << spec }
        Extensions.requires(root).each { |spec| out << spec }
        out
      end

      def self.mailer_classes?(root) = !MailerScan.scan_dir("#{root}/app/mailers").empty?

      # The files of the abstract classes among infos (ModelScan.scan_dir),
      # each after those of the concerns it includes and of the class it
      # inherits from. `concerns`: those of the models.
      def self.base_files(root, infos, concerns)
        files = Array.new(0) { "" }
        ModelBases.parents_first(infos).each do |info|
          ConcernScan.expand(info.concern_names, concerns).each do |c|
            rel = relative(root, c.concern_file)
            files << rel unless files.include?(rel)
          end
          files << relative(root, info.file)
        end
        files
      end

      # "app/models/post" for root/app/models/post.rb, sorted.
      def self.rb_files(root, dir)
        SourceText.ruby_files("#{root}/#{dir}").map { |path| relative(root, path) }
      end

      # The files of root/app/validators, sorted, and those of app/models that
      # hold a validator, each after the files that define the classes its
      # classes subclass (`class A < B`).
      def self.validator_files(root)
        files = rb_files(root, "app/validators")
        rb_files(root, "app/models").each { |f| files << f if validator_file?("#{root}/#{f}.rb") }
        defines = Array.new(0) { "" }
        parents = Array.new(0) { "" }
        files.each do |f|
          own = +""
          up = +""
          SourceText.ruby_text("#{root}/#{f}.rb").each_line do |raw|
            line = raw.strip
            name = ModelScan.class_name_in(line)
            next if name == ""

            own << " #{name.split("::").last} "
            at = line.index("<")
            next if at.nil?

            parent = ModelScan.class_name_in("class " + line[at + 1, line.size - at - 1].to_s.strip)
            up << " #{parent.split("::").last} " unless parent == ""
          end
          defines << own
          parents << up
        end
        ordered = Array.new(0) { "" }
        until ordered.size == files.size
          before = ordered.size
          files.each_with_index do |f, i|
            next if ordered.include?(f)

            waiting = false
            files.each_with_index do |g, j|
              next if j == i || ordered.include?(g)

              parents[i].split(" ").each { |p| waiting = true if defines[j].include?(" #{p} ") }
            end
            ordered << f unless waiting
          end
          # A cycle: the rest in name order.
          files.each { |f| ordered << f unless ordered.include?(f) } if ordered.size == before
        end
        ordered
      end

      # Whether the first class of a file is a validator, by its superclass's
      # name (a model may hold one of its own below).
      def self.validator_file?(path)
        SourceText.ruby_text(path).each_line do |raw|
          line = raw.strip
          return line.match?(/\A[^#]*<\s*[\w:]*Validator\b/) if ModelScan.class_name_in(line) != ""
        end
        false
      end

      def self.relative(root, path)
        base = "#{root}/"
        rel = path.start_with?(base) ? path[base.size, path.size - base.size].to_s : path
        rel.delete_suffix(".rb")
      end

      # The files of the concerns `infos` (ConcernScan.scan_dir), each after
      # the concerns it includes (ConcernScan.expand, depth first).
      def self.concern_files(root, infos)
        names = Array.new(0) { "" }
        infos.each { |c| names << c.concern_name }
        files = Array.new(0) { "" }
        ConcernScan.expand(names, infos).each do |c|
          rel = relative(root, c.concern_file)
          files << rel unless files.include?(rel)
        end
        files
      end

      # The files of root/dir/concerns that are not concerns (they open no
      # module), sorted.
      def self.loose_files(root, dir, concerns)
        files = Array.new(0) { "" }
        rb_files(root, "#{dir}/concerns").each { |f| files << f unless concerns.include?(f) }
        files
      end
    end
  end
end
