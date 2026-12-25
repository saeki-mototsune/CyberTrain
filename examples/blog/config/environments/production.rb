# Settings of production (what a `cybertrain build` binary runs as unless
# CYBERTRAIN_ENV says otherwise), read after config/app.rb.
Cybertrain.configure do |c|
  # The session cookie is Secure (HTTPS only). Turn it off only if
  # production is really served over plain http://.
  # c.session_secure = false

  # Log lines as JSON objects (one per line), for a log collector.
  # CYBERTRAIN_LOG_FORMAT sets the format too, but an assignment here
  # wins over the variable.
  # c.log_format = :json
end
