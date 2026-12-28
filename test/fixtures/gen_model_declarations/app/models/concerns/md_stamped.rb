module MdStamped
  extend ActiveSupport::Concern

  included do
    before_save -> { stamp("concern") }

    validate do
      errors.add(:views, "are below zero") if views.negative?
    end
  end

  class_methods do
    def keep(entry) = MD_LOG << "kept #{entry.title}"
  end

  def stamp(text)
    MD_LOG << "#{text} #{title}"
  end
end
