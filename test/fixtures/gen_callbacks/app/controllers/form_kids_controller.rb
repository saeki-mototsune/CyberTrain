# Extends its parent's `new`; the check it declares takes the parent's place.
class FormKidsController < FormsController
  protect_from_forgery with: :null_session

  def new
    mark "kid"
    super
  end
end
