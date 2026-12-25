# What the sign-in, account and connections pages ask (cybertrain generate
# oauth).
module OauthHelper
  # The providers offered, by the names their URLs have.
  def oauth_provider_names
    OauthProviders.providers.map { |provider| provider.provider_name }
  end

  def oauth_provider_label(name)
    OauthProviders.label_of(name.to_s)
  end
end
