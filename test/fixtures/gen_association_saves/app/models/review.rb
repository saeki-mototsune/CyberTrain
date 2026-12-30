class Review
  belongs_to :post, inverse_of: :reviews
  belongs_to :author

  after_rollback { |review| SAVES << "rollback #{review.body}" }
end
