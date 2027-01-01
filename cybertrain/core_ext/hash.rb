# What a Hash answers as Active Support's does. Without `symbolize_keys!` and its
# kin: a compiled Hash keeps the class of the keys it was written with (D286).
module Cybertrain
  # Keys of a Hash and of the Hashes and Arrays in it, one way for all.
  module DeepKeys
    # @api private
    def self.string_key(key) = key.to_s

    # @api private
    def self.symbol_key(key) = key.respond_to?(:to_sym) ? key.to_sym : key

    # `value` with String keys, or with Symbol keys, in every Hash of it.
    # @api private
    def self.rekeyed(value, symbols)
      case value
      when Hash
        found = {}
        value.each { |key, item| found[symbols ? symbol_key(key) : string_key(key)] = rekeyed(item, symbols) }
        found
      when Array then value.map { |item| rekeyed(item, symbols) }
      else value
      end
    end

    # @api private
    def self.transformed(value, block)
      case value
      when Hash
        found = {}
        value.each { |key, item| found[block.call(key)] = transformed(item, block) }
        found
      when Array then value.map { |item| transformed(item, block) }
      else value
      end
    end

    # @api private
    def self.transformed_values(value, block)
      case value
      when Hash
        found = {}
        value.each { |key, item| found[key] = transformed_values(item, block) }
        found
      when Array then value.map { |item| transformed_values(item, block) }
      else block.call(value)
      end
    end

    # The pairs of `hash` in a Hash that takes keys and values of any class.
    # Spinel gives a Hash the classes of the keys and values it was written
    # with, and a copy of it (`dup`, `merge`) keeps them: a String key put in a
    # copy of `{ a: 1 }` raises TypeError.
    # @api private
    def self.copied(hash)
      found = {}
      hash.each { |key, value| found[key] = value }
      found
    end

    # `defaults` with the pairs of `hash` over them.
    # @api private
    def self.over(hash, defaults)
      found = copied(defaults)
      hash.each { |key, value| found[key] = value }
      found
    end

    # `mine` and `other` merged, the Hashes under one key of both as well.
    # @api private
    def self.merged(mine, other, block)
      found = copied(mine)
      other.each do |key, theirs|
        if found.key?(key)
          ours = found[key]
          found[key] = if ours.is_a?(Hash) && theirs.is_a?(Hash) then merged(ours, theirs, block)
                       elsif block.nil? then theirs
                       else block.call(key, ours, theirs)
                       end
        else
          found[key] = theirs
        end
      end
      found
    end
  end
end

class Hash
  # @return [Hash] with every key as a Symbol
  # @api public
  def symbolize_keys = transform_keys { |key| Cybertrain::DeepKeys.symbol_key(key) }

  # @return [Hash] with every key as a String
  # @api public
  def stringify_keys = transform_keys { |key| Cybertrain::DeepKeys.string_key(key) }

  # {#symbolize_keys}, in the Hashes and Arrays within as well.
  # @return [Hash]
  # @api public
  def deep_symbolize_keys = Cybertrain::DeepKeys.rekeyed(self, true)

  # {#stringify_keys}, in the Hashes and Arrays within as well.
  # @return [Hash]
  # @api public
  def deep_stringify_keys = Cybertrain::DeepKeys.rekeyed(self, false)

  # `transform_keys`, in the Hashes and Arrays within as well.
  # @return [Hash]
  # @api public
  def deep_transform_keys(&block) = Cybertrain::DeepKeys.transformed(self, block)

  # `transform_values`, in the Hashes and Arrays within as well.
  # @return [Hash]
  # @api public
  def deep_transform_values(&block) = Cybertrain::DeepKeys.transformed_values(self, block)

  # `merge`, where two Hashes under one key are merged too. A block decides
  # on any other key that both have: `|key, mine, theirs|`.
  # @param other [Hash]
  # @return [Hash]
  # @api public
  def deep_merge(other, &block) = Cybertrain::DeepKeys.merged(self, other, block)

  # {#deep_merge} in place.
  # @param other [Hash]
  # @return [self]
  # @api public
  def deep_merge!(other, &block) = merge!(Cybertrain::DeepKeys.merged(self, other, block))

  # `defaults` with the Hash's own pairs over them.
  # @param defaults [Hash]
  # @return [Hash]
  # @api public
  def reverse_merge(defaults) = Cybertrain::DeepKeys.over(self, defaults)

  # @param defaults [Hash]
  # @return [Hash] {#reverse_merge}
  # @api public
  def with_defaults(defaults) = Cybertrain::DeepKeys.over(self, defaults)

  # {#reverse_merge} in place.
  # @param defaults [Hash]
  # @return [self]
  # @api public
  def reverse_merge!(defaults) = replace(Cybertrain::DeepKeys.over(self, defaults))

  # @param defaults [Hash]
  # @return [self] {#reverse_merge!}
  # @api public
  def with_defaults!(defaults) = replace(Cybertrain::DeepKeys.over(self, defaults))

  # Raises for a key that is not one of `names`.
  # @return [self]
  # @raise [ArgumentError]
  # @api public
  def assert_valid_keys(*names)
    known = names.flatten
    each_key do |key|
      next if known.include?(key)

      raise ArgumentError, "Unknown key: #{key.inspect}. Valid keys are: #{known.map(&:inspect).join(", ")}"
    end
    self
  end
end
