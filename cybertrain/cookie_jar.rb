# Cybertrain::CookieJar -- `cookies` in a controller (docs/design.md D61):
# plain, permanent, signed and encrypted cookies, as Rails' cookie jar.
#
# SessionStore builds one per request (Context#cookie_jar) over the cookies
# it parses anyway, with the request's two cookie keys, each derived once
# from `secret_key_base` under its own label (Crypto.derive_key):
#
# - signed (`cookies.signed`): the value `"<urlsafe Base64>--<64 hex
#   HMAC-SHA256>"` under the key labelled `"cybertrain signed cookie"`. The
#   HMAC covers `"<name>=<Base64>"`, so a value signed for one cookie does
#   not verify as another. The client can read the value but not change it;
#   a value whose HMAC does not match (compared in constant time,
#   Crypto.secure_compare) reads nil.
# - encrypted (`cookies.encrypted`): urlsafe Base64 of Encryptor#seal_bytes
#   (AES-256-GCM, a fresh random nonce per write) under the key labelled
#   `"cybertrain encrypted cookie"`, with `"cookie:<name>"` as the
#   additional data, so a value moved to another cookie, the session's
#   included, does not open. The client can neither read nor change it; a
#   value that does not authenticate reads nil.
#
# Base64 is written without padding, so no value needs percent-encoding.
# Writes go out as Set-Cookie through Cookies.serialize and
# Response#replace_cookie (a cookie written twice in one request is sent
# once, with its last value), with `Path=/`, `HttpOnly`, `SameSite=Lax`,
# and `Secure` where the session cookie has it (Config#secure_cookies?:
# session_secure, on in production, or force_ssl) unless the write says
# otherwise. A value read after
# a write in the same request is the written one. Without SessionStore in
# the stack (Controller#cookies then builds a jar over the Cookie header),
# plain and permanent cookies work, `Secure` follows
# Cybertrain.config.secure_cookies? as with SessionStore, and
# `signed` / `encrypted` raise ArgumentError: there is no key.
#
# A write whose `name=value` (signed or sealed, percent-encoded: as sent) is over 4096
# bytes raises Session::CookieOverflow, as Rails does, instead of sending a
# cookie the browser would silently drop.
require "cybertrain/calendar_span"
require "base64"
require "cybertrain/cast"
require "cybertrain/clock"
require "cybertrain/crypto"
require "cybertrain/encryptor"
require "cybertrain/http/cookies"
require "cybertrain/http/response"
require "cybertrain/session"
require "cybertrain/key"
require "cybertrain/request_host"

module Cybertrain
  # The request's cookies, from {Controller#cookies}. Names are Strings or
  # Symbols; values are Strings. A write takes a String, or a Hash with
  # `value:` and any of `expires:` (a Time, a Date, or a duration
  # from now: `1.hour`), `max_age:` (seconds), `path:` (`"/"`), `httponly:` (true),
  # `secure:` (Config#session_secure), `same_site:` (`:lax`, `:strict` or
  # `:none`, as a Symbol or a String, or nil to write none; `:lax`) and
  # `domain:` (a name, a list of names of which the request's host picks the
  # first it is under, or `:all`, the domain above every subdomain of the
  # request's; `tld_length:` says how many labels that has).
  #
  # {#fetch}, {#each} and {#to_h} answer the values as the browser holds
  # them: read a signed or an encrypted one with {#signed} or {#encrypted}.
  # @example
  #   cookies[:theme]                      # => "dark" or nil
  #   cookies[:theme] = "dark"
  #   cookies[:theme] = { value: "dark", expires: Time.current + 365 * 86_400, httponly: false }
  #   cookies.delete(:theme)
  #   cookies.permanent[:remember] = "1"   # 20 years
  #   cookies.signed[:user_id] = user.id.to_s
  #   cookies.encrypted[:card] = "4242"
  #   cookies.permanent.signed[:user_id] = user.id.to_s
  #   cookies.signed.permanent[:user_id] = user.id.to_s   # the same
  # @api public
  class CookieJar
    include Enumerable

    # Labels of the cookie keys (Crypto.derive_key); SessionStore derives
    # them.
    SIGNED_KEY_LABEL = "cybertrain signed cookie"
    ENCRYPTED_KEY_LABEL = "cybertrain encrypted cookie"
    # Max-Age of a permanent cookie: 20 years, as Rails.
    PERMANENT_MAX_AGE = 631_139_040
    # The hex HMAC and the "--" before it, at the end of a signed value.
    SIGNATURE_TAIL = 66
    NO_KEY_MESSAGE = "cookies.signed and cookies.encrypted need SessionStore in the stack " \
                     "(it holds the keys derived from secret_key_base)"

    # 0, 1, 2: how a value is written (#assign_cookie).
    PLAIN = 0
    SIGNED = 1
    ENCRYPTED = 2

    # @param request_cookies [Hash{String => String}] {Cookies.parse} of the
    #   request's Cookie header
    # @param response [Response] where writes go
    # @param signed_key [String] 32 bytes, "" for none
    # @param encrypted_key [String] 32 bytes, "" for none
    # @param secure [Boolean] whether a write is `Secure` unless it says
    # @param host [String] the request's host, for `domain: :all` and a list
    def initialize(request_cookies, response, signed_key: "", encrypted_key: "", secure: false, host: "")
      # Seeded, then emptied (NOTES rule 9): String keys and values.
      @cookies = { "" => "" }
      @cookies.delete("")
      request_cookies.each { |k, v| @cookies[k.to_s] = v.to_s }
      @response = response
      @signed_key = signed_key
      @encrypted_key = encrypted_key
      @secure = secure
      @host = host
    end

    # A jar without cookies whose writes are sent nowhere, with this one's
    # keys (Controller#null_session__forgery).
    # @return [CookieJar]
    # @api private
    def emptied
      none = { "" => "" }
      none.delete("")
      CookieJar.new(none, Response.new, signed_key: @signed_key, encrypted_key: @encrypted_key, secure: @secure,
                                         host: @host)
    end

    # The cookie's value as the request sent it (or as this request wrote
    # it), nil when there is none.
    # @param name [String, Symbol]
    # @return [String, nil]
    # @api public
    def [](name)
      @cookies[Key.string_of(name)]
    end

    # The value as sent, else the default or the block's value.
    # @param name [String, Symbol]
    # @return [Object]
    # @raise [KeyError] when there is no such cookie and neither was given
    # @api public
    def fetch(name, *default)
      key = Key.string_of(name)
      value = @cookies[key]
      return value unless value.nil?
      return yield(key) if block_given?
      return default[0] unless default.empty?

      message = "key not found: #{key.inspect}"
      raise KeyError, message
    end

    # @param name [String, Symbol]
    # @return [Boolean]
    # @api public
    def key?(name) = @cookies.key?(Key.string_of(name))

    # {#key?}, by its other name.
    # @api public
    def has_key?(name) = key?(name)

    # @yieldparam name [String]
    # @yieldparam value [String] as sent
    # @return [CookieJar] self
    # @api public
    def each
      names = @cookies.keys
      i = 0
      while i < names.size
        yield(names[i], @cookies[names[i]].to_s)
        i += 1
      end
      self
    end

    # @return [Hash{String => String}] a copy, the values as sent
    # @api public
    def to_h = @cookies.dup

    # {#to_h}, by its other name.
    # @api public
    def to_hash = to_h

    # Writes the cookie (see the class comment for the Hash form).
    # @param name [String, Symbol]
    # @param value [String, Hash]
    # @return [String] the value written
    # @api public
    def []=(name, value)
      assign_cookie(Key.string_of(name), value, PLAIN, false)
    end

    # Deletes the cookie: a Set-Cookie with an empty value and `Max-Age=0`.
    # Returns the value it had. It takes the options of a write, and the
    # `path:` and `domain:` must be those the cookie was written with: a
    # browser keeps cookies that differ in one of them apart.
    # @example
    #   cookies.delete(:theme, path: "/admin", domain: :all)
    # @param name [String, Symbol]
    # @param options [Hash] `value:`, `expires:` and `max_age:` say nothing here
    # @return [String, nil]
    # @api public
    def delete(name, options = {})
      key = Key.string_of(name)
      given = CookieJar.string_keyed(options)
      @response.replace_cookie(key, set_cookie_text(key, "", given, 0, Cast.time_or_nil(nil)))
      @cookies.delete(key)
    end

    # The jar whose writes last 20 years (`Max-Age=631139040`) unless they
    # give `expires:` or `max_age:`.
    # @return [PermanentCookieJar]
    # @api public
    def permanent
      PermanentCookieJar.new(self)
    end

    # The jar of signed cookies.
    # @return [SignedCookieJar]
    # @raise [ArgumentError] without SessionStore (no key)
    # @api public
    def signed
      require_cookie_keys!
      SignedCookieJar.new(self, false)
    end

    # The jar of encrypted cookies.
    # @return [EncryptedCookieJar]
    # @raise [ArgumentError] without SessionStore (no key)
    # @api public
    def encrypted
      require_cookie_keys!
      EncryptedCookieJar.new(self, false)
    end

    # Internal: the jar views (PermanentCookieJar, SignedCookieJar,
    # EncryptedCookieJar) call the methods from here to the end of the
    # class; they are public only so the views can reach them.

    # Raises ArgumentError when the jar has no cookie keys.
    # @api private
    def require_cookie_keys!
      return nil unless @signed_key.empty? || @encrypted_key.empty?

      message = NO_KEY_MESSAGE
      raise ArgumentError, message
    end

    # Writes `value` (a String, or a Hash of options) as the cookie `name`,
    # signed or encrypted per `kind`, for 20 years when `permanent` and the
    # options set neither `expires:` nor `max_age:`. Answers the plain text.
    # Raises Session::CookieOverflow when `name=<value as sent>` passes
    # Session::MAX_COOKIE_BYTES; nothing is written then.
    # @api private
    def assign_cookie(name, value, kind, permanent)
      text = ""
      max_age = -1
      expires = Cast.time_or_nil(nil)
      options = Cast.empty_hash
      case value
      when Hash
        options = CookieJar.string_keyed(value)
        text = Cast.str(options["value"])
        max_age = Cast.int(options["max_age"]) unless options["max_age"].nil?
        expires = CookieJar.expiry(options["expires"])
      else
        text = value.to_s
      end
      max_age = PERMANENT_MAX_AGE if permanent && max_age < 0 && expires.nil?
      stored = cookie_text(name, text, kind)
      # As sent: a plain value that needs percent-encoding grows (an "é"
      # is two bytes, "%C3%A9" six).
      size = name.bytesize + 1 + Cookies.encoded_value(stored).bytesize
      if size > Session::MAX_COOKIE_BYTES
        message = "cookie #{name} is #{size} bytes, over the 4096 a browser keeps"
        raise Session::CookieOverflow, message
      end
      @response.replace_cookie(name, set_cookie_text(name, stored, options, max_age, expires))
      @cookies[name] = stored
      text
    end

    # The Set-Cookie of a write or a deletion with these options.
    # @api private
    def set_cookie_text(name, stored, options, max_age, expires)
      path = options["path"].nil? ? "/" : Cast.str(options["path"])
      http_only = options.key?("httponly") ? Cast.bool(options["httponly"]) : true
      secure = options.key?("secure") ? Cast.bool(options["secure"]) : @secure
      same_site = options.key?("same_site") ? CookieJar.same_site_text(options["same_site"]) : "Lax"
      domain = domain_attribute(options["domain"], options["tld_length"])
      written = same_site.empty? ? "Lax" : same_site
      text = Cookies.serialize(name, stored, path: path, max_age: max_age, http_only: http_only,
                                             same_site: written, secure: secure, expires: expires)
      # Neither a value nor a path holds a ";", so this is the attribute.
      text = text.sub("; SameSite=Lax", "") if same_site.empty?
      "#{text}#{domain}"
    end

    # The options by String name, whichever way they were written.
    # @api private
    def self.string_keyed(options)
      out = Cast.empty_hash
      options.each { |k, v| out[Key.string_of(k)] = v }
      out
    end

    # Below this an Integer `expires:` is a duration from now, from it on
    # seconds since the epoch, July 2017 and later. Rails has a class for
    # durations and refuses a bare Integer; here `1.hour` is the Integer 3600,
    # and an epoch second was always taken. 47 years are the longest duration.
    EPOCH_FROM = 1_500_000_000

    # The Time of an `expires:`, nil for none.
    # @raise [ArgumentError] for a value that is no time, which would
    #   otherwise leave a cookie that ends with the browser
    # @api private
    def self.expiry(value)
      case value
      when nil, false then return Cast.time_or_nil(nil)
      when Integer then return Clock.now + value if value < EPOCH_FROM
      when CalendarSpan then return value.from_now
      end
      text = value.is_a?(Date) ? value.to_s : value
      time = Cast.time_or_nil(text)
      return time unless time.nil?

      shown = value.class.name.to_s
      shown = value.to_s if value.is_a?(Integer) || value.is_a?(Float)
      shown = value.inspect if value.is_a?(String)
      message = "cookies: expires: takes a Time, a Date or a duration (1.hour, 1.month), not #{shown}"
      raise ArgumentError, message
    end

    # The SameSite of an option, "" for none; a text that is no value of it
    # is refused by Cookies.serialize.
    # @api private
    def self.same_site_text(value)
      case value
      when nil, false then ""
      when true, :strict then "Strict"
      when :lax then "Lax"
      when :none then "None"
      when Symbol then value.name
      else value.to_s
      end
    end

    # "; Domain=example.com" for a `domain:`, "" for none.
    # The request's host, or a part of it, is none either where it is no name:
    # the client wrote it, and `domain: request.host` and `request.domain` are
    # no error of the application's.
    # @raise [ArgumentError] for a name with anything but letters, digits,
    #   "-", "_" and "." in it, and for another kind of value
    # @api private
    def domain_attribute(domain, tld_length)
      name = ""
      case domain
      when nil then return ""
      when :all, "all" then name = shared_domain(tld_length)
      when String then name = domain
      when Array
        found = domain.find { |one| under?(one.to_s.delete_prefix(".")) }
        name = found.to_s
      else
        shown = domain.is_a?(Integer) ? domain.to_s : domain.class.name
        message = "cookies: domain: takes a name, a list of names or :all, not #{shown}"
        raise ArgumentError, message
      end
      return "" if name.empty?

      unless CookieJar.domain_name?(name)
        return "" if @host.include?(name.delete_prefix("."))

        message = "cookies: domain: #{name.inspect} is not a domain name"
        raise ArgumentError, message
      end
      "; Domain=#{name}"
    end

    # Whether the request's host is the domain or below it.
    def under?(name)
      !name.empty? && (@host == name || @host.end_with?(".#{name}"))
    end

    # `domain: :all`: the last two labels of the request's host, three where
    # it ends as `co.uk` does, or as many as `tld_length:` says. "" for an
    # address, a single label and a Host header that is no name: the client
    # wrote it, so it is no error of the application's.
    def shared_domain(tld_length)
      return "" unless CookieJar.domain_name?(@host) && !Request.ipv4_host?(@host)

      labels = @host.split(".", -1)
      size = labels.size
      return "" if size == 1 || labels.include?("")

      given = Cast.int(tld_length)
      count = given
      if given <= 0
        last = labels[size - 1].to_s.size
        middle = labels[size - 2].to_s.size
        count = size > 2 && last == 2 && (middle == 2 || middle == 3) ? 3 : 2
      end
      count > size ? "" : labels[size - count, count].join(".")
    end

    # @api private
    def self.domain_name?(text)
      s = text.to_s # NOTES rule 62
      n = s.bytesize
      i = 0
      while i < n
        b = s.getbyte(i)
        letter = (b >= 97 && b <= 122) || (b >= 65 && b <= 90)
        return false unless letter || (b >= 48 && b <= 57) || b == 45 || b == 46 || b == 95

        i += 1
      end
      n > 0
    end

    # What the cookie carries for `text`: itself, signed or sealed.
    # @api private
    def cookie_text(name, text, kind)
      return text if kind == PLAIN

      payload = ""
      if kind == SIGNED
        payload = Base64.urlsafe_encode64(text, padding: false)
        signature = Crypto.hmac_hex(@signed_key, "#{name}=#{payload}")
        return "#{payload}--#{signature}"
      end

      raw = Encryptor.new(@encrypted_key).seal_bytes(text, "cookie:#{name}")
      payload = Base64.urlsafe_encode64(raw, padding: false)
      payload
    end

    # The text of the signed cookie `name`, nil when it is missing or its
    # HMAC does not match.
    # @api private
    def verified_cookie(name)
      value = @cookies[name]
      return nil if value.nil?

      len = value.bytesize
      return nil if len < SIGNATURE_TAIL || value.byteslice(len - SIGNATURE_TAIL, 2) != "--"

      payload = value.byteslice(0, len - SIGNATURE_TAIL).to_s
      signature = value.byteslice(len - 64, 64).to_s
      expected = Crypto.hmac_hex(@signed_key, "#{name}=#{payload}")
      return nil unless Crypto.secure_compare(signature, expected)

      decoded = CookieJar.decode_cookie_bytes(payload)
      return nil if decoded.nil?

      decoded.force_encoding("UTF-8")
    end

    # The text of the encrypted cookie `name`, nil when it is missing or
    # does not authenticate (under this key, for this name).
    # @api private
    def opened_cookie(name)
      value = @cookies[name]
      return nil if value.nil?

      raw = CookieJar.decode_cookie_bytes(value)
      return nil if raw.nil?

      Encryptor.new(@encrypted_key).open_bytes(raw, "cookie:#{name}")
    end

    # The bytes of urlsafe Base64 (padded or not), nil when it is not.
    # @api private
    def self.decode_cookie_bytes(text)
      Base64.urlsafe_decode64(text)
    rescue ArgumentError
      nil
    end
  end

  # `cookies.permanent`: writes last 20 years. Reads and deletes are the
  # jar's.
  # @api public
  class PermanentCookieJar
    def initialize(jar)
      @jar = jar
    end

    # @param name [String, Symbol]
    # @return [String, nil]
    # @api public
    def [](name)
      @jar[Key.string_of(name)]
    end

    # @param name [String, Symbol]
    # @param value [String, Hash]
    # @return [String]
    # @api public
    def []=(name, value)
      @jar.assign_cookie(Key.string_of(name), value, CookieJar::PLAIN, true)
    end

    # @param name [String, Symbol]
    # @param options [Hash] as {CookieJar#delete}'s
    # @return [String, nil]
    # @api public
    def delete(name, options = {})
      @jar.delete(name, options)
    end

    # `cookies.permanent.signed`: signed, for 20 years.
    # @return [SignedCookieJar]
    # @api public
    def signed
      @jar.require_cookie_keys!
      SignedCookieJar.new(@jar, true)
    end

    # `cookies.permanent.encrypted`: encrypted, for 20 years.
    # @return [EncryptedCookieJar]
    # @api public
    def encrypted
      @jar.require_cookie_keys!
      EncryptedCookieJar.new(@jar, true)
    end
  end

  # `cookies.signed`: values the client can read but not change.
  # @api public
  class SignedCookieJar
    def initialize(jar, permanent)
      @jar = jar
      @permanent = permanent
    end

    # `cookies.signed.permanent`, the same as `cookies.permanent.signed`.
    # @return [SignedCookieJar]
    # @api public
    def permanent = SignedCookieJar.new(@jar, true)

    # The value, or nil when the cookie is missing or its signature does
    # not match.
    # @param name [String, Symbol]
    # @return [String, nil]
    # @api public
    def [](name)
      @jar.verified_cookie(Key.string_of(name))
    end

    # @param name [String, Symbol]
    # @param value [String, Hash]
    # @return [String]
    # @api public
    def []=(name, value)
      @jar.assign_cookie(Key.string_of(name), value, CookieJar::SIGNED, @permanent)
    end

    # @param name [String, Symbol]
    # @param options [Hash] as {CookieJar#delete}'s
    # @return [String, nil] the raw (signed) value it had
    # @api public
    def delete(name, options = {})
      @jar.delete(name, options)
    end
  end

  # `cookies.encrypted`: values the client can neither read nor change.
  # @api public
  class EncryptedCookieJar
    def initialize(jar, permanent)
      @jar = jar
      @permanent = permanent
    end

    # `cookies.encrypted.permanent`, the same as `cookies.permanent.encrypted`.
    # @return [EncryptedCookieJar]
    # @api public
    def permanent = EncryptedCookieJar.new(@jar, true)

    # The value, or nil when the cookie is missing or does not decrypt.
    # @param name [String, Symbol]
    # @return [String, nil]
    # @api public
    def [](name)
      @jar.opened_cookie(Key.string_of(name))
    end

    # @param name [String, Symbol]
    # @param value [String, Hash]
    # @return [String]
    # @api public
    def []=(name, value)
      @jar.assign_cookie(Key.string_of(name), value, CookieJar::ENCRYPTED, @permanent)
    end

    # @param name [String, Symbol]
    # @param options [Hash] as {CookieJar#delete}'s
    # @return [String, nil] the raw (encrypted) value it had
    # @api public
    def delete(name, options = {})
      @jar.delete(name, options)
    end
  end
end
