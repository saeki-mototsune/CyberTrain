class MbGoldCard < MbCard
  after_create :shine

  def shine = trace("shines")
end
