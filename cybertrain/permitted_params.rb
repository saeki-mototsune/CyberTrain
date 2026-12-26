# Cybertrain::PermittedParams -- what Params#permit and #expect answer: a
# Hash with String keys, read by Symbol or String. A subclass of Hash, so
# everything that takes a Hash of attributes (the model writers, a form
# helper, JSON.generate, `case v when Hash`) takes it as it is
# (docs/design.md D264).
require "cybertrain/key"

module Cybertrain
  # Raised when `new`, `create`, `update` or another method of a model that
  # takes attributes, or `where`, is given request parameters that nothing
  # permitted: `Article.new(params[:article])`. Name them with
  # {Params#permit} or {Params#expect}. Rails'
  # ActiveModel::ForbiddenAttributesError, under that name too.
  # @api public
  class ForbiddenAttributesError < StandardError
  end

  # The attributes `permit` and `expect` let through, ready for `Model.new`
  # or {Model#update}: a Hash whose keys are Strings and which `[]`, `fetch`,
  # `key?` and the others read by Symbol or String alike, as Rails'
  # permitted parameters do. A nested level is a PermittedParams too. What
  # this class does not define is Hash's: `select`, `filter` and
  # `transform_keys` answer a plain Hash, read by its String keys, and
  # `update` writes the key it is given: merge with {#merge!}.
  # @example
  #   attrs = params.require(:article).permit(:title, :body)
  #   attrs[:title]                          # => "Hi", as attrs["title"]
  #   Article.new(attrs.merge(user_id: 3))
  # @api public
  class PermittedParams < Hash
    # A fresh empty one, typed String => any value for the compiler: seeded
    # with a value of every scalar type and emptied (NOTES rules 9 and 46).
    # @api private
    def self.fresh
      h = PermittedParams.new
      h[""] = [nil, 0, 0.0, "", true][0]
      h.delete("")
      h
    end

    # The pairs of `other`, its keys as Strings and its nested Hashes as
    # PermittedParams.
    # @param other [Hash]
    # @return [PermittedParams]
    # @api private
    def self.of(other)
      out = PermittedParams.fresh
      other.each { |k, v| out[k] = v }
      out
    end

    # What a model takes for its attributes: a Hash (a PermittedParams is one)
    # as it is, and {Params} only when they are permitted (Params#permit!) or
    # empty. Every method that reads attributes out of an argument asks this
    # first, since Params#each yields whatever the client sent.
    # @return [Hash]
    # @raise [ForbiddenAttributesError]
    # @api private
    def self.assignable(attrs)
      case attrs
      when Params
        return PermittedParams.fresh if attrs.empty?
        return attrs.to_unsafe_h if attrs.all_permitted?

        raise ForbiddenAttributesError, "the parameters are not permitted: name what may be set with " \
                                        "params.expect(key: [:name]) or params.require(:key).permit(:name)"
      else attrs
      end
    end

    # The pairs of what a merge is given. Parameters nothing permitted raise
    # (Params#to_h), so a merge does not carry them to a model.
    # @api private
    def self.pairs_of(other)
      case other
      when Params then other.to_h
      else other
      end
    end

    # @param key [String, Symbol]
    # @return [Object, nil]
    # @api public
    def [](key) = super(Key.string_of(key))

    # @param key [String, Symbol]
    # @api public
    def []=(key, value)
      super(Key.string_of(key), value)
    end

    # The value under `key`, else the default or the block's value.
    # @param key [String, Symbol]
    # @raise [Params::ParameterMissing] when the key is absent and neither
    #   was given (a 400 unless rescued), as in Rails
    # @api public
    def fetch(key, *default)
      k = Key.string_of(key)
      return self[k] if key?(k)
      return yield(k) if block_given?
      return default[0] unless default.empty?

      raise Params::ParameterMissing.new("param is missing or the value is empty or invalid: #{k}", k)
    end

    # The value at the end of the keys: a level by name, a list's item by
    # number; nil when a step is absent or of another kind.
    # @api public
    def dig(key, *rest) = Params.dig_into(self[key], rest)

    # @param key [String, Symbol]
    # @return [Boolean]
    # @api public
    def key?(key) = super(Key.string_of(key))
    def has_key?(key) = key?(key)
    def include?(key) = key?(key)
    def member?(key) = key?(key)

    # Takes `key` out and answers its value, nil when it is absent.
    # @api public
    def delete(key) = super(Key.string_of(key))

    # Those of the listed keys that are present.
    # @return [PermittedParams]
    # @api public
    def slice(*keys)
      out = PermittedParams.fresh
      keys.each { |key| out[key] = self[key] if key?(key) }
      out
    end

    # All but the listed keys.
    # @return [PermittedParams]
    # @api public
    def except(*keys)
      out = dup
      keys.each { |key| out.delete(key) }
      out
    end

    # A copy with `other`'s pairs over these; `other`'s keys may be Symbols
    # (`article_params.merge(user_id: 3)`).
    # @param other [Hash]
    # @return [PermittedParams]
    # @api public
    def merge(other)
      out = dup
      PermittedParams.pairs_of(other).each { |k, v| out[k] = v }
      out
    end

    # {#merge} into this one.
    # @return [PermittedParams] self
    # @api public
    def merge!(other)
      PermittedParams.pairs_of(other).each { |k, v| self[k] = v }
      self
    end

    # A copy without the pairs the block answers true for.
    # @return [PermittedParams]
    # @api public
    def reject
      out = PermittedParams.fresh
      each { |k, v| out[k] = v unless yield(k, v) }
      out
    end

    # A copy without the nil values.
    # @return [PermittedParams]
    # @api public
    def compact = reject { |_k, v| v.nil? }

    # A copy without the blank values, as {Params#compact_blank}.
    # @return [PermittedParams]
    # @api public
    def compact_blank = reject { |_k, v| Params.blank_value?(v) }

    # A copy with each value the block answers.
    # @return [PermittedParams]
    # @api public
    def transform_values
      out = PermittedParams.fresh
      each { |k, v| out[k] = yield(v) }
      out
    end

    # A copy with those pairs of `other` whose keys are not here.
    # @param other [Hash]
    # @return [PermittedParams]
    # @api public
    def reverse_merge(other)
      out = dup
      PermittedParams.pairs_of(other).each { |k, v| out[k] = v unless out.key?(k) }
      out
    end

    # {#reverse_merge}, by Rails' other name.
    # @api public
    def with_defaults(other) = reverse_merge(other)

    # A copy of this level.
    # @return [PermittedParams]
    # @api public
    def dup
      out = PermittedParams.fresh
      each { |k, v| out[k] = v }
      out
    end

    # The same pairs, still read by Symbol or String (Rails answers a Hash
    # with indifferent access).
    # @return [PermittedParams]
    # @api public
    def to_h = dup
    def to_unsafe_h = dup

    # Always true: only permitted values are in it.
    # @api public
    def permitted? = true
  end
end
