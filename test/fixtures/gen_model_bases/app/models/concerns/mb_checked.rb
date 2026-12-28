# Included by a model and by its subclass again: once, as in Rails.
module MbChecked
  extend ActiveSupport::Concern

  included do
    validate { errors.add(:base, "checked") if title == "check" }
    after_create { trace "made" if note == "ag" }
  end
end
