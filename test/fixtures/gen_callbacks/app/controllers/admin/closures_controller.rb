# The child of a class with closures, its own on the same lines.
module Admin
  class ClosuresController < ::ClosuresController


    before_action -> { mark "child" }, only: :index
    skip_before_action :named
  end
end
