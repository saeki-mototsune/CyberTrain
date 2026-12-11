# Integer enums (docs/design.md D136): role from a list, with a default;
# status from a Hash, its methods prefixed with the attribute's name.
class User
  enum :role, %i[member administrator bot], default: :member
  enum :status, { "in progress": 2, done: 5 }, prefix: true

  def staff? = administrator? || bot?
end
