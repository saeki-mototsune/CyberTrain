class User < Cybertrain::Model
  normalizes :email, with: -> email { email.strip.downcase }
  normalizes :phone, with: -> phone { phone.delete("^0-9") }
  normalizes :name, with: -> name { name.nil? ? "anonymous" : name.strip }, apply_to_nil: true
  attribute :remember, :boolean, default: false
  attribute :retries, :integer, default: 3
  attribute :note, :string
  store_accessor :settings, :theme, :locale
end
