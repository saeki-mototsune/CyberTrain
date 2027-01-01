require "cybertrain/test"
require "cybertrain/form_object"
require "cybertrain/template"

# A record's errors (cybertrain/errors.rb, docs/design.md D294): the methods of
# Rails' ActiveModel::Errors and ActiveModel::Error. What each test expects is
# what ActiveModel 8.1.1 answers.

class Parcel < Cybertrain::FormObject
  attr_accessor :title, :size

  def model_name = "Parcel"

  def read_attribute(name)
    case name
    when :title then @title
    when :size then @size
    end
  end

  def validated_value__rule(name) = read_attribute(name)

  def run_own_rule__rule(owner, key, context)
    case key
    when "first" then errors.add(:base, "first")
    when "again" then errors.add(:base, "again")
    when "with OddRule" then errors.add(:size, :odd)
    else super
    end
    nil
  end

  validate :first, :again
  validates :title, :size, presence: true, length: { minimum: 3 }
  validates_with "Rules::OddRule"
  validate :again
  validates :size, numericality: { greater_than: 3 }
end

def refused
  parcel = Parcel.new
  parcel.title = ""
  parcel.size = "2"
  parcel.valid?
  parcel
end

def shown(errors) = errors.map { |error| "#{error.attribute} #{error.type}" }

test "the order: that of the lines, of the rules in a line, and of the attributes in a rule" do
  assert_equal ["base first", "title blank", "title too_short", "size too_short", "size odd", "base again",
                "size greater_than"], shown(refused.errors)
end

test "a validation that gen did not read" do
  parcel = refused
  message = assert_raises("ArgumentError") { parcel.run_own_rule__rule("Parcel", "gone", :create) }
  assert_includes message, "Parcel: gen did not read the line of the validation \"gone\""
end

test "one error" do
  error = refused.errors.objects[3]
  assert_equal :size, error.attribute
  assert_equal :too_short, error.type
  assert_equal "is too short (minimum is 3 characters)", error.message
  assert_equal "Size is too short (minimum is 3 characters)", error.full_message
  assert_equal 3, error.options[:count]
  assert_equal [:error, :count], error.details.keys
  assert_equal :too_short, error.details[:error]
  assert error.match?(:size)
  assert error.match?(:size, :too_short, count: 3)
  refute error.match?(:size, :too_short, count: 4)
  refute error.strict_match?(:size, :too_short)
  assert_equal "#<ActiveModel::Error attribute=size, type=too_short, message=is too short (minimum is 3 characters)>", error.inspect
  limit = refused.errors.objects[6]
  assert_equal [:error, :value, :count], limit.details.keys
  assert_equal 3, limit.details[:count]
  assert_equal "2", limit.details[:value]
end

test "each, and what goes over it" do
  errors = refused.errors
  lines = Array.new(0) { "" }
  errors.each { |error| lines << error.full_message }
  assert_equal errors.full_messages, lines
  assert_equal errors.full_messages, errors.to_a
  assert_equal 7, errors.size
  assert_equal 7, errors.count
  assert_equal 3, errors.count { |error| error.attribute == :size }
  assert_equal [:base, :title, :size], errors.attribute_names
  assert errors.any? { |error| error.type == :blank }
  refute errors.none?
  assert_equal ["title", "title"], errors.select { |error| error.attribute == :title }.map { |error| error.attribute.to_s }
  assert_equal 2, errors.count { |error| error.attribute == :title }
  assert errors.any? { |error| error.attribute == :title }
  refute errors.none?
  assert_equal :title, errors.find { |error| error.attribute == :title }&.attribute
  assert_equal 1, errors.first(1).size
  assert_equal errors.size, errors.inject(0) { |sum, _error| sum + 1 }
  assert_equal errors.attribute_names, errors.group_by(&:attribute).keys
end

test "messages, and the same as JSON" do
  errors = refused.errors
  assert_equal [:base, :title, :size], errors.messages.keys
  assert_equal ["first", "again"], errors.messages[:base]
  assert_equal ["Title can't be blank", "Title is too short (minimum is 3 characters)"], errors.to_hash(true)[:title]
  assert_equal ["Title can't be blank"], errors.as_json(full_messages: true)[:title].first(1)
  assert_equal "{\"base\":[\"first\",\"again\"],\"title\":[\"can't be blank\",\"is too short (minimum is 3 characters)\"]," \
               "\"size\":[\"is too short (minimum is 3 characters)\",\"must be odd\",\"must be greater than 3\"]}", errors.to_json
  assert_equal ["Title can't be blank", "Title is too short (minimum is 3 characters)"], errors.full_messages_for(:title)
  assert_equal [:blank, :too_short], errors.details[:title].map { |detail| detail[:error] }
  assert_equal 3, errors.group_by_attribute[:size].size
end

test "added?, of_kind? and where" do
  errors = refused.errors
  assert errors.added?(:title, :blank)
  refute errors.added?(:title, :too_short)
  assert errors.added?(:title, :too_short, count: 3)
  assert errors.of_kind?(:title, :too_short)
  assert errors.of_kind?(:title, "can't be blank")
  refute errors.of_kind?(:title, "odd")
  assert errors.added?(:base, "again")
  refute errors.added?(:base)
  assert_equal 1, errors.where(:title, :too_short).size
  assert_equal 0, errors.where(:title, :too_short, count: 9).size
end

test "delete, import, merge! and copy!" do
  errors = refused.errors
  assert_equal ["can't be blank"], errors.delete(:title, :blank)
  assert_nil errors.delete(:title, :blank)
  assert_equal ["is too short (minimum is 3 characters)"], errors.delete(:title)
  refute errors.key?(:title)
  other = Cybertrain::Errors.new
  other.add(:name, :taken)
  other.merge!(errors)
  assert_equal [:name, :base, :size], other.attribute_names
  other.import(errors.objects[0], attribute: "parcel.base")
  assert_equal "parcel.base", other.attribute_names.last.to_s
  other.copy!(errors)
  assert_equal errors.full_messages, other.full_messages
  errors.clear
  assert errors.empty?
  assert_equal 5, other.size
end

test "add gives the error, and raises with strict: true" do
  errors = Cybertrain::Errors.new
  error = errors.add(:title, :too_long, count: 2)
  assert_equal "is too long (maximum is 2 characters)", error.message
  assert_equal :invalid, errors.add(:title).type
  assert_equal "is odd", errors.add(:title, message: "is odd").message
  message = assert_raises("Cybertrain::StrictValidationFailed") { errors.add(:title, :blank, strict: true) }
  assert_equal "Title can't be blank", message
  assert_equal 3, errors.size
end

def rendered(source)
  template = Cybertrain::Template::Template.parse(source, "parcels/inline")
  env = { "parcel" => refused }
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(nil)).render(template, env)
end

test "in a template" do
  assert_equal "base title title size size base size ",
               rendered("<% parcel.errors.each do |error| %><%= error.attribute %> <% end %>")
  assert_equal "0 first", rendered("<% parcel.errors.take(1).each_with_index do |error, at| %><%= at %> <%= error.full_message %><% end %>")
  assert_equal "first, again", rendered("<%= parcel.errors.messages_for(:base).join(\", \") %>")
  assert_equal "Title can&#39;t be blank", rendered("<%= parcel.errors.full_messages_for(:title).first %>")
  assert_equal "true false", rendered("<%= parcel.errors.of_kind?(:title, :blank) %> <%= parcel.errors.added?(:title, :too_short) %>")
  assert_equal "must be odd", rendered("<%= parcel.errors.select { |e| e.type == :odd }.map { |e| e.message }.join %>")
  assert_equal "3", rendered("<%= parcel.errors.messages[:size].size %>")
  assert_equal "3 blank", rendered("<% e = parcel.errors.objects[3] %><%= e.options[:count] %> <%= parcel.errors.details[:title][0][:error] %>")
end

Cybertrain::Test.run!
