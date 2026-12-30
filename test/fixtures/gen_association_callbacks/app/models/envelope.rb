class Envelope < ApplicationRecord
  belongs_to :content, polymorphic: true, dependent: :destroy
  before_destroy { |envelope| CALLS << "envelope before, of #{envelope.content&.body}" }
  after_destroy { CALLS << "envelope after" }
end
