# No callback, nor has RbDisc.
class RbCrate
  has_many :rb_discs
  accepts_nested_attributes_for :rb_discs, allow_destroy: true
end
