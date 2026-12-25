# Settings of the tests (`cybertrain test` sets CYBERTRAIN_ENV=test), read
# after config/app.rb.
Cybertrain.configure do |c|
  # Raise on a key missing from both dictionaries rather than print a
  # marker into the page.
  c.i18n_raise_on_missing = true

  # Keep request logs out of the test programs' output (their stdout is
  # compared with test/*.rb.expected).
  c.log_level = :none
end
