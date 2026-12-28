# In the class's own name, its class reopened around it.
class MbPlain < ActiveRecord::Base
  module Keyed
    extend ActiveSupport::Concern

    PREFIX = "k-"

    included do
      before_save { self.title = "#{PREFIX}#{title}" if title == "plain" }
      scope :keyed, -> { where("title LIKE ?", "#{PREFIX}%") }
    end

    class_methods do
      def key_of(title) = "#{PREFIX}#{title}"
    end
  end
end
