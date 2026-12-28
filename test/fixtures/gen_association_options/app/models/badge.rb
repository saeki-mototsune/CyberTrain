class Badge
  belongs_to :owner, polymorphic: true, inverse_of: :badge
end
