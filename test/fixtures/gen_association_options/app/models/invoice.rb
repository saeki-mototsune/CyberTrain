class Invoice
  belongs_to :account, primary_key: :number, foreign_key: :account_number, optional: true
end
