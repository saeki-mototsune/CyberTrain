module Cybertrain
  module CLI
    module Port
      # What a constant in a model or a plain class says, by its name.
      module Constants
        ERRORS = %w[Rollback Deadlocked RecordNotFound RecordInvalid RecordNotUnique RecordNotSaved RecordNotDestroyed
                    InvalidForeignKey StatementInvalid NotNullViolation ValueTooLong LockWaitTimeout
                    SoleRecordExceeded].freeze
        TYPES = %w[Boolean Integer BigInteger Float Decimal String Date DateTime].freeze

        # The first that matches decides; nil for a module, which is reported
        # where a class includes it.
        RULES = [
          [/\AActiveRecord::(#{ERRORS.join("|")}|\w+Error)\b/, "models.error_class"],
          [/\AActiveModel::\w+Error\z/, "models.error_class"],
          [/\AActive(Record|Model)::Type::(#{TYPES.join("|")})\z/, "models.type_cast"],
          [/\AActive(Record|Model)::Type\b/, "models.reflection"],
          [/\AActive(Model|Record)::Validations::\w+Validator\z/, "models.validator_class"],
          [/\AActiveModel::(Each)?Validator\z/, nil],
          [/\AActiveModel::(Model|API|Attributes|Validations|Naming|Conversion|Dirty|Serializers|Callbacks)\b/, nil],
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
