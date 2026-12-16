# The custom validators of D145 on one model; test/model_custom_validators.rb
# drives them.
class Person
  belongs_to :mentor, class_name: "Person", optional: true
  has_many :notes

  validates_with GoodnessValidator, fields: [:first_name, :last_name]
  validates :email, presence: true, email: true
  validates :nickname, email: { message: "is no address" }, allow_nil: true, on: :contact
  validates :last_name, word_count: 1..2, allow_blank: true
  validates_each :first_name, :last_name, allow_nil: true do |record, attr, value|
    record.errors.add(attr, "must start with upper case") if value.to_s.match?(/\A[[:lower:]]/)
  end
  validates_associated :notes, :mentor, if: :check_related?

  def check_related?
    first_name != "Skip"
  end
end
