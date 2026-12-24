# A desktop build (`cybertrain build --desktop`, docs/design.md D234): the
# application as a program its user starts, on their own computer, with
# nothing to set up. In any other binary nothing here does anything.
#
# Loaded by the core after the configuration and before config/app.rb.
# Desktop.bring_up_to_date, the database's part, is the adapter's
# (cybertrain/db/sqlite/desktop.rb).
require "socket"
require "cybertrain/static_parts"
require "cybertrain/config"
require "cybertrain/config/files"

module Cybertrain
  # What a desktop build does for its user. While the program loads, before
  # config/app.rb is read, it moves to the user's data directory, so that every
  # relative path of the configuration (the database, the uploads) is in
  # there, and gives the settings a server's operator would have set. Started
  # without a command it then backs up and migrates the database, serves on
  # 127.0.0.1 and opens the browser; started again while it runs, it opens
  # the browser only.
  #
  #   ./NAME [--data-dir DIR] [--no-browser]        start, or show the running one
  #   ./NAME [--data-dir DIR] --stop                stop the running one
  #   ./NAME [--data-dir DIR] COMMAND               any other command, on that data
  #
  # @api public
  module Desktop
    # In the data directory, beside the application's own storage/ and tmp/.
    SECRET_FILE = "secret_key"
    ENCRYPTION_FILE = "encryption_key"
    LOCK_FILE = "server.lock"
    ADDRESS_FILE = "server.address"
    PORT_FILE = "server.port"
    LOG_FILE = "log/server.log"
    BACKUP_DIRECTORY = "backups"
    # Names the copy that an update made, until that update has succeeded.
    UNFINISHED_FILE = "backups/unfinished"

    # How many of the copies made before a migration are kept.
    BACKUPS_KEPT = 5

    # A log larger than this is set aside (as .1) when the program starts.
    LOG_LIMIT = 5_000_000

    # How long a second start waits for the first one to be listening.
    WAIT_SECONDS = 60

    # Set to "1" by the .app's Info.plist (CLI::DesktopBundle): the program
    # has no terminal, so its output goes to LOG_FILE and a failure to a
    # dialog. "server" in the process that then serves (see detach).
    BUNDLE_ENV = "CYBERTRAIN_DESKTOP_APP"

    # The program that opens the address, "none" for none.
    BROWSER_ENV = "CYBERTRAIN_BROWSER"

    # The words that need no data directory.
    WITHOUT_DATA = ["licenses", "help", "--help", "-h", "-T"].freeze

    # Runs where the browser is started. It waits for the address on its
    # standard input, and is started before the server listens: a program
    # that inherited the listening socket would hold the port after the
    # server is gone.
    OPENER = <<'SH'
IFS= read -r url || exit 0
[ -n "$url" ] || exit 0
for browser in "$CYBERTRAIN_BROWSER" xdg-open wslview open; do
  [ -n "$browser" ] || continue
  if command -v "$browser" > /dev/null 2>&1; then
    "$browser" "$url" > /dev/null 2>&1 < /dev/null &
    exit 0
  fi
done
SH

    # The .app's program starts itself again, in a process group of its own
    # (set -m), and ends: see detach.
    DETACH = 'set -m; "$0" < /dev/null > /dev/null 2>&1 &'

    DIALOG = 'on run argv
display alert (item 1 of argv) message (item 2 of argv) as critical
end run'

    # The dialog of a Linux desktop: the first of these that is there.
    LINUX_DIALOG = <<'SH'
if command -v zenity > /dev/null 2>&1; then exec zenity --error --no-markup --title="$1" --text="$2"; fi
if command -v kdialog > /dev/null 2>&1; then exec kdialog --title "$1" --error "$2"; fi
if command -v xmessage > /dev/null 2>&1; then exec xmessage -center "$1: $2"; fi
SH

    @options = Array.new(0) { "" }
    @lock = nil
    @opener = nil
    @first_page = nil
    @program = ""
    @build = ""

    # Whether this program is a desktop build.
    # @return [Boolean]
    # @api public
    def self.active?
      app_name != ""
    end

    # The application's name in a desktop build, "" in any other binary.
    def self.app_name
      StaticParts::DESKTOP
    end

    # The page the browser opens on, "/" without a block. The block is called
    # with the database migrated and connected, each time the browser is about
    # to be opened: also by a second start, in its own process, while the
    # server runs. A query that only the server's process knows (a one-time
    # token) is then the one the server's own call gave for that path.
    # @example bin/<name>.rb, before `exit(Cybertrain::Main.run(...))`
    #   Cybertrain::Desktop.first_page { User.all.exists? ? "/" : "/setup?token=#{SetupController.setup_token}" }
    # @yieldreturn [String] a path, with its query
    # @return [nil]
    # @api public
    def self.first_page(&block)
      @first_page = block
      nil
    end

    # Stops the server of a desktop build as TERM does, after the requests in
    # progress: what a "Quit" button of the application calls, since the
    # program has no window of its own. Nothing in any other binary.
    # @return [nil]
    # @api public
    def self.quit
      Process.kill("TERM", Process.pid) if active?
      nil
    end

    # ---- while the program loads -----------------------------------------

    # Takes this module's options off argv (they come first), goes to the data
    # directory and sets what the environment does not.
    def self.prepare(argv)
      # Before the directory changes: $0 may be relative to this one.
      @program = $0.to_s.include?("/") ? File.expand_path($0) : ""
      @build = build_of(macos? ? @program : "/proc/self/exe")
      return detach if ENV[BUNDLE_ENV].to_s == "1" && argv.empty? && @program != ""

      given = take_options(argv)
      return nil if !argv.empty? && WITHOUT_DATA.include?(argv[0])

      dir = data_directory(app_name, macos?, given, ENV["HOME"].to_s, ENV["XDG_DATA_HOME"].to_s)
      return refuse("no directory for the data: HOME is not set; name one with --data-dir") if dir == ""

      problem = enter(dir)
      return refuse(problem) unless problem == ""

      redirect_output if bundled?
      set_defaults
      nil
    rescue StandardError => e
      refuse("#{app_name} cannot start: #{e.message}")
    end

    # What tells the program's file from another build's: "" when it cannot
    # be read.
    def self.build_of(path)
      return "" if path == ""

      file = File.stat(path)
      "#{file.size}-#{file.mtime.to_i}"
    rescue SystemCallError
      ""
    end

    # macOS starts an .app once: opening one whose process lives sends that
    # process an event, which a program without a window does not read. So the
    # process that macOS knows ends at once, and each opening is a start.
    def self.detach
      ENV[BUNDLE_ENV] = "server"
      Process.wait(Process.spawn("/bin/sh", "-c", DETACH, @program))
      exit(0)
    end

    # Reads the leading options, removes them from argv and answers the
    # directory --data-dir names, "" without one. An option that is not known
    # stays, for Main to refuse.
    def self.take_options(argv)
      dir = ""
      while !argv.empty?
        word = argv[0].to_s
        if word == "--data-dir"
          dir = argv.size > 1 ? argv[1].to_s : ""
          argv.delete_at(0)
        elsif word.start_with?("--data-dir=")
          dir = word[11, word.size - 11].to_s
        elsif word == "--no-browser" || word == "--stop"
          @options << word
        else
          return dir
        end
        refuse("--data-dir needs a directory") if word.start_with?("--data-dir") && dir == ""
        argv.delete_at(0) unless argv.empty?
      end
      dir
    end

    def self.option?(word)
      @options.include?(word)
    end

    # Where the system keeps an application's data for one user: "" when that
    # cannot be told. XDG_DATA_HOME counts only as an absolute path (the XDG
    # Base Directory Specification).
    def self.data_directory(name, macos, given, home, xdg)
      return File.expand_path(given) unless given == ""
      return "#{home}/Library/Application Support/#{name}" if macos && home != ""
      return "#{xdg}/#{name}" if !macos && xdg.start_with?("/")

      home == "" ? "" : "#{home}/.local/share/#{name}"
    end

    # Makes dir, for its owner alone, and moves there; "" or what went wrong.
    def self.enter(dir)
      ConfigFiles.make_directory(dir, 0o700)
      Dir.chdir(dir)
      ""
    rescue SystemCallError => e
      "cannot use #{dir} for the data: #{e.message}"
    end

    # The settings of a server that its operator would give in the
    # environment; a variable that is set wins. The keys are made once and
    # kept, under a lock: two first starts at once must not make two.
    def self.set_defaults
      keys = File.open("keys.lock", File::RDWR | File::CREAT, 0o600)
      keys.flock(File::LOCK_EX)
      default_env("CYBERTRAIN_SECRET_KEY_BASE") { key(SECRET_FILE) }
      default_env("CYBERTRAIN_ENCRYPTION_KEY") { key(ENCRYPTION_FILE) }
      # Only this machine connects, but a page of another site could too, by
      # a name of its own that resolves to 127.0.0.1: only these names are
      # answered.
      default_env("CYBERTRAIN_HOSTS") { "localhost,127.0.0.1" }
      keys.close
      nil
    end

    # A file that holds something else than a key is not replaced: what the
    # encryption key encrypted would be lost with it.
    def self.key(file)
      text = File.file?(file) ? File.read(file).strip : ""
      unless text == "" || text.size == Config::SECRET_LENGTH
        raise "#{File.expand_path(file)} does not hold the key that was written there"
      end

      ConfigFiles.load_or_create_secret(file, Config::SECRET_LENGTH)
    end

    def self.default_env(name)
      ENV[name] = yield.to_s if ENV[name].to_s == ""
      nil
    end

    # ---- starting --------------------------------------------------------

    # What `./NAME` does before the server starts: -1 to go on and serve, else
    # the exit status (the program runs already, or it cannot start).
    def self.start(config)
      return stop_running if option?("--stop")
      address = take_lock ? "" : running_address
      if address != "" && other_build?(address, @build)
        puts "another version of #{app_name} is running: stopping it"
        return refuse("another version of #{app_name} is running, and does not stop") unless end_running(address)
      elsif address != ""
        return show_running(address)
      end
      return refuse("#{app_name} is starting, but does not answer yet") if @lock.nil?

      File.delete(ADDRESS_FILE) if File.exist?(ADDRESS_FILE)
      problem = bring_up_to_date(config)
      return refuse(problem) unless problem == ""

      # Whatever config/app.rb says for the server: this one speaks plain
      # HTTP to this machine, where a Secure cookie never comes back.
      config.force_ssl = false
      config.session_secure = false
      config.host = "127.0.0.1"
      config.port = choose_port(ENV["PORT"].to_s, remembered_port)
      # A browser sends a cookie to every port of 127.0.0.1: under one name,
      # two such applications would sign each other's users out.
      if config.session_cookie_name == Config::SESSION_COOKIE_NAME
        config.session_cookie_name = cookie_name(app_name)
      end
      @opener = start_opener
      -1
    rescue StandardError => e
      refuse("#{app_name} cannot start: #{e.message}")
    end

    # Whether what runs, by the address it wrote, was started from another
    # file than this process: a new version that its user put in the place of
    # the old one must not only show the old one.
    def self.other_build?(written, own)
      theirs = written.split("\n")[3].to_s
      theirs != "" && own != "" && theirs != own
    end

    # Holds the lock for as long as the process lives; false when another
    # process of this application has it.
    def self.take_lock
      file = File.open(LOCK_FILE, File::RDWR | File::CREAT, 0o600)
      taken = file.flock(File::LOCK_EX | File::LOCK_NB)
      if taken == 0
        @lock = file
        return true
      end
      file.close
      false
    end

    # What the running program wrote, once it listens; "" when it did not
    # within the time, or when it ended meanwhile: the lock is this process's
    # then. An address where nobody answers is one that a crash left, or of a
    # program that is ending.
    def self.running_address
      waited = 0
      while waited < WAIT_SECONDS * 5
        text = File.file?(ADDRESS_FILE) ? File.read(ADDRESS_FILE) : ""
        return text if text.end_with?("\n") && answers?(text.split("\n")[0].to_s)
        return "" if take_lock

        sleep 0.2
        waited += 1
      end
      ""
    end

    def self.answers?(url)
      TCPSocket.new("127.0.0.1", url.split(":")[2].to_i).close
      true
    rescue SystemCallError
      false
    end

    # A second start: the browser, on the program that runs.
    # @param written [String] what running_address answered
    def self.show_running(written)
      address = written.split("\n")
      puts "#{app_name} is running at #{address[0]}"
      @opener = start_opener
      begin
        DB.connect(DB::Adapter.connect_target(Cybertrain.config), size: 1)
        page = same_page(address.size > 2 ? address[2] : "/", page_to_open)
      ensure
        DB.disconnect
      end
      open_browser("#{address[0]}#{page}")
      0
    end

    # What first_page's block says now, "/" without one or when it raises.
    def self.page_to_open
      block = @first_page
      block.nil? ? "/" : block.call.to_s
    rescue StandardError => e
      puts "Cybertrain::Desktop.first_page failed: #{e.message}"
      "/"
    end

    # The page a second start opens: its own answer, but the server's when
    # both are the same path (see first_page).
    def self.same_page(servers, own)
      servers.split("?")[0].to_s == own.split("?")[0].to_s ? servers : own
    end

    # `--stop`: TERM to the running program, then until its lock is free.
    def self.stop_running
      address = take_lock ? "" : running_address
      unless @lock.nil?
        puts "#{app_name} is not running"
        return 0
      end
      return refuse("#{app_name} is starting, but does not answer yet") if address == ""
      return refuse("#{app_name} does not stop") unless end_running(address)

      puts "#{app_name} stopped"
      0
    end

    # TERM to the program that wrote this, then until the lock is this
    # process's; false when it was not within the time.
    def self.end_running(written)
      pid = written.split("\n")[1].to_i
      begin
        Process.kill("TERM", pid) if pid > 0
      rescue SystemCallError
        # It has ended.
        pid = 0
      end
      waited = 0
      while waited < WAIT_SECONDS * 5
        return true if take_lock

        sleep 0.2
        waited += 1
      end
      false
    end

    # The newest applied version when it is later than every one the program
    # knows, else "".
    def self.newer_version(applied, known)
      last = applied.empty? ? "" : applied[applied.size - 1].to_s
      latest = known.empty? ? "" : known[known.size - 1].to_s
      return "" if last == "" || last.to_i <= latest.to_i

      last
    end

    # _NAME_session, with "_" for what a cookie's name may not hold.
    def self.cookie_name(name)
      safe = +""
      name.each_char { |ch| safe << (ch.match?(/[A-Za-z0-9_-]/) ? ch : "_") }
      "_#{safe}_session"
    end

    # PORT when it is set, else the port of the last time (the address in a
    # bookmark, and what the browser keeps for it, stay good), else a free one.
    def self.choose_port(given, last)
      return given.to_i if given.to_i > 0
      return last if last > 0 && bindable_port(last) == last

      bindable_port(0)
    end

    # port when it can be listened on (0: any free one), 0 when it cannot.
    def self.bindable_port(port)
      server = TCPServer.new("127.0.0.1", port)
      bound = server.addr[1].to_i
      server.close
      bound
    rescue SystemCallError
      0
    end

    def self.remembered_port
      File.file?(PORT_FILE) ? File.read(PORT_FILE).to_i : 0
    end

    # Called by the server role once it listens (Roles::ServerRunner).
    def self.listening(port)
      return nil if @lock.nil?

      url = "http://127.0.0.1:#{port}"
      File.write(PORT_FILE, "#{port}\n") if ENV["PORT"].to_s == ""
      page = page_to_open
      # Renamed into place: a reader finds all of it or nothing. The page can
      # hold a token.
      File.open("#{ADDRESS_FILE}.new", File::WRONLY | File::CREAT | File::TRUNC, 0o600) do |file|
        file.write("#{url}\n#{Process.pid}\n#{page}\n#{@build}\n")
      end
      File.rename("#{ADDRESS_FILE}.new", ADDRESS_FILE)
      open_browser("#{url}#{page}")
      nil
    end

    # And as soon as it does not listen any more.
    def self.stopped
      return nil if @lock.nil?

      File.delete(ADDRESS_FILE) if File.exist?(ADDRESS_FILE)
      nil
    end

    # ---- the desktop -----------------------------------------------------

    # nil without a browser to open, or without a shell.
    def self.start_opener
      return nil if option?("--no-browser") || ENV[BROWSER_ENV].to_s == "none"

      IO.popen(["/bin/sh", "-c", OPENER], "w")
    rescue SystemCallError
      nil
    end

    def self.open_browser(url)
      opener = @opener
      return nil if opener.nil?

      opener.puts url
      opener.close
      @opener = nil
      nil
    rescue SystemCallError
      nil
    end

    def self.macos?
      StaticParts::SYSTEM == "macos"
    end

    def self.bundled?
      ENV[BUNDLE_ENV].to_s != ""
    end

    # From here on what the program prints goes to LOG_FILE.
    def self.redirect_output
      ConfigFiles.make_directory(File.dirname(LOG_FILE), 0o700)
      File.rename(LOG_FILE, "#{LOG_FILE}.1") if File.file?(LOG_FILE) && File.size(LOG_FILE) > LOG_LIMIT
      log = File.open(LOG_FILE, File::WRONLY | File::CREAT | File::APPEND, 0o600)
      STDOUT.reopen(log)
      STDERR.reopen(log)
      nil
    end

    # What `./NAME help` adds in a desktop build.
    def self.usage_text(name)
      return "" unless active?

      "\nWithout a command it starts, or shows the one that runs, in the browser. Before a command:\n" \
        "  --data-dir DIR   the directory of the data\n" \
        "  --no-browser     open no browser\n" \
        "  --stop           stop the one that runs\n"
    end

    # Says why the program does not start, in a dialog too when there is no
    # terminal, and ends it.
    def self.refuse(message)
      puts "error: #{message}"
      STDOUT.flush
      show_failure(message)
      exit(1)
    end

    # The dialog. Also for a boot that fails later (Roles.fail_boot).
    def self.show_failure(message)
      return nil unless active?

      if macos?
        Process.wait(Process.spawn("/usr/bin/osascript", "-e", DIALOG, app_name, message)) if bundled?
      elsif !STDOUT.tty? && ENV["DISPLAY"].to_s + ENV["WAYLAND_DISPLAY"].to_s != ""
        Process.wait(Process.spawn("/bin/sh", "-c", LINUX_DIALOG, "sh", app_name, message))
      end
      nil
    rescue SystemCallError
      nil
    end
  end
end

Cybertrain::Desktop.prepare(ARGV) if Cybertrain::Desktop.active?
