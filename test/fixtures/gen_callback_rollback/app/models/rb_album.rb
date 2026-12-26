RB_LOG = Array.new(0) { "" }
RB_INCLUDED = Array.new(0) { "" }

class RbAlbum
  has_many :rb_tracks, dependent: :destroy
  has_one :rb_cover
  has_many :rb_taggings
  has_many :rb_genres, through: :rb_taggings
  accepts_nested_attributes_for :rb_tracks, allow_destroy: true
  accepts_nested_attributes_for :rb_cover, allow_destroy: true
  has_one_attached :sleeve
  has_rich_text :notes

  after_save :fail_when_asked
  after_touch :fail_when_asked
  before_destroy :fail_when_asked, :stay_when_kept
  after_destroy_commit { |album| RbAlbum.find_by!(title: "kept").destroy! if album.title == "chain" }
  before_save :sell, if: [:released?, :stock?]

  private

  def fail_when_asked
    raise ArgumentError, "asked" if title == "raise"
    raise Cybertrain::DB::Rollback if title == "rollback"
  end

  def stay_when_kept
    throw :abort if title == "kept"
  end

  def sell
    RB_LOG << "sell"
  end
end
