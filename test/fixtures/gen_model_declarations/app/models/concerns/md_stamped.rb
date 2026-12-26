module MdStamped
  extend ActiveSupport::Concern

  included do
    before_save -> { stamp("concern") }

    validate do
      errors.add(:views, "are below zero") if views.negative?
    end
  end

  def stamp(text)
    MD_LOG << "#{text} #{title}"
  end
end
