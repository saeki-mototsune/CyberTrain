require_relative "production"

Cybertrain.configure do |c|
  c.session_cookie_name = "_from_staging"
end
