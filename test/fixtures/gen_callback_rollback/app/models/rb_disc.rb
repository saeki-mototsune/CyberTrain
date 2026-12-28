class RbDisc
  belongs_to :rb_crate
  validates :name, exclusion: { in: ["bad"] }, if: :name?
end
