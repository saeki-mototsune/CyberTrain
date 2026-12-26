class MbPlain < ActiveRecord::Base
  include MbTyped

  validates :title, presence: true
end
