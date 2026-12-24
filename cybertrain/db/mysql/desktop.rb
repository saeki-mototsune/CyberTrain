require "cybertrain/desktop"

module Cybertrain
  # @api private
  module Desktop
    # `cybertrain build --desktop` refuses an application on MySQL.
    def self.bring_up_to_date(_config)
      "a desktop build keeps its data in SQLite"
    end
  end
end
