PRUNED = Array.new(0) { "" }

class PruneJob < ApplicationJob
  queue_as :low

  def perform(limit, except: [], dry: false)
    PRUNED << "#{limit} #{except.inspect} #{dry}"
  end
end
