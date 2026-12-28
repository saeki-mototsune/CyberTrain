require "cybertrain/generator/source_text"
require "cybertrain/ident"

module Cybertrain
  module Gen
    # A `has_secure_password` line (docs/design.md D256): the attribute, and
    # whether its validations and its reset token are wanted.
    class SecurePasswordInfo
      attr_reader :secure_name, :secure_validations, :secure_reset, :secure_line, :secure_file

      def initialize(file, name, validations, reset, line)
        @secure_file = file
        @secure_name = name
        @secure_validations = validations
        @secure_reset = reset
        @secure_line = line
      end

      # A typed empty Array of these.
      def self.none
        Array.new(0) { SecurePasswordInfo.new("", "", true, true, 0) }
      end
    end

    # What gen/models gets for a `has_secure_password` line. The work is in
    # cybertrain/model/secure_password.rb; what is written here names the
    # attribute, its ivars and the class.
    module SecurePasswordEmitter
      USAGE = "has_secure_password, has_secure_password :name, or either with validations: false and " \
              "reset_token: false, on one line"

      def self.line?(line)
        line == "has_secure_password" || line.start_with?("has_secure_password ") ||
          line.start_with?("has_secure_password(")
      end

      # Reads one line; `at` is "file:line". Raises ArgumentError for a
      # shape it does not read.
      def self.read_line(file, line, lineno, at)
        rest = line[19, line.size - 19].to_s.strip
        rest = rest[1, rest.size - 2].to_s.strip if rest.start_with?("(") && rest.end_with?(")")
        name = "password"
        validations = true
        reset = true
        first = true
        rest.split(",").each do |part|
          piece = part.strip
          if first && piece.match?(/\A:[a-z_][a-z0-9_]*\z/)
            name = piece[1, piece.size - 1].to_s
          elsif piece.match?(/\Avalidations:\s*(true|false)\z/)
            validations = piece.end_with?("true")
          elsif piece.match?(/\Areset_token:\s*(true|false)\z/)
            reset = piece.end_with?("true")
          else
            message = "#{at}: write #{USAGE}"
            raise ArgumentError, message
          end
          first = false
        end
        SecurePasswordInfo.new(file, name, validations, reset, lineno)
      end

      # The attributes the line makes: the password, its confirmation and
      # its challenge.
      def self.names(info)
        [info.secure_name, "#{info.secure_name}_confirmation", "#{info.secure_name}_challenge"]
      end

      def self.all_names(infos)
        out = Array.new(0) { "" }
        infos.each { |info| names(info).each { |n| out << n } }
        out
      end

      def self.ivars(infos)
        src = +""
        all_names(infos).each { |n| src << "    @#{n} = nil\n" }
        src
      end

      def self.read_arms(infos)
        src = +""
        all_names(infos).each { |n| src << "    when :#{n} then self.#{n}\n" }
        src
      end

      def self.write_arms(infos)
        src = +""
        all_names(infos).each { |n| src << "    when :#{n} then self.#{n} = Cybertrain::Cast.str_or_nil(value)\n" }
        src
      end

      # The run_custom_validations statements.
      def self.validation_lines(infos)
        out = Array.new(0) { "" }
        infos.each do |info|
          next unless info.secure_validations

          n = info.secure_name
          out << "validate_password__secure(\"#{n}\", @#{n}, @#{n}_confirmation, @#{n}_challenge, " \
                 "#{n}_digest_was.to_s)"
        end
        out
      end

      # `defined` names the instance methods the model file has: its own
      # `password=` or `authenticate` replaces the one written here.
      def self.methods(model, infos, defined, nullable)
        src = +""
        infos.each_with_index do |info, i|
          n = info.secure_name
          blank = nullable[i] ? "nil" : "\"\""
          names(info).each { |a| src << "\n  def #{a} = @#{a}\n" unless defined.include?(a) }
          unless defined.include?("#{n}=")
            src << "\n"
            src << "  def #{n}=(plain)\n"
            src << "    if plain.nil?\n"
            src << "      @#{n} = nil\n"
            src << "      self.#{n}_digest = #{blank}\n"
            src << "    elsif !plain.to_s.empty?\n"
            src << "      @#{n} = plain.to_s\n"
            src << "      self.#{n}_digest = password_digest__secure(plain.to_s)\n"
            src << "    end\n"
            src << "  end\n"
          end
          ["#{n}_confirmation", "#{n}_challenge"].each do |a|
            next if defined.include?("#{a}=")

            src << "\n"
            src << "  def #{a}=(plain)\n"
            src << "    @#{a} = Cybertrain::Cast.str_or_nil(plain)\n"
            src << "  end\n"
          end
          method = n == "password" ? "authenticate" : "authenticate_#{n}"
          unless defined.include?(method)
            src << "\n  def #{method}(plain) = password_matches__secure?(plain.to_s, \"#{n}_digest\")\n"
          end
          next unless n == "password"

          src << authenticate_by_source
          src << reset_token_source(model, defined) if info.secure_reset
        end
        src
      end

      # Every nil waits out Password.pad_failure, so a missing record and a
      # wrong password take the same time.
      def self.authenticate_by_source
        src = +"\n"
        src << "  def self.authenticate_by(attributes)\n"
        src << "    given = Cybertrain::PermittedParams.pairs_of(attributes)\n"
        src << "    plain = Cybertrain::Model.credential__secure(given, \"password\")\n"
        src << "    finders = Cybertrain::Model.finders__secure(given, \"password\")\n"
        src << "    return nil if plain.empty?\n"
        src << "\n"
        src << "    started = Cybertrain::Password.clock\n"
        src << "    found = find_by(finders)\n"
        src << "    if found.nil?\n"
        src << "      Cybertrain::Password.verify_serialized(plain, Cybertrain::Password.dummy_digest)\n"
        src << "    elsif found.authenticate(plain)\n"
        src << "      return found\n"
        src << "    end\n"
        src << "    Cybertrain::Password.pad_failure(started)\n"
        src << "    nil\n"
        src << "  end\n"
        src
      end

      def self.reset_token_source(model, defined)
        src = +""
        label = "Cybertrain::Model.token_label__secure(\"#{model}\", \"password_reset\")"
        unless defined.include?("password_reset_token")
          src << "\n"
          src << "  def password_reset_token\n"
          src << "    Cybertrain::Token.issue(#{label}, id, 900, password_digest.to_s)\n"
          src << "  end\n"
        end
        src << "\n"
        src << "  def self.find_by_password_reset_token(token)\n"
        src << "    text = token.to_s\n"
        src << "    found = find_by(id: Cybertrain::Token.id_from(text))\n"
        src << "    return nil if found.nil?\n"
        src << "    return nil unless Cybertrain::Token.valid?(text, #{label}, found.password_digest.to_s)\n"
        src << "\n"
        src << "    found\n"
        src << "  end\n"
        src << "\n"
        src << "  def self.find_by_password_reset_token!(token)\n"
        src << "    found = find_by_password_reset_token(token)\n"
        src << "    raise Cybertrain::InvalidToken, \"invalid password_reset token\" if found.nil?\n"
        src << "\n"
        src << "    found\n"
        src << "  end\n"
        src
      end
    end
  end
end
