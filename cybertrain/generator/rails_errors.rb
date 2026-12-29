require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/rails_error_names"

module Cybertrain
  module Gen
    # Where an application names Rails' `ActiveRecord::` and `ActiveModel::`
    # (docs/design.md D267): gen/app.rb requires the file of a name only for
    # an application that uses one, and a name of an exception CyberTrain has
    # not is refused, since `rescue` of a constant that is not there raises a
    # NameError in the place of the error it was to take.
    module RailsErrors
      NAMED = /(?<![\w:])(?:::)?(Active(?:Record|Model)::[A-Z]\w*)/
      # What the two files define beside RailsErrorNames::OWN.
      OTHERS = %w[ActiveRecord::Base ActiveModel::Validator ActiveModel::EachValidator ActiveModel::Type].freeze
      # The files gen/app.rb loads, or that run after it.
      LOADED = "{app,config,lib,test,bin}/**/*.{rb,rake,erb}"
      # Those whose names are checked. What else lib/ holds may be loaded by
      # nothing.
      CHECKED = ["app/**/*.rb", "config/**/*.rb", "lib/tasks/**/*.rake"].freeze

      CLOSED = "what cannot be connected to raises ActiveRecord::ConnectionNotEstablished"
      TIMED_OUT = "a statement that ran out of its time raises ActiveRecord::StatementTimeout"
      ARGUMENT = "the call raises an ArgumentError"
      OTHER = "rescue what the call raises here, or ActiveRecord::ActiveRecordError"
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
        "ActiveRecord::IrreversibleOrderError" => ARGUMENT,
        "ActiveRecord::ConfigurationError" => OTHER,
        "ActiveRecord::AssociationNotFoundError" => OTHER,
        "ActiveRecord::AttributeAssignmentError" => OTHER,
        "ActiveRecord::MultiparameterAssignmentErrors" => OTHER,
        "ActiveRecord::PreparedStatementInvalid" => OTHER,
        "ActiveRecord::SerializationTypeMismatch" => OTHER,
        "ActiveRecord::SubclassNotFound" => OTHER,
        "ActiveRecord::UnknownPrimaryKey" => OTHER,
        "ActiveRecord::UnmodifiableRelation" => OTHER,
        "ActiveModel::RangeError" => "a number its column cannot hold raises ActiveRecord::RangeError on MySQL, and " \
                                     "`find` of such an id ActiveRecord::RecordNotFound",
        "ActiveModel::ValidationError" => "a model's validate! raises ActiveRecord::RecordInvalid"
      }.freeze

      # The files of the framework that define what the application names.
      # @return [Array<String>]
      def self.framework_specs(root)
        record = false
        model = false
        Dir.glob("#{root}/#{LOADED}").each do |path|
          names_in(path).each do |name|
            next unless ours?(name)

            record = true if name.start_with?("ActiveRecord::")
            model = true if name.start_with?("ActiveModel::")
          end
        end
        out = Array.new(0) { "" }
        out << "cybertrain/active_record" if record
        out << "cybertrain/active_model" if model
        out
      end

      # Whether cybertrain/active_record or active_model defines the name.
      def self.ours?(name) = OTHERS.include?(name) || RailsErrorNames::OWN.key?(name)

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
        end
        out
      end

      # "" for a link to nothing, which the scan of its directory stops at.
      def self.text_of(path) = File.file?(path) ? SourceText.ruby_text(path) : ""

      def self.named?(source) = source.include?("ActiveRecord::") || source.include?("ActiveModel::")

      # Raises for the first name of {MISSING} in the application's code,
      # unless the application defines it, or the line asks `defined?`.
      def self.check(root)
        CHECKED.each do |glob|
          Dir.glob("#{root}/#{glob}").sort.each do |path|
            source = text_of(path)
            next unless named?(source)

            SourceView.of(path, source).codes.each_with_index do |code, n|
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
