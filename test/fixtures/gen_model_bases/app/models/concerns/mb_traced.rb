MB_LOG = Array.new(0) { "" }

module MbTraced
  extend ActiveSupport::Concern

  included do
    scope :noted, -> { where.not(note: nil) }
    after_save { trace "saved" }
  end

  def trace(text)
    MB_LOG << "#{text} #{title}"
  end
end
