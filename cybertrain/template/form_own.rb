# The options a form reads itself. In a file of its own, without a require:
# `cybertrain check` reads them where no package is installed.
module Cybertrain
  module Template
    class FormParts
      # What form_with and form_for read on their own.
      OWN = %w[model scope url format html local remote namespace index as skip_enforcing_utf8].freeze
    end
  end
end
