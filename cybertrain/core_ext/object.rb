require "cybertrain/blank"

# What every value answers.
class Object
  # Whether the value counts as nothing: nil, false, an empty list, an empty
  # Hash, a String of white space only (the full-width space included), and
  # any object whose `empty?` is true. 0 is not blank.
  #
  # The id of a record that is not saved is 0 here, not nil, so
  # `post.id.blank?` is false for it: ask `post.new_record?`.
  # @return [Boolean]
  # @api public
  def blank? = respond_to?(:empty?) ? !!empty? : false

  # `!blank?`
  # @return [Boolean]
  # @api public
  def present? = !blank?

  # The value, or nil when it is blank: `params[:name].presence || "nobody"`.
  # @return [Object, nil]
  # @api public
  def presence = present? ? self : nil

  # Whether `collection` includes the value: `role.in?(%w[admin editor])`,
  # `"a".in?("cat")`, `4.in?(1..5)`.
  # @param collection [#include?]
  # @return [Boolean]
  # @raise [ArgumentError] when `collection` has no `include?` (nil, a number)
  # @api public
  def in?(collection)
    # Narrowed first (spikes/NOTES.md rule 14).
    case collection
    when Array then collection.include?(self)
    when Hash then collection.key?(self)
    when Range then collection.include?(self)
    when String
      raise TypeError, "no implicit conversion of #{self.class} into String" unless is_a?(String)

      collection.include?(to_s)
    else
      unless collection.respond_to?(:include?)
        raise ArgumentError, "The parameter passed to #in? must respond to #include?"
      end

      collection.include?(self)
    end
  end

  # The value when `collection` includes it, else nil:
  # `params[:sort].presence_in(%w[new old]) || "new"`.
  # @param collection [#include?]
  # @return [Object, nil]
  # @raise [ArgumentError] as {#in?}
  # @api public
  def presence_in(collection) = in?(collection) ? self : nil

  # A copy, for a Hash or an Array of what is in it as well.
  # @return [Object]
  # @api public
  def deep_dup
    case self
    when Hash, Array then Cybertrain::Blank.deep_copy(self)
    else dup
    end
  end

  # `user.try(:name)`: the method's answer, or nil when the value is nil or
  # has no such public method. `try(:add, 1)` hands the arguments on, and
  # `try { |user| ... }` runs the block with a value that is not nil.
  #
  # `spin run gen` writes the methods that the application's `try(:name)`
  # calls name into gen/try.rb, which replaces this one: a name that is
  # computed (`try(field)`) is found only when some call has it written out.
  # @param name [Symbol, nil]
  # @return [Object, nil]
  # @raise [ArgumentError] for a name no `try(:name)` has written out
  # @api public
  def try(name = nil, *args)
    return yield(self) if name.nil? && block_given?

    raise ArgumentError, Cybertrain::Blank.unknown_try(name.to_s, args.size)
  end

  # {#try}, but a method the value does not have raises NoMethodError.
  # @param name [Symbol, nil]
  # @return [Object, nil]
  # @raise [ArgumentError] as {#try}
  # @api public
  def try!(name = nil, *args)
    return yield(self) if name.nil? && block_given?

    raise ArgumentError, Cybertrain::Blank.unknown_try(name.to_s, args.size)
  end
end

class NilClass
  # @return [Boolean] true
  # @api public
  def blank? = true

  # @return [nil]
  # @api public
  def try(name = nil, *args) = nil

  # @return [nil]
  # @api public
  def try!(name = nil, *args) = nil
end

class FalseClass
  # @return [Boolean] true
  # @api public
  def blank? = true
end

class String
  # @return [Boolean] whether it is empty or white space only
  # @api public
  def blank? = Cybertrain::Blank.text?(self)

  # @param text [String]
  # @return [Boolean] `!include?(text)`
  # @api public
  def exclude?(text) = !include?(text)
end
