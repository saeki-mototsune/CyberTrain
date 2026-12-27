# The scopes Rails applications write.
class MrPost < ApplicationRecord
  include MrRanked

  POPULAR = 100
  WORDS = %w[one two].freeze

  scope :popular, lambda { |least = POPULAR| where("views >= ?", least) }
  scope :in_words, lambda {
    where(title: WORDS)
  }
  scope :sorted_by, ->(sort) do
    case sort
    when "views" then order(views: :desc)
    when "title"
      order(:title)
    end
  end
  scope :titled, ->(title) { where(title: title) if title }
  scope :between, ->(least, most: nil, slugged: false) {
    found = where("views >= ?", least)
    found = found.where("views <= ?", most) if most
    next found unless slugged

    found.where.not(slug: nil)
  }
  scope :searched, ->(word) do
    return none if word.nil?
    return if word == ""

    like = "%#{sanitize_sql_like(word)}%"
    where("title LIKE ? ESCAPE '\\'", like)
  end
  scope :hot, ->(sort, least: 10) { popular(least).sorted_by(sort).titled(nil) }
  scope :first_by, -> column { order(column).first }
  scope :tagged, ->(*titles) { where(title: titles) }
  scope :having_all, ->(**columns) { where(columns) }
  scope :mine?, proc { |views| views && where(views: views) }
  scope :everything, -> { }
  scope :small_pages, -> { limit(PAGE) }
  scope :cheap_or_named, ->(title) { where("views < 10").or(where(title: title)) }
  scope :either, -> { popular(1000).or(in_words) }
  scope :in_parts, lambda {
    low = where(views: 5)
    high = where(views: 500)
    both = low.or(high)
    high.count == 1 ? both : low
  }
  scope :as_many_as, ->(title) { where(views: where(title: title).select(:views)) }
  scope :any_or_all, ->(title) { where(title: title).exists? ? where(title: title) : self }
  scope :named, ->(title) { find_by(title: title) }
  scope :unless_any, ->(title) { where(title: title).exists? ? where(views: 0) : nil }
  scope :unchanged, -> { all }
  scope :titled_any, ->(titles) { titles.map { |t| where(title: t) }.reduce(:or) }
  scope :titled_each, lambda { |titles|
    found = none
    while (title = titles.shift)
      found = found.or(where(title: title))
    end
    found
  }
end
