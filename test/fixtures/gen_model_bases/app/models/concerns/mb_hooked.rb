# As modules were written before ActiveSupport::Concern.
module MbHooked
  def self.included(base)
    base.extend(ClassMethods)
    base.class_eval do
      scope :starred, -> { where(note: "*") }
      before_save { self.note ||= "hooked" }
    end
  end

  module ClassMethods
    def star(title)
      create!(title: title, note: "*")
    end

    def stars = starred.count
  end

  def hooked? = note == "hooked"
end
