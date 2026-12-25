# Sign-in with a provider (cybertrain generate oauth): `start` sends the
# browser to the provider and `callback` reads its answer.
#
#   an account that is linked           signs its user in
#   started by a signed-in user         links the account to that user
@IF sign_up@
#   not linked, a verified address      makes a user, and signs them in
#   not linked, any other address       asks for one first (OauthEmailsController)
#   not linked, an address in use       links nothing: that user signs in as
#                                       before and links it from /connections
@END@
@IF invite_only@
#   not linked                          is refused: users are invited
@END@
#
# Written by the generator; it is yours to change.
class OauthController < ApplicationController
  allow_unauthenticated_access
  # Per client address, as for signing in: each callback makes two requests
  # to the provider.
  rate_limit to: 20, within: 3 * 60, with: :rate_limited

  # POST /auth/:provider
  # A POST with the CSRF token, so that no other site can start a sign-in.
  def start
    provider = OauthProviders.named(params[:provider].to_s)
    base = provider.nil? ? "" : callback_base
    if provider.nil? || base.empty?
      go_back(t(".unavailable"))
    else
      client = SpinelOauth::Client.new(provider, OauthProviders.transport)
      attempt = client.start_attempt(owner_id, Time.current.to_i)
      session[:oauth_attempt] = attempt.attempt_text
      redirect_to client.authorize_url_for(attempt, base + oauth_callback_path(provider.provider_name)), status: :see_other
    end
  end

  # GET /auth/:provider/callback
  def callback
    text = session.delete(:oauth_attempt).to_s
    provider = OauthProviders.named(params[:provider].to_s)
    if provider.nil?
      go_back(t(".failed"))
    else
      name = provider.provider_name
      client = SpinelOauth::Client.new(provider, OauthProviders.transport)
      query = SpinelOauth::CallbackQuery.new(params[:code].to_s, params[:state].to_s, params[:error].to_s)
      attempt = SpinelOauth::Attempt.from_text(text)
      grant = client.finish(attempt, owner_id, callback_base + oauth_callback_path(name), query, Time.current.to_i)
      # The provider's name for the person, their picture and an access token
      # are in the grant too, for an application that keeps them.
      finish_with(provider, grant.grant_profile)
    end
  rescue SpinelOauth::Error => e
    # The message holds no secret, code or token.
    Cybertrain.logger.warn("oauth #{params[:provider]}: #{e.oauth_error_kind}: #{e.message}")
    go_back(e.oauth_error_kind == SpinelOauth::Error::DENIED ? t("oauth.callback.denied") : t("oauth.callback.failed"))
  end

  private

  def finish_with(provider, profile)
    current = @current_user
    identity = Identity.of(provider.provider_name, profile.profile_uid)
    if !current.nil?
      link_to_current(current, identity, provider, profile)
    elsif !identity.nil?
      sign_in(identity.user)
    else
@IF sign_up@
      sign_up_with(provider, profile)
@END@
@IF invite_only@
      go_back(t("oauth.callback.not_linked", provider: provider.provider_label))
@END@
    end
  end

  # A lockout (wrong passwords) does not stop this: no password was guessed.
  def sign_in(user)
    if user.nil?
      go_back(t("oauth.callback.failed"))
    else
      start_new_session_for(user)
      redirect_to after_authentication_url, status: :see_other
    end
    nil
  end

  def link_to_current(current, identity, provider, profile)
    label = provider.provider_label
    if identity.nil?
      Identity.create!(user_id: current.id, provider: provider.provider_name, uid: profile.profile_uid)
      flash[:notice] = t("oauth.callback.linked", provider: label)
    elsif identity.user_id == current.id
      flash[:notice] = t("oauth.callback.linked", provider: label)
    else
      flash[:alert] = t("oauth.callback.linked_elsewhere", provider: label)
    end
    redirect_to connections_path, status: :see_other
    nil
  end
@IF sign_up@

  def sign_up_with(provider, profile)
    address = User.normalize_email_address(profile.profile_email)
    unless profile.profile_email_verified? && User.email_address_format?(address)
      pending = OauthPending.start(provider.provider_name, profile, Time.current.to_i)
      session[:oauth_pending] = pending.pending_text
      redirect_to new_oauth_email_path, status: :see_other
      return nil
    end

    user = Identity.sign_up(provider.provider_name, profile.profile_uid, address)
    if user.nil?
      go_back(t("oauth.callback.address_in_use", provider: provider.provider_label))
    else
      flash[:notice] = t("oauth.callback.welcome")
      sign_in(user)
    end
    nil
  end
@END@

  # The signed-in user's id, "" for a visitor: a sign-in is finished by who
  # started it.
  def owner_id
    current = @current_user
    current.nil? ? "" : current.id.to_s
  end

  # Where the callback URL starts: the base_url setting, else the address the
  # request came to where the Host header is known to be safe (as the
  # Authentication concern's mail_link_base decides for links in mails), else
  # "" and an ERROR line. The provider's settings must list the whole URL.
  def callback_base
    c = Cybertrain.config
    configured = c.string_setting(:base_url)
    return configured.delete_suffix("/") unless configured.empty?

    base = Cybertrain::SslRedirect.base_url_of(request)
    return base if c.development? || c.test? || (c.host_check? && base.start_with?("https://"))

    Cybertrain.logger.error("oauth sign-in not started: set @BASE_URL_ENV@ to the application's https address")
    ""
  end

  # Back to where the button was, with a message.
  def go_back(message)
    flash[:alert] = message
    redirect_to @current_user.nil? ? new_session_path : connections_path, status: :see_other
    nil
  end

  def rate_limited
    go_back(t("oauth.start.rate_limited"))
  end
end
