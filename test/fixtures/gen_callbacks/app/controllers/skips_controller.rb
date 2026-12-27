# The skip stands above the include, whose callback is declared after it.
class SkipsController < SignedController
  skip_before_action :auth
  include Signed
  skip_before_action :auth, only: :open

  def index = render(plain: "index")

  def open = render(plain: "open")
end
