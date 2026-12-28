# No callback of its own: its saves open no transaction.
class CbPlain
  has_secure_token :token
  validates :title, presence: true
end
