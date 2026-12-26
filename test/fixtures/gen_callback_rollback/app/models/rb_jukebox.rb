class RbJukebox < RbPlayer
  def spin_up
    RB_LOG << "jukebox"
  end

  def strict? = false
end
