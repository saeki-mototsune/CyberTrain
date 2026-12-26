# No closure of its own, but it loads a file that has a copy, so it has one.
require_relative "application_controller"

class RoleKidsController < RolesController
  require_role only: :edit
  keyed only: :kept

  def kept = render(plain: "kept")
end
