class Site
  has_many :pages, primary_key: :domain, foreign_key: :domain, inverse_of: :site, dependent: :nullify
  has_many :visits, through: :pages, dependent: :restrict_with_error
end
