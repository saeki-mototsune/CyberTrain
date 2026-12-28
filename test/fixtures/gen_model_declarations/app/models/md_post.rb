# Declarations laid out as Rails applications lay them out.
class MdPost
  belongs_to :md_author, # who wrote it
             optional: true,

             # kept in md_authors.md_posts_count
             counter_cache: true

  has_many(
    :md_remarks,
    dependent: :destroy,
  )

  enum :status, {
    draft: 0,
    live: 1,
  }, prefix: :is

  normalizes :title, with: ->(value) {
    value.strip
  }

  store_accessor :settings,
                 :theme,
                 :lang

  validates(
    *%i[title],
    presence: { message: "is needed", :unless => :untitled? },
    length: {
      maximum: 20,
    },
  )
  validates :slug,
            format: { with: /\A[a-z]+ # a word
                             \z/x },
            uniqueness: true,
            "allow_nil": true,
            if: [
              :live_now?,
              :slugged?,
            ]
  validate :no_shouting,
           :no_spam, on: %i[
             create
             update
           ]

  scope :popular, ->(least = 2) {
    # the most read first
    where("views >= ?", least)
      .order(views: :desc)
  }
  scope :titled, ->(word) do
    text = word.strip

    if text == ""
      order(:id)
    else
      where(title: text)
    end
  end
  scope :busy, -> {
    where(<<~SQL, 1).order(:id)
      views > 0
        AND "status" = ?
    SQL
  }
  scope :named, -> { where(<<~'SQL'.strip) }
    title = 'a#{b}'
  SQL
  scope :seen, ->(least) { where(<<~"SQL", least) }
    views \
      >= ? AND title <> '#{"}a"}'
  SQL
  scope(:quiet, -> { where("views = 0
                            AND status = 0") })

  def untitled? = note == "untitled"
  def live_now? = is_live?
  def slugged? = slug.to_s != "Raw"

  private

  def no_shouting
    errors.add(:title, "shouts") if title != "" && title == title.upcase
  end

  def no_spam
    errors.add(:title, "is spam") if title == "Buy now"
  end
end
