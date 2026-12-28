class VrClub < VrGroup
  validates :rules, length: { minimum: 2 }, on: :rules

  def kind_text = "club"
  def rules = ["one"]
end
