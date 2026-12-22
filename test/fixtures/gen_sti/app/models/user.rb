# Every user; Admin, SuperAdmin and Guest are kinds of user in the same
# table (D164).
STI_LOG = Array.new(0) { "" }

class User
  has_many :notes
  validates :name, presence: true
  scope :senior, -> { where_sql("level >= ?", [5]) }
  before_save { |u| STI_LOG << "User before_save #{u.name}" }

  # The generated create is a module's method, so super reaches it (D222).
  def self.create(attrs = {})
    STI_LOG << "User.create"
    super(attrs)
  end

  def title = "user #{name}"
  def kind = "user"
end
