require "cybertrain/crypto"
require "cybertrain/encryptor"
require "base64"
require "json"
require "securerandom"
require "cybertrain/key"

module Cybertrain
  # A cookie-store session: names and values that round-trip as JSON through
  # an encrypted, base64-encoded cookie value. JSON has no form for an
  # object, so none can be smuggled through it (docs/design.md D8, D266).
  #
  # {Controller#session} in an action. A key is a String or a Symbol (its
  # name). A value keeps its type, as in Rails with the JSON serializer:
  # `session[:user_id] = 5` reads back as `5`, and so do a Float, true,
  # false, a String, an Array and a Hash. A Symbol reads back as a String, a
  # Hash of Symbol keys has String keys from the next request on, nil is
  # not kept, and any other object is stored as its `to_s`. A session
  # written before 0.7 reads back as the Strings it holds.
  #
  # The cookie is encrypted and authenticated with AES-256-GCM (as Rails'
  # cookie store), under a key derived from
  # `secret_key_base` ({Crypto.derive_key} with the label
  # `"cybertrain session"`) and with `"session"` as the additional data:
  # the client can neither read it nor change it. A cookie that does not
  # decode, authenticate or parse (a changed, truncated or forged one, one
  # sealed for another cookie, one under another secret, a 0.4 signed
  # cookie) loads as an empty session, and so does one over 4096 bytes,
  # without being decrypted. A session whose cookie would pass 4096 bytes
  # raises {CookieOverflow} when SessionStore writes it: nothing is cut
  # short. It is sent only when the session changed (or, with
  # {Config#session_refresh_interval}, while it is in use), as
  # `_cybertrain_session` with `Path=/; HttpOnly; SameSite=Lax`, `Secure`
  # in production or under `force_ssl` ({Config#secure_cookies?}) and a
  # two-week Max-Age (the name, the Max-Age and `Secure` are {Config}
  # settings), unless {#stamp_lifetime!} gave the session its own lifetime
  # or made it a browser-session cookie. `"_csrf_token"`, `"_session_id"`,
  # `"_flash"`, `"_issued_at"`, `"_written_at"`, `"_lifetime"` and
  # `"_browser"` are the framework's keys.
  #
  # The cookie is the whole session: the server keeps none, so a copy of an
  # old cookie still opens until its lifetime ends, as with Rails' cookie
  # store. What must end earlier needs a row of the application's to ask, as
  # the generated authentication has one per sign-in.
  # @example
  #   session[:user_id] = user.id
  #   User.find(session[:user_id]) if session.key?(:user_id)
  #   session.delete(:user_id)
  # @api public
  class Session
    # A session too large for its cookie: SessionStore raises it, with the
    # cookie's size, instead of sending a cookie a browser would drop.
    # @api public
    class CookieOverflow < StandardError
    end

    # The most a browser keeps of one cookie, `name=value` (RFC 6265 section
    # 6.1's minimum, Rails' `CookieOverflow` limit).
    MAX_COOKIE_BYTES = 4096
    # The GCM additional data the session is sealed with.
    SEAL_PURPOSE = "session"

    def initialize(data = {})
      # Seeded, then emptied (NOTES rules 9 and 46): values of any type.
      @data = { "" => [nil, 0, 0.0, "", true][0] }
      @data.delete("")
      # keys + while: an each block is a Proc and closure per new Session.
      keys = data.keys
      i = 0
      while i < keys.size
        @data[Key.string_of(keys[i])] = Session.kept_value(data[keys[i]])
        i += 1
      end
      @changed = false
      @existing = false
      @loaded_text = ""
      @detached = false
    end

    # An empty session that SessionStore does not write
    # (Controller#null_session__forgery).
    # @return [Session]
    # @api private
    def self.detached
      session = Session.new
      session.detach!
      session
    end

    # @return [nil]
    # @api private
    def detach!
      @detached = true
      nil
    end

    # @return [Boolean]
    # @api private
    def detached?
      @detached
    end

    # @param key [String, Symbol]
    # @return [Object, nil] the value, of the type it was stored with
    # @api public
    def [](key)
      @data[Key.string_of(key)]
    end

    # @param key [String, Symbol]
    # @param value [Object] kept as the class comment says
    # @api public
    def []=(key, value)
      k = Key.string_of(key)
      # Of a list, so of any class: a Symbol written in the source
      # (`session[:theme] = :dark`) would otherwise make this method's value a
      # Symbol for Spinel, and refuse the program at a place far from here.
      v = Session.kept_value([value, 1, "", nil][0])
      # 1 and 1.0 are equal and are not the same value; an absent key and nil
      # are the same.
      @changed = true unless @data[k] == v && @data[k].class == v.class
      @data[k] = v
    end

    # What a value is held as: JSON's types as they are, a Symbol and any
    # other object as text. A list and a Hash are kept themselves, so
    # `(session[:seen] ||= []) << 5` adds to the session's.
    # @api private
    def self.kept_value(value)
      case value
      when Symbol then value.name
      when Float then value.finite? ? value : nil
      when nil, true, false, Integer, String, Array, Hash then value
      else value.to_s
      end
    end

    # A value as the cookie holds it: {.kept_value} at every level, with
    # String keys.
    # @api private
    def self.plain_value(value)
      case value
      when Hash
        out = { "" => [nil, 0, 0.0, "", true][0] }
        out.delete("")
        value.each { |k, v| out[Key.string_of(k)] = Session.plain_value(v) }
        out
      when Array then value.map { |v| Session.plain_value(v) }
      else Session.kept_value(value)
      end
    end

    # The value, else the default or the block's value.
    # @example
    #   session.fetch(:locale, "en")
    # @param key [String, Symbol]
    # @raise [KeyError] when the key is absent and neither was given
    # @api public
    def fetch(key, *default)
      k = Key.string_of(key)
      return @data[k] if @data.key?(k)
      return yield(k) if block_given?
      return default[0] unless default.empty?

      message = "key not found: #{k.inspect}"
      raise KeyError, message
    end

    # The value at the end of the keys, nil when a step is absent. A Hash in
    # the session has String keys from the next request on.
    # @example
    #   session.dig(:cart, "items", 0)
    # @param key [String, Symbol]
    # @api public
    def dig(key, *rest)
      value = self[key]
      i = 0
      while i < rest.length
        k = rest[i]
        case value
        when Hash then value = value[k]
        when Array then value = k.is_a?(Integer) ? value[k] : nil
        else return nil
        end
        i += 1
      end
      value
    end

    # @param key [String, Symbol]
    # @return [Object, nil] the removed value
    # @api public
    def delete(key)
      k = Key.string_of(key)
      @changed = true if @data.key?(k)
      @data.delete(k)
    end

    # @param key [String, Symbol]
    # @return [Boolean]
    # @api public
    def key?(key)
      @data.key?(Key.string_of(key))
    end

    # {#key?}, by its other name.
    # @api public
    def has_key?(key) = key?(key)

    # {#key?}, by its other name.
    # @api public
    def include?(key) = key?(key)

    # Stores every pair of a Hash.
    # @example
    #   session.update(user_id: user.id, admin: true)
    # @param pairs [Hash]
    # @return [Session] self
    # @raise [TypeError] for anything but a Hash (request parameters too)
    # @api public
    def update(pairs)
      case pairs
      when Hash then pairs.each { |k, v| self[k] = v }
      else
        message = "session.update takes a Hash, not #{pairs.class.name}"
        raise TypeError, message
      end
      self
    end

    # {#update}, by its other name.
    # @api public
    def merge!(pairs) = update(pairs)

    # @return [Array<String>]
    # @api public
    def keys
      @data.keys
    end

    # @return [Array<Object>]
    # @api public
    def values
      @data.values
    end

    # Yields every name and value.
    # @return [Session] self
    # @api public
    def each
      names = @data.keys
      i = 0
      while i < names.size
        yield(names[i], @data[names[i]])
        i += 1
      end
      self
    end

    # Whether nothing is in the session, the framework's keys included.
    # @return [Boolean]
    # @api public
    def empty?
      @data.empty?
    end

    # Empties the session, the CSRF token included, so forms rendered
    # before it no longer submit (403). {Controller#reset_session} does it
    # with the flash, for sign-in and sign-out.
    # @api public
    def clear
      @changed = true unless @data.empty?
      @data.clear
    end

    # {#clear}, for Controller#reset_session: what comes next is another
    # session, with an id and a token of its own.
    # @return [nil]
    # @api private
    def reset__session
      clear
      @existing = false
      nil
    end

    # @return [Hash{String => Object}] a copy, without the nil values
    # @api public
    def to_h
      @data.reject { |_, v| v.nil? }
    end

    # {#to_h}, by its other name.
    # @api public
    def to_hash = to_h

    # Whether the cookie must be written: something was stored or removed, or
    # a list or a Hash that came with the cookie was changed in place.
    # @return [Boolean]
    # @api private
    def changed?
      return true if @changed

      !@loaded_text.empty? && @loaded_text != nested_text
    end

    # The JSON of the lists and Hashes in the session, "" without one.
    def nested_text
      text = +""
      @data.each do |k, v|
        text << k << JSON.generate(Session.plain_value(v)) if v.is_a?(Hash) || v.is_a?(Array)
      end
      text
    end

    # Marks this session as the one a valid cookie held.
    # @api private
    def mark_loaded!
      @existing = !@data.empty?
      @loaded_text = nested_text
      nil
    end

    # @return [Boolean] whether the request came with this session
    # @api public
    def exists? = @existing

    # @return [Boolean] true: the session is read before the action runs
    # @api public
    def loaded? = true

    SESSION_ID_KEY = "_session_id"

    # This session's id, 32 hex digits, made when it is first asked for and
    # kept in the session; another one after {Controller#reset_session}. nil
    # while the session is empty, so that reading it sends no cookie.
    # @return [String, nil]
    # @api public
    def id
      return nil if @data.empty?

      known = @data[SESSION_ID_KEY].to_s
      return known unless known.empty?

      made = SecureRandom.hex(16)
      self[SESSION_ID_KEY] = made
      made
    end

    CSRF_TOKEN_KEY = "_csrf_token"

    # Returns this session's CSRF token, minting and storing one the first
    # time it is asked for. Forms built with `form_with` and `button_to`
    # already carry it; send it yourself as the `X-CSRF-Token` header or an
    # `authenticity_token` parameter from JavaScript or a hand-written form.
    #
    # This is a typed instance method (rather than a
    # module method taking a Session argument) so Spinel resolves `self`
    # statically at every call site: a free function taking `session` as a
    # plain parameter widens it to an untyped poly value once it is called
    # through a real SessionStore -> Context chain, and then
    # `session[TOKEN_KEY] = token` silently does nothing
    # (tests: test/csrf_chain.rb, test/csrf_conditional.rb).
    # @return [String]
    # @api public
    def csrf_token!
      token = @data[CSRF_TOKEN_KEY].to_s
      if token.empty?
        token = Crypto.random_token
        self[CSRF_TOKEN_KEY] = token
      end
      token
    end

    FLASH_KEY = "_flash"

    # Flash's own storage primitives, kept here (as typed Session instance
    # methods, `self` statically known) for the same reason as
    # csrf_token! above: a module method that writes `session[FLASH_KEY] =
    # json` through a plain `session` parameter fails to stick through a real
    # SessionStore -> Middleware chain (session.changed? stays false). Flash
    # calls these instead of touching `[]`/`[]=`/`delete` on a `session`
    # parameter directly.
    # @return [String] "" for none
    def flash_payload
      self[FLASH_KEY].to_s
    end

    def flash_payload=(json)
      self[FLASH_KEY] = json
    end

    def clear_flash!
      delete(FLASH_KEY)
    end

    ISSUED_AT_KEY = "_issued_at"

    # When this session's lifetime started, in seconds since the epoch, or
    # 0 when it has no `"_issued_at"` key (SessionStore writes it when
    # `Config#session_absolute_max_age` is on). The cookie is encrypted and
    # authenticated, so the client cannot move it.
    # @return [Integer]
    def issued_at
      Session.epoch_seconds(@data[ISSUED_AT_KEY])
    end

    # The per-session lifetime in seconds ({#stamp_lifetime!}).
    LIFETIME_KEY = "_lifetime"
    # `"1"`: the cookie is a browser-session cookie ({#stamp_lifetime!}).
    BROWSER_KEY = "_browser"

    # Restarts the lifetime: SessionStore stamps the time of this request
    # when it writes the cookie, so the session lasts its full lifetime
    # from now. It also clears a {#stamp_lifetime!} stamp, so the session
    # falls back to `Config#session_absolute_max_age` and
    # `Config#session_max_age`. Call it at sign-in (the generated
    # `start_new_session_for` does), so that a visitor who browsed for a
    # while before signing in is not signed out early.
    #
    # The order at sign-in is: `restart_lifetime!` first, then
    # `stamp_lifetime!`. A restart after a stamp erases that stamp.
    # @return [nil]
    # @api public
    def restart_lifetime!
      delete(ISSUED_AT_KEY)
      delete(LIFETIME_KEY)
      delete(BROWSER_KEY)
      nil
    end

    # Gives this session its own lifetime, `seconds` long, in place of
    # `Config#session_absolute_max_age`. SessionStore ends the session
    # once that many seconds have passed since its start. With
    # `persistent` true, the cookie's Max-Age is the time left, even past
    # `Config#session_max_age` ("remember me" checked). With `persistent` false, the cookie has no Max-Age and no
    # Expires, so the browser drops it when it closes ("remember me"
    # unchecked). `seconds` 0 or less removes the lifetime and keeps the
    # browser-session choice.
    #
    # It does not move the start. Call {#restart_lifetime!} first, as the
    # generated `start_new_session_for` does: the restart clears the old
    # start and any old stamp, and this call then writes the new stamp,
    # which counts from this request. A stamp without a restart counts
    # from the start the cookie already records.
    # @param seconds [Integer]
    # @param persistent [Boolean]
    # @return [nil]
    # @api public
    def stamp_lifetime!(seconds, persistent)
      if seconds > 0
        self[LIFETIME_KEY] = seconds.to_s
      else
        delete(LIFETIME_KEY)
      end
      if persistent
        delete(BROWSER_KEY)
      else
        self[BROWSER_KEY] = "1"
      end
      nil
    end

    # The lifetime {#stamp_lifetime!} gave this session, in seconds, or 0
    # when it has none (Config#session_absolute_max_age then applies).
    # @return [Integer]
    # @api public
    def lifetime_limit
      Session.epoch_seconds(@data[LIFETIME_KEY])
    end

    # Whether {#stamp_lifetime!} made this a browser-session cookie (no
    # Max-Age, no Expires).
    # @return [Boolean]
    # @api public
    def browser_session?
      @data[BROWSER_KEY] == "1"
    end

    # Whether the lifetime started at least `max_age` seconds before `now`
    # (false for a session without a start).
    def lifetime_over?(now, max_age)
      started = issued_at
      started > 0 && now >= started + max_age
    end

    # Writes `now` as the start of the lifetime unless one is recorded.
    # With `only_if_used` true, an empty session is left alone (a request
    # without a cookie gets none for this).
    def stamp_issued_at!(now, only_if_used)
      return nil if @data.key?(ISSUED_AT_KEY)
      return nil if only_if_used && @data.empty?

      # Text, as 0.6 reads it: a release can be rolled back.
      self[ISSUED_AT_KEY] = now.to_s
      nil
    end

    # When SessionStore last wrote this session's cookie, in seconds since
    # the epoch (recorded only while `Config#session_refresh_interval` is on).
    WRITTEN_AT_KEY = "_written_at"

    # The time of the last database write, which ReplicaReads records after
    # every request that is not a GET or HEAD, a sign-out too. The same
    # text as ReplicaReads::SESSION_KEY; that file needs the database, and
    # this one does not load it.
    LAST_WRITE_KEY = "_last_write"

    # The recorded time of the last write, or 0 when there is none.
    # @return [Integer]
    def written_at
      Session.epoch_seconds(@data[WRITTEN_AT_KEY])
    end

    # Records `now` as the time of the write SessionStore is about to make.
    def stamp_written_at!(now)
      self[WRITTEN_AT_KEY] = now.to_s
      nil
    end

    # Whether the cookie is due to be sent again although nothing changed:
    # it was written at least `interval` seconds before `now` (or before
    # writes were recorded). Never for a session that holds nothing but the
    # framework's times (the start, the last write of the cookie and of the
    # database) and its id, which is what a sign-out leaves, nor for one with a stamp
    # of {#stamp_lifetime!}: its Max-Age is the time left of a fixed
    # lifetime, or absent, and a new cookie would change neither.
    def refresh_due?(now, interval)
      return false if browser_session? || lifetime_limit > 0

      used = @data.size
      used -= 1 if @data.key?(ISSUED_AT_KEY)
      used -= 1 if @data.key?(WRITTEN_AT_KEY)
      used -= 1 if @data.key?(LAST_WRITE_KEY)
      used -= 1 if @data.key?(SESSION_ID_KEY)
      used > 0 && now >= written_at + interval
    end

    # The Integer in an `"_issued_at"` value: 1 to 18 decimal digits (to_i
    # raises past 2**63-1 under Spinel, NOTES rule 25), else 0.
    def self.epoch_seconds(value)
      return 0 if value.nil?

      s = value.to_s # NOTES rule 62
      n = s.bytesize
      return 0 if n < 1 || n > 18

      i = 0
      while i < n
        b = s.getbyte(i)
        return 0 if b < 48 || b > 57

        i += 1
      end
      s.to_i
    end

    # The session a cookie value holds, under `key` (32 bytes,
    # `Crypto.derive_key(secret_key_base, "cybertrain session")`; SessionStore
    # derives it once). The value is urlsafe Base64, with or without
    # padding, of {Encryptor#seal_bytes} of the session's JSON with
    # `"session"` as the additional data. Anything else -- a value over
    # MAX_COOKIE_BYTES (not decrypted at all), bad Base64, bytes that do not
    # authenticate (a changed or truncated value, another key, another
    # purpose, a 0.4 `"<base64>--<hmac>"` signed cookie), a payload that is
    # not a JSON object -- is an empty Session. It never raises for the
    # cookie it is given.
    # @param cookie_value [String]
    # @param key [String] 32 raw bytes
    # @return [Session]
    def self.load(cookie_value, key)
      # A fresh empty Session on each early return, not one made up front:
      # a valid cookie (nearly every request) never needs it.
      value = cookie_value.to_s
      return Session.new if value.empty? || value.bytesize > MAX_COOKIE_BYTES

      raw = Session.decode_value(value)
      return Session.new if raw.empty?

      json = Encryptor.new(key).open_bytes(raw, SEAL_PURPOSE)
      return Session.new if json.nil?

      Session.from_json(json)
    end

    # The bytes of urlsafe Base64 (padded or not), "" when it is not.
    def self.decode_value(value)
      Base64.urlsafe_decode64(value)
    rescue ArgumentError
      ""
    end

    # The Session of an authenticated JSON payload; an empty one unless it
    # is a JSON object.
    def self.from_json(json)
      session = Session.new
      begin
        parsed = JSON.parse(json)
        case parsed
        when Hash then session = Session.new(parsed)
        end
      rescue StandardError
        return Session.new
      end
      session.mark_loaded!
      session
    end

    # The cookie value of `session` under `key` (see {.load}): a fresh
    # nonce each call, so two dumps of one session differ. Without Base64's
    # `=` padding: it would be the only byte in the value Cookies.serialize
    # has to encode. Does not check the size; SessionStore does, against
    # the whole `name=value`.
    # @param session [Session]
    # @param key [String] 32 raw bytes
    # @return [String]
    def self.dump(session, key)
      json = JSON.generate(Session.plain_value(session.to_h))
      raw = Encryptor.new(key).seal_bytes(json, SEAL_PURPOSE)
      Base64.urlsafe_encode64(raw, padding: false)
    end
  end
end
