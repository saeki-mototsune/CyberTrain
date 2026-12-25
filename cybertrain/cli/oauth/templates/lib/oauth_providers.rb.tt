# The providers people can sign in with (cybertrain generate oauth), loaded by
# config/app.rb. A provider without a client id and secret (config/app.rb's
# settings) is not offered.
#
# Written by the generator; it is yours to change.
require "json"
require "cybertrain/http_client"
require "cybertrain/net/tls"
require "spinel-oauth"
@REQUIRES@

# Carries spinel-oauth's requests over Cybertrain::HttpClient: over TLS,
# without following redirects, to public addresses only.
class OauthTransport < SpinelOauth::Transport
  # The URL and the body can hold a secret: neither is logged, and
  # HttpClient's errors name the host alone.
  def perform_oauth_request(request)
    client = Cybertrain::HttpClient.new(timeout: 5, deadline: 15)
    headers = request.request_header_map
    answer = if request.request_verb == "POST"
               client.post(request.request_url, request.request_form_body,
                           content_type: "application/x-www-form-urlencoded", headers: headers)
             else
               client.get(request.request_url, headers: headers)
             end
    SpinelOauth::HttpAnswer.new(answer.status, answer.body)
  rescue Cybertrain::HttpClient::Error => e
    raise SpinelOauth::Error.new(SpinelOauth::Error::NETWORK, e.message)
  end
end

module OauthProviders
  @providers = Array.new(0) { SpinelOauth::Provider.new("", "") }
  @loaded = false
  @transport = OauthTransport.new

  # The providers that have a client id and a secret, in this order.
  def self.providers
    unless @loaded
      c = Cybertrain.config
@PROVIDERS@
      @loaded = true
    end
    @providers.select { |provider| provider.provider_configured? }
  end

  # Puts others in their place: for tests.
  def self.providers=(list)
    @loaded = true
    @providers = list
  end

  # The provider of that name; nil when there is none, or it is not configured.
  def self.named(name)
    providers.find { |provider| provider.provider_name == name }
  end

  # The name people read, "X" for "x"; the name itself for a provider that is
  # no longer offered.
  def self.label_of(name)
    provider = named(name)
    provider.nil? ? name : provider.provider_label
  end

  def self.transport = @transport

  # For tests: SpinelOauth::FakeTransport.
  def self.transport=(transport)
    @transport = transport
  end
end
@IF sign_up@

# A sign-up that waits for the person to show an email address is theirs: the
# provider gave none, or did not say that it is verified. It is kept in the
# encrypted session; the code mailed to the address is kept on the server
# (OauthEmailsController), so an old cookie cannot be used to guess it again.
class OauthPending
  # Seconds from the provider's answer to the last code that can be asked for.
  LIFETIME = 1800

  def initialize(pending_id, provider_name, uid, suggested_email, started_at)
    @pending_id = pending_id
    @pending_provider = provider_name
    @pending_uid = uid
    @pending_email = suggested_email
    @pending_started_at = started_at
  end

  def self.start(provider_name, profile, now)
    pending_id = Cybertrain::Crypto.random_token(16)
    uid = profile.profile_uid
    email = profile.profile_email
    OauthPending.new(pending_id, provider_name, uid, email, now)
  end

  # The one pending_text wrote; nil for any other text and once it is over.
  def self.from_text(text, now)
    return nil if text.empty?

    fields = SpinelOauth::Document.from_json(text)
    pending_id = fields.field_text("id")
    provider_name = fields.field_text("provider")
    uid = fields.field_text("uid")
    email = fields.field_text("email")
    started_at = fields.field_text("at").to_i
    return nil if pending_id.empty? || uid.empty? || now < started_at || now > started_at + LIFETIME

    OauthPending.new(pending_id, provider_name, uid, email, started_at)
  rescue SpinelOauth::Error
    nil
  end

  def pending_text
    JSON.generate({ "id" => @pending_id, "provider" => @pending_provider, "uid" => @pending_uid,
                    "email" => @pending_email, "at" => @pending_started_at.to_s })
  end

  def pending_id = @pending_id
  def pending_provider = @pending_provider
  def pending_uid = @pending_uid

  # The address the provider gave, "" for none: only a suggestion.
  def pending_email = @pending_email
end
@END@
