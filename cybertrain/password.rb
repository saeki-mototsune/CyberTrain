# Cybertrain::Password -- password hashing for `cybertrain generate
# authentication` (and for any model with a `password_digest` column).
#
# PBKDF2-HMAC-SHA256, in Ruby over the runtime's vendored SHA-256, like
# Crypto's HMAC: bcrypt and argon2 would need a C library the binary links
# (`String#crypt` is libc crypt(3), whose bcrypt is glibc/libxcrypt only; macOS
# has none), and Spinel's `openssl` package needed libssl on the link path,
# which cybertrain avoided when this was written (docs/design.md D8). Every
# program links openssl now (`require "cybertrain"` loads
# cybertrain/encryptor.rb for the encrypted session), but digests stay
# PBKDF2, so existing ones need no migration. PBKDF2 is what NIST SP
# 800-132 and Django's default hasher use; the loop is plain Ruby, so it
# compiles wherever the framework does.
#
# A digest is a PHC-style string naming its parameters, so the cost can be
# raised later (or the algorithm replaced) and old digests still verify:
#
#   $pbkdf2-sha256$i=100000$<salt, urlsafe base64>$<32 bytes, urlsafe base64>
#
# `needs_rehash?` tells a login flow to rehash with the current parameters
# after a successful verify, as Django does.
#
# `verify?` also reads the bcrypt digests Rails' `has_secure_password`
# writes (`$2a$`, `$2b$`, `$2y$`; cybertrain/bcrypt.rb), so the users of a
# database taken over from Rails can sign in, and `needs_rehash?` is true
# for them, so the generated `User#authenticate` replaces each with a PBKDF2
# digest at its first successful sign-in (unless `rehash_bcrypt` is off).
# New digests are never bcrypt (docs/design.md D15, D97).
require "digest"
require "securerandom"
require "base64"
require "cybertrain/crypto"
require "cybertrain/bcrypt"
require "cybertrain/config"

module Cybertrain
  # Hashes and verifies passwords (PBKDF2-HMAC-SHA256, salted, 100,000
  # iterations by default) for a model's `password_digest` column.
  # `cybertrain generate authentication` writes the User model that calls
  # it; use it directly for any other credential.
  #
  # A digest is a String of 130 or so characters (`$pbkdf2-sha256$i=...$...$...`)
  # that records its own salt and iteration count, so {verify?} works on
  # digests made with other settings and {needs_rehash?} says when one is
  # behind the current ones. One hash costs about 0.2 s compiled (100,000
  # iterations) on a 2026 cloud core; raise {ITERATIONS} with
  # `Cybertrain::Password.iterations = ...` in `config/app.rb` when the
  # server has the budget (600,000 is OWASP's 2023 figure, about a second).
  # In the test environment the default is {TEST_ITERATIONS}, so test
  # suites do not pay that cost per user they create.
  # {verify?} also accepts a bcrypt digest from Rails' `has_secure_password`
  # ({Cybertrain::Bcrypt}), and {needs_rehash?} says to replace it.
  # The loop is interruptible Ruby (a safepoint per iteration), so other
  # requests keep being served while a login hashes; a login flow calls
  # {verify_serialized} so that a burst of attempts occupies one worker at
  # most, and {dummy_digest} when the account does not exist.
  # @example
  #   digest = Cybertrain::Password.hash("correct horse battery staple")
  #   Cybertrain::Password.verify?("correct horse battery staple", digest)   # => true
  #   Cybertrain::Password.verify?("wrong", digest)                          # => false
  # @api public
  module Password
    # The algorithm identifier a digest starts with.
    ALGORITHM = "pbkdf2-sha256"
    # The default iteration count {hash} uses, and the one {needs_rehash?}
    # compares against.
    # @api public
    ITERATIONS = 100_000
    # Salt bytes (16, as NIST SP 800-132 recommends at least).
    SALT_BYTES = 16
    # The derived key is one HMAC-SHA256 block.
    KEY_BYTES = 32
    # An empty password is refused by {hash}; a digest is never longer than
    # this, so a `password_digest` column (TEXT) holds it.
    MAX_PASSWORD_BYTES = 1024

    # The default iteration count in the test environment
    # (`Cybertrain.config.test?`): the smallest {iterations=} accepts. A
    # digest records its own count, so one made under test still verifies
    # anywhere, and {needs_rehash?} upgrades it if it ever reached
    # production.
    # @api public
    TEST_ITERATIONS = 1000

    # 0 until {iterations=} sets a count: {iterations} then picks the
    # default for the environment each time it is asked, so it follows
    # Cybertrain.config whenever that is created.
    @iterations = 0

    # The iteration count new digests get (and the one {needs_rehash?}
    # checks): what `config/app.rb` set with {iterations=}, otherwise
    # {TEST_ITERATIONS} when `Cybertrain.config.test?` and {ITERATIONS}
    # elsewhere.
    # @return [Integer]
    # @api public
    def self.iterations
      set = @iterations
      return set if set > 0

      Cybertrain.config.test? ? TEST_ITERATIONS : ITERATIONS
    end

    # @param n [Integer] at least 1,000
    # @return [Integer]
    # @raise [ArgumentError] when n is below 1,000
    # @api public
    def self.iterations=(n)
      raise ArgumentError, "Password.iterations must be at least #{TEST_ITERATIONS} (got #{n})" if n < TEST_ITERATIONS

      @iterations = n
    end

    # Hashes a password with a fresh random salt and the current
    # {iterations}.
    # @param password [String] not empty, at most 1024 bytes
    # @return [String] the digest to store
    # @raise [ArgumentError] for an empty or overlong password
    # @api public
    def self.hash(password)
      plain = password.to_s
      raise ArgumentError, "password must not be empty" if plain.empty?
      if plain.bytesize > MAX_PASSWORD_BYTES
        raise ArgumentError, "password is too long (#{plain.bytesize} bytes, at most #{MAX_PASSWORD_BYTES})"
      end

      salt = SecureRandom.random_bytes(SALT_BYTES)
      n = Password.iterations
      key = Password.pbkdf2_sha256(plain, salt, n)
      "$#{ALGORITHM}$i=#{n}$#{Password.encode(salt)}$#{Password.encode(key)}"
    end

    # Whether the password matches the digest. A malformed digest, an
    # unknown algorithm or an empty password is false, never an exception,
    # so a login form can call it with whatever it was given. The comparison
    # is constant-time. A bcrypt digest (`$2a$`, `$2b$`, `$2y$`, as Rails'
    # `has_secure_password` writes) is verified by {Cybertrain::Bcrypt},
    # which reads at most 72 bytes of the password, as bcrypt does.
    # @param password [String]
    # @param digest [String, nil] what {hash} returned, or a bcrypt digest, from the database
    # @return [Boolean]
    # @api public
    def self.verify?(password, digest)
      plain = password.to_s
      return false if plain.empty? || plain.bytesize > MAX_PASSWORD_BYTES
      return Bcrypt.verify?(plain, digest) if Bcrypt.digest?(digest)

      parts = Password.parse(digest)
      return false if parts.nil?

      expected = Password.decode(parts[2])
      return false if expected.bytesize != KEY_BYTES

      key = Password.pbkdf2_sha256(plain, Password.decode(parts[1]), parts[0].to_i)
      Crypto.secure_compare(key, expected)
    end

    # Whether a digest was made with fewer iterations than the current
    # {iterations} (or is not a digest this version understands, a bcrypt
    # digest included), so that a login flow can store a fresh {hash} of the
    # password it just verified. False for a bcrypt digest when
    # {rehash_bcrypt} is off.
    # @param digest [String, nil]
    # @return [Boolean]
    # @api public
    def self.needs_rehash?(digest)
      return Password.rehash_bcrypt if Bcrypt.digest?(digest)

      parts = Password.parse(digest)
      return true if parts.nil?

      parts[0].to_i < Password.iterations
    end

    @rehash_bcrypt = true

    # Whether {needs_rehash?} is true for a bcrypt digest, so that the
    # generated `User#authenticate` replaces it with a PBKDF2 one at the
    # user's first successful sign-in (true by default). Turn it off in
    # `config/app.rb` while a Rails application still signs users in from
    # the same database: Rails cannot read a PBKDF2 digest.
    # @return [Boolean]
    # @api public
    def self.rehash_bcrypt
      @rehash_bcrypt
    end

    # @param on [Boolean]
    # @return [Boolean]
    # @api public
    def self.rehash_bcrypt=(on)
      @rehash_bcrypt = on == true
    end

    # Serializes {verify_serialized}: one verification at a time per
    # process. A module-level ivar, not a class variable (NOTES rules 18
    # and 64).
    @serial_lock = Mutex.new

    # {verify?}, one call at a time across the process. A hash takes about
    # 0.2 s of CPU (compiled, 100,000 iterations); a burst of sign-in
    # attempts verified side by side would occupy every OS worker
    # (`SPINEL_WORKERS`) for that long each, and the pages queue behind
    # them. Through this method the attempts wait for each other on a
    # Mutex instead (a waiting thread is parked, not spinning), so at most
    # one worker is hashing and the others keep serving requests. Use it in
    # the sign-in action; the generated `User.authenticate_by` does.
    # @example
    #   Cybertrain::Password.verify_serialized(params[:password].to_s, user.password_digest)
    # @param password [String]
    # @param digest [String, nil]
    # @return [Boolean] what {verify?} returns
    # @api public
    def self.verify_serialized(password, digest)
      ok = false
      @serial_lock.synchronize do
        ok = Password.verify?(password.to_s, digest)
      end
      ok
    end

    # The Mutex verify_serialized takes, for test/password.rb to hold.
    def self.serial_lock
      @serial_lock
    end

    # "" until dummy_digest first makes one.
    @dummy_digest = ""

    # A digest of a random password, made the first time it is asked for
    # and the same for the rest of the process (made again only if
    # {iterations} changed since, so that it keeps costing what a real
    # user's digest costs). A sign-in for an address nobody registered
    # verifies the given password against it, so the response takes as
    # long as a wrong password for a real account and its timing does not
    # reveal which addresses have accounts. No password matches it.
    # @example
    #   user = User.find_by(email_address: address)
    #   digest = user.nil? ? Cybertrain::Password.dummy_digest : user.password_digest
    #   ok = Cybertrain::Password.verify_serialized(password, digest) && !user.nil?
    # @return [String]
    # @api public
    def self.dummy_digest
      current = @dummy_digest
      parts = Password.parse(current)
      return current if !parts.nil? && parts[0].to_i == Password.iterations

      made = Password.hash(Crypto.random_token)
      # Timed once, as built: failure_floor never pads a failure to less
      # than a verification against it takes.
      started = Password.clock
      Password.verify?(Crypto.random_token, made)
      @dummy_seconds = Password.clock - started
      @dummy_digest = made
      made
    end

    # How long one verification against {dummy_digest} took when it was
    # built (0.0 before), for failure_floor.
    @dummy_seconds = 0.0

    # Seconds on the monotonic clock, which a test's travel_to never moves:
    # what {pad_failure} measures from.
    # @return [Float]
    # @api public
    def self.clock
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    # The shortest time a failed sign-in takes ({pad_failure}): the larger
    # of `Cybertrain.config.auth_failure_min_time` (0.5 s; 0 in the test
    # environment) and 1.25 times what a verification against
    # {dummy_digest} took, so that raising {iterations} raises it too. A
    # digest that verifies more slowly than this (a bcrypt digest of cost 13
    # or more, about 0.7 s compiled) needs `auth_failure_min_time` raised
    # above it (docs/design.md D101).
    # @return [Float]
    # @api public
    def self.failure_floor
      least = Cybertrain.config.auth_failure_min_time
      dummy = @dummy_seconds * 1.25
      dummy > least ? dummy : least
    end

    # Waits, parked (a green-thread `sleep`, holding neither the
    # verification lock nor a worker), until {failure_floor} seconds have
    # passed since `started` ({clock} when the sign-in began); returns at
    # once when they have. The generated `User.authenticate_by` calls it on
    # every path that answers nil, so that a missing address, a locked
    # account and a wrong password take the same time whatever digest the
    # account holds: a Rails bcrypt digest (0.34 s compiled at cost 12), a
    # PBKDF2 one with fewer iterations than {iterations}, or none.
    # @example
    #   started = Cybertrain::Password.clock
    #   ok = Cybertrain::Password.verify_serialized(password, digest)
    #   Cybertrain::Password.pad_failure(started) unless ok
    # @param started [Float] what {clock} returned
    # @return [nil]
    # @api public
    def self.pad_failure(started)
      wait = started + Password.failure_floor - Password.clock
      sleep(wait) if wait > 0.0
      nil
    end

    # The label session_key hashes in front of the digest, so its HMAC
    # cannot be mistaken for any other value signed with the same secret.
    SESSION_KEY_LABEL = "cybertrain.password.session_key\n"

    # A value to keep in the session at sign-in and compare on every
    # request ({session_key_matches?}): an HMAC-SHA256 (64 hex digits) of
    # the user's password digest, keyed with `Cybertrain.config.secret_key_base`.
    # Changing the password changes the digest (its salt is new), so every
    # session started before the change stops matching and is signed out,
    # while the session that made the change stores the new value. The
    # cookie can be read by its holder; the value says nothing about the
    # password or the digest without the secret.
    # @example
    #   session[:password_key] = Cybertrain::Password.session_key(user.password_digest)
    # @param digest [String] the user's `password_digest`
    # @return [String]
    # @api public
    def self.session_key(digest)
      Password.session_key_with(digest, Cybertrain.config.secret_key_base)
    end

    # session_key with the secret given (what session_key and the tests call).
    def self.session_key_with(digest, secret)
      text = digest.to_s
      data = SESSION_KEY_LABEL + text
      Crypto.hmac_hex(secret.to_s, data)
    end

    # Whether `key` (from the session) is {session_key} of `digest`,
    # compared in constant time. An empty key is false.
    # @param key [String, nil]
    # @param digest [String] the user's current `password_digest`
    # @return [Boolean]
    # @api public
    def self.session_key_matches?(key, digest)
      given = key.to_s
      return false if given.empty?

      Crypto.secure_compare(given, Password.session_key(digest))
    end

    # ["<iterations>", "<salt b64>", "<key b64>"], or nil for anything that
    # is not a `$pbkdf2-sha256$i=N$salt$key` string with a sane N.
    # A String Array on every path (NOTES rule 10/34: one return type), nil
    # for "not a digest".
    def self.parse(digest)
      return nil if digest.nil?

      text = digest.to_s
      fields = text.split("$")
      # "$a$i=n$s$k".split("$") is ["", "a", "i=n", "s", "k"].
      return nil unless fields.size == 5 && fields[0] == "" && fields[1] == ALGORITHM

      count = fields[2]
      return nil unless count.start_with?("i=")

      digits = count[2, count.size - 2].to_s
      return nil if digits.empty? || digits.size > 9 || !Password.digits?(digits)
      return nil if digits.to_i < 1
      return nil if fields[3].empty? || fields[4].empty?
      return nil unless Password.base64?(fields[3]) && Password.base64?(fields[4])

      [digits, fields[3], fields[4]]
    end

    def self.digits?(text)
      i = 0
      while i < text.bytesize
        b = text.getbyte(i)
        return false if b < 48 || b > 57

        i += 1
      end
      true
    end

    # The urlsafe alphabet without padding: what encode writes.
    def self.base64?(text)
      i = 0
      while i < text.bytesize
        b = text.getbyte(i)
        ok = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 95
        return false unless ok

        i += 1
      end
      true
    end

    def self.encode(bytes)
      Base64.urlsafe_encode64(bytes, padding: false)
    end

    # Decoding pads the text back up: Base64.urlsafe_decode64 takes unpadded
    # input on both runtimes (Session relies on it), and a stored digest
    # should not depend on that. Text
    # that is not base64 at all (a length no padding fixes) decodes to "",
    # which verify? then rejects by length; a login form must never raise
    # on what the database holds.
    def self.decode(text)
      padded = text.dup
      padded << "=" while padded.size % 4 != 0
      begin
        Base64.urlsafe_decode64(padded)
      rescue ArgumentError
        ""
      end
    end

    # RFC 8018 PBKDF2 with HMAC-SHA256 for one 32-byte block (dkLen = hLen,
    # so T_1 is the whole key). The HMAC pads are keyed once; every
    # iteration is two SHA-256 calls over `pad + data`, the runtime offering
    # no incremental digest. Written with `while` loops: each back-edge is a
    # safepoint, so the scheduler can preempt a hash in progress.
    def self.pbkdf2_sha256(password, salt, iterations)
      key = Crypto.hmac_key(password)
      ipad = Crypto.hmac_pad(key, 0x36)
      opad = Crypto.hmac_pad(key, 0x5c)
      # U_1 = PRF(password, salt || INT_32_BE(1))
      u = Digest::SHA256.digest(opad + Digest::SHA256.digest(ipad + salt.b + "\x00\x00\x00\x01".b))
      out = u.dup
      c = 1
      while c < iterations
        u = Digest::SHA256.digest(opad + Digest::SHA256.digest(ipad + u))
        j = 0
        while j < KEY_BYTES
          out.setbyte(j, out.getbyte(j) ^ u.getbyte(j))
          j += 1
        end
        c += 1
      end
      out
    end
  end
end
