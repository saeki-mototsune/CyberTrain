class Rooms::CountJob < ApplicationJob
  def perform
    PRUNED << "counted"
  end
end
