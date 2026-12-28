# Cybertrain::Model -- what the methods gen writes for a
# `has_secure_password` line call, and `generates_token_for` (docs/design.md
# D256). Required by cybertrain/model.rb, whose class it reopens.
require "cybertrain/password"
require "cybertrain/token"

module Cybertrain
  # Raised by {Article.find_by_token_for!} (and the generated
  # `find_by_password_reset_token!`) for a token that is wrong, expired,
  # spent, or whose record is gone.
  # @api public
  class InvalidToken < StandardError
  end

  class Model
    # "Model:purpose" => the block {.generates_token_for} was given.
    TOKEN_BINDINGS = {}
    # "Model:purpose" => the method gen made of its block.
    TOKEN_METHODS = { "" => :none }
    # "Model:purpose" => the lifetime in seconds of its tokens.
    TOKEN_LIFETIMES = { "" => 0 }
    # The lifetime of a token declared without `expires_in:`, a century.
    TOKEN_UNLIMITED = 3_155_760_000

    # Declares a kind of signed token for the model's records, as Rails'
    # generates_token_for: {#generate_token_for} makes one, and
    # {.find_by_token_for} finds the record it was made for. The token
    # carries the record's id and expiry, and is signed with a key derived
    # from `Cybertrain.config.secret_key_base`; nothing is stored.
    #
    # The block names what the token depends on: when its value changes,
    # every token made before stops working. It receives the record, and
    # reads it as self too (`{ email_address }`), as Rails' block does: gen
    # makes a method of such a block, whose name comes in `with:`.
    # @example
    #   generates_token_for :email_confirmation, expires_in: 24.hours do |user|
    #     user.email_address
    #   end
    #
    #   token = user.generate_token_for(:email_confirmation)
    #   User.find_by_token_for(:email_confirmation, token)
    # @param purpose [Symbol]
    # @param expires_in [Integer, nil] seconds; nil for a token that does
    #   not expire
    # @yieldparam record [Model]
    # @return [nil]
    # @raise [ArgumentError] when `expires_in:` is under a second
    # @api public
    def self.generates_token_for(purpose, expires_in: nil, with: nil, &block)
      key = "#{self.name}:#{purpose}"
      seconds = expires_in.nil? ? TOKEN_UNLIMITED : expires_in.to_i
      if seconds < 1
        message = "generates_token_for :#{purpose}: expires_in must be positive"
        raise ArgumentError, message
      end
      TOKEN_LIFETIMES[key] = seconds
      TOKEN_BINDINGS[key] = block unless block.nil?
      TOKEN_METHODS[key] = with unless with.nil?
      nil
    end

    # The declaration's key for `purpose`: the record's own class first,
    # then the classes above it (D164).
    # @api private
    def self.token_key__secure(names, purpose)
      i = names.size - 1
      while i >= 0
        key = "#{names[i]}:#{purpose}"
        return key if TOKEN_LIFETIMES.key?(key)

        i -= 1
      end
      message = "#{names[names.size - 1]} declares no generates_token_for :#{purpose}"
      raise ArgumentError, message
    end

    # The purpose a token is signed for: a token of one model is none of
    # another's, even where the ids are the same.
    # @api private
    def self.token_label__secure(model, purpose) = "#{model.gsub("::", "/")}/#{purpose}"

    # The plain text under `name` among an authenticate_by's arguments.
    # @api private
    def self.credential__secure(given, name)
      found = false
      plain = ""
      given.each do |key, value|
        next unless key.to_s == name

        found = true
        plain = value.to_s
      end
      unless found
        message = "authenticate_by needs #{name}:"
        raise ArgumentError, message
      end
      plain
    end

    # The others: the columns to find the record by.
    # @api private
    def self.finders__secure(given, name)
      out = Cast.empty_hash
      given.each { |key, value| out[key.to_s] = value unless key.to_s == name }
      if out.empty?
        message = "authenticate_by needs an attribute to find the record by besides #{name}:"
        raise ArgumentError, message
      end
      out
    end

    # A signed token of this record for a declared purpose
    # ({.generates_token_for}).
    # @param purpose [Symbol]
    # @return [String] safe in a URL
    # @raise [ArgumentError] for a purpose the model does not declare, or a
    #   record that was never saved
    # @api public
    def generate_token_for(purpose)
      lifetime = TOKEN_LIFETIMES[Model.token_key__secure(model_names__sti, purpose.to_s)]
      label = Model.token_label__secure(base_model_name__sti, purpose.to_s)
      Cybertrain::Token.issue(label, @id, lifetime, token_binding__secure(purpose.to_s))
    end

    # What a token of `purpose` is bound to now, as text.
    # @api private
    def token_binding__secure(purpose)
      key = Model.token_key__secure(model_names__sti, purpose)
      made = TOKEN_METHODS[key]
      return validation_value__rule(made).to_s unless made.nil?

      block = TOKEN_BINDINGS[key]
      return "" if block.nil?

      block.call(self).to_s
    end

    # Whether `token` was made for this record and `purpose`, and still
    # holds.
    # @api private
    def token_for__secure?(purpose, token)
      label = Model.token_label__secure(base_model_name__sti, purpose)
      Cybertrain::Token.valid?(token, label, token_binding__secure(purpose))
    end

    # The digest of a new password: "" (NULL in a column that takes it)
    # for one that is too long, which the validation then reports.
    # @api private
    def password_digest__secure(plain)
      plain.bytesize > Password::MAX_PASSWORD_BYTES ? "" : Password.hash(plain)
    end

    # Whether `plain` is the password whose digest `column` holds. A digest
    # made with fewer iterations than Password.iterations, or by Rails'
    # bcrypt, is replaced on the way: in that column alone, and only while
    # the row still holds the digest just verified, so that a password
    # changed meanwhile is not overwritten by a hash of the old one.
    # @api private
    def password_matches__secure?(plain, column)
      digest = read_attribute(column.to_sym).to_s
      return false if digest.empty?
      return false unless Password.verify_serialized(plain, digest)
      return true if !@persisted || changed.include?(column) || !Password.needs_rehash?(digest)

      fresh = Password.hash(plain)
      return true if replace_digest__secure(column, digest, fresh)

      # The row holds another digest by now: that one decides.
      Password.verify_serialized(plain, stored_digest__secure(column))
    end

    # @api private
    def replace_digest__secure(column, held, fresh)
      table = Cybertrain::DB::Dialect.quote_ident(self.class.table_name)
      name = Cybertrain::DB::Dialect.quote_ident(column)
      id_column = Cybertrain::DB::Dialect.quote_ident("id")
      binds = Cast.empty_binds
      binds << fresh
      binds << @id
      binds << held
      sql = "UPDATE #{table} SET #{name} = ? WHERE #{id_column} = ? AND #{name} = ?"
      statement = statement_name__sql("Update")
      written = Cybertrain::DB.with do |c|
        c.execute(sql, binds, statement)
        c.changes
      end
      return false unless written == 1

      write_attribute(column.to_sym, fresh)
      clear_attribute_change__dirty(column)
      true
    end

    # @api private
    def stored_digest__secure(column)
      table = Cybertrain::DB::Dialect.quote_ident(self.class.table_name)
      name = Cybertrain::DB::Dialect.quote_ident(column)
      id_column = Cybertrain::DB::Dialect.quote_ident("id")
      binds = Cast.empty_binds
      binds << @id
      found = Relation.select_rows("SELECT #{name} AS digest FROM #{table} WHERE #{id_column} = ?", binds,
                                   statement_name__sql("Load"))
      found.empty? ? "" : Cast.str(found[0]["digest"])
    end

    # The rules of has_secure_password: a password must be there (its
    # digest, so a saved record needs none given), at most
    # Password::MAX_PASSWORD_BYTES long, and equal to its confirmation when
    # one was given; a challenge must be the password the row holds.
    # @api private
    def validate_password__secure(name, plain, confirmation, challenge, stored)
      attr = name.to_sym
      if !plain.nil? && plain.bytesize > Password::MAX_PASSWORD_BYTES
        errors.add(attr, I18n.error_message(password_key__secure, attr, :too_long,
                                            { count: Password::MAX_PASSWORD_BYTES }))
      elsif read_attribute("#{name}_digest".to_sym).to_s.empty?
        errors.add(attr, I18n.error_message(password_key__secure, attr, :blank))
      end
      if !plain.nil? && !confirmation.nil? && plain != confirmation
        confirmed = "#{name}_confirmation".to_sym
        label = I18n.human_attribute_name(password_key__secure, attr)
        errors.add(confirmed, I18n.error_message(password_key__secure, confirmed, :confirmation, { attribute: label }))
      end
      unless challenge.nil? || Password.verify_serialized(challenge, stored)
        challenged = "#{name}_challenge".to_sym
        errors.add(challenged, I18n.error_message(password_key__secure, challenged, :invalid))
      end
      nil
    end

    # @api private
    def password_key__secure = Inflector.underscore(model_name)
  end
end
