module Cybertrain
  # The name of the environment the process runs in, what {Cybertrain.env}
  # returns: `Rails.env`'s counterpart, a String that can be asked. Spinel
  # has no `method_missing`, so the question for an environment of the
  # application's own, `staging?`, is a method gen/environments.rb adds for
  # each file of config/environments (Gen::EnvironmentsEmitter); without the
  # file, compare the name: `Cybertrain.env == "staging"`.
  # @example
  #   Cybertrain.env                # => "staging"
  #   Cybertrain.env.production?    # => false
  #   Cybertrain.env.local?         # => false
  #   Cybertrain.env.staging?       # => true, with config/environments/staging.rb
  # @api public
  class Environment < String
    # @return [Boolean]
    # @api public
    def development?
      self == "development"
    end

    # @return [Boolean]
    # @api public
    def test?
      self == "test"
    end

    # @return [Boolean]
    # @api public
    def production?
      self == "production"
    end

    # Development or test, see {Config#local?}.
    # @return [Boolean]
    # @api public
    def local?
      self == "development" || self == "test"
    end

    # What stops an application that has environment files, `names`, but
    # none for the environment it was started in (gen/environments.rb), as
    # Rails does: a mistyped CYBERTRAIN_ENV would otherwise run with the
    # settings of none.
    # @param env [String]
    # @param names [Array<String>]
    # @return [String]
    def self.missing_file(env, names)
      "CYBERTRAIN_ENV is #{env.inspect}, but config/environments/#{env}.rb does not exist " \
        "(the environments are #{names.join(", ")})"
    end
  end
end
