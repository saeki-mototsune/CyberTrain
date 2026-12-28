class Account
  has_many :invoices, primary_key: :number, foreign_key: :account_number, inverse_of: :account
  has_one :invoice, primary_key: :number, foreign_key: :account_number, inverse_of: :account
end
