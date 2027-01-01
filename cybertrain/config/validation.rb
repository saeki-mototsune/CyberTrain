# Config's checks: what Application#boot refuses to start with, one method
# per area, and Config#validation_error, which asks them in boot's order
# (docs/design.md D65).
#
# Every method here only reads the Config (and, for time_zone and
# scheduler_tz, the system's zone files): none connects the database,
# creates a file or a directory, or resolves the secret. Those effects are
# cybertrain/config/files.rb's and Application#boot's, after the checks.
#
# The class is reopened here, not split into a validator object that takes
# a Config: each check reads a dozen ivars whose types Spinel already
# knows in this class, and the public names (`config.scheduler_error`)
# stay where applications and tests call them.
require "cybertrain/http/ip_address"
require "cybertrain/time_zone"
require "spinel-telemetry/dsn"
require "cybertrain/content_security_policy"

module Cybertrain
  class Config
    # The first problem boot would refuse to start with, "" when the
    # configuration is usable. The areas in the order boot has always
    # reported them, after the log settings: the session cookie and CSRF,
    # the test clock, the request and upload limits, the time zone, the background work, pagination, the
    # proxies, the health check, the feeds, the stream endpoint, the
    # locales, the authentication and access token limits, the mail delivery method, error
    # reporting, the security headers, the files origin and the encryption keys.
    # Reads only; safe to call from a test or a
    # `--check`-style command with no database and no writable disk.
    # @return [String]
    # @api public
    def validation_error
      problem = log_error
      return problem unless problem.empty?

      problem = session_same_site_error
      return problem unless problem.empty?

      problem = session_refresh_interval_error
      return problem unless problem.empty?

      problem = csrf_exempt_prefixes_error
      return problem unless problem.empty?

      problem = test_clock_error
      return problem unless problem.empty?

      problem = filter_path_prefixes_error
      return problem unless problem.empty?

      problem = max_body_bytes_error
      return problem unless problem.empty?

      problem = body_limits_error
      return problem unless problem.empty?

      problem = connection_limits_error
      return problem unless problem.empty?

      problem = idle_exit_error
      return problem unless problem.empty?

      problem = upload_limits_error
      return problem unless problem.empty?

      problem = time_zone_error
      return problem unless problem.empty?

      problem = scheduler_error
      return problem unless problem.empty?

      problem = max_page_error
      return problem unless problem.empty?

      problem = trusted_proxies_error
      return problem unless problem.empty?

      problem = health_error
      return problem unless problem.empty?

      problem = feeds_error
      return problem unless problem.empty?

      problem = stream_error
      return problem unless problem.empty?

      problem = i18n_error
      return problem unless problem.empty?

      problem = auth_error
      return problem unless problem.empty?

      problem = agent_error
      return problem unless problem.empty?

      problem = mail_delivery_error
      return problem unless problem.empty?

      problem = reporting_error
      return problem unless problem.empty?

      problem = security_error
      return problem unless problem.empty?

      problem = files_origin_error
      return problem unless problem.empty?

      problem = error_page_headers_error
      return problem unless problem.empty?

      encryption_error
    end

    # The error Application#boot reports for an unknown log_level
    # (CYBERTRAIN_LOG_LEVEL), log_format (CYBERTRAIN_LOG_FORMAT) or entry
    # of log_tags; "" when all are fine.
    # @return [String]
    # @api public
    def log_error
      level = @log_level
      unless level == :debug || level == :info || level == :warn || level == :error || level == :fatal || level == :none
        return "log_level must be :debug, :info, :warn, :error, :fatal or :none (got #{level.inspect})"
      end

      format = @log_format
      return "log_format must be :text or :json (got #{format.inspect})" unless format == :text || format == :json

      tags = @log_tags
      i = 0
      while i < tags.size
        tag = tags[i]
        unless tag == :request_id || tag == :remote_ip
          return "log_tags may hold :request_id and :remote_ip (got #{tag.inspect})"
        end

        i += 1
      end
      ""
    end

    # The error Application#boot reports when telemetry_dsn
    # (CYBERTRAIN_TELEMETRY_DSN) is set and does not parse
    # (SpinelTelemetry::Dsn.problem:
    # the reason, never the key), or error_sample_rate
    # (CYBERTRAIN_ERROR_SAMPLE_RATE), traces_sample_rate or
    # profiles_sample_rate is not a number from 0.0 to 1.0; ""
    # when all are fine. A refused variable is echoed by its first 20
    # bytes at most, followed by `...` when it is longer: a DSN pasted into
    # the wrong variable is not printed whole.
    # @return [String]
    # @api public
    def reporting_error
      dsn = @telemetry_dsn
      unless dsn.empty?
        why = SpinelTelemetry::Dsn.problem(dsn)
        return "telemetry_dsn must look like https://<public key>@<host>/<project id>: #{why}" unless why.empty?
      end
      why = Config.rate_problem("error_sample_rate", @error_sample_rate_text, @error_sample_rate)
      return why unless why.empty?

      why = Config.rate_problem("traces_sample_rate", @traces_sample_rate_text, @traces_sample_rate)
      return why unless why.empty?

      Config.rate_problem("profiles_sample_rate", @profiles_sample_rate_text, @profiles_sample_rate)
    end

    # Why a sample rate is refused, `""` when it is fine: its variable's
    # `text` (empty once assigned) must be digits with an optional fraction,
    # and `rate` from 0.0 to 1.0. A refused variable is echoed by its first
    # 20 bytes at most.
    # @param name [String]
    # @param text [String]
    # @param rate [Float]
    # @return [String]
    # @api private
    def self.rate_problem(name, text, rate)
      in_range = rate >= 0.0 && rate <= 1.0
      unless text.empty?
        return "" if Config.rate_text?(text) && in_range

        shown = text.bytesize > 20 ? "#{text.byteslice(0, 20).to_s}..." : text
        return "#{name} must be a number from 0.0 to 1.0 (got #{shown.inspect})"
      end
      return "" if in_range

      "#{name} must be a number from 0.0 to 1.0 (got #{rate})"
    end

    # The error Application#boot reports for CYBERTRAIN_FORCE_SSL,
    # CYBERTRAIN_HOSTS, the nonce directives or permissions_policy; "" when
    # all are fine.
    def security_error
      ssl = @force_ssl_text
      unless ssl.empty? || ssl == "1" || ssl == "true" || ssl == "0" || ssl == "false"
        return "CYBERTRAIN_FORCE_SSL must be 1, true, 0, false or empty (got #{ssl.inspect})"
      end

      hosts = @hosts_from_env
      i = 0
      while i < hosts.size
        name = hosts[i].to_s
        unless Config.host_name?(name)
          return "CYBERTRAIN_HOSTS: #{name.inspect} is not a host name (no scheme, path or wildcard)"
        end

        i += 1
      end
      directives = @content_security_policy_nonce_directives
      i = 0
      while i < directives.size
        directive = directives[i].to_s
        unless ContentSecurityPolicy.directive?(directive)
          return "content_security_policy_nonce_directives: #{directive.inspect} is not a directive"
        end

        i += 1
      end
      policy = @permissions_policy
      return "permissions_policy must not contain CR or LF" if policy.include?("\r") || policy.include?("\n")

      ""
    end

    # What {#error_page_headers} may not name, lowercase: `Cache-Control`,
    # which the error page sets itself, and the headers that describe the
    # response that failed (its body, its redirect, its cookies).
    ERROR_PAGE_REFUSED = ["cache-control", "connection", "content-disposition", "content-encoding", "content-length",
                          "content-range", "content-type", "etag", "last-modified", "location", "refresh",
                          "set-cookie", "transfer-encoding"].freeze

    # The error Application#boot reports when error_page_headers names a
    # header of {ERROR_PAGE_REFUSED} or an empty one; "" when it is fine.
    # @return [String]
    # @api public
    def error_page_headers_error
      names = @error_page_headers
      i = 0
      while i < names.size
        name = names[i].to_s
        if name.empty? || ERROR_PAGE_REFUSED.include?(name.downcase)
          return "error_page_headers must not name #{name.inspect}: an error page keeps no header of the failed " \
                 "response's body, redirect or cookies, and is always Cache-Control: no-store"
        end
        i += 1
      end
      ""
    end

    # The names development accepts by default: a browser there may use one
    # for the application and another for the files, so they do not count as
    # the application's own in {#files_origin_error}.
    LOOPBACK_HOSTS = ["localhost", "127.0.0.1", "[::1]"].freeze

    # The error Application#boot reports when files_origin
    # (CYBERTRAIN_FILES_ORIGIN) is not `http(s)://host[:port]`, is http
    # while force_ssl redirects http, or names a host the application
    # answers to (allowed_hosts, CYBERTRAIN_HOSTS), where every page would
    # become a 404; "" when it is fine or not set.
    # @return [String]
    # @api public
    def files_origin_error
      origin = @files_origin.to_s
      return "" if origin.empty?

      name = files_host
      if name.empty?
        return "files_origin (CYBERTRAIN_FILES_ORIGIN) must be http(s)://host or http(s)://host:port " \
               "with nothing after it (got #{origin.inspect})"
      end
      if @force_ssl && origin.start_with?("http://")
        return "files_origin (CYBERTRAIN_FILES_ORIGIN) must be https with force_ssl (got #{origin.inspect})"
      end
      return "" if LOOPBACK_HOSTS.include?(name)

      own = Array.new(0) { "" }
      @allowed_hosts.each { |h| own << h.downcase }
      @hosts_from_env.each { |h| own << h.downcase }
      return "" unless own.include?(name)

      "files_origin (CYBERTRAIN_FILES_ORIGIN) must not be a host of the application: #{name.inspect} is in " \
        "allowed_hosts or CYBERTRAIN_HOSTS (the files host is accepted without being listed)"
    end

    # The host of an origin `http(s)://host[:port]`, lowercased, or "" when
    # the text is anything else (a path, even "/", a query, user
    # information, a port outside 1 to 65535).
    # @param origin [String]
    # @return [String]
    # @api private
    def self.origin_host(origin)
      text = origin.to_s
      skip = 0
      skip = 7 if text.start_with?("http://")
      skip = 8 if text.start_with?("https://")
      return "" if skip == 0

      authority = text.byteslice(skip, text.bytesize - skip).to_s
      name = authority
      # After an IPv6 address's "]", or from the first ":".
      cut = authority.start_with?("[") ? authority.byteindex("]") : authority.byteindex(":")
      unless cut.nil?
        size = authority.start_with?("[") ? cut + 1 : cut
        name = authority.byteslice(0, size).to_s
        rest = authority.byteslice(size, authority.bytesize - size).to_s
        unless rest.empty?
          digits = rest.byteslice(1, rest.bytesize - 1).to_s
          port = Params.parse_int(digits, 0)
          return "" unless rest.start_with?(":") && port >= 1 && port <= 65_535
        end
      end
      Config.host_name?(name) ? name.downcase : ""
    end

    # The error Application#boot reports (and exits 1 on) when a
    # csrf_exempt_prefixes entry is not a usable prefix: each must start and
    # end with "/" (so "/api" cannot take "/apix" with it) and must not be
    # "/" alone (which would switch the check off for the whole app: that is
    # `c.csrf = false`, said plainly). "" when every entry is fine. A while
    # loop over the typed Array, no block (NOTES rules 32, 45).
    def csrf_exempt_prefixes_error
      prefixes = @csrf_exempt_prefixes
      i = 0
      while i < prefixes.size
        prefix = prefixes[i]
        unless prefix.size >= 2 && prefix.start_with?("/") && prefix.end_with?("/")
          return "csrf_exempt_prefixes entry #{prefix.inspect} must start and end with \"/\" and not be \"/\" alone"
        end
        i += 1
      end
      ""
    end

    # The error Application#boot reports (and exits 1 on) when test_clock
    # (CYBERTRAIN_TEST_CLOCK) is on outside the test environment: a header
    # that sets the clock is a test device, never a production setting, so
    # it stops the boot rather than being ignored (docs/design.md D133).
    # "" when it is off or the environment is test.
    # @return [String]
    # @api public
    def test_clock_error
      return "" unless @test_clock
      return "" if test?

      "CYBERTRAIN_TEST_CLOCK / test_clock is for the test environment only (env is #{@env.inspect})"
    end

    # The error Application#boot reports (and exits 1 on) when a
    # filter_path_prefixes entry is not a usable prefix: each must start and
    # end with "/" (so "/results" cannot take "/results.csv" with it, and
    # the byte after the prefix starts a segment) and must not be "/" alone
    # (which would mask the first segment of every path). "" when every
    # entry is fine. A while loop over the typed Array, no block (NOTES
    # rules 32, 45).
    def filter_path_prefixes_error
      prefixes = @filter_path_prefixes
      i = 0
      while i < prefixes.size
        prefix = prefixes[i]
        unless prefix.size >= 2 && prefix.start_with?("/") && prefix.end_with?("/")
          return "filter_path_prefixes entry #{prefix.inspect} must start and end with \"/\" and not be \"/\" alone"
        end
        i += 1
      end
      ""
    end

    # The error Application#boot reports when scheduler_interval,
    # job_poll_interval, job_max_attempts, job_threads, job_queues,
    # job_heartbeat_interval, job_heartbeat_stale, job_drain_timeout,
    # jobs_page_per_page, cache_prune_interval or scheduler_lease_ttl is
    # below 1, job_heartbeat_stale is not more
    # than job_heartbeat_interval (every live job would look abandoned), or
    # scheduler_lease_ttl is less than twice scheduler_interval (the lease
    # would lapse between two ticks of its holder), or scheduler_tz is not
    # a zone TimeZone can load;
    # "" when all are fine (a sleep of 0 would spin a thread; 0 attempts
    # would fail every job unrun).
    def scheduler_error
      return "scheduler_interval must be at least 1 (got #{@scheduler_interval})" if @scheduler_interval < 1
      return "job_poll_interval must be at least 1 (got #{@job_poll_interval})" if @job_poll_interval < 1
      return "job_max_attempts must be at least 1 (got #{@job_max_attempts})" if @job_max_attempts < 1
      return "job_threads must be at least 1 (got #{@job_threads})" if @job_threads < 1
      @job_queues.each do |queue|
        next if !queue.empty? && !queue.delete_suffix("*").include?("*")

        return "job_queues: #{queue.inspect} is no queue's name (a * stands only at its end)"
      end
      return "job_heartbeat_interval must be at least 1 (got #{@job_heartbeat_interval})" if @job_heartbeat_interval < 1
      return "job_heartbeat_stale must be at least 1 (got #{@job_heartbeat_stale})" if @job_heartbeat_stale < 1
      if @job_heartbeat_stale <= @job_heartbeat_interval
        return "job_heartbeat_stale (#{@job_heartbeat_stale}) must be more than job_heartbeat_interval (#{@job_heartbeat_interval})"
      end
      return "job_drain_timeout must be at least 1 (got #{@job_drain_timeout})" if @job_drain_timeout < 1
      return "jobs_page_per_page must be at least 1 (got #{@jobs_page_per_page})" if @jobs_page_per_page < 1
      return "cache_prune_interval must be at least 1 (got #{@cache_prune_interval})" if @cache_prune_interval < 1
      return "scheduler_lease_ttl must be at least 1 (got #{@scheduler_lease_ttl})" if @scheduler_lease_ttl < 1
      if @scheduler_lease_ttl < 2 * @scheduler_interval
        return "scheduler_lease_ttl (#{@scheduler_lease_ttl}) must be at least twice scheduler_interval (#{@scheduler_interval})"
      end
      zone_name = scheduler_tz
      return "scheduler_tz #{zone_name.inspect} is not a known time zone" unless TimeZone.find(zone_name).found?

      ""
    end

    # The error Application#boot reports when time_zone is not a zone
    # TimeZone can load from the system zoneinfo; "" when it is. Asked
    # before scheduler_error, so an unknown time_zone that scheduler_tz
    # follows is reported once, under its own name.
    # @return [String]
    # @api public
    def time_zone_error
      zone_name = @time_zone
      return "time_zone #{zone_name.inspect} is not a known time zone" unless TimeZone.find(zone_name).found?

      ""
    end

    # The error Application#boot reports when i18n_default_locale or an
    # entry of i18n_available_locales is not a locale name (`en`, `pt-BR`),
    # or the default is not in a non-empty i18n_available_locales; "" when
    # all are fine.
    def i18n_error
      default_name = @i18n_default_locale.to_s
      unless Config.locale_name?(default_name)
        return "i18n_default_locale (or CYBERTRAIN_I18N_DEFAULT_LOCALE) must be a locale name such as en or pt-BR (got #{default_name.inspect})"
      end
      list = @i18n_available_locales
      i = 0
      while i < list.size
        entry = list[i].to_s
        unless Config.locale_name?(entry)
          return "i18n_available_locales entries must be locale names such as en or pt-BR (got #{entry.inspect})"
        end
        i += 1
      end
      if !list.empty? && !list.include?(@i18n_default_locale)
        return "i18n_default_locale #{@i18n_default_locale.inspect} is not in i18n_available_locales #{list.inspect}"
      end

      ""
    end

    # The error Application#boot reports when mail_delivery_method is
    # not :smtp, :test or :log (from CYBERTRAIN_MAIL_DELIVERY_METHOD or an
    # assignment), or is :log outside development and test ({#local?}); ""
    # otherwise.
    # @return [String]
    # @api public
    def mail_delivery_error
      delivery = @mail_delivery_method
      return "" if delivery == :smtp || delivery == :test
      return "mail_delivery_method must be :smtp, :test or :log (got #{delivery.inspect})" unless delivery == :log

      local? ? "" : "mail_delivery_method #{mail_log_refusal}"
    end

    # Why :log is refused in this environment, for {#mail_delivery_error}
    # and Mailer.new, each of which names the setting in front.
    # @return [String]
    # @api private
    def mail_log_refusal
      ":log is for development and test only (env #{@env}): " \
        "it would write the sign-in and reset links mail carries to the log"
    end

    # The warning Application#boot logs (and boots on) when
    # mail_delivery_method is :test outside the test environment: every
    # mail is kept in memory and none is sent. "" otherwise.
    # @return [String]
    # @api public
    def mail_delivery_warning
      return "" unless @mail_delivery_method == :test && @env != "test"

      "mail_delivery_method is :test outside the test environment (env #{@env}): " \
        "mail is stored in memory (the mailer's deliveries) and not sent"
    end

    # The warning Application#boot logs (and boots on) when telemetry_dsn
    # is empty while `CYBERTRAIN_SENTRY_DSN`, its variable until 0.6.1
    # stopped reading it, is still set: the error reports it used to send
    # go nowhere. It names both variables and never the value. "" otherwise,
    # and in the test environment, where nothing is sent anyway. Kept for
    # one minor release (docs/design.md D117).
    # @return [String]
    # @api public
    def telemetry_dsn_warning
      return "" if @env == "test" || !@telemetry_dsn.empty?
      return "" if Config.env_or("CYBERTRAIN_SENTRY_DSN", "").strip.empty?

      "CYBERTRAIN_SENTRY_DSN is set but no longer read, so no error report is sent: " \
        "rename it to CYBERTRAIN_TELEMETRY_DSN"
    end

    # The error Application#boot reports when an auth_* setting is out of
    # range: auth_lockout_attempts and auth_idle_timeout below 0 (0 is
    # off), auth_lockout_period and auth_remember_for below 1; "" when all
    # are fine.
    def auth_error
      if @auth_lockout_attempts < 0
        return "auth_lockout_attempts must be 0 (off) or more (got #{@auth_lockout_attempts})"
      end
      return "auth_lockout_period must be at least 1 second (got #{@auth_lockout_period})" if @auth_lockout_period < 1
      return "auth_remember_for must be at least 1 second (got #{@auth_remember_for})" if @auth_remember_for < 1
      return "auth_idle_timeout must be 0 (off) or more (got #{@auth_idle_timeout})" if @auth_idle_timeout < 0

      ""
    end

    # The error Application#boot reports when agent_rate_limit or
    # agent_failure_limit is below 0 (0 is off), or openapi_path or
    # agent_path is neither "" nor starts with "/"; "" when all are fine.
    # That they are no other path of the framework is AgentFeature's to say:
    # without an `agent:` route neither is served.
    def agent_error
      return "agent_rate_limit must be 0 (off) or more (got #{@agent_rate_limit})" if @agent_rate_limit < 0
      return "agent_failure_limit must be 0 (off) or more (got #{@agent_failure_limit})" if @agent_failure_limit < 0

      problem = agent_path_problem("openapi_path", @openapi_path, "document")
      return problem unless problem.empty?

      agent_path_problem("agent_path", @agent_path, "MCP server")
    end

    # What is wrong with a path of agent_error's, whose setting is `name`.
    def agent_path_problem(name, path, what)
      return "" if path.empty? || path.start_with?("/")

      "#{name} must start with \"/\" (or be \"\" to turn the #{what} off), got #{path.inspect}"
    end

    # The error Application#boot reports when feed_status_interval,
    # feed_restart_limit or feed_restart_window is below 1; "" when all
    # are fine.
    def feeds_error
      return "feed_status_interval must be at least 1 (got #{@feed_status_interval})" if @feed_status_interval < 1
      return "feed_restart_limit must be at least 1 (got #{@feed_restart_limit})" if @feed_restart_limit < 1
      return "feed_restart_window must be at least 1 (got #{@feed_restart_window})" if @feed_restart_window < 1

      ""
    end

    # The error Application#boot reports when health_path is neither ""
    # nor a path starting with "/", health_worker_stale or
    # health_feed_stale is below 1, health_check_timeout is not above 0,
    # or the health check is on (a path),
    # health_feeds is on and health_feed_stale is not more than
    # feed_status_interval; "" when all
    # are fine.
    def health_error
      path = @health_path
      unless path.empty? || path.start_with?("/")
        return "health_path must start with \"/\" (or be \"\" to turn the health check off), got #{path.inspect}"
      end
      return "health_worker_stale must be at least 1 (got #{@health_worker_stale})" if @health_worker_stale < 1
      return "health_feed_stale must be at least 1 (got #{@health_feed_stale})" if @health_feed_stale < 1
      unless @health_check_timeout > 0.0
        return "health_check_timeout must be more than 0 (got #{@health_check_timeout})"
      end
      # Rows are written every feed_status_interval seconds: a limit no
      # longer than that makes every row stale between two writes. With
      # the health check off (path "") nothing reads the limit.
      if !path.empty? && @health_feeds && @health_feed_stale <= @feed_status_interval
        return "health_feed_stale (#{@health_feed_stale}) must be more than feed_status_interval " \
               "(#{@feed_status_interval}) while health_feeds is on"
      end

      ""
    end

    # The error Application#boot reports when stream_path is neither "" nor
    # a path starting with "/" (or is health_path), or a stream_* number is
    # below its minimum; "" when all are fine.
    def stream_error
      path = @stream_path
      unless path.empty? || path.start_with?("/")
        return "stream_path must start with \"/\" (or be \"\" to turn the stream endpoint off), got #{path.inspect}"
      end
      if !path.empty? && path == @health_path
        return "stream_path must differ from health_path (both are #{path.inspect})"
      end
      return "stream_poll_ms must be at least 10 (got #{@stream_poll_ms})" if @stream_poll_ms < 10
      return "stream_retention must be at least 1 (got #{@stream_retention})" if @stream_retention < 1
      return "stream_ping_interval must be at least 1 (got #{@stream_ping_interval})" if @stream_ping_interval < 1
      return "stream_max_connections must be at least 1 (got #{@stream_max_connections})" if @stream_max_connections < 1
      return "stream_max_message must be at least 125 (got #{@stream_max_message})" if @stream_max_message < 125
      return "stream_max_backlog must be at least 1 (got #{@stream_max_backlog})" if @stream_max_backlog < 1

      ""
    end

    # The error Application#boot reports when max_page is not an Integer of
    # at least 1, or "" when it is fine.
    def max_page_error
      value = @max_page
      case value
      when Integer
        return "" if value >= 1
      end
      "max_page must be an Integer of at least 1 (got #{value.inspect})"
    end

    # The error Application#boot reports when max_body_bytes is not a
    # positive Integer (nil would make every request with a body a
    # connection error in Server#serve); "" when it is one.
    def max_body_bytes_error
      value = @max_body_bytes
      case value
      when Integer
        return "" if value >= 1
      end
      "max_body_bytes must be an Integer of at least 1 (got #{value.inspect})"
    end

    # The error Application#boot reports when a body_limits entry could match
    # no request's path (the server compares plain paths, so a route's
    # `:name` or a percent-encoded path would leave its limit unused without
    # a word), its limit is not a positive Integer, or two entries are one
    # path (`/a` and `/a/`), where one limit would go unused; "" when all are
    # fine.
    def body_limits_error
      problem = ""
      seen = Array.new(0) { "" }
      @body_limits.each do |path, limit|
        next unless problem.empty?

        if !Config.limit_path?(path)
          problem = "body_limits entry #{path.inspect} must be a path that starts with \"/\", is not \"/\" alone " \
                    "and holds no \":name\", \"*name\", \"%\" or \"?\""
        elsif !Config.positive_limit?(limit)
          problem = "body_limits: the limit of #{path.inspect} must be an Integer of at least 1 (got #{limit.inspect})"
        else
          plain = Config.limit_segments(path).join("/")
          if seen.include?(plain)
            problem = "body_limits entry #{path.inspect} is the path of another entry too: keep one"
          end
          seen << plain
        end
      end
      problem
    end

    # Whether path can be a body_limits entry.
    # @api private
    def self.limit_path?(path)
      return false if !path.start_with?("/") || path.include?("%") || path.include?("?")

      segments = Config.limit_segments(path)
      !segments.empty? && segments.none? { |segment| segment.start_with?(":") || segment.start_with?("*") }
    end

    # @api private
    def self.limit_segments(path)
      path.split("/").reject(&:empty?)
    end

    # @api private
    def self.positive_limit?(limit)
      case limit
      when Integer
        return limit >= 1
      end
      false
    end

    # The error Application#boot reports when body_timeout, max_connections
    # or max_streams is not a positive Integer (a cap of 0 would refuse
    # every connection or every HTTP/2 stream); "" when all three are.
    def connection_limits_error
      timeout = @body_timeout
      usable = false
      case timeout
      when Integer
        usable = timeout >= 1
      end
      return "body_timeout must be an Integer of at least 1 (got #{timeout.inspect})" unless usable

      cap = @max_connections
      usable = false
      case cap
      when Integer
        usable = cap >= 1
      end
      return "max_connections must be an Integer of at least 1 (got #{cap.inspect})" unless usable

      streams = @max_streams
      case streams
      when Integer
        return "" if streams >= 1
      end
      "max_streams must be an Integer of at least 1 (got #{streams.inspect})"
    end

    # The error Application#boot reports when idle_exit is not a number of
    # seconds; "" when it is one, or 0.
    def idle_exit_error
      value = @idle_exit
      case value
      when Integer
        return "" if value >= 0
      end
      "idle_exit must be an Integer of at least 0 (got #{value.inspect})"
    end

    # The error Application#boot reports (and exits 1 on) when the upload
    # settings are unusable; "" when they are fine. A file larger than the
    # body limit could never arrive, so max_upload_bytes over max_body_bytes
    # and every body_limits entry is a mistake worth saying (checked only
    # when both are Integers: a bad max_body_bytes has its own message). It
    # is one setting for every path: where a path's limit is lower, that
    # limit is what bounds the file.
    def upload_limits_error
      limit = @max_upload_bytes
      case limit
      when Integer
        return "max_upload_bytes must be an Integer of at least 1 (got #{limit})" if limit < 1

        body_limit = @max_body_bytes
        case body_limit
        when Integer
          highest = body_limit
          @body_limits.each_value { |bytes| highest = bytes if bytes > highest }
          if limit > highest
            setting = highest > body_limit ? "the highest of body_limits" : "max_body_bytes"
            return "max_upload_bytes (#{limit}) must not exceed #{setting} (#{highest})"
          end
        end
      else
        return "max_upload_bytes must be an Integer of at least 1 (got #{limit.inspect})"
      end
      parts = @max_multipart_parts
      case parts
      when Integer
        return "max_multipart_parts must be an Integer from 1 to 4096 (got #{parts})" if parts < 1 || parts > 4096
      else
        return "max_multipart_parts must be an Integer from 1 to 4096 (got #{parts.inspect})"
      end
      root = @upload_root
      case root
      when String
        return "upload_root must be a non-empty String" if root.empty?
      else
        return "upload_root must be a non-empty String"
      end
      ""
    end

    # The error Application#boot reports (and exits 1 on) when a
    # trusted_proxies entry is not an IPv4 or IPv6 address or CIDR
    # (IpAddress.parse_network); "" when every entry is one. A while loop,
    # no block (NOTES rules 32, 45).
    def trusted_proxies_error
      entries = @trusted_proxies
      i = 0
      while i < entries.size
        entry = entries[i].to_s
        if IpAddress.parse_network(entry).empty?
          return "CYBERTRAIN_TRUSTED_PROXIES / trusted_proxies entry #{entry.inspect} is not an IP address or CIDR (e.g. 172.16.0.0/12)"
        end
        i += 1
      end
      ""
    end

    # The error Application#boot reports (and exits 1 on) when the
    # encryption keys are unusable; "" when they are fine. A set key must be
    # 64 hex characters, and so must each previous one; an unset key is an
    # error only when a model declares `encrypts`
    # ({Config.encryption_required}). String checks only: the encryption
    # itself (and openssl) is cybertrain/encryptor.rb's.
    def encryption_error
      key = @encryption_key
      hint = "make one with `cybertrain secret --hex`"
      if key.empty?
        return "CYBERTRAIN_ENCRYPTION_KEY is not set; #{hint}" if Config.encryption_required
      elsif !Config.encryption_key_text?(key)
        return "CYBERTRAIN_ENCRYPTION_KEY must be 64 hex characters; #{hint}"
      end
      previous = @encryption_keys_previous
      i = 0
      while i < previous.size
        unless Config.encryption_key_text?(previous[i])
          return "CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS entry #{i + 1} must be 64 hex characters"
        end

        i += 1
      end
      ""
    end

    # The error Application#boot reports (and exits 1 on) when
    # session_same_site is not a value browsers accept; "" when it is one.
    # Case-sensitive, since the value goes into the header as it is; a chain
    # of ==, not include? (spikes/NOTES.md rules 14 and 29).
    def session_same_site_error
      value = @session_same_site
      return "" if value == "Lax" || value == "Strict" || value == "None"

      "CYBERTRAIN_SESSION_SAME_SITE / session_same_site must be Lax, Strict or None (got \"#{value}\")"
    end

    # The error Application#boot reports when session_refresh_interval is
    # not an Integer of at least 0, or is on and session_max_age is not
    # larger (the browser would drop the cookie before a refresh is due);
    # "" when it is fine.
    # @return [String]
    # @api public
    def session_refresh_interval_error
      value = @session_refresh_interval
      case value
      when Integer
        return "" if value == 0
        return "" if value > 0 && @session_max_age > value

        if value > 0
          return "session_max_age (#{@session_max_age}) must be larger than session_refresh_interval (#{value}), " \
                 "or the session expires before it is refreshed"
        end
      end
      "session_refresh_interval must be an Integer of 0 (off) or more (got #{value.inspect})"
    end

    # ---- What the checks accept: byte-scan predicates ----------------------
    # Class methods, since callers outside a Config ask them too
    # (SslRedirect asks host_name?, Encryptor asks encryption_key_text?).

    # True when `text` is one or more digits, optionally followed by "."
    # and one or more digits. A byte scan (NOTES rule 62).
    def self.rate_text?(text)
      s = text.to_s
      n = s.bytesize
      i = 0
      i += 1 while i < n && s.getbyte(i) >= 48 && s.getbyte(i) <= 57
      return false if i == 0
      return true if i == n
      return false unless s.getbyte(i) == 46

      i += 1
      digits_from = i
      i += 1 while i < n && s.getbyte(i) >= 48 && s.getbyte(i) <= 57
      i == n && i > digits_from
    end

    # Whether text is a locale name: a 2-3 letter language, then any number
    # of `-` or `_` separated parts of 2-8 letters or digits (`en`, `ja`,
    # `pt-BR`, `zh-Hant-TW`), at most 35 bytes. A byte scan through a fresh
    # local (NOTES rule 62).
    # @param text [String]
    # @return [Boolean]
    # @api private
    def self.locale_name?(text)
      s = text.to_s
      len = s.bytesize
      return false if len < 2 || len > 35

      part = 0 # 0-based index of the part being read
      part_len = 0
      i = 0
      while i < len
        b = s.getbyte(i)
        if b == 45 || b == 95 # "-" "_"
          return false if part_len < 2
          return false if part == 0 && part_len > 3

          part += 1
          part_len = 0
        else
          letter = (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
          digit = b >= 48 && b <= 57
          return false unless letter || (digit && part > 0)

          part_len += 1
          return false if part_len > 8
        end
        i += 1
      end
      return false if part_len < 2
      return false if part == 0 && part_len > 3

      true
    end

    # Whether `text` is a host name as a Host header carries it, without
    # the port: letters, digits, `-` and `.` (neither first nor last), or
    # an IPv6 address in brackets. No scheme, path, port, userinfo or
    # wildcard. Reads its parameter through a fresh local (NOTES rule 62).
    # @param text [String]
    # @return [Boolean]
    # @api private
    def self.host_name?(text)
      s = text.to_s
      n = s.bytesize
      return false if n == 0 || n > 255

      if s.getbyte(0) == 0x5b # "["
        return false if n < 3 || s.getbyte(n - 1) != 0x5d # "]"

        i = 1
        while i < n - 1
          b = s.getbyte(i)
          ok = (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66) || (b >= 0x41 && b <= 0x46) ||
            b == 0x3a || b == 0x2e
          return false unless ok

          i += 1
        end
        return true
      end
      first = s.getbyte(0)
      last = s.getbyte(n - 1)
      return false if first == 0x2e || first == 0x2d || last == 0x2e || last == 0x2d

      i = 0
      while i < n
        b = s.getbyte(i)
        ok = (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x7a) || (b >= 0x41 && b <= 0x5a) || b == 0x2d || b == 0x2e
        return false unless ok

        i += 1
      end
      true
    end

    # Whether `text` is 64 hex digits, either case: an encryption key.
    def self.encryption_key_text?(text)
      s = text.to_s
      return false unless s.bytesize == 64

      i = 0
      while i < 64
        b = s.getbyte(i).to_i
        hex = (b >= 48 && b <= 57) || (b >= 97 && b <= 102) || (b >= 65 && b <= 70)
        return false unless hex

        i += 1
      end
      true
    end
  end
end
