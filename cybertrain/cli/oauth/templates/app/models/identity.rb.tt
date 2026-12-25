# An account at a provider (X, LINE, ...) that signs a user in: the
# provider's name and the account's id there, unique together. Columns, the
# Cybertrain::Model superclass and `user` (from the user_id foreign key) come
# from gen/models/identity.rb.
#
# Written by `cybertrain generate oauth`; it is yours to change.
class Identity
  # The password_digest of a user who signed up with a provider and has set no
  # password: no password matches it (Cybertrain::Password reads it as no
  # digest at all). A password reset replaces it.
  NO_PASSWORD_DIGEST = "!"

  # Whether user can sign in with a password: without one, their last
  # identity is their only way in.
  def self.password_set?(user)
    user.password_digest != NO_PASSWORD_DIGEST
  end

  # The identity of an account at a provider, or nil.
  def self.of(provider_name, uid)
    Identity.find_by(provider: provider_name, uid: uid)
  end
@IF sign_up@

  # A new user with address, which the person has shown is theirs, and the
  # identity that signs them in, both or neither. nil when another user has
  # the address, or the account became someone's meanwhile.
  def self.sign_up(provider_name, uid, address)
    user = User.new(email_address: address)
    user.password_digest = NO_PASSWORD_DIGEST
@IF confirmable@
    user.confirmed_at = Time.current
@END@
    saved = false
    User.transaction do |c|
      saved = user.save
      Identity.create!(user_id: user.id, provider: provider_name, uid: uid) if saved
    end
    saved ? user : nil
  rescue Cybertrain::DB::UniqueViolation
    nil
  end
@END@
end
