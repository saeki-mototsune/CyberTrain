module Feeds
  class Source < ApplicationRecord
    self.table_name = "feed_sources"

    belongs_to :account
    scope :secure, -> { where("url LIKE ?", "https:%") }
  end
end
