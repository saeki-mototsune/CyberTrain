# The rules of docs/design.md D145 on one model; test/model_validations_more.rb
# drives them.
class Signup
  validates :email, confirmation: true
  validates :code, confirmation: { case_sensitive: false }, allow_nil: true
  validates :terms_of_service, acceptance: true
  validates :eula, acceptance: { accept: ["yes", :ok] }, on: :create
  validates :newsletter, acceptance: { accept: true, allow_nil: false }, on: :account_setup
  validates :spam_trap, absence: true
  validates :ends_on, comparison: { greater_than: :starts_on }, allow_nil: true
  validates :closes_at, comparison: { greater_than_or_equal_to: :opens_at }, allow_nil: true
  validates :seats, comparison: { greater_than: 0, less_than_or_equal_to: 10 }, on: [:create, :account_setup]
  validates :price, comparison: { other_than: 0.0, less_than: 1000 }, allow_nil: true
  validates :nickname, comparison: { greater_than: "b" }, allow_nil: true
  validates :nickname, presence: true, strict: true, on: :strict_check
  validate :check_account, on: [:account_setup, :update]

  def check_account
    errors.add(:base, "account check ran")
  end
end
