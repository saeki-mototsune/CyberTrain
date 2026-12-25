# The email address of someone who signs up with a provider that gave none, or
# did not say that it is verified (cybertrain generate oauth): the form that
# asks for it, and the code mailed there, which shows that it is theirs. Only
# then is it known whether a user has the address, and told to nobody else.
#
# Written by the generator; it is yours to change.
class OauthEmailsController < ApplicationController
  # A code works for ten minutes, once, and for five tries.
  CODE_LIFETIME = 600
  MAX_TRIES = 5

  allow_unauthenticated_access
  rate_limit to: 10, within: 10 * 60, only: [:create, :update], with: :rate_limited
  # Codes mailed to one address, whoever asks for them.
  rate_limit to: 5, within: 60 * 60, only: [:create], by: :address_key, name: "address", with: :rate_limited
  before_action :require_pending

  # GET /oauth_email/new
  def new_action
    @email = @pending.pending_email
    @provider = OauthProviders.label_of(@pending.pending_provider)
  end

  # POST /oauth_email
  # The same answer whether or not a user has the address.
  def create
    address = User.normalize_email_address(params[:email_address].to_s)
    if User.email_address_format?(address)
      code = format("%06d", SecureRandom.random_number(1_000_000))
      Cybertrain::Cache.delete(tries_key)
      Cybertrain::Cache.write(code_key, "#{code}:#{address}", expires_in: CODE_LIFETIME)
      OauthMailer.confirmation_code(address, code).deliver_later
      flash[:notice] = t(".sent", email_address: address)
      redirect_to edit_oauth_email_path, status: :see_other
    else
      flash[:alert] = t(".invalid")
      redirect_to new_oauth_email_path, status: :see_other
    end
  end

  # GET /oauth_email/edit
  def edit
  end

  # PATCH /oauth_email
  def update
    held = Cybertrain::Cache.read(code_key).to_s
    tries = Cybertrain::Cache.increment(tries_key, expires_in: CODE_LIFETIME)
    if held.empty? || tries > MAX_TRIES
      Cybertrain::Cache.delete(code_key)
      flash[:alert] = t(".expired")
      redirect_to new_oauth_email_path, status: :see_other
    elsif !Cybertrain::Crypto.secure_compare(params[:code].to_s.strip, held[0, 6].to_s)
      flash[:alert] = t(".wrong")
      redirect_to edit_oauth_email_path, status: :see_other
    elsif Cybertrain::Cache.delete(code_key)
      sign_up(held[7, held.size - 7].to_s)
    else
      # Another request has just used the code.
      flash[:alert] = t(".expired")
      redirect_to new_oauth_email_path, status: :see_other
    end
  end

  private

  def sign_up(address)
    session.delete(:oauth_pending)
    provider_name = @pending.pending_provider
    user = Identity.sign_up(provider_name, @pending.pending_uid, address)
    if user.nil?
      flash[:alert] = t("oauth.callback.address_in_use", provider: OauthProviders.label_of(provider_name))
      redirect_to new_session_path, status: :see_other
    else
      start_new_session_for(user)
      flash[:notice] = t("oauth.callback.welcome")
      redirect_to after_authentication_url, status: :see_other
    end
    nil
  end

  def require_pending
    @pending = OauthPending.from_text(session[:oauth_pending].to_s, Time.current.to_i)
    if @pending.nil?
      session.delete(:oauth_pending)
      flash[:alert] = t("oauth.callback.failed")
      redirect_to new_session_path, status: :see_other
    end
    nil
  end

  def code_key = "oauth/code/#{@pending.pending_id}"
  def tries_key = "oauth/tries/#{@pending.pending_id}"

  def address_key
    User.normalize_email_address(params[:email_address].to_s)
  end

  def rate_limited
    flash[:alert] = t("oauth.start.rate_limited")
    redirect_to new_oauth_email_path, status: :see_other
    nil
  end
end
