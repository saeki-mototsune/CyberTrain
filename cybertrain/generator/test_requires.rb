require "cybertrain/feature_catalog"
require "cybertrain/generator/code_view"
require "cybertrain/generator/dialect"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/manifest"
require "cybertrain/generator/source_text"
require "cybertrain/generator/view_requires"

module Cybertrain
  module Gen
    # What gen/tests.rb requires of the framework (docs/design.md D219):
    # the lines of bin/NAME.rb, so that the test program compiles what the
    # application compiles and a missing subsystem line fails the test that
    # reaches the subsystem, and the test helpers of the subsystems those lines load
    # (cybertrain/test_help/<line>). A require cannot depend on another at
    # run time under Spinel, so gen writes each line.
    #
    # bin/NAME.rb is read as Dialect reads it. Without the file, or
    # with none of the four entries in it (its requires are in a file it
    # loads), gen cannot tell what the application compiles: the
    # program requires all of the framework, and a package's subsystem, which
    # is not in that, when bin/NAME.rb or a file it loads has its line.
    module TestRequires
      # The subsystems that have test helpers, in the order their files are
      # required: [name, what a test names of them, the other files that
      # define those].
      HELPERS = [
        ["rate_limit", "", ""],
        ["jobs", "assert_enqueued_jobs assert_no_enqueued_jobs assert_enqueued_with perform_enqueued_jobs clear_enqueued_jobs " \
                 "assert_performed_jobs assert_no_performed_jobs assert_performed_with ActiveJob::TestCase ActiveJob::TestHelper",
         "cybertrain/test/jobs cybertrain/test/mail cybertrain/test/mail/later"],
        ["mailer", "assert_emails assert_no_emails capture_emails ActionMailer::TestCase ActionMailer::TestHelper",
         "cybertrain/test/mail cybertrain/test/mail/deliveries cybertrain/test/mail/later"],
        ["mailer/later", "assert_enqueued_emails assert_no_enqueued_emails assert_enqueued_email_with deliver_enqueued_emails",
         "cybertrain/test/mail cybertrain/test/mail/later"],
        ["streams", "assert_broadcasts assert_no_broadcasts assert_turbo_stream", "cybertrain/test/broadcasts"],
        ["telemetry", "TelemetryReceiver", "cybertrain/test/telemetry_receiver"]
      ].freeze

      HELP = "cybertrain/test_help".freeze

      # The specs gen/tests.rb requires, in order: the framework's, then
      # cybertrain/test_help and the subsystems' helpers.
      # @param root [String]
      # @param dialect [Cybertrain::Gen::Dialect::Spec]
      # @param models [Array<Cybertrain::Gen::ModelInfo>]
      # @return [Array<String>]
      def self.program_specs(root, dialect, models = ModelScan.scan_dir("#{root}/app/models"))
        out = bin_specs(root)
        whole = out.empty? || out.include?(FeatureCatalog::EVERYTHING) || out.include?(FeatureCatalog::EVERYTHING_MYSQL)
        if out.empty?
          out << dialect.entry
          package_specs(root).each { |spec| out << spec }
        end
        out << HELP
        out << "#{HELP}/all" if whole
        loaded = loaded_names(root, out, models)
        HELPERS.each do |row|
          next if whole && in_all?(row[0])

          out << "#{HELP}/#{row[0]}" if loaded.include?(row[0])
        end
        out
      end

      # Whether cybertrain/test_help/all has the helpers of `subsystem`: the
      # framework's own subsystems', not a package's.
      # @return [Boolean]
      def self.in_all?(subsystem)
        FeatureCatalog.package_of(subsystem).empty?
      end

      # What bin/NAME.rb requires of the framework; empty when it is
      # missing or requires no entry.
      # @return [Array<String>]
      def self.bin_specs(root)
        none = Array.new(0) { "" }
        name = ViewRequires.package_name(root)
        return none if name.empty?

        bin = "#{root}/bin/#{name}.rb"
        return none unless File.file?(bin)

        specs = Dialect.framework_requires(File.read(bin))
        specs.any? { |spec| Dialect.entry?(spec) } ? specs : none
      end

      # The lines of packages' subsystems in bin/NAME.rb and the files its
      # `require_relative` lines reach, but for those of gen/, which are not
      # there yet when gen first runs.
      # @return [Array<String>]
      def self.package_specs(root)
        out = Array.new(0) { "" }
        JobScan.reached_files(root, "bin/#{ViewRequires.package_name(root)}.rb", "gen/").each do |rel|
          Dialect.framework_requires(File.read("#{root}/#{rel}")).each do |spec|
            out << spec unless out.include?(spec) || in_all?(FeatureCatalog.subsystem_of(spec))
          end
        end
        out
      end

      # The subsystems the application has: those bin/NAME.rb's `specs`
      # load, and those gen/app.rb's own requires do.
      # @return [Array<String>]
      def self.loaded_names(root, specs, models = ModelScan.scan_dir("#{root}/app/models"))
        out = Array.new(0) { "" }
        specs.each { |spec| FeatureCatalog.loaded_by(spec).each { |s| out << s } }
        Manifest.framework_specs(root, models).each { |spec| FeatureCatalog.loaded_by(spec).each { |s| out << s } }
        out
      end

      # The first use, in a test file, of a helper whose subsystem the
      # application does not load, as a refusal: `test/a_test.rb:4:
      # assert_emails needs require "cybertrain/mailer" in bin/shop.rb` (and
      # the package, for a package's). "" for none. A helper the tests define
      # themselves, or whose file they require, is theirs.
      #
      # Without an entry in bin/NAME.rb the program has all of the framework:
      # only the helper of a package whose line is nowhere is refused.
      # @param root [String]
      # @param files [Array<Cybertrain::Gen::TestFile>]
      # @return [String]
      def self.missing_helper(root, files, models = ModelScan.scan_dir("#{root}/app/models"))
        specs = bin_specs(root)
        unread = specs.empty?
        specs = package_specs(root) if unread
        loaded = loaded_names(root, specs, models)
        rows = Array.new(0) { ["", "", ""] }
        HELPERS.each do |row|
          next if row[1].empty? || loaded.include?(row[0]) || (unread && in_all?(row[0]))

          rows << row
        end
        return "" if rows.empty?

        views = Array.new(0) { CodeView.of("") }
        required = Array.new(0) { "" }
        files.each do |f|
          text = File.read("#{root}/#{f.test_path}")
          views << CodeView.of(text)
          Dialect.framework_requires(text).each { |spec| required << spec }
        end
        words = Array.new(0) { "" }
        needs = Array.new(0) { "" }
        rows.each do |row|
          next if row[2].split(" ").any? { |file| required.include?(file) }
          next if required.include?("#{HELP}/#{row[0]}") || (in_all?(row[0]) && required.include?("#{HELP}/all"))

          row[1].split(" ").each do |word|
            next if defined_in?(views, word)

            words << word
            needs << row[0]
          end
        end
        files.each_with_index do |f, k|
          views[k].codes.each_with_index do |code, i|
            words.each_with_index do |word, w|
              next unless names?(code, word)

              needed = FeatureCatalog.requirement(needs[w], ViewRequires.package_name(root))
              return "#{f.test_path}:#{i + 1}: #{word} needs #{needed}"
            end
          end
        end
        ""
      end

      # Whether a test file defines the method `word`.
      # @param views [Array<Cybertrain::Gen::CodeView>]
      # @return [Boolean]
      def self.defined_in?(views, word)
        views.any? do |view|
          view.codes.any? { |code| code.strip.start_with?("def ") && names?(code, word) }
        end
      end

      # Whether a line of code names `word`: whole, and for a method not
      # after a `.` or as a symbol or a key.
      # @return [Boolean]
      def self.names?(code, word)
        constant = word[0] >= "A" && word[0] <= "Z"
        from = 0
        while from < code.length
          at = code.index(word, from)
          return false if at.nil?

          before = at.zero? ? " " : code[at - 1].to_s
          stop = at + word.length
          after = stop < code.length ? code[stop].to_s : " "
          from = stop
          next if SourceText.word_char?(before) || SourceText.word_char?(after)
          return true if constant
          return true unless ".:@$".include?(before) || after == ":" || after == "?" || after == "!"
        end
        false
      end
    end
  end
end
