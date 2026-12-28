class MbPlain < ActiveRecord::Base
  include MbTyped
  include Keyed

  validates :title, presence: true
end
