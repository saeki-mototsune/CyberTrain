# What test/gen_try.rb reads and runs: every way an application writes
# `try(:name)`. `comment.try(:commented_out)` is no call.
class Reader
  attr_accessor :name

  def initialize(name)
    @name = name
  end

  def initials(size) = name[0, size]
  def join(first, second) = "#{first}#{second}"
  def moderator? = true

  # A method of its own called like the word.
  def self.try_name(value) = value.try(:name)
end

module ReaderCalls
  def self.name_of(value) = value&.try(:name)
  def self.initials_of(value) = value.try(:initials, [2, 3].min)
  def self.join_of(value)
    value.try(
      :join,
      format("%s,%s", "a", "b"), # one, two
      "c"
    )
  end

  def self.moderator(value) = "#{value.try(:moderator?)}"
  def self.type_of(value) = value.try(:[], "type")
  def self.store(value, word) = value.try(:[]=, "type", word)
  def self.rename(value, word) = value.try(:name=, word)
  def self.more(value) = value.try(:+, 1)
  def self.nowhere(value) = value.try(:no_class_has_it)
  def self.strict(value) = value.try! :name
  def self.picked(value, field) = value.try(field)
  def self.block(value) = value.try { |found| "#{found}!" }
  def self.text = "value.try(:in_a_string)"
end
