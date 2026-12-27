class VrMember < ApplicationRecord
  belongs_to :vr_group, optional: true
  belongs_to :vr_person, optional: true
  has_one :vr_card, through: :vr_group

  attr_accessor :guests

  validates :vr_group, presence: true, on: :group
  validates :vr_group, absence: true, on: :alone
  validates :vr_card, presence: { message: "of %{attribute} is missing" }, on: :card
  validates :vr_person, uniqueness: { scope: :vr_group }, on: :once
  validates :vr_person, uniqueness: { scope: [:vr_group, :role] }, on: :once_a_role
  validates :vr_person, inclusion: { in: ->(member) { member.guests } }, on: :guest
end
