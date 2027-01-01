require "cybertrain/generator/job_scan"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/view_requires"
require "cybertrain/rails_error_names"

module Cybertrain
  module Gen
    # Where an application names Rails' `ActiveRecord::`, `ActiveModel::` and
    # `ActiveJob::` (docs/design.md D267, D290): gen/app.rb requires the file of a name only for
    # an application that uses one, and a name of an exception CyberTrain has
    # not is refused, since `rescue` of a constant that is not there raises a
    # NameError in the place of the error it was to take. So is an
    # application's own definition of a name CyberTrain has, which would be a
    # superclass mismatch.
    module RailsErrors
      NAMED = /(?<![\w:])(?:::)?(Active(?:Record|Model|Job)::[A-Z]\w*)/
      # What the three files, and cybertrain/migration/rails, define beside RailsErrorNames::OWN, with the
      # superclass a class is opened again by.
      OTHERS = {
        "ActiveRecord::Base" => "Cybertrain::Model", "ActiveModel::Validator" => "Cybertrain::RecordValidator",
        "ActiveModel::EachValidator" => "Cybertrain::EachValidator", "ActiveModel::Type" => "",
        "ActiveModel::Model" => "", "ActiveModel::API" => "", "ActiveModel::Validations" => "",
        "ActiveModel::Attributes" => "", "ActiveRecord::Migration" => "Cybertrain::Migration::Base",
        "ActiveJob::Base" => "Cybertrain::Job::Base"
      }.freeze
      # `RecordInvalid = `, and a class within the line of its module.
      ASSIGNED = /\A(\s*)((?:[A-Z]\w*::)*[A-Z]\w*)\s*=(?![=~>])/
      # The same with a leading `::`, which no module around it changes.
      TOP_LEVEL = /\A\s*(?:class\s+)?::(Active(?:Record|Model|Job)::[\w:]*\w)\s*(?:<\s*([A-Z:][\w:]*)|(=)(?![=~>]))/
      ONE_LINE = /\A\s*module\s+(Active(?:Record|Model|Job))\s*;\s*class\s+([A-Z]\w*)\s*</
      # The files gen/app.rb loads, or that run after it.
      LOADED = "{{app,config,lib,test,bin}/**/*.{rb,rake,erb},db/seeds.rb}"
      # Those whose names are checked. What else lib/ holds may be loaded by
      # nothing.
      CHECKED = ["app/**/*.{rb,erb}", "config/**/*.rb", "lib/tasks/**/*.rake", "db/migrate/*.rb"].freeze

      CLOSED = "what cannot be connected to raises ActiveRecord::ConnectionNotEstablished"
      TIMED_OUT = "a statement that ran out of its time or was stopped raises ActiveRecord::StatementTimeout"
      ARGUMENT = "the call raises an ArgumentError"
      MIGRATING = "what goes wrong around the migrations raises ActiveRecord::MigrationError " \
                  "or ActiveRecord::StatementInvalid"
      OTHER = "nothing raises it here; rescue what the call does raise, or raise a class of your own"
      # The exceptions of Rails that nothing raises here, and what to write.
      MISSING = {
        "ActiveRecord::QueryAborted" => TIMED_OUT,
        "ActiveRecord::QueryCanceled" => TIMED_OUT,
        "ActiveRecord::AdapterTimeout" => TIMED_OUT,
        "ActiveRecord::SerializationFailure" => "MySQL reports it as ActiveRecord::Deadlocked",
        "ActiveRecord::ConnectionTimeoutError" => "a thread waits until a connection is free",
        "ActiveRecord::ConnectionNotDefined" => CLOSED,
        "ActiveRecord::DatabaseConnectionError" => CLOSED,
        "ActiveRecord::NoDatabaseError" => CLOSED,
        "ActiveRecord::ReadOnlyError" => "a write inside connected_to(role: :reading) goes to the primary",
        "ActiveRecord::ReadOnlyRecord" => "no record is read-only; a write through an association that takes none " \
                                          "raises an ArgumentError",
        "ActiveRecord::StrictLoadingViolationError" => "a reader always queries",
        "ActiveRecord::AssociationTypeMismatch" => ARGUMENT,
        "ActiveRecord::UnknownAttributeReference" => ARGUMENT,
        "ActiveRecord::IrreversibleOrderError" => "reverse_order turns any order around",
        "ActiveRecord::ConfigurationError" => OTHER,
        "ActiveRecord::AssociationNotFoundError" => OTHER,
        "ActiveRecord::AttributeAssignmentError" => OTHER,
        "ActiveRecord::MultiparameterAssignmentErrors" => OTHER,
        "ActiveRecord::PreparedStatementInvalid" => OTHER,
        "ActiveRecord::SerializationTypeMismatch" => OTHER,
        "ActiveRecord::SubclassNotFound" => "a row whose type names no subclass is read as the table's model",
        "ActiveRecord::UnknownPrimaryKey" => OTHER,
        "ActiveRecord::UnmodifiableRelation" => OTHER,
        "ActiveRecord::DuplicateMigrationNameError" => MIGRATING,
        "ActiveRecord::DuplicateMigrationVersionError" => MIGRATING,
        "ActiveRecord::IllegalMigrationNameError" => MIGRATING,
        "ActiveRecord::InvalidMigrationTimestampError" => MIGRATING,
        "ActiveRecord::UnknownMigrationVersionError" => MIGRATING,
        "ActiveRecord::PendingMigrationError" => MIGRATING,
        "ActiveRecord::ConcurrentMigrationError" => MIGRATING,
        "ActiveRecord::NoEnvironmentInSchemaError" => MIGRATING,
        "ActiveRecord::ProtectedEnvironmentError" => MIGRATING,
        "ActiveRecord::EnvironmentMismatchError" => MIGRATING,
        "ActiveRecord::EnvironmentStorageError" => MIGRATING,
        "ActiveModel::RangeError" => "a number its column cannot hold raises ActiveRecord::RangeError on MySQL, and " \
                                     "`find` of such an id ActiveRecord::RecordNotFound"
      }.freeze

      # The files of the framework that define what the application names.
      # @return [Array<String>]
      def self.framework_specs(root) = specs_of(Dir.glob("#{root}/#{LOADED}"))

      # Those that define what these files name, but for the name `beside`.
      def self.specs_of(paths, beside = "")
        record = false
        model = false
        job = false
        paths.each do |path|
          names_in(path).each do |name|
            next if !ours?(name) || name == beside

            record = true if name.start_with?("ActiveRecord::")
            model = true if name.start_with?("ActiveModel::")
            job = true if name.start_with?("ActiveJob::")
          end
        end
        out = Array.new(0) { "" }
        out << "cybertrain/active_record" if record
        out << "cybertrain/active_model" if model
        out << "cybertrain/active_job" if job
        out
      end

      # Whether cybertrain/active_record, active_model or active_job defines the name.
      def self.ours?(name) = OTHERS.key?(name) || RailsErrorNames::OWN.key?(name)

      # The names in a file, its Strings' too, but not its comments'.
      def self.names_in(path)
        out = Array.new(0) { "" }
        source = text_of(path)
        return out unless named?(source)

        begin
          lines = path.end_with?(".erb") ? source.lines : SourceView.of(path, source).lines
          lines.each { |line| line.scan(NAMED).each { |found| out << found[0].to_s } }
        rescue ArgumentError
          # No Ruby, as a template under lib/ may be: it may name either.
          out << "ActiveRecord::Base" if source.include?("ActiveRecord::")
          out << "ActiveModel::Type" if source.include?("ActiveModel::")
          out << "ActiveJob::Base" if source.include?("ActiveJob::")
        end
        out
      end

      # "" for a link to nothing, which the scan of its directory stops at.
      def self.text_of(path) = File.file?(path) ? SourceText.ruby_text(path) : ""

      def self.named?(source)
        source.include?("ActiveRecord::") || source.include?("ActiveModel::") || source.include?("ActiveJob::")
      end

      # Raises for what the application defines and CyberTrain has, and for
      # the first name of {MISSING} in the application's code, unless the
      # application defines it, or the line asks `defined?`.
      def self.check(root)
        check_definitions(root)
        CHECKED.each do |glob|
          Dir.glob("#{root}/#{glob}").sort.each do |path|
            source = text_of(path)
            next unless named?(source)

            codes_of(path, source).each_with_index do |code, n|
              next if code.include?("defined?")

              code.scan(NAMED).each do |found|
                name = found[0].to_s
                next if MISSING.fetch(name, "") == "" || defined_by?(root, name)

                raise ArgumentError, "#{path}:#{n + 1}: #{missing(name)}"
              end
            end
          end
        end
        nil
      end

      # The lines of a file as code alone; a template's outside its tags are
      # blank.
      def self.codes_of(path, source)
        path.end_with?(".erb") ? CodeView.of(template_code(source)).codes : SourceView.of(path, source).codes
      end

      # The Ruby of a template's tags, each on its line.
      def self.template_code(source)
        out = +""
        i = 0
        while i < source.size
          open = source.index("<%", i)
          break if open.nil?

          out << ("\n" * ViewRequires.newlines(source, i, open))
          i = open + 3
          next if source[open + 2] == "%"

          close = ViewRequires.tag_end(source, open + 2)
          close = source.size if close < 0
          if source[open + 2] == "#"
            out << ("\n" * ViewRequires.newlines(source, open, close))
          else
            out << source[open + 2, close - open - 2].to_s.sub(/\A[=-]+/, "") << ";"
          end
          i = close + 2
        end
        out
      end

      # Raises for a class or a constant of the application's that has a name
      # of CyberTrain's. What opens CyberTrain's class again is none.
      def self.check_definitions(root)
        Dir.glob("#{root}/{app,config,lib,test}/**/*.rb").sort.each do |path|
          source = text_of(path)
          next unless source.include?("ActiveRecord") || source.include?("ActiveModel") || source.include?("ActiveJob")

          definitions(path, source).each do |d|
            name = d.defined_name
            parent = d.defined_super.delete_prefix("::")
            next if !ours?(name) || parent == "" || parent == OTHERS.fetch(name, "")

            advice = parent == "Assigned" ? "remove this definition," : "remove this definition, or leave out the superclass:"
            raise ArgumentError, "#{path}:#{d.defined_line}: #{name}: #{advice} CyberTrain has the name"
          end
        end
        nil
      end

      # The classes of a file; a constant that is assigned one of the names,
      # inside its module or not, is read as a class.
      def self.definitions(path, source)
        text = +""
        short_names = (OTHERS.keys + RailsErrorNames::OWN.keys).map { |name| name.split("::").last.to_s }
        out = Array.new(0) { JobScan.empty_class }
        lines = source.lines
        CodeView.of(source).codes.each_with_index do |code, n|
          line = lines[n]
          top = code.to_s.match(TOP_LEVEL)
          unless top.nil?
            parent = top[3].nil? ? top[2].to_s : "Assigned"
            out << DefinedClass.new(top[1].to_s, path, n + 1, parent, 0, true, Array.new(0) { "" })
          end
          named = code.to_s.match(ASSIGNED)
          if named && short_names.include?(named[2].to_s.split("::").last.to_s)
            text << "#{named[1]}class #{named[2]} < Assigned; end\n"
          else
            text << (code.to_s.match?(ONE_LINE) ? code.to_s.sub(ONE_LINE, "class \\1::\\2 <").chomp + "\n" : line.to_s)
          end
        end
        JobScan.class_definitions(path, text).each { |d| out << d }
        out
      end

      # Why a name of {MISSING} is refused, "" for any other.
      def self.missing(name)
        advice = MISSING.fetch(name, "")
        return "" if advice == ""

        "CyberTrain has no #{name}: #{advice}"
      end

      # Whether a file of the application or of its lib/ defines the name.
      def self.defined_by?(root, name)
        short = name.split("::").last.to_s
        own = /^\s*class\s+(?:[\w:]*::)?#{short}\b|(?<!\w)#{short}\s*=(?!=)/
        Dir.glob("#{root}/{app,config,lib}/**/*.rb").any? do |path|
          source = text_of(path)
          source.include?(short) && source.match?(own)
        end
      end
    end
  end
end
