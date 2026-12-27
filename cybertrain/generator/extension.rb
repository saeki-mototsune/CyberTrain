# Cybertrain::Gen::Extension and Cybertrain::Gen::Extensions -- how a spin
# package adds to what `spin run gen` writes. The package's file under
# cybertrain/generator/ defines a subclass and, at its end, registers one
# instance; the application names that file in bin/gen.rb, after
# `require "cybertrain/generator"`. gen reads no list of packages: Spinel
# loads no file by a name found at run time, so the require line is what
# puts an extension into gen.
#
# The shape is Cybertrain::Feature's (cybertrain/feature.rb), for the same
# reasons: one return type per hook name, in the base and every override,
# and names no other class of the framework defines (spikes/NOTES.md rules
# 10, 34, 41); the instance is registered outside the class body, and no
# block is stored on one (rule 88).
require "cybertrain/generator/routes_dsl"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/concern_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/dialect"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/source_text"
require "cybertrain/generator/task_scan"
require "cybertrain/feature_catalog"

module Cybertrain
  module Gen
    # The application as gen has read it, for an extension's hooks. Its
    # Arrays are gen's own, to be read and not changed.
    class AppTree
      # The application's directory, as gen was given it (".").
      # @return [String]
      attr_reader :tree_root
      # The drawn routes, in their order.
      # @return [Array<RouteSpec>]
      attr_reader :tree_specs
      # The classes of app/controllers.
      # @return [Array<ControllerInfo>]
      attr_reader :tree_controllers
      # The concerns of app/controllers.
      # @return [Array<ConcernInfo>]
      attr_reader :tree_concerns
      # The models of the schema's tables; none without a schema, and none
      # in Extension#extension_refusal, which is asked before they are read.
      # @return [Array<ValidatedModel>]
      attr_reader :tree_models

      def initialize(root, specs, controllers, concerns, models)
        @tree_root = root
        @tree_specs = specs
        @tree_controllers = controllers
        @tree_concerns = concerns
        @tree_models = models
      end
    end

    # The base of every extension. Each hook answers its type's "nothing";
    # override what the extension needs, with the same parameters and the
    # same return type.
    class Extension
      # What the extension is registered as ("agent").
      # @return [String]
      def extension_name = ""

      # Why gen must stop, in one line; "" for no reason. Asked once a run,
      # with --check too, before anything is written or removed. Every reason
      # to stop belongs here: #extension_outputs is asked after files that
      # are out of date were removed.
      # @param tree [AppTree]
      # @return [String]
      def extension_refusal(tree) = ""

      # The files the extension writes for this application: [path, source]
      # of each, the path relative to the application.
      # @param tree [AppTree]
      # @return [Array<Array<String>>]
      def extension_outputs(tree) = Array.new(0) { ["", ""] }

      # Every file the extension may write: [path, header] of each. gen
      # removes one that starts with its header and is not among
      # #extension_outputs (with --check, reports it); a file without the
      # header is the application's own and stays, as every file does whose
      # header here is "".
      # @return [Array<Array<String>>]
      def extension_files = Array.new(0) { ["", ""] }

      # What gen/app.rb requires of the framework or a package
      # ("cybertrain/agent"), after gen's own.
      # @param root [String] the application's directory
      # @return [Array<String>]
      def extension_requires(root) = Array.new(0) { "" }

      # The files gen/app.rb loads with require_relative, so relative to
      # gen/ ("agent" for gen/agent.rb): after gen/concerns.rb, before the
      # tasks.
      # @param root [String] the application's directory
      # @return [Array<String>]
      def extension_loads(root) = Array.new(0) { "" }
    end

    # The registered extensions, and each hook asked of each of them in the
    # order they registered, which is the order of bin/gen.rb's lines.
    module Extensions
      # A constant, which Spinel roots for the collector (NOTES rule 64),
      # seeded with the element type and emptied (rule 9).
      ALL = Array.new(0) { Extension.new }

      # Adds `extension` unless one of its name is registered.
      # @param extension [Extension]
      # @return [Boolean] whether it was added
      def self.register_extension(extension)
        return false if extension_loaded?(extension.extension_name)

        ALL << extension
        true
      end

      # The files of the packages' extensions, [path, header]: gen removes one
      # an application still has after it gave the extension up, when nothing
      # is loaded that knows the file, or when the package has worded its own
      # header anew since. The header is what every file of gen's begins with.
      PACKAGE_FILES = [
        ["gen/agent.rb", "# Generated by `spin run gen`"],
        ["gen/mailboxes.rb", "# Generated by `spin run gen`"]
      ].freeze

      # The files of the package cybertrain-mailbox an application may require
      # by hand, each with those below it.
      MAIL_FILES = ["cybertrain/mailbox", "cybertrain/inbound_mail"].freeze

      # Where an application's Ruby is.
      APP_DIRS = ["app", "bin", "config", "lib", "test"].freeze

      # Whether an extension named `name` is registered.
      # @param name [String]
      # @return [Boolean]
      def self.extension_loaded?(name)
        ALL.each { |extension| return true if extension.extension_name == name }
        false
      end

      # Why gen must stop before it writes or removes anything: the
      # application uses a package's subsystem and the extension that writes
      # gen's part of it is not loaded. A route with `agent:` (the option is
      # the framework's, so without this line gen would leave the routes marked
      # and write nothing for them), or what receives mail (mail_use), whose
      # classes only the package has. "" when nothing is missing.
      # @param root [String] the application's directory
      # @return [String]
      def self.missing(root)
        if Cybertrain::Routes.agent_routes? && !extension_loaded?("agent")
          return "config/routes.rb: agent: needs #{FeatureCatalog.gen_requirement("agent")}"
        end
        return "" if extension_loaded?("mailbox")

        use = mail_use(root)
        use == "" ? "" : "#{use} needs #{FeatureCatalog.gen_requirement("mailbox")}"
      end

      # What of the application receives mail, as `PATH: WHAT`: a .rb file
      # under app/mailboxes ("app/mailboxes:"), an error of the package that a
      # job's policy names, for which gen/app.rb requires its file, or a
      # require of one of MAIL_FILES. "" for none. `cybertrain update` adds the
      # package for the same uses (CLI::PackageMigration::MOVES).
      # @param root [String]
      # @return [String]
      def self.mail_use(root)
        return "app/mailboxes:" unless SourceText.ruby_files("#{root}/app/mailboxes").empty?

        use = mail_policy(root)
        use == "" ? mail_require(root) : use
      end

      # @return [String] `app/jobs/x_job.rb: Cybertrain::InboundMail::TooLarge`
      def self.mail_policy(root)
        dir = "#{root}/app/jobs"
        # Most applications have none of the names, and are not scanned twice.
        named = SourceText.ruby_files(dir).any? do |path|
          text = File.binread(path)
          JobScan::PACKAGE_ERRORS.any? { |pair| text.include?(pair[0]) }
        end
        return "" unless named

        JobScan.scan_dir(dir).each do |info|
          info.policies.each do |policy|
            JobScan::PACKAGE_ERRORS.each do |pair|
              return "#{info.file.delete_prefix("#{root}/")}: #{pair[0]}" if pair[0] == policy.exception_class
            end
          end
        end
        ""
      rescue JobScan::Error
        # A job gen cannot read stops it in its turn.
        ""
      end

      # @return [String] `lib/x.rb: require "cybertrain/inbound_mail"`
      def self.mail_require(root)
        APP_DIRS.each do |dir|
          files = SourceText.ruby_files("#{root}/#{dir}")
          TaskScan.rake_files(root).each { |rel| files << "#{root}/#{rel}" } if dir == "lib"
          files.each do |path|
            text = File.binread(path)
            next unless MAIL_FILES.any? { |file| text.include?(file) }

            Dialect.framework_requires(text).each do |spec|
              next unless MAIL_FILES.any? { |file| spec == file || spec.start_with?("#{file}/") }

              return "#{path.delete_prefix("#{root}/")}: require \"#{spec}\""
            end
          end
        end
        ""
      end

      # What the file `path` (bin/gen.rb) requires of a package and did not
      # get: "PATH: require ... needs the package ..." for the line of
      # FeatureCatalog::GEN_LINES whose file `message`, a LoadError's, says
      # cannot be loaded; "" for another file, one the package itself misses
      # among them, when `path` has no such line, and without `path`.
      # @param path [String]
      # @param message [String]
      # @return [String]
      def self.unloaded(path, message)
        return "" unless File.file?(path)

        specs = Dialect.framework_requires(File.read(path))
        FeatureCatalog::GEN_LINES.each do |row|
          next if !specs.include?(row[1]) || extension_loaded?(row[0])
          next unless message.end_with?(" -- #{row[1]}")

          return "#{path}: #{FeatureCatalog.gen_line_requirement(row[0])}"
        end
        ""
      end

      # The first extension's refusal; "" when none has one.
      # @param tree [AppTree]
      # @return [String]
      def self.refusal(tree)
        ALL.each do |extension|
          text = extension.extension_refusal(tree)
          return text unless text == ""
        end
        ""
      end

      # @param tree [AppTree]
      # @return [Array<Array<String>>] [path, source] of each file to write
      def self.outputs(tree)
        out = Array.new(0) { ["", ""] }
        ALL.each { |extension| extension.extension_outputs(tree).each { |pair| out << pair } }
        out
      end

      # @return [Array<Array<String>>] [path, header] of each file one may
      #   write, then PACKAGE_FILES, so a path may be there twice
      def self.files
        out = Array.new(0) { ["", ""] }
        ALL.each { |extension| extension.extension_files.each { |pair| out << pair } }
        PACKAGE_FILES.each { |pair| out << pair }
        out
      end

      # @param root [String]
      # @return [Array<String>]
      def self.requires(root)
        out = Array.new(0) { "" }
        ALL.each { |extension| extension.extension_requires(root).each { |spec| out << spec } }
        out
      end

      # @param root [String]
      # @return [Array<String>]
      def self.loads(root)
        out = Array.new(0) { "" }
        ALL.each { |extension| extension.extension_loads(root).each { |file| out << file } }
        out
      end
    end
  end
end
