# The "Quit" button of the desktop application (`cybertrain build
# --desktop`): that program has no window or menu of its own, so the page
# in the browser is where its user ends it. In any other build there is no
# such page: no button is shown and this answers 404.
class DesktopController < ApplicationController
  # Whoever sees a page can quit, signed in or not: the program listens on
  # 127.0.0.1 only, and its user may be at the sign-in page.
  allow_unauthenticated_access only: [:quit]
  before_action :require_desktop

  # POST /quit
  # The server stops once this response is sent, so the page is one that
  # needs nothing more of it: no layout, whose links would lead nowhere.
  def quit
    render :quit, layout: false
    Cybertrain::Desktop.quit
  end

  private

  def require_desktop
    head :not_found unless desktop?
    nil
  end
end
