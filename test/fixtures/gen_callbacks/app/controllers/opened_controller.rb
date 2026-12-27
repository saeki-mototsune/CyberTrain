# The class method CyberTrain 0.4's authentication generator wrote: its []
# meant every action, and gen loads the class from a copy that says nil.
class OpenedController < ApplicationController
  before_action :require_authentication

  def self.allow_unauthenticated_access(only: [], except: [])
    skip_before_action(:require_authentication, only: only, except: except)
  end

  def index = render(plain: "index")

  def show = render(plain: "show")

  private

  def require_authentication = head(:unauthorized)
end
