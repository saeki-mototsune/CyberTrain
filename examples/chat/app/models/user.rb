# Columns (email_address, password_digest, role, failed_attempts,
# locked_until, name, bot_token), the Cybertrain::Model superclass and `sessions` (from
# the sessions table's foreign key) come from gen/models/user.rb,
# generated from db/schema.rb by `spin run gen`.
#
# Written by `cybertrain generate authentication`; it is yours to change.
# The password is hashed by Cybertrain::Password (PBKDF2-HMAC-SHA256) into
# password_digest; the plain text lives only in @password until the
# record is saved. `password=` and `authenticate` are what Rails'
# `has_secure_password` would define (CyberTrain has no such macro:
# they are written out here).
class User
  MIN_PASSWORD_LENGTH = 8

  validates :email_address, presence: true
  validates :name, presence: true, length: { maximum: 40 }

  # A member, an administrator (the admin pages, deleting rooms and
  # others' messages) or a bot, which posts through the bot API
  # (Messages::ByBotsController) with its bot key and never signs in;
  # people sign in. `User.bot` / `User.not_bot` are the bots and the
  # people; only people are listed and invited.
  enum :role, %i[member administrator bot], default: :member

  scope :by_name, -> { order(name: :asc) }

  # A new person joins every open room.
  after_create { |user| user.join_open_rooms }

  has_many :memberships, dependent: :delete_all

  # A bot's webhook (Webhook), when it has one: the messages meant for
  # the bot are POSTed there (deliver_webhook_later).
  has_one :webhook, dependent: :delete

  # Normalizes the address, refuses one that is not a single address
  # or is taken, and checks the password on a new record or whenever
  # one was given. Errors added here make the record invalid
  # (Cybertrain::Model.before_validation).
  before_validation do |user|
    user.email_address = User.normalize_email_address(user.email_address)
    user.default_name
    user.validate_email_address_format
    user.validate_email_address_taken
    user.validate_password
  end

  # The address lowercased and trimmed: "  Ann@Example.COM " is
  # "ann@example.com", so a visitor signs in however they type it.
  def self.normalize_email_address(value)
    value.to_s.strip.downcase
  end

  # Whether value is one address: exactly one @, with text before and
  # after it, and no comma, whitespace, angle bracket or control
  # character. Cybertrain::Mailer reads "a@x.example,b@y.example" as two
  # recipients, so without this an account could hold two mailboxes and
  # have its mails (a confirmation link among them) sent to both. It
  # must also be an address the mailer sends to
  # (Cybertrain::Mailer.address_problem: plain ASCII, none of
  # ( ) [ ] ; : \ or ", within its length limits), so no account is
  # saved that could never be mailed. Some addresses the mail
  # standards allow (a quoted local part with a space or a comma in
  # it) are refused too.
  def self.email_address_format?(value)
    s = value.to_s
    n = s.bytesize
    at = -1
    i = 0
    while i < n
      b = s.getbyte(i)
      return false if b <= 32 || b == 127 || b == 44 || b == 60 || b == 62
      if b == 64
        return false if at >= 0

        at = i
      end
      i += 1
    end
    at > 0 && at < n - 1 && Cybertrain::Mailer.address_problem(s).empty?
  end

  # The user with this address and password, or nil. A missing address
  # and a locked account (locked?, while lockout is on) cost a password
  # verification too, against Cybertrain::Password.dummy_digest, and
  # answer nil whatever the password, as a wrong one does: the sign-in
  # form shows them all the wrong-password message. A wrong password
  # on an existing, unlocked account also writes its row once
  # (count_failed_attempt!), as Devise's lockable does. Every nil waits
  # out Cybertrain::Password.pad_failure first, so the three take the
  # same time whatever digest the account holds (a Rails bcrypt one,
  # an older PBKDF2 one) and that write is hidden too. The right
  # password clears the count.
  def self.authenticate_by(email_address:, password:)
    started = Cybertrain::Password.clock
    user = User.find_by(email_address: User.normalize_email_address(email_address))
    if user.nil? || (Cybertrain.config.auth_lockout_attempts > 0 && user.locked?)
      Cybertrain::Password.verify_serialized(password.to_s, Cybertrain::Password.dummy_digest)
      Cybertrain::Password.pad_failure(started)
      return nil
    end
    unless user.authenticate(password)
      user.count_failed_attempt!
      Cybertrain::Password.pad_failure(started)
      return nil
    end
    user.clear_failed_attempts!
    user
  end

  # The user a password_reset_token was made for, while it is valid against
  # that user's password and address now (password_reset_binding); nil for
  # any other token (a wrong, expired or spent one, or one made for another
  # user).
  def self.find_by_password_reset_token(token)
    text = token.to_s
    user = User.find_by(id: Cybertrain::Token.id_from(text))
    return nil if user.nil?
    return nil unless Cybertrain::Token.valid?(text, "password_reset", user.password_reset_binding)

    user
  end

  # The plain-text password given to `password=` in this request ("" when
  # none was), for the validations; never stored.
  def password
    plain = @password
    plain.nil? ? "" : plain
  end

  # Hashes the password into password_digest. A blank password clears
  # the digest, which `validate_password` reports.
  def password=(plain)
    text = plain.to_s
    @password = text
    self.password_digest = text.empty? ? "" : Cybertrain::Password.hash(text)
  end

  # What the sign-up form sends back a second time; nil until set, so a
  # form without the field is not asked to match.
  def password_confirmation
    @password_confirmation
  end

  def password_confirmation=(plain)
    @password_confirmation = plain.to_s
  end

  # Whether `plain` is this user's password. A digest hashed with fewer
  # iterations than Cybertrain::Password.iterations (or one Rails wrote)
  # is rehashed on the way, so raising the cost in config/app.rb
  # upgrades everyone as they sign in (and, the digest being new, signs
  # their other browsers out once). verify_serialized runs one
  # verification at a time, so a burst of sign-ins does not hold every
  # worker.
  #
  # The new hash is written to password_digest alone, and only while
  # the row still holds the digest just verified: a password reset
  # saved during the verification (a third of a second for a bcrypt
  # digest) is not overwritten by a hash of the old password, and
  # nothing else of the row loaded before it is written back. When the
  # row has changed, the password is checked against the digest it
  # holds now, and nothing is written.
  def authenticate(plain)
    digest = password_digest
    return false unless Cybertrain::Password.verify_serialized(plain.to_s, digest)
    return true unless Cybertrain::Password.needs_rehash?(digest)

    fresh = Cybertrain::Password.hash(plain.to_s)
    if User.where(id: id, password_digest: digest).update_all(password_digest: fresh) == 1
      self.password_digest = fresh
      return true
    end
    current = User.find_by(id: id)
    return false if current.nil?

    self.password_digest = current.password_digest
    Cybertrain::Password.verify_serialized(plain.to_s, password_digest)
  end

  # save, only while the row still holds `verified` as its
  # password_digest: the digest authenticate just checked the current
  # password against (AccountsController#update). save writes every
  # column, so a password reset saved since this record was loaded
  # would otherwise be overwritten with the old digest, and the old
  # password would work again. The check and the save are one write
  # transaction (the check is an UPDATE, which takes the write lock on
  # SQLite and the row's lock on MySQL), so a reset waits for it or
  # comes first. False when invalid (see errors) or when the row has
  # changed (errors then empty: nothing was saved).
  def save_unless_password_changed(verified)
    saved = false
    User.transaction do |c|
      held = User.where(id: id, password_digest: verified).update_all(password_digest: verified) == 1
      saved = save if held
    end
    saved
  end

  # Whether wrong passwords have locked the account for now
  # (count_failed_attempt!): authenticate_by refuses it until then,
  # unless lockout is off (auth_lockout_attempts 0), which also stops
  # enforcing a lock made before.
  def locked? = !locked_until.nil? && locked_until > Time.current

  # A wrong password: one more failed attempt, counted by the database
  # in one UPDATE that reads the row as it is (so sign-ins at the same
  # time all count). The attempt that reaches
  # Cybertrain.config.auth_lockout_attempts (10; 0 never locks) locks
  # the account for auth_lockout_period seconds (an hour) and starts
  # the count again, in the same statement.
  def count_failed_attempt!
    limit = Cybertrain.config.auth_lockout_attempts
    return nil if limit <= 0

    count = "failed_attempts = CASE WHEN failed_attempts + 1 >= ? THEN 0 ELSE failed_attempts + 1 END"
    lock = "locked_until = CASE WHEN failed_attempts + 1 >= ? THEN ? ELSE locked_until END"
    ends = Time.current + Cybertrain.config.auth_lockout_period
    User.where(id: id).update_all_sql(count + ", " + lock, [limit, limit, ends])
    nil
  end

  # No failed attempts and no lock: a successful sign-in calls it, and
  # so do `./chat user EMAIL PASSWORD` and a password reset
  # (PasswordsController#update). Writes only when there is something
  # to clear.
  def clear_failed_attempts!
    return nil if failed_attempts == 0 && locked_until.nil?

    update_columns(failed_attempts: 0, locked_until: nil)
    nil
  end

  # The token of a password reset link (PasswordsController): signed,
  # valid for 15 minutes from now, and bound to password_reset_binding,
  # so it stops working once the password or the address changes
  # (Cybertrain::Token).
  def password_reset_token(now = Time.current.to_i)
    Cybertrain::Token.issue("password_reset", id, 15 * 60, password_reset_binding, now)
  end

  # What a password reset token is bound to: the password and the address,
  # so a new password or a new address ends every link sent before (the
  # old address's mailbox keeps no way into the account).
  def password_reset_binding
    digest = password_digest.to_s
    address = email_address.to_s
    "#{digest}:#{address}"
  end

  # Public so the before_validation block above (which receives the
  # record, not an implicit self) can call them. Their messages come
  # from the dictionary of the current locale, as a validator's do.

  # An address saved before this check existed is left as it is, so
  # that account can still be reset and signed in to; a new or changed
  # one must be a single address (User.email_address_format?).
  def validate_email_address_format
    address = email_address.to_s
    return nil if address.empty? || User.email_address_format?(address)
    return nil if persisted? && User.where(id: id, email_address: address).exists?

    errors.add(:email_address, I18n.error_message("user", :email_address, :invalid))
    nil
  end

  def validate_email_address_taken
    address = email_address
    return nil if address.nil? || address.empty?

    taken = User.where(email_address: address).where_sql("id != ?", [id]).exists?
    errors.add(:email_address, I18n.error_message("user", :email_address, :taken)) if taken
    nil
  end

  def validate_password
    given = password
    if password_digest.to_s.empty?
      errors.add(:password, I18n.error_message("user", :password, :blank))
    elsif !given.empty? && given.size < MIN_PASSWORD_LENGTH
      errors.add(:password, I18n.error_message("user", :password, :too_short, { count: MIN_PASSWORD_LENGTH }))
    end
    confirmation = @password_confirmation
    if !confirmation.nil? && confirmation != given
      attribute = I18n.human_attribute_name("user", :password)
      errors.add(:password_confirmation, I18n.error_message("user", :password_confirmation, :confirmation, { attribute: attribute }))
    end
    nil
  end

  # A user made without a name (`./chat user EMAIL`, a sign-up that left
  # it empty) is called by the part of the address before the @ until
  # they change it on the account page.
  def default_name
    self.name = name.to_s.strip
    self.name = email_address.to_s.split("@")[0].to_s if name.empty?
    nil
  end

  # One or two letters for the avatar: the first letters of the first
  # two words of the name.
  def initials
    words = name.to_s.strip.split(" ")
    return "?" if words.empty?

    out = +""
    words.take(2).each { |w| out << w[0].to_s.upcase }
    out
  end

  # A hue (0-359) from the id, so each avatar keeps its colour.
  def avatar_hue = (id * 47) % 360

  # Bots too, as the original's: a bot in a room can be mentioned there
  # (Message#webhook_recipients).
  def join_open_rooms
    Room.where(kind: "open").to_a.each { |room| room.add_member(self) }
    nil
  end

  # A new bot, as the original's User::Bot.create_bot!: the bot role, a
  # random address and password it never signs in with, a token of 12
  # letters and digits (generate_bot_token) and, when webhook_url is
  # not blank, its Webhook. Its requests carry bot_key. Unsaved, with
  # the errors, when the name or the URL is invalid.
  def self.create_bot(name, webhook_url = "")
    bot = User.new(name: name.to_s.strip, role: :bot,
                   email_address: "bot-#{Cybertrain::Crypto.random_token(8)}@bots.invalid")
    bot.password = Cybertrain::Crypto.random_token(24)
    bot.bot_token = User.generate_bot_token
    url = webhook_url.to_s.strip
    if !url.empty? && !Webhook.url?(url)
      bot.errors.add(:webhook_url, I18n.error_message("user", :webhook_url, :invalid))
      return bot
    end
    User.transaction do |c|
      Webhook.create(user_id: bot.id, url: url) if bot.save && !url.empty?
    end
    bot
  end

  # A new name and webhook URL for a bot, as the original's update_bot!:
  # a blank URL removes the webhook. False, with the errors, when either
  # is invalid; nothing is saved then.
  def update_bot(name, webhook_url)
    self.name = name.to_s.strip
    url = webhook_url.to_s.strip
    if !url.empty? && !Webhook.url?(url)
      errors.add(:webhook_url, I18n.error_message("user", :webhook_url, :invalid))
      return false
    end
    saved = false
    User.transaction do |c|
      saved = save
      if saved
        hook = webhook
        if url.empty?
          Webhook.where(user_id: id).delete_all
        elsif hook.nil?
          Webhook.create(user_id: id, url: url)
        else
          hook.update(url: url)
        end
      end
    end
    saved
  end

  # The bot's webhook URL, "" when it has none.
  def webhook_url
    hook = webhook
    hook.nil? ? "" : hook.url.to_s
  end

  # Queues the message for the bot's webhook (BotWebhookJob), when the
  # bot has one, as the original's.
  def deliver_webhook_later(message)
    return nil if webhook.nil?

    BotWebhookJob.perform_later("bot_id" => id, "message_id" => message.id)
    nil
  end

  # Sends the message to the bot's webhook now (BotWebhookJob).
  def deliver_webhook(message)
    hook = webhook
    hook.deliver(message) unless hook.nil?
    nil
  end

  # 12 random letters and digits, as the original's.
  def self.generate_bot_token = SecureRandom.alphanumeric(12)

  # What a bot puts in the bot API's path: "<id>-<token>".
  def bot_key = "#{id}-#{bot_token}"

  # A new token, so the old key stops working (the original's
  # reset_bot_key).
  def reset_bot_key
    update_columns(bot_token: User.generate_bot_token)
    nil
  end

  # The bot a key ("<id>-<token>") belongs to, or nil, as the original's
  # User.authenticate_bot.
  def self.authenticate_bot(bot_key)
    key = bot_key.to_s.strip
    dash = key.index("-")
    return nil if dash.nil? || dash == 0

    id_text = key[0, dash].to_s
    return nil unless id_text.bytes.all? { |b| b >= 48 && b <= 57 }

    token = key[dash + 1, key.size - dash - 1].to_s
    return nil if token.empty?

    bot = User.bot.find_by(id: id_text.to_i)
    return nil if bot.nil? || !Cybertrain::Crypto.secure_compare(bot.bot_token.to_s, token)

    bot
  end
end
