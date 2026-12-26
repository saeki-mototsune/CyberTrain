# Extends its parent's `new`; its check has no condition, so it runs before the
# parent's callbacks.
class FormKidsController < FormsController
  protect_from_forgery with: :null_session

  def new
    mark "kid"
    super
  end
end
