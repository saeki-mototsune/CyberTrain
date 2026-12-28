# Sign up (cybertrain generate authentication). Rails' generator has no
# sign-up page and expects the first user to be created in the console;
# cybertrain has no console, so this is how the first user gets in.
# Delete it (and its routes) for an invitation-only application.
class RegistrationsController < ApplicationController
  allow_unauthenticated_access only: [:new, :create]
  # Ten sign-ups per client address every three minutes, as for signing
  # in: each one hashes a password and may mail a link, and each
  # "already been taken" says an address is registered.
  rate_limit to: 10, within: 3 * 60, only: [:create], with: :rate_limited

  # GET /sign_up
  def new
    @user = User.new
  end

  # POST /sign_up
  def create
    fields = params.expect(user: [:name, :email_address, :password, :password_confirmation])
    @user = User.new(name: text_param(fields[:name]), email_address: text_param(fields[:email_address]))
    @user.password = text_param(fields[:password])
    @user.password_confirmation = text_param(fields[:password_confirmation])
    if @user.save
      start_new_session_for(@user)
      flash[:notice] = t(".welcome")
      redirect_to after_authentication_url, status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  # What a client past the rate limit gets: the form again, with a
  # message (the key is create's).
  def rate_limited
    flash[:alert] = t("registrations.create.rate_limited")
    redirect_to sign_up_path, status: :see_other
    nil
  end
end
