class Current < Cybertrain::CurrentAttributes
  attribute :user, :request_id
  attribute :account

  def self.signed_in? = !user.nil?
end
