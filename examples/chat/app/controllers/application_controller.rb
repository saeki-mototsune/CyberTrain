class ApplicationController < Cybertrain::Controller
  include Authentication
  include Sidebar

  rescue_from Cybertrain::RecordNotFound, with: :record_not_found

  before_action :set_locale

  helper_method :admin?, :html_lang

  private

  def record_not_found
    render plain: "Not Found", status: :not_found
  end

  # The locale of the request: ?locale=ja, else the one chosen before
  # (a cookie), else the browser's preference among en and ja.
  def set_locale
    param = params[:locale]
    if I18n.locale_available?(param)
      I18n.locale = param
      cookies[:locale] = param.to_s
      return nil
    end

    stored = cookies[:locale]
    if I18n.locale_available?(stored)
      I18n.locale = stored
      return nil
    end

    I18n.locale = request.preferred_locale(I18n.available_locales)
    nil
  end

  def html_lang
    I18n.locale.name
  end

  def admin?
    authenticated? && @current_user.administrator?
  end

  # The room with this id, when the signed-in user may read it: a
  # member, or anyone in an open room (who becomes a member). Raises
  # RecordNotFound otherwise, so a closed room's existence stays hidden.
  def find_room(id)
    room = Room.find(id)
    return room if room.member?(@current_user)
    raise Cybertrain::RecordNotFound, "room #{room.id}" unless room.open?

    room.add_member(@current_user)
    room
  end
end
