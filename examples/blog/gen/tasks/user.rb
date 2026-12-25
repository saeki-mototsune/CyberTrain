# `./blog user EMAIL [PASSWORD]` (cybertrain generate authentication --invite-only):
# creates the user with this address, or sets the password of the one
# that has it (which signs that user's browsers out: their sessions'
# password key no longer matches; ends their agent tokens; and clears a
# lockout, User#locked?).
# Without PASSWORD it is read from
# standard input, one line, so that it stays out of `ps` and the shell
# history:
#
#   ./blog user ann@example.com          # type it, then Enter (it is echoed)
#   printf '%s' "$PASSWORD" | ./blog user ann@example.com
#
# `./blog user:admin EMAIL` makes that user an admin (User#admin?, which
# the Authentication concern's require_admin asks for: the jobs page),
# `./blog user:unadmin EMAIL` makes them an ordinary user again.
#
# Rake's tasks: `spin run gen` compiles them into the app's binary, which
# connects the database before running one (`./blog -T` lists them).
# A test runs one with Cybertrain::Tasks.invoke("user:admin", [EMAIL]). bin/blog.rb calls UserCommand.warn_if_no_user before serving.
# Written by the generator; it is yours to change.
module UserCommand
  USAGE = "usage: ./blog user EMAIL [PASSWORD] (without PASSWORD, it is read from standard input)"

  # `user EMAIL [PASSWORD]`. The exit status: 0 when the user was
  # created or updated, 1 for bad arguments, an empty password or a
  # record that does not validate.
  def self.set_password(email, given_password, extras)
    if email.nil? || email.start_with?("-") || !extras.empty?
      puts USAGE
      return 1
    end
    password = given_password.nil? ? UserCommand.read_password : given_password
    if password.empty?
      puts "error: the password is empty"
      return 1
    end

    address = User.normalize_email_address(email)
    found = User.find_by(email_address: address)
    created = found.nil?
    user = found.nil? ? User.new(email_address: address) : found
    user.password = password
    unless user.save
      user.errors.full_messages.each { |message| puts "error: #{message}" }
      return 1
    end
    user.clear_failed_attempts!
    puts created ? "created #{address}" : "updated #{address}"
    0
  end

  # `user:admin EMAIL` (granted) or `user:unadmin EMAIL`: prints what
  # admin_change did and answers the exit status (1 for bad
  # arguments or an unknown address).
  def self.grant_admin(email, extras, granted)
    if email.nil? || !extras.empty?
      puts "usage: ./blog user:#{granted ? "admin" : "unadmin"} EMAIL"
      return 1
    end
    line = UserCommand.admin_change(email, granted)
    puts line
    line.start_with?("error: ") ? 1 : 0
  end

  # Sets the admin flag of the user with this address, who must exist,
  # and answers the line to print: "admin ann@example.com",
  # "unadmin ann@example.com" or "error: ...".
  def self.admin_change(email, granted)
    address = User.normalize_email_address(email)
    found = User.find_by(email_address: address)
    return "error: no user #{address}" if found.nil?

    found.admin = granted
    return "error: #{found.errors.full_messages.join(", ")}" unless found.save

    granted ? "admin #{address}" : "unadmin #{address}"
  end

  # One line of standard input, with a prompt when it is a terminal.
  def self.read_password
    if STDIN.tty?
      STDOUT.print("Password: ")
      STDOUT.flush
    end
    line = STDIN.gets
    UserCommand.password_from(line.nil? ? "" : line)
  end

  # The text without one trailing newline ("\n" or "\r\n"), which a
  # terminal or `echo` adds. Anything else, spaces too, is the password.
  def self.password_from(text)
    s = text.to_s
    s = s[0, s.size - 1].to_s if s.end_with?("\n")
    s = s[0, s.size - 1].to_s if s.end_with?("\r")
    s
  end

  # Called by bin/blog.rb before the server boots: a WARN line while no
  # user exists, which is while /setup is open, with the page's
  # one-time token (SetupController.setup_token, this process's own).
  # Says nothing when the users table is not there yet (`./blog
  # migrate` comes first).
  def self.warn_if_no_user
    Cybertrain.logger.warn("no user exists yet: run ./blog user EMAIL, or open /setup?token=#{SetupController.setup_token} from this machine") if UserCommand.no_user?
    nil
  end

  # Connects for the question only: Application#boot connects the
  # server's own pool afterwards.
  def self.no_user?
    begin
      Cybertrain::DB.connect(Cybertrain.config.database_path, size: 1)
      !User.all.exists?
    rescue Cybertrain::DB::Error
      false
    ensure
      Cybertrain::DB.disconnect
    end
  end
end


Cybertrain::Tasks.define("user", "Create the user with EMAIL, or set its password (read from standard input without PASSWORD)", ["email", "password"], []) do |_task, args|
  status = UserCommand.set_password(args[:email], args[:password], args.extras)
  exit(status) unless status.zero?
end



  Cybertrain::Tasks.define("user:admin", "Make the user with EMAIL an admin", ["email"], []) do |_task, args|
    status = UserCommand.grant_admin(args[:email], args.extras, true)
    exit(status) unless status.zero?
  end


  Cybertrain::Tasks.define("user:unadmin", "Make the user with EMAIL an ordinary user again", ["email"], []) do |_task, args|
    status = UserCommand.grant_admin(args[:email], args.extras, false)
    exit(status) unless status.zero?
  end

# Generated by `spin run gen` from lib/tasks/user.rake. Do not edit.
