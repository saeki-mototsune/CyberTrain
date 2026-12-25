class Receipt
  belongs_to :ticket

  validates :number, presence: true
end
