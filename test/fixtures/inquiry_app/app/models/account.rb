# Asked of test/gen_inquiry.rb; `role.owner?` of a comment is no question.
class Account
  attr_reader :role

  def initialize(role)
    @role = role
  end

  def admin? = role.inquiry.admin?

  def none? = role.inquiry.empty?

  def text = "is #{role.inquiry.editor? ? "an" : "no"} editor"

  def open_to?(other) = other.named?(role) || other.role.inquiry.guest?()
end
