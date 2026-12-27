# Cybertrain::PermittedParams -- what Params#permit and #expect answer: a
# Hash with String keys, read by Symbol or String. A subclass of Hash, so
# everything that takes a Hash of attributes (the model writers, a form
# helper, JSON.generate, `case v when Hash`) takes it as it is
# (docs/design.md D266).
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
  # permitted parameters do. A nested level is a PermittedParams too. Every
  # method of Hash's that takes or makes a key is defined here for that; the
  # others are Hash's own, and their blocks are given the String keys.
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
    # first, since Params#each yields whatever the client sent, and a list's
    # items would be read as names (`user[]=password_digest`).
    # @return [Hash]
    # @raise [ForbiddenAttributesError] for parameters nothing permitted
    # @raise [ArgumentError] for anything else, as in Rails
    # @api private
    def self.assignable(attrs)
      case attrs
      when Params
        return PermittedParams.fresh if attrs.empty?
        return attrs.to_unsafe_h if attrs.all_permitted?

        raise ForbiddenAttributesError, "the parameters are not permitted: name what may be set with " \
                                        "params.expect(key: [:name]) or params.require(:key).permit(:name)"
      when Hash then attrs
      else
        given = attrs.is_a?(Array) ? "Array" : attrs.class.name
        message = "when assigning attributes, you must pass a Hash as an argument, #{given} passed"
        raise ArgumentError, message
      end
    end

    # The pairs of what a merge or an authenticate_by is given. Parameters
    # nothing permitted raise (Params#to_h), so neither takes a name that the
    # client chose; nil has none.
    # @api private
    def self.pairs_of(other)
      case other
      when Params then other.to_h
      when nil then PermittedParams.fresh
      when Hash then other
      else
        message = "a Hash or permitted parameters are needed here, got #{other.class.name}"
        raise ArgumentError, message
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

    # The names, a list a query refuses as SQL text, as it does {Params#keys}:
    # `permit(filter: {})` lets the client choose them.
    # @return [Array<String>]
    # @api public
    def keys
      out = Params.mixed_list
      each_key { |k| out << k }
      out
    end

    # The values, a list a query refuses as SQL text too.
    # @return [Array]
    # @api public
    def values
      out = Params.mixed_list
      each_value { |v| out << v }
      out
    end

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
    # @yield [key, old, new] the value for a key that both have
    # @return [PermittedParams] self
    # @api public
    def merge!(other)
      PermittedParams.pairs_of(other).each do |k, v|
        name = Key.string_of(k)
        self[name] = block_given? && key?(name) ? yield(name, self[name], v) : v
      end
      self
    end

    # {#merge!}, by its other name.
    # @api public
    def update(other)
      PermittedParams.pairs_of(other).each do |k, v|
        name = Key.string_of(k)
        self[name] = block_given? && key?(name) ? yield(name, self[name], v) : v
      end
      self
    end

    # {#[]=}, answering the value.
    # @api public
    def store(key, value)
      self[key] = value
      value
    end

    # Only `other`'s pairs from here on.
    # @return [PermittedParams] self
    # @api public
    def replace(other)
      given = PermittedParams.of(PermittedParams.pairs_of(other))
      clear
      given.each { |k, v| self[k] = v }
      self
    end

    # The values under the keys, nil for an absent one.
    # @return [Array]
    # @api public
    def values_at(*keys)
      out = Params.mixed_list
      keys.each { |key| out << self[key] }
      out
    end

    # {#values_at}, with the block's value for an absent key.
    # @raise [Params::ParameterMissing] for an absent key without a block
    # @api public
    def fetch_values(*keys)
      out = Params.mixed_list
      keys.each do |key|
        k = Key.string_of(key)
        out << (block_given? && !key?(k) ? yield(k) : fetch(k))
      end
      out
    end

    # The key, as a String, and its value; nil when it is absent.
    # @return [Array, nil]
    # @api public
    def assoc(key)
      k = Key.string_of(key)
      key?(k) ? [k, self[k]] : nil
    end

    # Takes the listed keys out and answers them.
    # @return [PermittedParams]
    # @api public
    def extract!(*keys)
      out = PermittedParams.fresh
      keys.each { |key| out[key] = delete(key) if key?(key) }
      out
    end

    # Drops all but the listed keys.
    # @return [PermittedParams] self
    # @api public
    def slice!(*keys)
      kept = Array.new(0) { "" }
      keys.each { |key| kept << Key.string_of(key) }
      dropped = Array.new(0) { "" }
      each_key { |k| dropped << k unless kept.include?(k) }
      dropped.each { |k| delete(k) }
      self
    end

    # A copy with the pairs the block answers true for.
    # @return [PermittedParams]
    # @api public
    def select
      out = PermittedParams.fresh
      each { |k, v| out[k] = v if yield(k, v) }
      out
    end

    # {#select}, by its other name.
    # @api public
    def filter
      out = PermittedParams.fresh
      each { |k, v| out[k] = v if yield(k, v) }
      out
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

    # A copy with each key the block answers for the String key.
    # @return [PermittedParams]
    # @api public
    def transform_keys
      out = PermittedParams.fresh
      each { |k, v| out[yield(k)] = v }
      out
    end

    # {#transform_keys} of this one.
    # @return [PermittedParams] self
    # @api public
    def transform_keys!
      out = PermittedParams.fresh
      each { |k, v| out[yield(k)] = v }
      replace(out)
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

    # {#reverse_merge} into this one.
    # @return [PermittedParams] self
    # @api public
    def reverse_merge!(other)
      PermittedParams.pairs_of(other).each { |k, v| self[k] = v unless key?(k) }
      self
    end

    # A copy of this level.
    # @return [PermittedParams]
    # @api public
    def dup
      out = PermittedParams.fresh
      each { |k, v| out[k] = v }
      out
    end

    # The same pairs, still read by Symbol or String (Rails answers a Hash
    # with indifferent access). With a block, the pairs it answers.
    # @yield [key, value] answers `[key, value]`
    # @return [PermittedParams]
    # @api public
    def to_h
      return dup unless block_given?

      out = PermittedParams.fresh
      each do |k, v|
        pair = yield(k, v)
        out[pair[0]] = pair[1]
      end
      out
    end

    def to_unsafe_h = dup

    # Always true: only permitted values are in it.
    # @api public
    def permitted? = true
  end
end
