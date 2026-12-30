class Profile
  belongs_to :author, optional: true

  validates :bio, presence: true
  before_save { |profile| SAVES << "profile #{profile.bio}" }
end
