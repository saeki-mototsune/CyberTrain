class RbDeck < RbPlayer
  def spin_up
    RB_LOG << "deck"
  end

  def strict? = true
end
