# A token with which a program acts for its user (cybertrain generate
# agent_tokens): sent as `Authorization: Bearer ctat_...`, it opens the
# routes config/routes.rb marks `agent:`, and every before_action judges
# the program as it judges the user (the Authentication concern's
# resume_agent). Only the token's SHA-256 digest is stored, so the token
# is shown once, when it is issued. Columns, the Cybertrain::Model
# superclass and `user` (from the user_id foreign key) come from
# gen/models/agent_token.rb.
#
# Written by the generator; it is yours to change.
class AgentToken
  # Every token starts with it: what tells one from another service's
  # bearer token, for the application and for a scanner of leaked secrets.
  PREFIX = "ctat_"
  SECRET_LENGTH = 32
  # The days a token works for that the page offers.
  DAY_CHOICES = [30, 90, 365].freeze
  DEFAULT_DAYS = 90

  validates :name, presence: true, length: { maximum: 100 }

  # Issues a token to user: [record, token]. The token is "" when the
  # record is not valid (see its errors), and cannot be read again later.
  def self.issue(user, name, days = DEFAULT_DAYS)
    secret = Cybertrain::Crypto.base58(SECRET_LENGTH)
    raw = "#{PREFIX}#{secret}"
    record = AgentToken.new(
      user_id: user.id, name: name.to_s.strip, token_digest: AgentToken.digest_of(raw),
      token_prefix: raw[0, PREFIX.size + 4].to_s, expires_at: Time.current + days * 86_400
    )
    saved = record.save
    [record, saved ? raw : ""]
  end

  # Whom the token acts for: nil when there is no such token (or not any
  # more), when it has expired, or when its user is gone.
  # Its last use is written at most once a minute.
  def self.grant_for(raw)
    return nil unless raw.start_with?(PREFIX) && raw.bytesize == PREFIX.size + SECRET_LENGTH

    found = AgentToken.find_by(token_digest: AgentToken.digest_of(raw))
    return nil if found.nil? || found.expired?

    user = User.find_by(id: found.user_id)
    return nil if user.nil?

    used = found.last_used_at
    now = Time.current
    found.update_columns(last_used_at: now) if used.nil? || now.to_i - used.to_i >= 60
    Cybertrain::Agent::Grant.new(found.id, found.user_id, found.name)
  end

  # What token_digest holds of a token.
  def self.digest_of(raw) = Digest::SHA256.hexdigest(raw)

  def expired?
    ends = expires_at
    ends.nil? || ends <= Time.current
  end
end
