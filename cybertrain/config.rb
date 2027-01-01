require "cybertrain/logger"
require "cybertrain/params"
require "cybertrain/template/limits"
require "cybertrain/content_security_policy"
require "cybertrain/config/files"
require "cybertrain/environment"

module Cybertrain
  # The application's settings. Defaults come from the environment
  # (CYBERTRAIN_ENV, PORT, CYBERTRAIN_DATABASE, DATABASE_URL, CYBERTRAIN_SECRET_KEY_BASE,
  # SPINEL_WORKERS, CYBERTRAIN_HOST, CYBERTRAIN_ALLOWED_HOSTS, CYBERTRAIN_FILES_ORIGIN,
  # CYBERTRAIN_SESSION_SAME_SITE,
  # CYBERTRAIN_SESSION_PARTITIONED, CYBERTRAIN_MAX_PAGE, CYBERTRAIN_HTTP_ALLOW_PRIVATE,
  # CYBERTRAIN_WORKER, CYBERTRAIN_I18N_DEFAULT_LOCALE, CYBERTRAIN_AUTH_LOCKOUT_ATTEMPTS,
  # CYBERTRAIN_AUTH_LOCKOUT_PERIOD, CYBERTRAIN_AUTH_REMEMBER_FOR,
  # CYBERTRAIN_AUTH_IDLE_TIMEOUT, CYBERTRAIN_AGENT_RATE_LIMIT,
  # CYBERTRAIN_AGENT_FAILURE_LIMIT, CYBERTRAIN_OPENAPI_PATH,
  # CYBERTRAIN_TEST_CLOCK); config/app.rb then adjusts them:
  #
  #   Cybertrain.configure do |c|
  #     c.port = 3000
  #   end
  #
  # Read it anywhere as `Cybertrain.config`.
  # @example config/app.rb
  #   Cybertrain.configure do |c|
  #     c.log_level = :warn if c.local?
  #     c.max_render_depth = 20
  #   end
  #   Cybertrain.url_root = "https://example.com" if Cybertrain.config.production?
  # @api public
  class Config
    SECRET_LENGTH = 64

    # The default of `session_cookie_name`.
    SESSION_COOKIE_NAME = "_cybertrain_session"

    # The environment: `"development"` (the default), `"test"` or
    # `"production"` (the default in a binary from `cybertrain build`), or
    # a name of your own, such as `"staging"`, which gets production's
    # defaults ({#local?}). From `CYBERTRAIN_ENV`, an empty one counted as
    # unset. {Cybertrain.env} answers it with Rails' questions
    # (`Cybertrain.env.staging?`). Set the variable rather than this attribute:
    # the defaults of `database_path`, `session_secure` and
    # `mail_delivery_method` are derived from it before `config/app.rb` runs.
    # @return [String]
    # @api public
    attr_accessor :env

    # The address the server binds, `"127.0.0.1"`, from `CYBERTRAIN_HOST`. Use
    # `"0.0.0.0"` to listen on every interface (in a container; behind a
    # reverse proxy, keep the default).
    # @return [String]
    # @api public
    attr_accessor :host

    # Hostnames development requests may use, even when listening on
    # "0.0.0.0". Defaults to localhost, 127.0.0.1 and [::1]; the comma-separated
    # CYBERTRAIN_ALLOWED_HOSTS adds exact forwarding hostnames. No wildcards,
    # schemes or ports; IPv6 addresses include brackets. An empty list denies
    # every host. `CYBERTRAIN_HOSTS` entries ({#hosts_from_env}) are appended
    # too, and turn the same check on in production and test
    # ({#host_check?}); without them those environments do not check.
    # @return [Array<String>]
    # @api public
    attr_accessor :allowed_hosts

    # The port, `3000`, from `PORT`. A port given on the command line (`./blog
    # 8080`, `cybertrain server 8080`) wins.
    # @return [Integer]
    # @api public
    attr_accessor :port

    # The SQLite file, `"storage/<env>.sqlite3"`, from `CYBERTRAIN_DATABASE`.
    # Relative to the working directory.
    # @return [String]
    # @api public
    attr_accessor :database_path

    # The MySQL server an application built on the MySQL adapter connects
    # to, `mysql://user:password@host:3306/name`, from `DATABASE_URL`; ""
    # by default in every environment. Boot stops when it is empty on
    # MySQL. Not read on SQLite, which uses {#database_path}.
    # @return [String]
    # @api public
    attr_accessor :database_url

    # A read replica of the SQLite database (a LiteFS or other read-only
    # copy of the file), "" for none (the default). Reads run there inside
    # `Cybertrain::DB.connected_to(role: :reading)` and, with
    # {#automatic_replica_reads}, in GET and HEAD requests (docs/design.md
    # D178). Not read on MySQL, which uses {#database_replica_url}.
    # @return [String]
    # @api public
    attr_accessor :database_replica_path

    # A read replica of the MySQL database, from `DATABASE_REPLICA_URL`; ""
    # for none (the default). See {#database_replica_path}.
    # @return [String]
    # @api public
    attr_accessor :database_replica_url

    # Whether GET and HEAD requests read from the replica (Rails'
    # database selector), unless the session wrote less than
    # {#replica_read_delay} seconds ago. false by default; reads go to the
    # replica only inside `DB.connected_to(role: :reading)` then.
    # @return [Boolean]
    # @api public
    attr_accessor :automatic_replica_reads

    # How long after a write the session keeps reading from the primary
    # (2.0 seconds, Rails' default): the replica may not have the write yet.
    # @return [Float]
    # @api public
    attr_accessor :replica_read_delay

    # The secret the session and cookie keys are derived from, from
    # `CYBERTRAIN_SECRET_KEY_BASE`. Required unless {#local?} (boot fails
    # without it; `openssl rand -hex 32` makes one): development and test
    # create one in `tmp/secret_key`. Changing it ends every session.
    # @return [String]
    # @api public
    attr_accessor :secret_key_base

    # The key encrypted columns (`encrypts :api_key` in a model) are
    # encrypted with: 64 hex characters (32 bytes) from
    # `CYBERTRAIN_ENCRYPTION_KEY`, "" when unset. `cybertrain secret --hex`
    # makes one. It is not derived from {#secret_key_base}, so rotating the
    # session secret leaves stored data readable. Boot fails on a malformed
    # key, and on an empty one when a model declares `encrypts`.
    # @return [String]
    # @api public
    attr_accessor :encryption_key

    # Earlier encryption keys, tried in order after {#encryption_key} when a
    # stored value does not decrypt with it, and never used to encrypt:
    # `CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS`, a comma-separated list of 64-hex
    # keys. To rotate, make a new key, move the old one here, and re-save
    # the records (each save encrypts with the current key).
    # @return [Array<String>]
    # @api public
    attr_accessor :encryption_keys_previous

    # Where templates are read from in development and test, `"app/views"`. A
    # production binary uses the templates embedded by `cybertrain build`.
    # @return [String]
    # @api public
    attr_accessor :views_root

    # The static files directory, `"public"`, served before routing, and where
    # `public/<status>.html` error pages are found outside development and
    # test.
    # @return [String]
    # @api public
    attr_accessor :public_root

    # The layout every template renders in, `"layouts/application"`
    # (`app/views/layouts/application.html.erb`); ignored when that file does
    # not exist.
    # @return [String]
    # @api public
    attr_accessor :layout

    # `:info` (the default), `:debug`, `:warn`, `:error`, `:fatal`, or
    # `:none`, which also turns off the request log but still prints
    # errors; from `CYBERTRAIN_LOG_LEVEL` (`debug` ... `none`). Anything
    # else stops the boot ({#log_error}). `cybertrain test` sets `:none` for
    # its tests unless config/app.rb assigns it (the request log would
    # print between the test lines); the variable does not count as an
    # assignment there.
    # @return [Symbol]
    # @api public
    attr_reader :log_level

    # Sets {#log_level}, and records that it was given.
    # @param value [Symbol]
    # @api public
    def log_level=(value)
      @log_level = value
      @log_level_given = true
    end

    # Sets {#log_level} to `value` unless it was given, without counting as
    # given: `cybertrain test`'s default (`:none`, no request log between
    # the test lines).
    # @param value [Symbol]
    # @return [nil]
    # @api private
    def log_level_unless_given(value)
      @log_level = value unless @log_level_given
      nil
    end

    # How log lines are written: `:text` (the default,
    # `2026-11-11T12:00:00.123Z INFO Completed 200 in 12ms`) or `:json`,
    # one JSON object per line for log collectors; from
    # `CYBERTRAIN_LOG_FORMAT`. Anything else stops the boot ({#log_error}).
    # `cybertrain test` keeps text lines for its tests unless config/app.rb
    # assigns it (tests read captured log text); the variable does not
    # count as an assignment there.
    # @return [Symbol]
    # @api public
    attr_reader :log_format

    # Sets {#log_format}, and records that it was given.
    # @param value [Symbol]
    # @api public
    def log_format=(value)
      @log_format = value
      @log_format_given = true
    end

    # Sets {#log_format} to `value` unless it was given, without counting as
    # given: `cybertrain test`'s default (`:text`).
    # @param value [Symbol]
    # @return [nil]
    # @api private
    def log_format_unless_given(value)
      @log_format = value unless @log_format_given
      nil
    end

    # The request's tags on every log line it causes, in order, `[:request_id]`:
    # `:request_id` (the request id) and `:remote_ip` ({Request#client_ip};
    # off by default, it is personal data). `[]` turns the request tag off.
    # Anything else stops the boot ({#log_error}); Rails also takes Procs,
    # which this does not.
    # @example config/app.rb
    #   c.log_tags = [:request_id, :remote_ip]
    # @return [Array<Symbol>]
    # @api public
    attr_accessor :log_tags

    # The parameter names whose values are replaced with `[FILTERED]` in the
    # request log's `Started` line and on the development error page
    # (Rails' `filter_parameters`): `password`, `password_confirmation`,
    # `token`, `secret`, `secret_key_base`, `session_key`, `api_key`,
    # `authorization` and `^code$`, or the comma-separated names in
    # `CYBERTRAIN_FILTER_PARAMETERS` instead. A parameter is filtered when
    # its name contains one of them, ASCII case-insensitively (`password`
    # filters `user[password]`); `^` and `$` hold it to the start and the end
    # of the name (`^code$`, an OAuth callback's code, leaves `postal_code`
    # alone). `[]` turns filtering off.
    # @example config/app.rb
    #   config.filter_parameters = config.filter_parameters + ["otp", "ssn"]
    # @return [Array<String>]
    # @api public
    attr_accessor :filter_parameters

    # Path prefixes after which one segment is a secret: wherever the
    # framework writes a request's path (the request log's `Started` line,
    # a `Blocked host` line, the request of an error report, the
    # development error page), the whole segment that follows a listed
    # prefix is written `[FILTERED]`. For an application whose URLs carry
    # a secret of its own, such as a share link's token:
    # `/results/Zm9v.YmFy` is logged as `/results/[FILTERED]`. A prefix is
    # compared with the path as sent (not decoded) from its first byte and
    # must start and end with "/" (`"/results/"`, not `"/results"`, which
    # would also take `/results.csv`). Empty by default; the framework's
    # own signed tokens are masked by their shape without it. A secret in
    # the query string is a parameter: name it in {#filter_parameters}.
    # @example config/app.rb
    #   c.filter_path_prefixes = ["/results/", "/share/"]
    # @return [Array<String>]
    # @api public
    attr_accessor :filter_path_prefixes

    # The response headers an exception's error page keeps from the action
    # that failed; every other header and every cookie the action or its
    # callbacks had set is dropped with the failed response. The default is
    # `["Referrer-Policy"]`, so a page whose address holds a secret (a
    # password reset) keeps `no-referrer` when it fails. The error page is
    # always sent with `Cache-Control: no-store`, so that name is refused
    # here, as are the names that describe the failed response itself
    # (`Location`, `Set-Cookie`, `Content-Type`, ...): boot reports them
    # ({#error_page_headers_error}).
    # @example
    #   config.error_page_headers = config.error_page_headers + ["X-Robots-Tag"]
    # @return [Array<String>]
    # @api public
    attr_accessor :error_page_headers

    # The session cookie's name, `"_cybertrain_session"`.
    # @return [String]
    # @api public
    attr_accessor :session_cookie_name

    # The session cookie's Max-Age in seconds, two weeks (`1209600`). It
    # restarts whenever the session changes, and while the session is only
    # read when {#session_refresh_interval} is on;
    # {#session_absolute_max_age} bounds the session's whole life.
    # @return [Integer]
    # @api public
    attr_reader :session_max_age

    # @param seconds [Integer, Cybertrain::CalendarSpan] `2.weeks`, `1.month`
    # @api public
    def session_max_age=(seconds)
      @session_max_age = seconds.to_i
    end

    # The longest a session lives in seconds, however often it is used, two
    # weeks (`1209600`); `0` turns the limit off. The session cookie records
    # when it was first written, signed with the rest, and a cookie older
    # than this loads as an empty session, so a copied cookie cannot be
    # replayed past it. {Session#restart_lifetime!} starts the count again
    # (generated authentication calls it at sign-in, and also ends a
    # sign-in this long after its Session row's created_at).
    # @return [Integer]
    # @api public
    attr_reader :session_absolute_max_age

    # @param seconds [Integer, Cybertrain::CalendarSpan] `2.weeks`, `1.month`
    # @api public
    def session_absolute_max_age=(seconds)
      @session_absolute_max_age = seconds.to_i
    end

    # How often the session cookie is sent again while the session is only
    # read, in seconds: `0`, the default, never, so {#session_max_age}
    # counts from the last change. With an interval, a request whose cookie
    # was written at least that long ago gets it again with its Max-Age
    # restarted, so {#session_max_age} counts from the last visit (to
    # within the interval). {#session_absolute_max_age} still ends the
    # session, and caps the Max-Age: raise it too, since both are two weeks
    # by default. {#session_max_age} must be larger than the interval, or
    # boot fails.
    #
    # Not sent again: an empty session; one {Session#stamp_lifetime!}
    # gave its own lifetime or made a browser session (generated
    # authentication stamps every sign-in), whose end a new cookie would
    # not move; and a response a shared cache may store (a Cache-Control
    # without `private` or `no-store`), which waits for the next request.
    # Every write records its time in the session, about 40 bytes of the
    # 4096 a cookie may have: a session that would no longer fit is not sent
    # again when it is only read, and raises {Session::CookieOverflow} when
    # it changed.
    #
    # The cookie sent again holds the session as this request read it. When
    # another request of the same browser changes the session meanwhile and
    # is answered first, the older cookie replaces the change, a sign-out
    # included, as already happens when both requests change the session.
    # Only a request that is due can do it. Where a sign-out must hold,
    # end the sign-in on the server too (a row the session names, as
    # generated authentication does).
    # @example Signed in for 30 days since the last visit, 90 at most
    #   c.session_max_age = 30.days
    #   c.session_absolute_max_age = 90.days
    #   c.session_refresh_interval = 1.day
    # @return [Integer]
    # @api public
    attr_reader :session_refresh_interval

    # @param seconds [Integer, Cybertrain::CalendarSpan] `2.weeks`, `1.month`
    # @api public
    def session_refresh_interval=(seconds)
      @session_refresh_interval = seconds.to_i
    end

    # Whether the template `cache` helper stores fragments (D153), as
    # Rails' `perform_caching`: false in development and test unless
    # `CYBERTRAIN_PERFORM_CACHING` is 1 or true, true elsewhere. When false, the
    # block renders every time.
    # @return [Boolean]
    # @api public
    attr_accessor :perform_caching

    # Whether the session cookie is `Secure` (HTTPS only): false in
    # development and test, true elsewhere.
    # @return [Boolean]
    # @api public
    attr_accessor :session_secure

    # The session cookie's SameSite attribute, `"Lax"`, from
    # `CYBERTRAIN_SESSION_SAME_SITE`: `"Lax"`, `"Strict"` or `"None"`; any
    # other value stops the server at boot. `"None"` always adds `Secure`.
    # @return [String]
    # @api public
    attr_accessor :session_same_site

    # Whether the session cookie is `Partitioned`, `false`, from
    # `CYBERTRAIN_SESSION_PARTITIONED` (`1` or `true`); it adds `Secure` too.
    # With `"None"` it is for an app shown inside another site's frame,
    # such as an editor's preview.
    # @return [Boolean]
    # @api public
    attr_accessor :session_partitioned

    # Whether a reverse proxy on this host may name the client, `false`,
    # from `CYBERTRAIN_TRUSTED_PROXY` (`1` or `true`). When true, a request
    # whose connection comes from loopback (127.0.0.0/8, `::1`) takes its
    # {Request#client_ip} from the last hop of `X-Forwarded-For`, the one
    # the proxy appended; any other connection keeps its peer address. Turn
    # it on when the server listens on 127.0.0.1 behind nginx, Caddy or
    # kamal-proxy on the same machine, so that {Controller.rate_limit}
    # counts each visitor rather than the proxy. Nothing changes for a
    # client that connects directly from another machine: its header is
    # ignored.
    # The shorthand for `trusted_proxies` of `127.0.0.0/8,::1` (the
    # IPv4-mapped `::ffff:127.x.x.x` included); see {#trusted_proxies} for a
    # proxy in another container or on another machine.
    # @return [Boolean]
    # @api public
    attr_accessor :trusted_proxy

    # The proxies that may name the client besides loopback, `[]`, from
    # `CYBERTRAIN_TRUSTED_PROXIES`: comma-separated IPv4 or IPv6 addresses
    # or CIDRs (`172.16.0.0/12,10.0.0.0/8`, or one `172.18.0.2`). A request
    # whose connection comes from inside one of them takes its
    # {Request#client_ip} from the last hop of `X-Forwarded-For`. For a
    # proxy that reaches the app over a network rather than loopback:
    # kamal-proxy, which runs in its own Docker container and connects from
    # the bridge network's address (Docker hands those out of 172.16.0.0/12
    # by default). List only addresses no client can connect from: anyone
    # inside a listed network can choose the address a rate limit counts.
    # `trusted_proxy` is the shorthand for `127.0.0.0/8,::1`; the two add
    # up. An entry that is not an address or CIDR (or a prefix past /32 or
    # /128) stops the server at boot.
    # @return [Array<String>]
    # @api public
    attr_accessor :trusted_proxies

    # Whether http requests are redirected to https and https responses
    # carry `Strict-Transport-Security: max-age=63072000; includeSubDomains`
    # (the `SslRedirect` middleware), `false`, from `CYBERTRAIN_FORCE_SSL`
    # (`1` or `true`; `0`, `false` or empty is off, anything else stops the
    # server at boot).
    # Behind a TLS-terminating proxy the request counts as https when it
    # says `X-Forwarded-Proto: https` (the first element of a list).
    # Request#base_url believes that header only from a trusted proxy, so
    # also set {#trusted_proxy} or {#trusted_proxies}, or URLs the app
    # builds (a `turbo_stream_from ws: true` URL) say http and ws. The
    # health path is never redirected.
    # On, the session and cookie jar cookies are `Secure` whatever
    # {#session_secure} says ({#secure_cookies?}).
    # `cybertrain test` turns it off for its tests unless config/app.rb
    # assigns it (an exported CYBERTRAIN_FORCE_SSL would answer every test
    # request with a redirect to https).
    # @return [Boolean]
    # @api public
    attr_reader :force_ssl

    # Sets {#force_ssl}, and records that it was given.
    # @param value [Boolean]
    # @api public
    def force_ssl=(value)
      @force_ssl = value
      @force_ssl_given = true
    end

    # Sets {#force_ssl} to `value` unless an assignment gave it, without
    # counting as given: `cybertrain test`'s default (off).
    # @param value [Boolean]
    # @return [nil]
    # @api private
    def force_ssl_unless_given(value)
      unless @force_ssl_given
        @force_ssl = value
        # CYBERTRAIN_FORCE_SSL no longer counts, so a value boot would
        # refuse (security_error) does not stop the tests either.
        @force_ssl_text = ""
      end
      nil
    end

    # The `Host` names from `CYBERTRAIN_HOSTS` (comma-separated, `[]` when
    # unset), also appended to {#allowed_hosts}, after its loopback names:
    # with the check on, `localhost`, `127.0.0.1` and `[::1]` are accepted
    # too (a browser sends those only to its own machine). Set, they turn the host
    # check on outside development ({#host_check?}): a request whose Host
    # is not in {#allowed_hosts} or this list answers 403. Exact names (an
    # IPv6 address in brackets); no scheme, path, port or wildcard (boot
    # refuses one). `cybertrain test` empties it for its tests unless
    # config/app.rb assigns or changes it (an exported CYBERTRAIN_HOSTS
    # would turn the host check on and answer the test host 403).
    # @return [Array<String>]
    # @api public
    attr_reader :hosts_from_env

    # Sets {#hosts_from_env}, and records that it was given.
    # @param value [Array<String>]
    # @api public
    def hosts_from_env=(value)
      @hosts_from_env = value
      @hosts_from_env_given = true
    end

    # Sets {#hosts_from_env} to `value` unless an assignment gave it or it
    # was changed in place since CYBERTRAIN_HOSTS filled it, without
    # counting as given: `cybertrain test`'s default (no host check).
    # @param value [Array<String>]
    # @return [nil]
    # @api private
    def hosts_from_env_unless_given(value)
      @hosts_from_env = value unless @hosts_from_env_given || @hosts_from_env != @hosts_from_env_read
      nil
    end

    # The origin uploaded files are served from, `""` (the application's
    # own), from `CYBERTRAIN_FILES_ORIGIN`: `"https://files.example.net"`, a
    # second hostname that reaches this same application. Attached files on
    # the disk and Controller#redirect_to_blob then redirect to signed URLs
    # there, good for five minutes, and that hostname answers nothing else
    # (docs/design.md D195). A scheme, a host and an optional port: boot
    # refuses a path, a query, user information, or a host the application
    # itself answers to ({#allowed_hosts}). HostAuthorization accepts it
    # without its being listed. `cybertrain test` empties it for its tests
    # unless config/app.rb assigns it.
    # @example config/app.rb
    #   c.files_origin = "https://files.example-usercontent.com" if c.production?
    # @return [String]
    # @api public
    attr_reader :files_origin

    # Sets {#files_origin}, and records that it was given.
    # @param value [String]
    # @api public
    def files_origin=(value)
      @files_origin = value
      @files_origin_given = true
    end

    # Sets {#files_origin} to `value` unless an assignment gave it, without
    # counting as given: `cybertrain test`'s default (none).
    # @param value [String]
    # @return [nil]
    # @api private
    def files_origin_unless_given(value)
      @files_origin = value unless @files_origin_given
      nil
    end

    # The `Permissions-Policy` every response carries unless it sets its
    # own, `"camera=(), microphone=(), geolocation=()"`; `""` sends none.
    # A CR or LF stops the server at boot.
    # @example config/app.rb
    #   c.permissions_policy = "camera=(), microphone=(), geolocation=(self)"
    # @return [String]
    # @api public
    attr_accessor :permissions_policy

    # Whether the Content Security Policy is sent as
    # `Content-Security-Policy-Report-Only` (the browser reports
    # violations and blocks nothing), `false`.
    # @return [Boolean]
    # @api public
    attr_accessor :content_security_policy_report_only

    # The directives that get this request's nonce (`'nonce-...'`), `[]`:
    # with `%w[script-src style-src]`, a `<script>` written with
    # `javascript_tag(nonce: true)` runs under `script-src 'self'`. A name
    # that is not a directive stops the server at boot.
    # @return [Array<String>]
    # @api public
    attr_accessor :content_security_policy_nonce_directives

    # SQLite connections in the pool, `4`.
    # @return [Integer]
    # @api public
    attr_accessor :pool_size

    # Whether `public/` is served, `true`. Turn it off when the reverse proxy
    # serves it.
    # @return [Boolean]
    # @api public
    attr_accessor :static_files

    # Whether non-GET requests must carry the CSRF token, `true`. A request
    # without it gets 403. In the test environment it is off unless
    # config/app.rb assigns it (Rails' test environment has forgery
    # protection off): `cybertrain test` turns it off for its tests, and
    # Application#boot does for a server booted with CYBERTRAIN_ENV=test,
    # which another test suite drives (docs/design.md D133).
    # @return [Boolean]
    # @api public
    attr_reader :csrf

    # Sets {#csrf}, and records that it was given (`cybertrain test` turns
    # forgery protection off only when it was not).
    # @param value [Boolean]
    # @api public
    def csrf=(value)
      @csrf = value
      @csrf_given = true
    end

    # Whether {#csrf} was assigned (by config/app.rb or later), rather than
    # left at its default: what `cybertrain test`'s boot and a test
    # environment's Application#boot ask.
    # @return [Boolean]
    # @api private
    def csrf_given? = @csrf_given

    # Whether the application turned {#csrf} off itself: its pages then
    # carry no token. The test environment, which only leaves the check
    # out, still writes it.
    # @return [Boolean]
    # @api private
    def csrf_declined? = @csrf_given && !@csrf

    # Sets {#csrf} to `value` unless it was given, without counting as
    # given: the test environment's default (forgery protection off).
    # @param value [Boolean]
    # @return [nil]
    # @api private
    def csrf_unless_given(value)
      @csrf = value unless @csrf_given
      nil
    end

    # Puts {#csrf} and whether it was given back as a test found them
    # (ActionDispatch::IntegrationTest#with_forgery_protection).
    # @param value [Boolean]
    # @param given [Boolean]
    # @return [nil]
    # @api private
    def restore_csrf(value, given)
      @csrf = value
      @csrf_given = given
      nil
    end

    # Path prefixes whose non-GET requests skip the CSRF check, `[]`: for an
    # API that other programs call with a token of its own (a webhook
    # receiver, an SDK's ingest endpoint), where no browser session exists.
    # A prefix is compared with the request path as sent (not decoded) from
    # its first byte, so give it with both slashes: `"/api/"` exempts
    # `/api/notes` and `/api/1/events/`, not `/apix`. Anything not under a
    # listed prefix is checked as before. The exempt controller must
    # authenticate its callers itself (an API key in a header).
    # @example config/app.rb
    #   c.csrf_exempt_prefixes = ["/api/"]
    # @return [Array<String>]
    # @api public
    attr_accessor :csrf_exempt_prefixes

    # Whether a request's `X-Cybertrain-Test-Time` header sets the clock
    # while it runs (TestClock), `false`, from `CYBERTRAIN_TEST_CLOCK` (`1`
    # or `true`). For a server another test suite drives (a Rails
    # application's specs through cybertrain-rails), whose `travel_to`
    # cannot reach this process's Clock. Test environment only: boot
    # refuses it anywhere else ({#test_clock_error}). The clock is
    # process-wide, so the driver sends one request at a time.
    # @return [Boolean]
    # @api public
    attr_accessor :test_clock

    # The largest request body the server accepts, in bytes, `10485760`
    # (10 MiB); a longer one is answered 413 before the body is read. Raise
    # it for an endpoint that receives large uploads or compressed payloads
    # (the limit is on the bytes on the wire; see {Request#decoded_body} for
    # the decoded size). {#body_limits} sets another limit for some paths.
    # @return [Integer]
    # @api public
    attr_accessor :max_body_bytes

    # Body limits of their own for some paths, in bytes, lower or higher than
    # {#max_body_bytes}, `{}`: a small one for a public webhook, a large one
    # for the one route that takes uploads. An entry holds for its path and
    # everything below it (`"/webhooks/"` for `/webhooks` and
    # `/webhooks/stripe`, not for `/webhooksy`), a final slash changes
    # nothing, and the longest entry that matches wins; any other path has
    # {#max_body_bytes}. A longer body is answered 413 before it is read.
    #
    # The path is compared as the Router reads it: percent-decoded, doubled
    # slashes ignored. An encoded slash (`%2F`) and an extension such as
    # `.json` can be read two ways, and then the lower limit applies:
    # `/webhooks.json` has the low limit of `/webhooks`, but `/uploads.json`
    # needs an entry of its own to have the high one of `/uploads`. With
    # an encoded slash every entry above the path counts, not only the
    # longest. Write
    # other entries without an extension: `"/feed.json"` does not limit
    # `/feed`, which reaches the same action. Entries go by path, not by
    # controller and action: the server reads the body before the Router
    # runs, and the `_method` field that can change the verb is in it.
    # @example config/app.rb
    #   c.body_limits = { "/webhooks/" => 8_192, "/uploads/" => 52_428_800 }
    # @return [Hash{String => Integer}]
    # @api public
    attr_accessor :body_limits

    # Seconds the whole request body may take to arrive, counted from the
    # end of the head, `120`; past it the request is answered 408 and the
    # connection closes, however steadily the client trickles bytes (each
    # single wait is bounded by the server's 15 s read timeout). Raise it if
    # clients upload {#max_body_bytes} over slow links. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :body_timeout

    # The most connections the server holds open at once, `1024`, each a
    # thread; one accepted past it is answered 503 and closed. Stream
    # connections ({#stream_max_connections}) count too. Each holds a file
    # descriptor: keep it well below the process's limit (`ulimit -n`),
    # leaving room for the listener, logs, the database and other open
    # files, or the server cannot accept a connection even to answer 503.
    # At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :max_connections

    # Whether the server also speaks HTTP/2 over cleartext TCP, `true`: a
    # connection that opens with the HTTP/2 preface (h2c with prior
    # knowledge, as an h2c proxy upstream sends) is served as HTTP/2 on the
    # same port, any other as HTTP/1.1. Browsers, which speak HTTP/2 only
    # over TLS, still arrive as HTTP/1.1 or through the proxy. `false`
    # answers the preface 400, as an HTTP/1.1-only server does.
    # @return [Boolean]
    # @api public
    attr_accessor :http2

    # The most streams open at once on one HTTP/2 connection, `100`; one
    # more is refused (`REFUSED_STREAM`) and the client retries it. Each
    # may buffer a body of up to {#max_body_bytes} (or its path's
    # {#body_limits} entry), so one connection can hold this many bodies:
    # lower it where that is too much memory for one client. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :max_streams

    # The largest single uploaded file in a `multipart/form-data` body, in
    # bytes, `5242880` (5 MiB); a bigger file part is answered 400. Boot
    # refuses a value over {#max_body_bytes}, which bounds the whole body,
    # and over every {#body_limits} entry (raise it and one of those for
    # bigger files). The server buffers the whole body, so memory use is
    # about three times the body per request in flight.
    # @return [Integer]
    # @api public
    attr_accessor :max_upload_bytes

    # The most parts (text fields plus files) in one multipart body, `128`
    # (1 to 4096); more is answered 400.
    # @return [Integer]
    # @api public
    attr_accessor :max_multipart_parts

    # The directory {BlobStore} keeps uploaded files in, `"storage/uploads"`
    # (relative to the working directory). It is created on the first write,
    # not at boot, and is never under `public/`: `storage/` is the persistent
    # volume of a deployment, `public/` is replaced on every build.
    # `cybertrain test` gives its tests `tmp/test_uploads`, emptied when
    # the tests start, unless config/app.rb assigns it.
    # @return [String]
    # @api public
    attr_reader :upload_root

    # Sets {#upload_root}, and records that it was given.
    # @param value [String]
    # @api public
    def upload_root=(value)
      @upload_root = value
      @upload_root_given = true
    end

    # Whether {#upload_root} was assigned (by config/app.rb or later).
    # @return [Boolean]
    # @api private
    def upload_root_given? = @upload_root_given

    # Sets {#upload_root} to `value` unless an assignment gave it, without
    # counting as given: `cybertrain test`'s temporary directory.
    # @param value [String]
    # @return [nil]
    # @api private
    def upload_root_unless_given(value)
      @upload_root = value unless @upload_root_given
      nil
    end

    # The directory has_one_attached / has_many_attached keep their files
    # in (cybertrain/storage, docs/design.md D166), `"storage"`, laid out as
    # Rails' Disk service lays out its root (`storage/ab/cd/<key>`), so a
    # Rails application's files can be taken over. `cybertrain test` gives
    # its tests `tmp/test_storage`, emptied when the tests start, unless
    # config/app.rb assigns it.
    # @return [String]
    # @api public
    attr_reader :storage_root

    # The password of Action Mailbox's relay ingress (D170), which the
    # package cybertrain-mailbox serves: `POST
    # /rails/action_mailbox/relay/inbound_emails` takes HTTP Basic
    # `actionmailbox` and this. From CYBERTRAIN_INBOUND_EMAIL_PASSWORD; ""
    # (the default) answers the path 404.
    # @return [String]
    # @api public
    attr_accessor :inbound_email_password

    # Sets {#storage_root}, and records that it was given.
    # @param value [String]
    # @api public
    def storage_root=(value)
      @storage_root = value
      @storage_root_given = true
    end

    # Whether {#storage_root} was assigned.
    # @return [Boolean]
    # @api private
    def storage_root_given? = @storage_root_given

    # Sets {#storage_root} to `value` unless an assignment gave it.
    # @param value [String]
    # @return [nil]
    # @api private
    def storage_root_unless_given(value)
      @storage_root = value unless @storage_root_given
      nil
    end

    # Whether {HttpClient} may connect to addresses that are not public
    # (loopback, private, link-local, CGNAT, multicast, ...; see
    # Net::Address), `false`, from `CYBERTRAIN_HTTP_ALLOW_PRIVATE` (`1` or
    # `true`). Off, a URL whose host resolves to such an address raises
    # HttpClient::BlockedAddressError before anything is sent, which keeps a
    # user-supplied webhook URL from reaching the server's own network. Turn
    # it on for a test against a local server, or for an internal service
    # the application is meant to call.
    # @return [Boolean]
    # @api public
    attr_accessor :http_allow_private

    # ---- {Mailer} (cybertrain/mailer.rb), from CYBERTRAIN_SMTP_* ----------

    # The SMTP server {Mailer} sends through, `""` (unset: Mailer.new raises
    # until it is set, but in development mail is written to the log,
    # {#mail_delivery_method}), from `CYBERTRAIN_SMTP_HOST`.
    # @return [String]
    # @api public
    attr_accessor :smtp_host

    # Its port, `0`, from `CYBERTRAIN_SMTP_PORT`: 0 means the mode's port,
    # 587 for `"starttls"`, 465 for `"tls"`, 25 for `"none"`
    # ({Mailer.default_port}). A value that is not a number from 1 to 65535
    # is 0.
    # @return [Integer]
    # @api public
    attr_accessor :smtp_port

    # The AUTH PLAIN user, `""` (no AUTH), from `CYBERTRAIN_SMTP_USER`.
    # @return [String]
    # @api public
    attr_accessor :smtp_user

    # The AUTH PLAIN password, `""`, from `CYBERTRAIN_SMTP_PASSWORD`. A
    # secret: the boot banner, `help`, logs and Mailer's error messages
    # never show it.
    # @return [String]
    # @api public
    attr_accessor :smtp_password

    # The default sender address, `""`, from `CYBERTRAIN_SMTP_FROM`.
    # `cybertrain test` gives its tests `"from@example.com"` (Rails'
    # convention) unless the variable or config/app.rb set one.
    # @return [String]
    # @api public
    attr_reader :smtp_from

    # Sets {#smtp_from}, and records that it was given.
    # @param value [String]
    # @api public
    def smtp_from=(value)
      @smtp_from = value
      @smtp_from_given = true
    end

    # Sets {#smtp_from} to `value` unless CYBERTRAIN_SMTP_FROM or an
    # assignment gave one, without counting as given: `cybertrain test`'s
    # default sender.
    # @param value [String]
    # @return [nil]
    # @api private
    def smtp_from_unless_given(value)
      @smtp_from = value unless @smtp_from_given
      nil
    end

    # How the connection is protected, `"starttls"`, from
    # `CYBERTRAIN_SMTP_TLS`: `"starttls"` (upgrade a plain connection, port
    # 587), `"tls"` (TLS from the first byte, port 465) or `"none"` (plain
    # text, which sends credentials only to a loopback address). Both TLS
    # modes need `require "cybertrain/net/tls"`.
    # @return [String]
    # @api public
    attr_accessor :smtp_tls

    # How {Mailer} delivers, from `CYBERTRAIN_MAIL_DELIVERY_METHOD`
    # (`smtp`, `test` or `log`, in any case): `:smtp` sends through the
    # server above; `:test` (Rails' `delivery_method = :test`) checks each
    # message and appends it to {Mailer.deliveries} instead of connecting;
    # `:log` checks it and writes it to the log, its text body included, so
    # that a link in it can be followed. The default is `:test` in the test
    # environment (CYBERTRAIN_ENV=test, which `cybertrain test` sets) and
    # `:smtp` in every other; in development a {Mailer} without a host logs
    # as `:log` does, unless `:smtp` was given here or in the variable. A
    # test that reads mail at a `Test::SmtpReceiver` sets `:smtp` first.
    # Boot refuses anything else, and `:log` outside development and test
    # ({#mail_delivery_error}), and logs a warning for `:test` outside the
    # test environment ({#mail_delivery_warning}): no mail is sent then.
    # `cybertrain test` keeps its tests at `:test` whatever
    # CYBERTRAIN_MAIL_DELIVERY_METHOD says, unless config/app.rb assigns
    # it (an exported `smtp` must not make a test send real mail).
    # @example a test of the SMTP path
    #   Cybertrain.config.mail_delivery_method = :smtp
    # @example development with an SMTP host, mail to the log all the same
    #   Cybertrain.config.mail_delivery_method = :log if Cybertrain.env.development?
    # @return [Symbol]
    # @api public
    attr_reader :mail_delivery_method

    # Sets {#mail_delivery_method}, and records that it was given.
    # @param value [Symbol]
    # @api public
    def mail_delivery_method=(value)
      @mail_delivery_method = value
      @mail_delivery_method_given = true
      @mail_delivery_method_default = false
    end

    # The method a {Mailer} on `host` uses when it is not given one:
    # {#mail_delivery_method}, but `:log` in development when nothing chose
    # a method and there is no host to send through. Asked for each Mailer,
    # because config/app.rb may set the host after the defaults are read.
    # @param host [String]
    # @return [Symbol]
    # @api private
    def mail_delivery_method_for(host)
      return :log if @mail_delivery_method_default && development? && host.empty?

      @mail_delivery_method
    end

    # Sets {#mail_delivery_method} to `value` unless an assignment gave it,
    # without counting as given: `cybertrain test`'s `:test`.
    # @param value [Symbol]
    # @return [nil]
    # @api private
    def mail_delivery_method_unless_given(value)
      @mail_delivery_method = value unless @mail_delivery_method_given
      nil
    end

    # ---- end of the Mailer settings ----------------------------------------

    # The DSN error reports are sent to (a collector project that takes
    # envelopes: GlitchTip, for one), from `CYBERTRAIN_TELEMETRY_DSN`, else
    # `""` (nothing is sent):
    # `https://<public key>@<host>[:<port>][/<path>]/<project id>`
    # (SpinelTelemetry::Dsn). One that does not parse stops the boot
    # ({#reporting_error}), which names the reason and never the key.
    # `cybertrain test` empties it for its tests unless config/app.rb
    # assigns it (an exported DSN must not make a test send reports); a
    # test points it at a receiver by assignment.
    # @return [String]
    # @api public
    attr_reader :telemetry_dsn

    # Sets {#telemetry_dsn}, and records that it was given.
    # @param value [String]
    # @api public
    def telemetry_dsn=(value)
      @telemetry_dsn = value
      @telemetry_dsn_given = true
    end

    # Sets {#telemetry_dsn} to `value` unless an assignment gave it, without
    # counting as given: `cybertrain test`'s default (`""`, nothing sent).
    # @param value [String]
    # @return [nil]
    # @api private
    def telemetry_dsn_unless_given(value)
      @telemetry_dsn = value unless @telemetry_dsn_given
      nil
    end

    # The share of error reports the telemetry sender sends (a client-side
    # sample rate), `1.0` (all), from `CYBERTRAIN_ERROR_SAMPLE_RATE`
    # (digits with an optional fraction: `0.25`); subscribers see every
    # report. Outside 0.0 to 1.0, or a variable that is not such a number,
    # stops the boot ({#reporting_error}).
    # @return [Float]
    # @api public
    attr_reader :error_sample_rate

    # Sets {#error_sample_rate}, as a Float (`1` is `1.0`);
    # CYBERTRAIN_ERROR_SAMPLE_RATE no longer counts.
    # @param value [Float, Integer]
    # @api public
    def error_sample_rate=(value)
      @error_sample_rate = value.to_f
      @error_sample_rate_text = ""
    end

    # Whether the telemetry sender also sends the logger's lines, a
    # request's summary and its SQL statements as log records (Rails'
    # `enable_logs`), `false`, from `CYBERTRAIN_TELEMETRY_LOGS` (`1` or
    # `true`). Needs {#telemetry_dsn} (docs/design.md D119).
    # @return [Boolean]
    # @api public
    attr_accessor :telemetry_logs

    # The share of requests sent as transactions with their SQL spans,
    # `0.0` (none), from `CYBERTRAIN_TRACES_SAMPLE_RATE`; outside 0.0 to
    # 1.0 stops the boot ({#reporting_error}).
    # @return [Float]
    # @api public
    attr_reader :traces_sample_rate

    # Sets {#traces_sample_rate}, as a Float; the variable no longer counts.
    # @param value [Float, Integer]
    # @api public
    def traces_sample_rate=(value)
      @traces_sample_rate = value.to_f
      @traces_sample_rate_text = ""
    end

    # The share of traced requests that are also profiled, `0.0`, from
    # `CYBERTRAIN_PROFILES_SAMPLE_RATE` (of the traced ones, as Rails'
    # `profiles_sample_rate`); outside 0.0 to 1.0 stops the boot.
    # @return [Float]
    # @api public
    attr_reader :profiles_sample_rate

    # Sets {#profiles_sample_rate}, as a Float; the variable no longer
    # counts.
    # @param value [Float, Integer]
    # @api public
    def profiles_sample_rate=(value)
      @profiles_sample_rate = value.to_f
      @profiles_sample_rate_text = ""
    end

    # The release sent with each error report (a version or a commit), `""`,
    # from `CYBERTRAIN_RELEASE`.
    # @return [String]
    # @api public
    attr_accessor :release

    # Spinel worker threads that serve requests, `1`, from `SPINEL_WORKERS`:
    # the core count on a server with more than one. Above 1 the server
    # hands Spinel one more, since Spinel counts the main thread, which
    # only waits. Development always serves on one and ignores this.
    # @return [Integer]
    # @api public
    attr_accessor :workers

    # Where development and test keep their generated secret,
    # `"tmp/secret_key"`.
    # @return [String]
    # @api public
    attr_accessor :secret_key_path

    # How many renders may be open at once (the page and its nested partials),
    # `12`. Raise it for partials that recurse deeper, such as threaded
    # comments; it must be at least 1.
    # @return [Integer]
    # @api public
    attr_accessor :max_render_depth

    # The largest page number {Params#page_number} gives and
    # {Relation#page} accepts, `10000`, from `CYBERTRAIN_MAX_PAGE` (an
    # optional `-` and at most 18 digits; anything else, or a value below 1,
    # is the default). It bounds the OFFSET a request can ask for, at
    # `(max_page - 1) * per` rows. At least 1 (boot refuses less).
    # @return [Integer]
    # @api public
    attr_accessor :max_page

    # Whether a `server` process also runs the background work (the
    # {Scheduler}'s tasks, the {Job} threads, the Background services such
    # as WebSocket subscriptions), `true`; `false` from
    # `CYBERTRAIN_WORKER=0` (or `false`), when `./<app> worker` and
    # `./<app> feeds` processes do that work instead. Those two roles set it
    # to true themselves: running it is what they are for.
    # @return [Boolean]
    # @api public
    attr_accessor :worker

    # Whether the server binds with `SO_REUSEPORT`, `false`; `true` from
    # `CYBERTRAIN_REUSE_PORT=1` (or `true`). Several processes then listen on
    # one port and, on Linux, the kernel splits connections between them
    # (docs/deploy.md); macOS binds but does not distribute. A process left
    # running keeps taking traffic without any bind error. Ignored, with a
    # warning, in development.
    # @return [Boolean]
    # @api public
    attr_accessor :reuse_port

    # Seconds after which a `server` process that nobody uses ends, `0`
    # (never); from `CYBERTRAIN_IDLE_EXIT`. For a process that something
    # starts again when a connection comes: a systemd `.socket` unit
    # (docs/guide/scaling.md, "One process per customer"). Used means a
    # connection is open, so an open page with a stream counts. It does not
    # end while a job is queued or running, a scheduled task runs or a feed
    # is open in this process. Ignored in development.
    # @return [Integer]
    # @api public
    attr_accessor :idle_exit

    # Seconds the scheduler thread sleeps between ticks, `1`: a task runs
    # at most this late. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :scheduler_interval

    # Seconds an idle job thread waits before it looks at `cybertrain_jobs`
    # again, `1`: a job enqueued to run now starts within about this long.
    # At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :job_poll_interval

    # How many job threads a process that runs jobs starts, `3`, from
    # `CYBERTRAIN_JOB_THREADS`: that many jobs run at once in it (green
    # threads; a SQLite call still holds an OS worker while it runs). At
    # least 1.
    # @return [Integer]
    # @api public
    attr_accessor :job_threads

    # The queues this process takes jobs of, `[]` for all of them, from
    # `CYBERTRAIN_JOB_QUEUES` (separated by commas) or the arguments of
    # `./<app> worker mail default`. Those named first are emptied first;
    # `mail*` is every queue whose name starts so, `*` every one.
    # @return [Array<String>]
    # @api public
    attr_accessor :job_queues

    # Seconds between the writes that mark this process's running jobs as
    # alive (`heartbeat_at`), `30`. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :job_heartbeat_interval

    # Seconds without a heartbeat after which a `running` job counts as
    # abandoned (its process died) and {Job.recover!} queues it again,
    # `300`. More than {#job_heartbeat_interval}.
    # @return [Integer]
    # @api public
    attr_accessor :job_heartbeat_stale

    # Seconds {Job.stop!} waits at shutdown for the jobs that are running
    # to finish, `10`; the rows of jobs still running then are left to
    # heartbeat recovery. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :job_drain_timeout

    # Seconds the scheduler's lease lasts unless renewed, `30`: of several
    # processes sharing a database, the one holding the lease runs the
    # scheduled tasks, and another takes over at most this long after it
    # stops ticking. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :scheduler_lease_ttl

    # The application's time zone, `"UTC"`, from `CYBERTRAIN_TIME_ZONE`:
    # an IANA name such as `"Asia/Tokyo"` ({TimeZone.find}; Rails'
    # `config.time_zone` takes Rails' own names, here IANA names only).
    # Boot refuses a name the system zoneinfo does not have
    # ({#time_zone_error}) and installs the zone as `Time.zone`
    # ({Clock.zone}): the boundaries of `beginning_of_day` and the other
    # calendar methods, `Date.current`, `l` and `time_tag` follow it, and
    # {#scheduler_tz} defaults to it. Values stay UTC instants.
    # @example config/app.rb
    #   c.time_zone = "Asia/Tokyo"
    # @return [String]
    # @api public
    attr_accessor :time_zone

    # The zone a `Scheduler.cron` task's expression is read in when it
    # names none (`tz:`), from `CYBERTRAIN_SCHEDULER_TZ`: an IANA name such
    # as `"Asia/Tokyo"` ({TimeZone.find}). While neither the variable nor
    # an assignment set it, it is {#time_zone} (read each time, so a later
    # `c.time_zone =` moves it too). Boot refuses a name the system
    # zoneinfo does not have.
    # @return [String]
    # @api public
    def scheduler_tz
      own = @scheduler_tz
      own.empty? ? @time_zone : own
    end

    # Sets {#scheduler_tz}; `""` makes it follow {#time_zone} again.
    # @param value [String]
    # @return [String]
    # @api public
    attr_writer :scheduler_tz

    # How many rows each list of the jobs page (`jobs_page` in
    # config/routes.rb, {JobsPage}) shows on one page, `50`, from
    # `CYBERTRAIN_JOBS_PAGE_PER_PAGE`; `?page=N` reaches the others. At
    # least 1.
    # @return [Integer]
    # @api public
    attr_accessor :jobs_page_per_page

    # Seconds between two prunes of expired {Cache} rows, `300`, from
    # `CYBERTRAIN_CACHE_PRUNE_INTERVAL`. With cybertrain/jobs it is the
    # interval of the scheduled task `"cybertrain cache prune"`, read once,
    # when the task is registered (requiring cybertrain/cache and
    # cybertrain/jobs); without jobs a cache write prunes when this long has
    # passed since the last prune, reading it each time. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :cache_prune_interval

    # Seconds between the writes of the feeds' status rows
    # (`cybertrain_feeds`, {WebSocket.publish_status}) by the supervisor
    # of a process that runs feeds, `10`, from
    # `CYBERTRAIN_FEED_STATUS_INTERVAL`. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :feed_status_interval

    # How many times the supervisor may restart one feed's thread within
    # {#feed_restart_window}: a feed that dies again after that many
    # restarts makes a `feeds` process exit with status 1 (at `FATAL`, `feed
    # NAME restarted N times in W s; exiting`), `10`, from
    # `CYBERTRAIN_FEED_RESTART_LIMIT`. A `server` process that runs feeds
    # keeps restarting them. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :feed_restart_limit

    # The window {#feed_restart_limit} counts in, in seconds, `600`, from
    # `CYBERTRAIN_FEED_RESTART_WINDOW`. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :feed_restart_window

    # How many attempts a {Job} gets when none of its `retry_on` lines takes
    # the error, `1`: it is left `failed` at once, as in Rails. With 5 it is
    # tried four times more, 1, 5, 15 and 60 minutes apart.
    # @return [Integer]
    # @api public
    attr_accessor :job_max_attempts

    # The path of the built-in health check, `"/up"`, from
    # `CYBERTRAIN_HEALTH_PATH` (set to an empty value, or `c.health_path =
    # ""`, to turn it off; unset is the default). A GET or HEAD of exactly
    # this path is answered before the static files, the session, CSRF and
    # the router (so no controller and no login `before_action` sees it):
    # `200 ok` when a query reading the database's schema succeeds, `503
    # database unavailable` when it fails, and `503 worker stale` when the
    # {Scheduler} runs and has not ticked for {#health_worker_stale}
    # seconds; `text/plain`, `Cache-Control: no-store`, no cookie. Must
    # start with "/" (boot refuses anything else).
    # @return [String]
    # @api public
    attr_accessor :health_path

    # Seconds after the {Scheduler}'s last tick at which the health check
    # answers `503 worker stale`, `300`: a task that runs longer (or a
    # stuck one) shows up there. Only while the scheduler runs. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :health_worker_stale

    # Whether the health check also reads the feed status rows
    # (WebSocket::FeedTable) and answers `503 feed stale` when a feed's
    # publisher or the feed itself has been silent for {#health_feed_stale}
    # seconds. `true`; `CYBERTRAIN_HEALTH_FEEDS=0` (or `false`) turns it off,
    # for a `server` whose feeds run in another process that is watched on
    # its own.
    # @return [Boolean]
    # @api public
    attr_accessor :health_feeds

    # Seconds after which a feed row's `updated_at` (the publishing
    # process) or `COALESCE(last_activity_at, started_at)` (the feed)
    # makes the health check answer `503 feed stale`, `180`, from
    # `CYBERTRAIN_HEALTH_FEED_STALE` (a bad value is the default, one below
    # 1 is refused at boot). At least 1, and while {#health_feeds} is on
    # more than {#feed_status_interval} (boot refuses it otherwise: every
    # row would be stale between two writes). A row whose feed no
    # registered subscription names is not counted.
    # @return [Integer]
    # @api public
    attr_accessor :health_feed_stale

    # The application's own health checks, `[]`: lambdas taking no
    # argument and answering a String, `""` when healthy, else the text of
    # the `503` the health check answers (only that text is sent, so it
    # must not hold a credential). Called in order after the built-in
    # checks (the database first, then the worker and the feeds), each on
    # a thread of its own and waited for at most {#health_check_timeout}
    # seconds (`503 health check timed out` past it); one that raises
    # answers `503 health check raised`. The first non-empty answer is the
    # body. Name the receiver of each call in the lambda:
    #
    #   c.health_checks << -> { MyApp::Health.redis_problem }
    #
    # @return [Array<Proc>]
    # @api public
    attr_reader :health_checks

    # Seconds the health check waits for each of {#health_checks}, `0.5`
    # (an Integer is taken as that many seconds). More than 0, or boot
    # stops. The wait ends the request's part only: a check past it keeps
    # running on its own thread until it returns, and a check that holds
    # the OS worker (an SQLite call, a blocking read without a timeout)
    # holds it for the request too.
    # @return [Float]
    # @api public
    attr_reader :health_check_timeout

    # @param seconds [Float, Integer]
    # @return [Float]
    # @api public
    def health_check_timeout=(seconds)
      @health_check_timeout = seconds.to_f
    end

    # What the application does before a process starts its work, `[]`:
    # lambdas taking the role, `"server"`, `"worker"` or `"feeds"`. Each is
    # called once, in the order added, after boot has checked the
    # configuration and connected the database and before the listener, the
    # jobs, the scheduler and the feeds start. The answer is not used; an
    # exception (a `StandardError`) stops the start: `error: before_start
    # raised CLASS: MESSAGE`, exit status 1. No command (`migrate`, `db`,
    # `console`, `jobs`, a task) and no test program calls them, nor does
    # `feeds` with no subscription registered, which has nothing to run.
    # Every process that starts calls them, so several may at the same time:
    # the work must be safe to repeat. Name the receiver of each call in the
    # lambda:
    #
    #   c.before_start << ->(role) { MyApp::Boot.prepare(role) }
    #
    # @return [Array<Proc>]
    # @api public
    attr_reader :before_start

    # The path of the realtime endpoint (Stream::Endpoint: Server-Sent
    # Events and WebSocket), `"/cybertrain/stream"`, from
    # `CYBERTRAIN_STREAM_PATH` (an empty value, or `c.stream_path = ""`,
    # turns the endpoint off). Must start with "/".
    # @return [String]
    # @api public
    attr_accessor :stream_path

    # Milliseconds between the stream poller's looks at
    # `cybertrain_messages`, `100`: a broadcast reaches the browsers within
    # about this long. At least 10.
    # @return [Integer]
    # @api public
    attr_accessor :stream_poll_ms

    # Seconds a broadcast stays in `cybertrain_messages`, `60`: what a
    # reconnecting client can still ask for (`Last-Event-ID`). At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :stream_retention

    # Seconds of silence after which the endpoint sends a keep-alive (an SSE
    # `: ping` comment, a WebSocket ping), `15`. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :stream_ping_interval

    # The most stream connections one process serves at once, `1000`; past
    # it the endpoint answers 503 (SSE) or closes with 1013 (WebSocket).
    # @return [Integer]
    # @api public
    attr_accessor :stream_max_connections

    # The largest WebSocket message the endpoint accepts from a client, in
    # bytes, `65536`; a larger one closes the connection with 1009.
    # @return [Integer]
    # @api public
    attr_accessor :stream_max_message

    # The most undelivered messages one connection may have waiting,
    # `1000`; past it the connection is closed and the client reconnects.
    # @return [Integer]
    # @api public
    attr_accessor :stream_max_backlog

    # The locale a request and a thread start in, `:en`, from
    # `CYBERTRAIN_I18N_DEFAULT_LOCALE` (a name such as `en` or `pt-BR`).
    # Boot refuses a name that is not one, or a default outside
    # {#i18n_available_locales} when that is not empty.
    # @return [Symbol]
    # @api public
    attr_accessor :i18n_default_locale

    # The locales `I18n.locale=` and `Request#preferred_locale` accept.
    # Empty (the default) means just {#i18n_default_locale}; read the
    # effective list with {#i18n_locales}.
    # @example config/app.rb
    #   config.i18n_available_locales = [:en, :ja]
    # @return [Array<Symbol>]
    # @api public
    attr_accessor :i18n_available_locales

    # Whether a missing translation raises `I18n::MissingTranslationData`
    # instead of answering a marker or the humanised key, `false`.
    # @return [Boolean]
    # @api public
    attr_accessor :i18n_raise_on_missing

    # Failed sign-ins before an account is locked, `10`, from
    # `CYBERTRAIN_AUTH_LOCKOUT_ATTEMPTS`. `0` turns lockout off.
    # @return [Integer]
    # @api public
    attr_accessor :auth_lockout_attempts

    # @param seconds [Float, Integer] the shortest time a failed sign-in
    #   takes (Cybertrain::Password.failure_floor); 0 leaves only the
    #   dummy verification's own time
    # @return [Float]
    # @raise [ArgumentError] below 0
    # @api public
    def auth_failure_min_time=(seconds)
      value = seconds.to_f
      raise ArgumentError, "auth_failure_min_time must be 0 or more (got #{value})" if value < 0.0

      @auth_failure_min_time = value
    end

    # The shortest time, in seconds, a failed sign-in takes
    # (Cybertrain::Password.pad_failure, which the generated
    # `User.authenticate_by` calls): `0.5`, above a bcrypt digest of cost 12
    # (0.34 s compiled), so that an account imported from Rails cannot be
    # told from a missing one by the time its wrong password takes; `0.0`
    # in the test environment unless set. Raise it above the slowest digest
    # the database holds (docs/design.md D101).
    # @return [Float]
    # @api public
    def auth_failure_min_time
      set = @auth_failure_min_time
      return set if set >= 0.0

      test? ? 0.0 : 0.5
    end

    # How long a lockout lasts, in seconds, `3600`, from
    # `CYBERTRAIN_AUTH_LOCKOUT_PERIOD`. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :auth_lockout_period

    # How long a "remember me" sign-in lasts, in seconds, `2592000` (30
    # days), from `CYBERTRAIN_AUTH_REMEMBER_FOR`. At least 1.
    # @return [Integer]
    # @api public
    attr_accessor :auth_remember_for

    # Seconds without a request after which a session ends, `604800` (7
    # days), from `CYBERTRAIN_AUTH_IDLE_TIMEOUT`. `0` turns it off.
    # @return [Integer]
    # @api public
    attr_accessor :auth_idle_timeout

    # Requests a program may make with one access token in a minute
    # (`agent:` in config/routes.rb), `60`, from
    # `CYBERTRAIN_AGENT_RATE_LIMIT`; past it the answer is 429. `0` turns the
    # limit off. A controller's own `rate_limit` counts besides.
    # @return [Integer]
    # @api public
    attr_accessor :agent_rate_limit

    # Requests with an access token that is not valid that one client address
    # may make in a minute, `20`, from `CYBERTRAIN_AGENT_FAILURE_LIMIT`; past
    # it every request with an access token from that address is answered 429
    # until the minute is over. `0` turns the limit off.
    # @return [Integer]
    # @api public
    attr_accessor :agent_failure_limit

    # The path of the OpenAPI document of what a program may call (`agent:`
    # in config/routes.rb), `"/openapi.json"`, from `CYBERTRAIN_OPENAPI_PATH`
    # (an empty value, or `c.openapi_path = ""`, turns it off). Only a
    # request with a valid access token gets it. Without a token, a route or
    # a public/ file of the application's at that path answers as ever, and
    # where there is none the answer is 401. Must start with "/" and not be
    # the path of an action a program may call.
    # @return [String]
    # @api public
    attr_accessor :openapi_path

    # The path of the MCP server, where an AI agent finds the actions a
    # program may call (`agent:` in config/routes.rb) as its tools,
    # `"/mcp"`, from `CYBERTRAIN_AGENT_PATH` (an empty value, or
    # `c.agent_path = ""`, turns it off). Every request to it needs a valid
    # access token. Must start with "/" and not be the path of a route of
    # the application's.
    # @return [String]
    # @api public
    attr_accessor :agent_path

    # The locales in effect: {#i18n_available_locales}, or just
    # {#i18n_default_locale} when that is empty.
    # @return [Array<Symbol>]
    # @api public
    def i18n_locales
      list = @i18n_available_locales
      return [@i18n_default_locale] if list.empty?

      list
    end

    # ---- Defaults from the environment: what initialize reads -------------

    # CYBERTRAIN_I18N_DEFAULT_LOCALE as a Symbol (`:en` when unset or
    # empty). A name boot refuses (i18n_error) is kept as written.
    # Environment text becomes a Symbol in these readers only (the locale,
    # the mail delivery method, the log level and format), once at startup;
    # request input never does.
    def self.default_i18n_locale
      env_or("CYBERTRAIN_I18N_DEFAULT_LOCALE", "en").to_sym
    end

    # CYBERTRAIN_MAIL_DELIVERY_METHOD as a Symbol, or, when it is unset or
    # empty, :test for the test environment and :smtp for any other.
    def self.default_mail_delivery_method(env)
      given = env_or("CYBERTRAIN_MAIL_DELIVERY_METHOD", "").downcase
      return given.to_sym unless given.empty?

      env == "test" ? :test : :smtp
    end

    # CYBERTRAIN_SMTP_PORT: 0 (the mode's port) unless it is 1..65535.
    def self.default_smtp_port
      n = Params.parse_int(env_or("CYBERTRAIN_SMTP_PORT", ""), 0)
      n < 1 || n > 65_535 ? 0 : n
    end

    # CYBERTRAIN_ERROR_SAMPLE_RATE as a Float when `text` is digits with an
    # optional "." and digits (0.25, 1, 0); 1.0 otherwise (empty, or text
    # {#reporting_error} refuses).
    def self.default_error_sample_rate(text)
      return 1.0 unless Config.rate_text?(text)

      text.to_f
    end

    # A rate variable's Float when `text` is digits with an optional "."
    # and digits; `fallback` otherwise (empty, or text {#reporting_error}
    # refuses).
    def self.default_rate(text, fallback)
      return fallback unless Config.rate_text?(text)

      text.to_f
    end

    # ParameterFilter::DEFAULT_NAMES, kept as a literal here (the HTTP layer
    # is not required by Config), or CYBERTRAIN_FILTER_PARAMETERS split on
    # commas, blanks dropped (Config.list_from), when it is set and not
    # empty.
    def self.default_filter_parameters
      configured = env_or("CYBERTRAIN_FILTER_PARAMETERS", "")
      return list_from(configured) unless configured.empty?

      ["password", "password_confirmation", "token", "secret", "secret_key_base",
       "session_key", "api_key", "authorization", "^code$"]
    end

    # CYBERTRAIN_MAX_PAGE read without to_i on unbounded text (NOTES rule
    # 25): 10000 when it is unset, not a number, or below 1.
    def self.default_max_page
      n = Params.parse_int(env_or("CYBERTRAIN_MAX_PAGE", ""), 10_000)
      n < 1 ? 10_000 : n
    end

    # CYBERTRAIN_CACHE_PRUNE_INTERVAL through Config.env_int: 300 when it
    # is unset or not a number, a number below 1 kept for boot to refuse
    # (scheduler_error). Shared with Cache, which reads it before a Config
    # exists.
    def self.default_cache_prune_interval
      env_int("CYBERTRAIN_CACHE_PRUNE_INTERVAL", 300)
    end

    # False only for CYBERTRAIN_HEALTH_FEEDS=0 or =false; anything else
    # (unset, empty, "1") is true.
    def self.default_health_feeds
      configured = ENV["CYBERTRAIN_HEALTH_FEEDS"] || ""
      !(configured == "0" || configured == "false")
    end

    # "storage/<env>.sqlite3" unless CYBERTRAIN_DATABASE names a path (an
    # empty one counts as unset). Shared with DB::CLI.
    def self.default_database_path(env)
      env_or("CYBERTRAIN_DATABASE", "storage/#{env}.sqlite3")
    end

    def self.default_env
      env_or("CYBERTRAIN_ENV", "development")
    end

    # CYBERTRAIN_LOG_LEVEL as a Symbol (any case), :info when it is unset
    # or empty; text that is not a level becomes its own Symbol, which
    # {#log_error} refuses at boot.
    def self.default_log_level
      env_or("CYBERTRAIN_LOG_LEVEL", "info").downcase.to_sym
    end

    # CYBERTRAIN_LOG_FORMAT as a Symbol (any case), :text when it is unset
    # or empty; other text becomes its own Symbol, refused at boot.
    def self.default_log_format
      env_or("CYBERTRAIN_LOG_FORMAT", "text").downcase.to_sym
    end

    # CYBERTRAIN_HOST, or "127.0.0.1" when it is unset or empty. Not
    # validated: the server gets it as it is ("0.0.0.0" listens on every
    # interface, which a container needs).
    def self.default_host
      env_or("CYBERTRAIN_HOST", "127.0.0.1")
    end

    # CYBERTRAIN_SESSION_SAME_SITE, or "Lax" when it is unset or empty.
    def self.default_session_same_site
      env_or("CYBERTRAIN_SESSION_SAME_SITE", "Lax")
    end

    # ENV[name], or default when it is unset or empty (an empty variable
    # counts as unset). A String either way (NOTES rules 10/34).
    def self.env_or(name, default)
      configured = ENV[name] || ""
      configured.empty? ? default : configured
    end

    # The comma-separated entries of text, each stripped, blank ones
    # dropped; [] for "". Takes the text, not the variable's name: the
    # ENV read stays at the call site with a literal key. Typed seed
    # (spikes/NOTES.md rule 9).
    def self.list_from(text)
      entries = Array.new(0) { "" }
      text.split(",").each do |entry|
        item = entry.strip
        entries << item unless item.empty?
      end
      entries
    end

    # ENV[name] as an Integer, read without to_i on unbounded text (NOTES
    # rule 25): default when it is unset, empty or not a number. Not
    # range-checked: a number below 1 is kept, so that boot's *_error
    # check (scheduler_error, feeds_error, auth_error) reports it rather
    # than starting with a different number than asked for.
    def self.env_int(name, default)
      Params.parse_int(env_or(name, ""), default)
    end

    # True only for "1" or "true" (what CYBERTRAIN_SESSION_PARTITIONED,
    # CYBERTRAIN_TRUSTED_PROXY, CYBERTRAIN_HTTP_ALLOW_PRIVATE,
    # CYBERTRAIN_TEST_CLOCK and CYBERTRAIN_FORCE_SSL turn on with); any
    # other text is false, not an error. Takes the text, not the variable's
    # name: the ENV read stays at the call site with a literal key.
    def self.flag_text?(configured)
      configured == "1" || configured == "true"
    end

    def initialize
      @env = Config.default_env
      @host = Config.default_host
      @allowed_hosts = ["localhost", "127.0.0.1", "[::1]"]
      Config.list_from(ENV["CYBERTRAIN_ALLOWED_HOSTS"] || "").each { |name| @allowed_hosts << name }
      @port = (ENV["PORT"] || "3000").to_i
      @database_path = Config.default_database_path(@env)
      # Stripped: a trailing newline or space (a secrets file read with
      # $(cat ...), a quoted .env line) would become part of the database
      # name, and the server's "Unknown database" does not show it.
      @database_url = (ENV["DATABASE_URL"] || "").strip
      @database_replica_path = ""
      @database_replica_url = (ENV["DATABASE_REPLICA_URL"] || "").strip
      @automatic_replica_reads = false
      @replica_read_delay = 2.0
      @secret_key_base = ENV["CYBERTRAIN_SECRET_KEY_BASE"] || ""
      # Stripped, like the previous keys: a .env line's newline is not part of it.
      @encryption_key = (ENV["CYBERTRAIN_ENCRYPTION_KEY"] || "").strip
      # Empty entries of the comma list are dropped (Config.list_from).
      @encryption_keys_previous = Config.list_from(ENV["CYBERTRAIN_ENCRYPTION_KEY_PREVIOUS"] || "")
      @secret_key_path = "tmp/secret_key"
      @views_root = "app/views"
      # Renders open at once (the page and its partials; the layout renders after
      # the page and does not nest) before a template error.
      # The constant itself, not a copy of its value: Views.configure always
      # receives this, so a literal here would override a changed
      # Template::MAX_RENDER_DEPTH for every real app. Raise it
      # for partials that legitimately recurse deeper (threaded comments, a
      # tree menu). Must be an Integer of at least 1: Views.configure (and configure_embedded)
      # refuse anything else at boot, since a ceiling of 0 or less would make
      # every render fail.
      @max_render_depth = Template::MAX_RENDER_DEPTH
      @public_root = "public"
      @layout = "layouts/application"
      # From the variable, not counted as given: an exported level does
      # not unsilence `cybertrain test`; config/app.rb does.
      @log_level = Config.default_log_level
      @log_level_given = false
      @log_format = Config.default_log_format
      @log_format_given = false
      # Typed (rule 9) and assigned here (rule 73).
      @log_tags = [:request_id]
      @session_cookie_name = SESSION_COOKIE_NAME
      @session_max_age = 1209600
      # Absolute session lifetime, enforced by SessionStore: the two weeks
      # generated authentication already enforced on its Session rows.
      @session_absolute_max_age = 1209600
      # Off: SessionStore writes the cookie only when the session changes.
      @session_refresh_interval = 0
      # The session cookie's Secure attribute: on but in development and test, which is
      # expected to sit behind a TLS-terminating proxy; off elsewhere, where
      # the server is reached over plain http://. SameSite=None and
      # Partitioned add Secure whatever this says (Cookies.serialize).
      @session_secure = !local?
      # Fragment caching (D153): off in development and test alone.
      @perform_caching = !local? || Config.flag_text?(ENV["CYBERTRAIN_PERFORM_CACHING"] || "")
      # SameSite of the session cookie: "Lax", "Strict" or "None" (boot checks
      # it). "None" is for an app shown inside another site's frame, such as an
      # editor's preview; it always adds Secure (Cookies.serialize).
      @session_same_site = Config.default_session_same_site
      # Partitioned (CHIPS): with None, the cookie survives third-party cookie
      # blocking inside such a frame. Adds Secure too.
      @session_partitioned = Config.flag_text?(ENV["CYBERTRAIN_SESSION_PARTITIONED"] || "")
      # Request.trusted_proxy's default; Application#boot installs it there
      # (the HTTP layer cannot read the Config).
      @trusted_proxy = Config.flag_text?(ENV["CYBERTRAIN_TRUSTED_PROXY"] || "")
      # Request.trusted_proxies' list, the same way: split here, checked by
      # trusted_proxies_error at boot. Assigned in initialize (rule 73).
      @trusted_proxies = Config.list_from(ENV["CYBERTRAIN_TRUSTED_PROXIES"] || "")
      # CYBERTRAIN_FORCE_SSL, kept as written for security_error.
      @force_ssl_text = Config.env_or("CYBERTRAIN_FORCE_SSL", "")
      @force_ssl = Config.flag_text?(@force_ssl_text)
      @force_ssl_given = false
      # CYBERTRAIN_HOSTS: checked by security_error, appended to
      # allowed_hosts.
      @hosts_from_env = Config.list_from(ENV["CYBERTRAIN_HOSTS"] || "")
      @hosts_from_env.each { |env_host| @allowed_hosts << env_host }
      # What CYBERTRAIN_HOSTS gave, to tell an in-place change from it.
      @hosts_from_env_read = @hosts_from_env.dup
      @hosts_from_env_given = false
      # Checked by files_origin_error at boot.
      @files_origin = Config.env_or("CYBERTRAIN_FILES_ORIGIN", "")
      @files_origin_given = false
      @permissions_policy = "camera=(), microphone=(), geolocation=()"
      # Off until config/app.rb declares one (as in Rails).
      @content_security_policy = nil
      @content_security_policy_report_only = false
      @content_security_policy_nonce_directives = Array.new(0) { "" }
      @pool_size = 4
      @static_files = true
      @csrf = true
      @csrf_given = false
      # An element-typed empty Array (spikes/NOTES.md rule 9): config/app.rb
      # assigns a literal, the stack reads it.
      @csrf_exempt_prefixes = Array.new(0) { "" }
      # The same number as Server.new's default (spinel-http/server.rb), kept
      # as a literal here: the HTTP layer must not be required by Config.
      @max_body_bytes = 10_485_760
      # Emptied, for the type (spikes/NOTES.md rule 9).
      @body_limits = { "" => 0 }
      @body_limits.delete("")
      # Server.new's body_timeout (as an Integer) and max_connections defaults.
      @body_timeout = 120
      @max_connections = 1024
      # Server.new's http2 and max_streams defaults.
      @http2 = true
      @max_streams = 100
      # The same literals as Multipart and BlobStore start with; Application#boot
      # hands the configured values to both.
      @max_upload_bytes = 5_242_880
      @max_multipart_parts = 128
      @upload_root = "storage/uploads"
      @upload_root_given = false
      @storage_root = "storage"
      @inbound_email_password = ENV["CYBERTRAIN_INBOUND_EMAIL_PASSWORD"] || ""
      @storage_root_given = false
      @http_allow_private = Config.flag_text?(ENV["CYBERTRAIN_HTTP_ALLOW_PRIVATE"] || "")
      # TestClock's switch; test_clock_error refuses it outside test.
      @test_clock = Config.flag_text?(ENV["CYBERTRAIN_TEST_CLOCK"] || "")
      # Mailer's settings (CYBERTRAIN_SMTP_*). Assigned here, not in a
      # helper: an ivar first set outside initialize is boxed.
      @smtp_host = Config.env_or("CYBERTRAIN_SMTP_HOST", "")
      @smtp_port = Config.default_smtp_port
      @smtp_user = Config.env_or("CYBERTRAIN_SMTP_USER", "")
      @smtp_password = Config.env_or("CYBERTRAIN_SMTP_PASSWORD", "")
      @smtp_from = Config.env_or("CYBERTRAIN_SMTP_FROM", "")
      @smtp_from_given = !@smtp_from.empty?
      @smtp_tls = Config.env_or("CYBERTRAIN_SMTP_TLS", "starttls").downcase
      @mail_delivery_method = Config.default_mail_delivery_method(@env)
      @mail_delivery_method_given = false
      # No CYBERTRAIN_MAIL_DELIVERY_METHOD either ({#mail_delivery_method_for}).
      @mail_delivery_method_default = Config.env_or("CYBERTRAIN_MAIL_DELIVERY_METHOD", "").empty?
      # Error reporting. The DSN is stripped like the encryption key (a
      # .env line's newline), not counted as given (so `cybertrain test`
      # sends no report to a collector the shell exported). The rate is
      # stripped too, and its text kept for reporting_error's message.
      @telemetry_dsn = Config.env_or("CYBERTRAIN_TELEMETRY_DSN", "").strip
      @telemetry_dsn_given = false
      @error_sample_rate_text = Config.env_or("CYBERTRAIN_ERROR_SAMPLE_RATE", "").strip
      @error_sample_rate = Config.default_error_sample_rate(@error_sample_rate_text)
      @telemetry_logs = Config.flag_text?(Config.env_or("CYBERTRAIN_TELEMETRY_LOGS", "").strip.downcase)
      @traces_sample_rate_text = Config.env_or("CYBERTRAIN_TRACES_SAMPLE_RATE", "").strip
      @traces_sample_rate = Config.default_rate(@traces_sample_rate_text, 0.0)
      @profiles_sample_rate_text = Config.env_or("CYBERTRAIN_PROFILES_SAMPLE_RATE", "").strip
      @profiles_sample_rate = Config.default_rate(@profiles_sample_rate_text, 0.0)
      @release = Config.env_or("CYBERTRAIN_RELEASE", "")
      @workers = (ENV["SPINEL_WORKERS"] || "1").to_i
      # Application-defined settings (setting_string / setting_int /
      # setting_bool): one typed Hash per type, keyed by the setting's name
      # as a String and seeded with its element type (spikes/NOTES.md rule
      # 9), plus what `help` and the boot banner list, in declaration order.
      @setting_strings = { "" => "" }
      @setting_strings.delete("")
      @setting_ints = { "" => 0 }
      @setting_ints.delete("")
      @setting_bools = { "" => false }
      @setting_bools.delete("")
      @setting_names = Array.new(0) { "" }
      @setting_envs = { "" => "" }
      @setting_envs.delete("")
      @setting_descriptions = { "" => "" }
      @setting_descriptions.delete("")
      @setting_secrets = { "" => false }
      @setting_secrets.delete("")
      # Params.max_page's literal; Application#boot installs this there.
      @max_page = Config.default_max_page
      # The background thread (Scheduler, Job).
      @worker = Config.bool_from_env("CYBERTRAIN_WORKER", true)
      @reuse_port = Config.bool_from_env("CYBERTRAIN_REUSE_PORT", false)
      @idle_exit = Config.env_int("CYBERTRAIN_IDLE_EXIT", 0)
      @scheduler_interval = 1
      @job_poll_interval = 1
      @job_max_attempts = 1
      @job_threads = Config.env_int("CYBERTRAIN_JOB_THREADS", 3)
      @job_queues = Config.list_from(ENV["CYBERTRAIN_JOB_QUEUES"] || "")
      @job_heartbeat_interval = 30
      @job_heartbeat_stale = 300
      @job_drain_timeout = 10
      @jobs_page_per_page = Config.env_int("CYBERTRAIN_JOBS_PAGE_PER_PAGE", 50)
      @cache_prune_interval = Config.default_cache_prune_interval
      @feed_status_interval = Config.env_int("CYBERTRAIN_FEED_STATUS_INTERVAL", 10)
      @feed_restart_limit = Config.env_int("CYBERTRAIN_FEED_RESTART_LIMIT", 10)
      @feed_restart_window = Config.env_int("CYBERTRAIN_FEED_RESTART_WINDOW", 600)
      @scheduler_lease_ttl = 30
      @time_zone = Config.env_or("CYBERTRAIN_TIME_ZONE", "UTC")
      # "" (unset): scheduler_tz answers time_zone.
      @scheduler_tz = Config.env_or("CYBERTRAIN_SCHEDULER_TZ", "")
      # ParameterFilter.names' list; Application#boot installs it there.
      @filter_parameters = Config.default_filter_parameters
      @filter_path_prefixes = Array.new(0) { "" }
      # ErrorHeaders::DEFAULT_NAMES, a literal for the same reason as
      # default_filter_parameters'; Application#boot installs it there.
      @error_page_headers = ["Referrer-Policy"]
      # The health check (HealthCheck). An empty variable turns it off,
      # unlike Config.env_or's "empty counts as unset": there is no other
      # way to switch off a default-on path from the environment.
      @health_path = ENV["CYBERTRAIN_HEALTH_PATH"] || "/up"
      @health_worker_stale = 300
      @health_feeds = Config.default_health_feeds
      @health_feed_stale = Config.env_int("CYBERTRAIN_HEALTH_FEED_STALE", 180)
      @health_checks = Array.new(0) { -> { "" } }
      @health_check_timeout = 0.5
      # Typed by its element, as health_checks: the argument is a String.
      @before_start = Array.new(0) { ->(role) { role.empty? } }
      # The realtime endpoint (Stream, Stream::Endpoint); an empty variable
      # turns it off, as for health_path.
      @stream_path = ENV["CYBERTRAIN_STREAM_PATH"] || "/cybertrain/stream"
      @stream_poll_ms = 100
      @stream_retention = 60
      @stream_ping_interval = 15
      @stream_max_connections = 1000
      @stream_max_message = 65536
      @stream_max_backlog = 1000
      @i18n_default_locale = Config.default_i18n_locale
      @i18n_available_locales = []
      @i18n_raise_on_missing = false
      @auth_lockout_attempts = Config.env_int("CYBERTRAIN_AUTH_LOCKOUT_ATTEMPTS", 10)
      @auth_lockout_period = Config.env_int("CYBERTRAIN_AUTH_LOCKOUT_PERIOD", 3600)
      # Below 0 until auth_failure_min_time= sets it: the getter then
      # follows the environment (0.0 under test, 0.5 elsewhere).
      @auth_failure_min_time = -1.0
      @auth_remember_for = Config.env_int("CYBERTRAIN_AUTH_REMEMBER_FOR", 2_592_000)
      @auth_idle_timeout = Config.env_int("CYBERTRAIN_AUTH_IDLE_TIMEOUT", 604_800)
      @agent_rate_limit = Config.env_int("CYBERTRAIN_AGENT_RATE_LIMIT", 60)
      @agent_failure_limit = Config.env_int("CYBERTRAIN_AGENT_FAILURE_LIMIT", 20)
      # An empty variable turns either off, as for health_path.
      @openapi_path = ENV["CYBERTRAIN_OPENAPI_PATH"] || "/openapi.json"
      @agent_path = ENV["CYBERTRAIN_AGENT_PATH"] || "/mcp"
    end

    # Declares the application's Content Security Policy: yields it to the
    # block, made on the first call. Off by default; the
    # `ContentSecurityPolicyHeader` middleware writes it on every response,
    # and a controller adjusts its own copy with
    # {Controller.content_security_policy}.
    # @example config/app.rb
    #   c.content_security_policy do |p|
    #     p.default_src :self
    #     p.script_src :self, "https://cdn.jsdelivr.net"
    #     p.style_src :self
    #   end
    #   c.content_security_policy_nonce_directives = %w[script-src style-src]
    # @yieldparam policy [ContentSecurityPolicy]
    # @return [nil]
    # @api public
    def content_security_policy(&block)
      policy = @content_security_policy
      if policy.nil?
        policy = ContentSecurityPolicy.new
        @content_security_policy = policy
      end
      block.call(policy)
      nil
    end

    # The policy {#content_security_policy} declared, nil when none was.
    # @return [ContentSecurityPolicy, nil]
    # @api public
    def content_security_policy_value
      @content_security_policy
    end

    # Whether HostAuthorization checks the Host header: always in
    # development, elsewhere only when `CYBERTRAIN_HOSTS` named hosts
    # (empty means no check, as Rails' production default).
    # @return [Boolean]
    # @api public
    def host_check?
      development? || !@hosts_from_env.empty?
    end

    # The Host names HostAuthorization accepts: {#allowed_hosts}, any
    # {#hosts_from_env} entry not already among them (config/app.rb may
    # assign either) and the {#files_host}.
    # @return [Array<String>]
    # @api public
    def checked_hosts
      names = Array.new(0) { "" }
      @allowed_hosts.each { |h| names << h }
      @hosts_from_env.each { |h| names << h unless names.include?(h) }
      names << files_host unless files_host.empty?
      names
    end

    # The host of {#files_origin}, lowercased and without its port; "" when
    # none is set.
    # @return [String]
    # @api public
    def files_host
      Config.origin_host(@files_origin)
    end

    # Whether cookies are written `Secure`: {#session_secure}, or
    # {#force_ssl} (every request is https then).
    # @return [Boolean]
    # @api public
    def secure_cookies?
      @session_secure || @force_ssl
    end

    # @return [Boolean]
    # @api public
    def development?
      @env == "development"
    end

    # @return [Boolean]
    # @api public
    def test?
      @env == "test"
    end

    # @return [Boolean]
    # @api public
    def production?
      @env == "production"
    end

    # Whether this is development or test, as Rails' `Rails.env.local?`.
    # Every other environment is a deployment: production, or a name of the
    # application's own (staging). Those share production's defaults: the
    # embedded views, the error pages of `public/`, a Secure session cookie
    # and a secret that must be set.
    # @return [Boolean]
    # @api public
    def local?
      @env == "development" || @env == "test"
    end

    # Whether boot requires {#encryption_key}: gen/app.rb sets it when a
    # model declares `encrypts` (it is the application's, not one Config's,
    # so a test that replaces Cybertrain.config keeps it).
    @encryption_required = false

    # @return [Boolean] whether a model declares `encrypts`
    def self.encryption_required
      @encryption_required
    end

    # Set by gen/app.rb (true when a model declares `encrypts`).
    # @param value [Boolean]
    def self.encryption_required=(value)
      @encryption_required = value
    end

    # The secret the session and cookie keys are derived from. Production, and every
    # environment that is not {#local?}, must set it
    # (CYBERTRAIN_SECRET_KEY_BASE); development and test read secret_key_path,
    # creating it with a random 64-hex-digit key the first time. This is
    # the one Config method that touches the file system
    # (ConfigFiles.load_or_create_secret): the checks ({#validation_error})
    # never call it, Application#boot does once they have passed.
    def resolve_secret!
      return @secret_key_base unless @secret_key_base.empty?
      raise "CYBERTRAIN_SECRET_KEY_BASE is not set" unless local?

      @secret_key_base = ConfigFiles.load_or_create_secret(@secret_key_path, SECRET_LENGTH)
    end
  end

  # Module-level ivar, not @@config: spikes/NOTES.md rule 18. Created on
  # first use so it reads the environment of the running process.
  @config = nil

  # The application's {Config}.
  # @return [Config]
  # @api public
  def self.config
    current = @config
    if current.nil?
      current = Config.new
      @config = current
    end
    current
  end

  def self.config=(config)
    @config = config
  end

  # True once something has created or assigned the process-wide config.
  def self.config_loaded?
    !@config.nil?
  end

  # Yields {.config} for `config/app.rb` to change.
  # @yieldparam config [Config]
  # @return [nil]
  # @api public
  def self.configure(&block)
    block.call(config)
    nil
  end

  # The environment, as `Rails.env`: a String (`Cybertrain.env == "test"`)
  # that also answers `development?`, `test?`, `production?`, `local?`, and
  # `staging?` for an application with `config/environments/staging.rb`.
  # @return [Environment]
  # @api public
  def self.env
    Environment.new(config.env)
  end
end

require "cybertrain/config/settings"
require "cybertrain/config/validation"
