Cybertrain.configure do |c|
  c.session_cookie_name = "_from_app"
  c.max_page = 7
end

require_relative "../gen/environments"
