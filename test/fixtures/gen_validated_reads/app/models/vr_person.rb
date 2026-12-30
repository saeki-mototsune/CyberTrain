class VrPerson < ApplicationRecord
  has_many :vr_members

  def to_s = "person #{name}"
end
