class MdEntry
  include MdStamped

  normalizes :title, with: -> value { value.strip }

  with_options if: -> { views > 1 } do
    validates :note, presence: true
    validates :slug, length: { minimum: 4, unless: -> { slug.nil? } }
  end
  validate { |entry| entry.errors.add(:title, "has #{views} views") if entry.views > 10 }
  validate -> { errors.add(:views, "are few") }, if: [:counted?, ->(entry) { entry.views < 0 }]

  before_save { self.slug = title.downcase if slug.nil? || slug != "long" }
  before_save do |entry|
    stamp("slug #{slug}") if entry.title == ""
    MD_LOG << "slug #{entry.slug}"
  end
  around_save unless: -> { note == "quiet" } do |_entry, block|
    MD_LOG << "around before"
    block.call
    MD_LOG << "around after"
    loud
  end
  before_save MdAudit.new
  before_save -> { log "first" }, -> { log "second" }
  after_save MdAudit
  after_save -> {
    next if title == "none"

    log "third"
  }
  after_create_commit -> { stamp "commit" }
  after_update_commit if: [:loud, -> { slug == "two" }] do
    stamp("updated")
  end
  # The concern gives the class `keep`, and Kernel every object `format`.
  after_destroy { |entry| MD_LOG << format("%s!", entry.title); keep(entry) }
  after_destroy -> { log "gone" }
  after_destroy -> { log "gone" }
  with_options if: :counted? do
    before_destroy { |entry| MD_LOG << "goes #{entry.title}" }
  end
  before_destroy { mark }

  def self.mark = MD_LOG << "the class"
  def mark = MD_LOG << "marked #{title}"

  def counted? = true
  def loud = note != "quiet"

  private

  def log(text)
    MD_LOG << text
  end
end
