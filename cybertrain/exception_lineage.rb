# The names of an exception class and its ancestors, nearest first, as
# `rescue_from` and `assert_raises` compare them.

module Cybertrain
  # Walks an exception class's ancestry by name. A class the program
  # defines (the application's, the framework's, a spin package's) answers
  # `superclass` along its whole chain under Spinel; Ruby's own exception
  # classes answer none in a program that defines a module, as every
  # program that requires the framework does ("undefined method
  # 'superclass' for module RuntimeError"; spikes/NOTES.md rule 104,
  # docs/spinel-feedback.md AJ). So a walk calls `superclass` only until it
  # reaches the first built-in class, and reads the rest from
  # {BUILTIN_PARENTS} by name.
  # @api private
  module ExceptionLineage
    # The parents of Ruby's own exception classes, by name, checked against
    # CRuby 3.3's `superclass` ("" for Exception); every `Errno::` class's
    # parent is SystemCallError (see {.builtin_parent}).
    BUILTIN_PARENTS = {
      "Exception" => "", "StandardError" => "Exception", "ScriptError" => "Exception",
      "NoMemoryError" => "Exception", "SecurityError" => "Exception", "SignalException" => "Exception",
      "SystemExit" => "Exception", "SystemStackError" => "Exception", "Interrupt" => "SignalException",
      "LoadError" => "ScriptError", "NotImplementedError" => "ScriptError", "SyntaxError" => "ScriptError",
      "ArgumentError" => "StandardError", "EncodingError" => "StandardError", "FiberError" => "StandardError",
      "IOError" => "StandardError", "IndexError" => "StandardError", "LocalJumpError" => "StandardError",
      "NameError" => "StandardError", "RangeError" => "StandardError", "RegexpError" => "StandardError",
      "RuntimeError" => "StandardError", "SystemCallError" => "StandardError", "ThreadError" => "StandardError",
      "TypeError" => "StandardError", "ZeroDivisionError" => "StandardError", "EOFError" => "IOError",
      "KeyError" => "IndexError", "StopIteration" => "IndexError", "ClosedQueueError" => "StopIteration",
      "NoMethodError" => "NameError", "FloatDomainError" => "RangeError", "FrozenError" => "RuntimeError",
      "UncaughtThrowError" => "ArgumentError", "NoMatchingPatternError" => "StandardError",
      "NoMatchingPatternKeyError" => "NoMatchingPatternError", "Math::DomainError" => "StandardError",
      "Timeout::Error" => "RuntimeError", "Timeout::ExitException" => "Exception", "SocketError" => "StandardError",
      "Date::Error" => "ArgumentError", "JSON::JSONError" => "StandardError", "JSON::ParserError" => "JSON::JSONError",
      "JSON::NestingError" => "JSON::ParserError", "JSON::GeneratorError" => "JSON::JSONError",
      "Encoding::CompatibilityError" => "EncodingError", "Encoding::UndefinedConversionError" => "EncodingError",
      "Encoding::InvalidByteSequenceError" => "EncodingError", "Encoding::ConverterNotFoundError" => "EncodingError",
      "URI::Error" => "StandardError", "URI::InvalidURIError" => "URI::Error",
      "URI::InvalidComponentError" => "URI::Error", "URI::BadURIError" => "URI::Error",
      "IO::EAGAINWaitReadable" => "Errno::EAGAIN", "IO::EAGAINWaitWritable" => "Errno::EAGAIN",
      "IO::TimeoutError" => "IOError", "Regexp::TimeoutError" => "RegexpError"
    }.freeze

    # The names a file of the program gave exception classes beside their
    # own, with the own ones: cybertrain/active_record adds Rails'. A String
    # of `rescue_from` may be one.
    OTHER_NAMES = { "" => "" }

    # The parent of one of Ruby's own exception classes, by name: the
    # table's, SystemCallError for every `Errno::` class, else nil (not a
    # built-in class the table knows).
    # @param name [String]
    # @return [String, nil]
    def self.builtin_parent(name)
      parent = BUILTIN_PARENTS[name]
      return parent unless parent.nil?
      return "SystemCallError" if name.start_with?("Errno::")

      nil
    end

    # A class's superclass; nil where `superclass` raises, as it does under
    # Spinel for a class of Ruby's own in a program that defines a module
    # (a NoMethodError; spikes/NOTES.md rule 104).
    def self.superclass_or_nil(klass)
      klass.superclass
    rescue StandardError
      nil
    end

    # The names of `klass` and its ancestors up to Exception, nearest first
    # (`Cybertrain::DB::UniqueViolation`, `Cybertrain::DB::Error`,
    # `StandardError`, `Exception`). Where the chain cannot be read, at a
    # built-in class the table does not know (`Zlib::Error`), the list ends
    # with that class: the caller adds what it knows of the rest, as
    # Controller#rescue_with_handler adds StandardError for what a
    # `rescue StandardError` caught.
    # @param klass [Class]
    # @return [Array<String>]
    def self.chain_names(klass)
      out = Array.new(0) { "" }
      k = klass
      name = k.name.to_s
      builtin = false
      while true
        out << name
        parent = builtin_parent(name)
        if parent.nil? && !builtin
          up = superclass_or_nil(k)
          break if up.nil?

          k = up
          name = k.name.to_s
          # A class that is no exception ends at Object.
          break if name == "Object"
        else
          builtin = true
          break if parent.nil? || parent == ""

          name = parent
        end
      end
      out
    end
  end
end
