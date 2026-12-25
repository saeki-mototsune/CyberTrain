# The signed-in user's agent tokens (cybertrain generate agent_tokens): the
# list, a new token, only with the current password, and revoking one. Its
# routes have no `agent:`, so a program cannot issue itself a token.
#
# Written by the generator; it is yours to change.
class AgentTokensController < ApplicationController
  GUESSES = 10
  GUESS_WINDOW = 3 * 60

  # Ten attempts per client address every three minutes, and ten per user,
  # counted with those on the account page (limit_password_guesses).
  rate_limit to: GUESSES, within: GUESS_WINDOW, only: [:create], with: :rate_limited
  before_action :limit_password_guesses, only: [:create]

  # GET /account/agent_tokens
  def index
    @agent_token = AgentToken.new
    show_tokens(AgentToken::DEFAULT_DAYS, "")
  end

  # POST /account/agent_tokens
  # The answer itself shows the new token, once: a redirect would have to
  # carry it, in a cookie or an address. Nothing may keep the page.
  def create
    response.set_header("Cache-Control", "no-store")
    fields = params.expect(agent_token: [:name, :days, :current_password])
    asked = fields["days"].to_i
    days = AgentToken::DAY_CHOICES.include?(asked) ? asked : AgentToken::DEFAULT_DAYS
    @agent_token = AgentToken.new(name: fields["name"].to_s)
    user = User.find(@current_user.id)
    digest = user.password_digest
    if user.authenticate(fields["current_password"].to_s)
      # authenticate may have saved a new hash of the same password: this
      # browser's key follows it, or the browser would be signed out.
      verified = user.password_digest
      session[:password_key] = Cybertrain::Password.session_key(verified) if verified != digest
      raw = issue_token(user, verified, @agent_token.name, days)
      if raw.empty?
        flash.now[:alert] = t(".wrong_password") if @agent_token.errors.empty?
        show_tokens(days, "")
        render :index, status: :unprocessable_entity
      else
        @agent_token = AgentToken.new
        show_tokens(AgentToken::DEFAULT_DAYS, raw)
        render :index, status: :created
      end
    else
      flash.now[:alert] = t(".wrong_password")
      show_tokens(days, "")
      render :index, status: :unprocessable_entity
    end
  end

  # DELETE /account/agent_tokens/:id
  # No password: revoking only takes access away.
  def destroy
    AgentToken.where(user_id: @current_user.id).find(params[:id]).destroy
    flash[:notice] = t(".revoked")
    redirect_to account_agent_tokens_path, status: :see_other
  end

  private

  # What the page shows: the tokens, the form's days, and the token just
  # issued ("" for none).
  def show_tokens(days, raw)
    @agent_tokens = AgentToken.where(user_id: @current_user.id).order(id: :desc).to_a
    @days = days
    @raw_token = raw
    nil
  end

  # Issues the token only while the row still holds the password just
  # verified, in one transaction (as User#save_unless_password_changed): a
  # password reset at the same moment either waits and revokes this token
  # too, or comes first and nothing is issued. "" when nothing was;
  # @agent_token then has the errors, if it was not valid.
  def issue_token(user, verified, name, days)
    raw = ""
    User.transaction do |c|
      if User.where(id: user.id, password_digest: verified).update_all(password_digest: verified) == 1
        issued = AgentToken.issue(user, name, days)
        raw = issued[1].to_s
      end
    end
    @agent_token.valid? if raw.empty?
    raw
  end

  # Counts this attempt in the row AccountsController's rate_limit named
  # "user" keeps for the user (Cybertrain::RateLimit says how its key is
  # made), so that whoever holds the user's browser guesses the password
  # no more often on two pages than on one. Give both the same window.
  def limit_password_guesses
    window = Cybertrain::Cache.now / GUESS_WINDOW
    key = "rate-limit:accounts:user:#{@current_user.id}:#{window}"
    rate_limited if Cybertrain::Cache.increment(key, expires_in: GUESS_WINDOW) > GUESSES
    nil
  end

  # What a client past the rate limit gets (the key is create's).
  def rate_limited
    flash[:alert] = t("agent_tokens.create.rate_limited")
    redirect_to account_agent_tokens_path, status: :see_other
    nil
  end
end
