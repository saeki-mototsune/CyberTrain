# The providers' accounts linked to the signed-in user (cybertrain generate
# oauth). Linking one is OauthController's, started from this page.
#
# Written by the generator; it is yours to change.
class ConnectionsController < ApplicationController
  # GET /connections
  def index
    @identities = @current_user.identities.order(:provider).to_a
    @password_set = Identity.password_set?(@current_user)
    linked = @identities.map { |identity| identity.provider }
    @unlinked = OauthProviders.providers.map { |provider| provider.provider_name }.reject { |name| linked.include?(name) }
  end

  # DELETE /connections/:id
  # Only once a password is set: without one, an account at a provider is the
  # way in.
  def destroy
    identity = @current_user.identities.find_by(id: params[:id].to_i)
    if identity.nil?
      flash[:alert] = t(".not_found")
    elsif Identity.password_set?(@current_user)
      identity.destroy
      flash[:notice] = t(".unlinked", provider: OauthProviders.label_of(identity.provider))
    else
      flash[:alert] = t(".password_first")
    end
    redirect_to connections_path, status: :see_other
  end
end
