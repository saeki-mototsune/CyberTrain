class MbGoldCard < MbCard
  include MbChecked

  after_create :shine

  def shine = trace("shines")
end
