class Summary
  belongs_to :post, optional: true

  before_save { self.text = "of #{post&.title}" if text == "auto" }
end
