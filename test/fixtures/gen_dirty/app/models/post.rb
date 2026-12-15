# Dirty tracking as callbacks use it (docs/design.md D138): before_save
# sees the pending change, after_save the saved one.
SAVE_LOG = Array.new(0) { "" }

class Post
  enum :status, %i[draft live], default: :draft

  before_save { |r| r.note = "title was #{r.title_was}" if r.title_changed? }
  after_save do |r|
    SAVE_LOG << "after_save changed?=#{r.changed?} title=#{r.saved_change_to_title?} views=#{r.saved_change_to_views?}"
  end
end
