# has_secure_password, generates_token_for and the model's own writers
# (docs/design.md D256; test/secure_password.rb).
class Account
  has_secure_password
  has_secure_password :pin, validations: false
  has_many :notes

  generates_token_for :email_confirmation, expires_in: 3600 do |account|
    account.email_address
  end
  generates_token_for :unsubscribe

  attr_accessor :invite_code

  # A writer of the model's own: update(handle: "ann") calls it.
  def handle=(text)
    self.email_address = "#{text}@example.com"
  end
end
