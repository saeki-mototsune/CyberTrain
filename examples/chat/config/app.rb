# Application settings; see Cybertrain::Config for every option.
# Environment variables (PORT, CYBERTRAIN_ENV, CYBERTRAIN_DATABASE,
# CYBERTRAIN_SECRET_KEY_BASE, CYBERTRAIN_HOST, CYBERTRAIN_SESSION_SAME_SITE,
# CYBERTRAIN_SESSION_PARTITIONED, CYBERTRAIN_ALLOWED_HOSTS) are read before this block runs.
Cybertrain.configure do |c|
  # Links in mails (the password reset's) start with this, as in
  # CHAT_BASE_URL=https://chat.example.com: set it, with https, wherever the
  # app is served. Unset, they take the address the request came to,
  # which is trusted only in development, in tests, or when
  # CYBERTRAIN_HOSTS lists the app's hosts and the request is https;
  # anywhere else a reset mail is not sent and the log says why.
  c.setting_string :base_url, env: "CHAT_BASE_URL", default: ""

  # c.port = 3000
  # c.workers = 1

  # Development accepts localhost, 127.0.0.1 and [::1]. Add an exact
  # forwarding hostname here or via CYBERTRAIN_ALLOWED_HOSTS (comma-separated).
  # c.allowed_hosts << "my-preview.example.com"

  # Production marks the session cookie Secure (HTTPS only). Turn it
  # off only if production is really served over plain http://.
  # c.session_secure = false

  # Sent with every response; "" turns the header off.
  # c.permissions_policy = "camera=(), microphone=(), geolocation=()"

  # Content Security Policy, off until you set it. Start in report-only
  # mode, watch the browser console, then turn it on. The nonce lets
  # the tags csp_meta_tag, javascript_importmap_tags and
  # stylesheet_link_tag(nonce: true) through without "unsafe-inline".
  # When you list style-src, add nonce: true to the layout's
  # stylesheet_link_tag too, or the browser blocks the stylesheet.
  # c.content_security_policy do |p|
  #   p.default_src :self
  #   p.script_src :self, "https://cdn.jsdelivr.net"
  #   p.style_src :self
  # end
  # c.content_security_policy_nonce_directives = %w[script-src style-src]
  # c.content_security_policy_report_only = true

  # Translations (config/locales/*.yml). The default locale starts each
  # request; list more locales to accept them in I18n.locale= (and
  # pass I18n.available_locales to request.preferred_locale). A
  # missing key shows a marker, or raises
  # with i18n_raise_on_missing. To pick the locale per request, see
  # docs/guide/i18n.md (a set_locale before_action in
  # ApplicationController using request.preferred_locale).
  # c.i18n_default_locale = :en
  # c.i18n_available_locales = [:en, :ja]
  # c.i18n_raise_on_missing = true

  # Log lines as JSON objects (one per line) in production, for a
  # log collector; text otherwise. CYBERTRAIN_LOG_FORMAT sets the
  # format too, but an assignment here wins over the variable.
  # c.log_format = :json if c.production?
  # The request's tags on every log line it causes: :request_id (the
  # default) and :remote_ip (personal data, so off by default).
  # c.log_tags = [:request_id]

  # The bot API (Api::MessagesController) is called by programs with a
  # bearer token of their own, not from a page with a CSRF token.
  c.csrf_exempt_prefixes = ["/api/"]

  c.i18n_available_locales = [:en, :ja]
  c.i18n_raise_on_missing = true if c.test?
  c.log_level = :none if c.test?

  # Scripts from this origin only (Turbo is in vendor/javascript);
  # the inline <style> of the layout (which shows a person the controls
  # of their own messages) carries this response's nonce.
  c.content_security_policy do |p|
    p.default_src :self
    p.script_src :self
    p.style_src :self
    p.img_src :self, :data
    p.connect_src :self
  end
  c.content_security_policy_nonce_directives = %w[script-src style-src]
end

# Error reports go to a collector's DSN (CYBERTRAIN_TELEMETRY_DSN,
# with require "cybertrain/telemetry" in bin/<app>.rb) and to
# the subscribers added here. A subscriber is a class you write: a
# subclass of Cybertrain::ErrorSubscriber that defines report(event),
# which receives each Cybertrain::ErrorEvent on the reporter's own
# thread. bin/<app>.rb loads this file before app/, so define the
# class in this file, above the line that subscribes it (or in a
# file this one requires): a class under app/ is not loaded yet here.
# Cybertrain.error.subscribe(AuditSubscriber.new)

# A scheduled task: a cron expression (read in c.scheduler_tz, which
# follows c.time_zone, UTC by default, unless set), a unique name and
# a block. One process at a time leads the schedule; the web and
# worker roles both run it. Finished jobs stay in cybertrain_jobs
# until something deletes them: this one deletes the done ones a week
# old (failed ones are kept for the jobs command). It needs
# require "cybertrain/jobs" in bin/<app>.rb and bin/db.rb
# (`cybertrain generate job` adds it).
# Cybertrain::Scheduler.cron("0 4 * * *", "prune done jobs") do
#   Cybertrain::Job.prune_done(Time.now.to_i - 7 * 86_400)
#   nil
# end

# Every day at 04:00 UTC: the done rows of the jobs a message leaves
# (RoomActivityJob) are deleted a week later.
Cybertrain::Scheduler.cron("0 4 * * *", "prune done jobs") do
  Cybertrain::Job.prune_done(Time.current.to_i - 7 * 86_400)
  nil
end
