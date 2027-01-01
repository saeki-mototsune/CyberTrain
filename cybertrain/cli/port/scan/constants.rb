module Cybertrain
  module CLI
    module Port
      # What a constant in a model or a plain class says, by its name.
      module Constants
        # The names of cybertrain/active_record.rb, active_model.rb and active_job.rb that
        # stay as they are. test/cruby/port_gen_agreement.rb compares them and
        # MISSING with gen's lists, which the gem does not hold.
        OWN = {
          "ActiveRecord" => %w[ActiveRecordError AdapterError StatementInvalid WrappedDatabaseException RecordNotUnique
                               InvalidForeignKey NotNullViolation CheckViolation ValueTooLong RangeError
                               TransactionRollbackError Deadlocked LockWaitTimeout StatementTimeout ConnectionFailed
                               ConnectionNotEstablished TransactionIsolationError Rollback RecordNotFound
                               RecordInvalid RecordNotSaved RecordNotDestroyed SoleRecordExceeded StaleObjectError
                               DeleteRestrictionError ReadonlyAttributeError UnknownAttributeError MigrationError
                               IrreversibleMigration],
          "ActiveModel" => %w[UnknownAttributeError MissingAttributeError StrictValidationFailed ValidationError
                              ForbiddenAttributesError],
          "ActiveJob" => %w[Base DeserializationError SerializationError]
        }.freeze
        # The exceptions of Rails that nothing raises here.
        MISSING = %w[QueryAborted QueryCanceled AdapterTimeout SerializationFailure ConnectionTimeoutError
                     ConnectionNotDefined DatabaseConnectionError NoDatabaseError ReadOnlyError ReadOnlyRecord
                     StrictLoadingViolationError AssociationTypeMismatch UnknownAttributeReference
                     IrreversibleOrderError ConfigurationError AssociationNotFoundError AttributeAssignmentError
                     MultiparameterAssignmentErrors PreparedStatementInvalid SerializationTypeMismatch
                     SubclassNotFound UnknownPrimaryKey UnmodifiableRelation DuplicateMigrationNameError
                     DuplicateMigrationVersionError IllegalMigrationNameError InvalidMigrationTimestampError
                     UnknownMigrationVersionError PendingMigrationError ConcurrentMigrationError
                     NoEnvironmentInSchemaError ProtectedEnvironmentError EnvironmentMismatchError
                     EnvironmentStorageError].freeze
        MISSING_NAMES = /\A(ActiveRecord::(#{MISSING.join("|")})|ActiveModel::RangeError)\z/
        OWN_NAMES = /\A(#{OWN.map { |root, names| "#{root}::(#{names.join("|")})" }.join("|")}|
                       ActiveModel::Type::(Boolean|Integer|Float|String|Date|DateTime))\z/x
        # Types a value is cast with, which have another name here.
        TYPES = %w[Boolean Integer BigInteger Float Decimal String ImmutableString Date DateTime].freeze

        # The first that matches decides; nil for a module, which is reported
        # where a class includes it.
        RULES = [
          [OWN_NAMES, nil],
          [/\AActiveRecord::(#{MISSING.join("|")}|\w+Error)\z/, "models.error_class"],
          [/\AActiveModel::\w+Error\z/, "models.error_class"],
          [/\AActive(Record|Model)::Type::(#{TYPES.join("|")})\z/, "models.type_cast"],
          [/\AActive(Record|Model)::Type\b/, "models.reflection"],
          [/\AActive(Model|Record)::Validations::\w+Validator\z/, "models.validator_class"],
          [/\AActiveModel::((Each)?Validator|Errors?)\z/, nil],
          [/\AActiveModel::(Model|API|Attribute\w*|Validations|Naming|Conversion|Dirty|Seriali\w+s?|Callbacks|
                              Translation|SecurePassword|ForbiddenAttributesProtection)\b(?<!Serializer)/x, nil],
          [/\AActiveModel::Serializer\b/, "models.gem_class"],
          [/\AActiveModel::/, "models.active_model"],
          [/\AActiveStorage::(Previewer|Preview|Analyzer)\b/, "models.attachment_preview"],
          [/\AActiveStorage::/, "models.storage_class"],
          [/\AActionText::/, "models.embedded_content"],
          [/\AArel\b/, "models.sql_builder"],
          [/\ABCrypt\b/, "models.bcrypt"],
          [/\ANet::HTTP/, "models.http"],
          [/\AMime\b/, "models.mime_type"]
        ].freeze

        GEMS = %w[Nokogiri Loofah Zip Magick MiniMagick Vips ImageProcessing Prawn RQRCode Redcarpet CommonMarker
                  Commonmarker Kramdown Rouge RubyLLM Geocoder Stripe Aws Google Faraday HTTParty RestClient HTTP
                  Mail Oj Pagy Kaminari Pundit CanCan Devise Warden Sidekiq Resque Redis Elasticsearch Searchkick
                  PgSearch Ransack Money Faker Roo Axlsx Caxlsx Octokit Slack Twilio Sentry WebPush Rack].freeze

        # Ruby's core and standard library.
        RUBY = %w[
          Addrinfo ArgumentError Array Base64 BasicObject BasicSocket BigDecimal BigMath Benchmark
          Binding CGI CSV Class ClosedQueueError Coverage Comparable Complex Data Date DateTime
          Delegator Dir DidYouMean Digest ENV ERB EOFError Encoding EncodingError Enumerable
          Enumerator Errno Etc Exception FalseClass Fiber FiberError File FileTest FileUtils Find
          Float FloatDomainError FrozenError GC Gem Hash IO IOError IPAddr IPSocket IndexError
          Integer Interrupt JSON Kernel KeyError LoadError LocalJumpError Logger Marshal MatchData
          Math Method Module Monitor MonitorMixin Mutex NameError Net NilClass
          NoMatchingPatternError NoMatchingPatternKeyError NoMemoryError NoMethodError
          NotImplementedError Numeric Object ObjectSpace Observable Open3 OpenSSL OpenStruct
          OptionParser PP Pathname PStore Proc Process Psych Queue Racc Ractor Random Range
          RangeError Rational Regexp RegexpError Resolv RbConfig Ripper RuntimeError RUBY_VERSION
          RUBY_PLATFORM RUBY_ENGINE STDERR STDIN STDOUT ARGV ARGF ScriptError SecureRandom
          SecurityError Set Shellwords Signal SignalException SimpleDelegator Singleton SizedQueue
          Socket SocketError StandardError StopIteration String StringIO StringScanner Struct Symbol
          SyntaxError SystemCallError SystemExit SystemStackError TCPServer TCPSocket TSort Tempfile
          Thread ThreadError ThreadGroup Time Timeout TOPLEVEL_BINDING TracePoint TrueClass
          TypeError UDPSocket URI UNIXServer UNIXSocket UnboundMethod UncaughtThrowError Warning
          WeakRef YAML ZeroDivisionError Zlib DelegateClass Forwardable ConditionVariable
        ].freeze
        # Rails' own names, each reported by the call that uses it.
        RAILS = %w[
          Rails ActiveRecord ActiveModel ActiveSupport ActiveJob ActiveStorage ActionText
          ActionMailer ActionView ActionController ActionDispatch ActionCable ActionMailbox
          ActionPack AbstractController Turbo HashWithIndifferentAccess Cybertrain ApplicationRecord
          ApplicationController ApplicationJob ApplicationMailer ApplicationHelper Rake Prism
        ].freeze

        # Whether +name+ is an exception of Rails that gen refuses.
        def self.missing?(name) = name.match?(MISSING_NAMES)

        # Whether CyberTrain has the name of Rails' models or validations.
        def self.has?(name) = name.match?(OWN_NAMES)

        # The rule that +name+ falls under, or nil. +own+ are the names the
        # application defines.
        def self.rule(name, own)
          found = RULES.find { |pattern, _| name.match?(pattern) }
          return found.last if found

          root = name[/\A[A-Z]\w*/]
          return if root.nil? || own.include?(root) || RUBY.include?(root) || RAILS.include?(root)
          return "models.gem_class" if GEMS.include?(root)

          # One in capitals alone is a value, from a module that is included.
          "models.unknown_constant" unless name.match?(/\A[A-Z0-9_]+\z/)
        end
      end
    end
  end
end
