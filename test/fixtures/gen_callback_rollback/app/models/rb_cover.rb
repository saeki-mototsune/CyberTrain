class RbCover
  belongs_to :rb_album

  before_save { |cover| throw :abort if cover.name == "stop" }
  before_destroy { |cover| throw :abort if cover.name == "keep" }
end
