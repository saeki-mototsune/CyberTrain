class Profile
  belongs_to :user, required: false
  has_one :badge, as: :owner
end
