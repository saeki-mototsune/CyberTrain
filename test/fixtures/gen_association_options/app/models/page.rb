class Page
  belongs_to :site, primary_key: "domain", foreign_key: "domain", optional: true, touch: false
  belongs_to :user, optional: true
  has_many :visits
end
