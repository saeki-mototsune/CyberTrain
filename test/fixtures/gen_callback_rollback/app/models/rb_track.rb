class RbTrack
  belongs_to :rb_album

  before_save { |track| throw :abort if track.name == "stop" }
  before_destroy { |track| throw :abort if track.name == "keep" }
end
