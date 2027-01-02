module CmLimited
  extend ActiveSupport::Concern

  included do
    class_attribute :cap, default: 5
    class_attribute :note,
                    instance_predicate: false
    delegate :owner_name, to: :cm_board, allow_nil: true
  end

  def over?(count) = count > cap
end
