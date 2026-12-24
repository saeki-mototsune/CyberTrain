# The Spinel toolchain the CLI runs `spin` with. `cybertrain new`, `db`,
# `server`, `build`, `test`, `update` and `spin` call Toolchain.ensure!
# before their first spin command: it uses a `spinel`/`spin` of the
# pinned release already on PATH, or the copy it keeps under ~/.cybertrain, or builds that copy from
# the release tag of Cybertrain::SPINEL_REPOSITORY (git clone, make deps,
# make, make install), the same steps
# CI runs. `cybertrain setup` does it explicitly; `cybertrain doctor`
# reports.
#
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel
# (bin/cybertrain.rb), so it shells out with `system` and backticks and
# reads files instead of using Open3, RbConfig or Etc.
require "cybertrain/version"
require "cybertrain/shell"

module Cybertrain
  module CLI
    module Toolchain
      SPINEL_GIT = "#{Cybertrain::SPINEL_REPOSITORY}.git"
      LOCK_WAIT_SECONDS = 3600

      # ---- locations -----------------------------------------------------

      # CYBERTRAIN_HOME, or ~/.cybertrain, as an absolute path (a leading
      # `~` and relative paths are expanded). "" when neither CYBERTRAIN_HOME
      # nor HOME is set.
      def self.home
        dir = ENV["CYBERTRAIN_HOME"].to_s
        base = ENV["HOME"].to_s
        dir = File.join(base, ".cybertrain") if dir == "" && base != ""
        return "" if dir == ""
        return "" if dir.start_with?("~") && base == ""

        File.expand_path(dir)
      end

      def self.tag
        Cybertrain::SPINEL_TAG
      end

      # `make install PREFIX=` target of the managed copy.
      def self.prefix
        File.join(home, "spinel", tag)
      end

      def self.bin_dir
        File.join(prefix, "bin")
      end

      # ~/.cybertrain/bin: `spinel` and `spin` symlinks to the managed release
      # in use, so one PATH entry keeps working across a SPINEL_TAG bump.
      def self.stable_bin_dir
        File.join(home, "bin")
      end

      # Written when an install finished and checked out; a half-updated
      # prefix (an interrupted `setup --force`) has none and is rebuilt.
      def self.stamp
        File.join(prefix, ".cybertrain-complete")
      end

      # The interpolated name is made before `home` is called, here and in the
      # two below: in one argument list, `home`'s result is held only by a C
      # temporary while a later argument allocates, and a collection there
      # frees it (spikes/NOTES.md rule 65).
      def self.src_dir
        name = "spinel-#{tag}"
        File.join(home, "src", name)
      end

      def self.log_path
        name = "spinel-#{tag}-build.log"
        File.join(home, "log", name)
      end

      def self.lock_dir
        name = "#{tag}.lock"
        File.join(home, "spinel", name)
      end

      # ---- discovery -----------------------------------------------------

      # The release `spinel --version` names, in either of its two shapes:
      # "spinel 2026.10.26.7019 (80b2f9889) [cc ...]" (the release first, then
      # the revision, from Spinel 2026.10 on) or "spinel 112bae85c1a2
      # (2026.09.12) [cc ...]" (the revision first, then the release in
      # parentheses, 2026.09 and before). "" when there is none.
      def self.release_of(version_line)
        head = version_line.split(" [")[0].to_s
        words = head.split(" ")
        return words[1].to_s if words.size >= 2 && words[0] == "spinel" && release_name?(words[1].to_s)

        open = head.index("(")
        close = head.index(")")
        return "" if open.nil? || close.nil? || close <= open

        head[open + 1, close - open - 1].to_s
      end

      # A release name as Spinel's Makefile writes one: "unreleased", or a
      # date tag ("2026.09.12", "2026.10.26.7019"), possibly with "+N" for N
      # commits past it. A revision ("112bae85c1a2") has no dots.
      def self.release_name?(word)
        return true if word == "unreleased"

        !word.match(/\A[0-9]{4}\.[0-9]{2}\.[0-9]{2}(\.[0-9]+)?(\+[0-9]+)?\z/).nil?
      end

      # The release the spinel binary at `path` reports; "" when it cannot run.
      def self.release_at(path)
        release_of(sh_read("#{Shell.quote(path)} --version"))
      end

      # dir holds an executable spinel and spin, and that spinel is the pinned
      # release.
      def self.usable?(dir)
        spinel = File.join(dir, "spinel")
        spin = File.join(dir, "spin")
        return false unless File.file?(spinel) && File.executable?(spinel)
        return false unless File.file?(spin) && File.executable?(spin)

        release_at(spinel) == tag
      end

      # The managed copy is complete and of the pinned release.
      def self.managed_ok?
        home != "" && usable?(bin_dir) && File.exist?(stamp)
      end

      # The spinel PATH resolves to, as an absolute path; "" when none.
      def self.spinel_on_path
        found = sh_read("command -v spinel")
        found == "" ? "" : File.expand_path(found)
      end

      # A spinel of the pinned release, with the spin from the same
      # directory, is already on PATH.
      def self.on_path?
        spinel = spinel_on_path
        return false if spinel == ""

        spin = sh_read("command -v spin")
        return false if spin == ""
        return false unless File.dirname(File.expand_path(spin)) == File.dirname(spinel)

        release_at(spinel) == tag
      end

      # The bin directory CYBERTRAIN_SPINEL_HOME names, absolute: the
      # prefix's bin/, or the directory itself when it holds spinel directly.
      # "" when the variable is unset.
      def self.explicit_bin_dir
        given = ENV["CYBERTRAIN_SPINEL_HOME"].to_s
        return "" if given == ""

        given = File.expand_path(given)
        return given if File.file?(File.join(given, "spinel"))

        File.join(given, "bin")
      end

      def self.explicit_error(explicit)
        "error: CYBERTRAIN_SPINEL_HOME=#{ENV["CYBERTRAIN_SPINEL_HOME"]} has no spinel #{tag} and spin in #{explicit}"
      end

      # ---- ensuring ------------------------------------------------------

      # Puts a toolchain of the pinned release on this process's PATH (so
      # `spin` in a `system` call is that one), installing the managed copy
      # first when nothing else qualifies. Returns false, after explaining,
      # when it could not.
      def self.ensure!
        explicit = explicit_bin_dir
        unless explicit == ""
          return use(explicit) if usable?(explicit)

          puts explicit_error(explicit)
          return false
        end
        return true if on_path?
        return use(bin_dir) if managed_ok?
        return false unless install(false)

        use(bin_dir)
      end

      # `cybertrain setup [--force]`, given the words after `setup`: the
      # exit code.
      def self.setup(args)
        force = false
        with_fluxpinel = false
        args.each do |arg|
          if arg == "--force"
            force = true
          elsif arg == "--fluxpinel"
            with_fluxpinel = true
          else
            puts "usage: cybertrain setup [--force] [--fluxpinel]"
            return 1
          end
        end
        code = setup_spinel(force)
        return code unless code == 0 && with_fluxpinel
        return 1 unless ensure!

        found = ensure_fluxpinel!
        return 1 if found == ""

        puts "fluxpinel (cybertrain console): #{found}"
        0
      end

      # `cybertrain setup`'s Spinel part: the exit code.
      def self.setup_spinel(force)
        explicit = explicit_bin_dir
        unless explicit == ""
          puts "note: --force is ignored while CYBERTRAIN_SPINEL_HOME is set" if force
          if usable?(explicit) && path_problem(explicit) == ""
            puts "spinel #{tag} is in #{explicit} (CYBERTRAIN_SPINEL_HOME); nothing to install"
            return 0
          end
          puts(usable?(explicit) ? "error: #{path_problem(explicit)}" : explicit_error(explicit))
          puts "  unset it to let cybertrain install its own copy under #{prefix}"
          return 1
        end
        if !force && on_path?
          puts "spinel #{tag} is on PATH: #{spinel_on_path}"
          puts "nothing to install"
          return 0
        end
        if !force && managed_ok?
          linked = link_stable_bin
          puts "spinel #{tag} is installed in #{bin_dir}; nothing to install (--force rebuilds it)"
          print_path_hint(linked)
          return 0
        end
        install(force) ? 0 : 1
      end

      # Prepends dir to this process's PATH. False, after explaining, for a
      # directory PATH cannot hold.
      def self.use(dir)
        problem = path_problem(dir)
        unless problem == ""
          puts "error: #{problem}"
          return false
        end
        ENV["PATH"] = "#{dir}:#{ENV["PATH"]}"
        true
      end

      # Why dir cannot go on PATH (a ':' in its name splits it into two
      # entries), or "".
      def self.path_problem(dir)
        dir.include?(":") ? "#{dir} cannot go on PATH: its name contains ':'" : ""
      end

      # Points ~/.cybertrain/bin/{spinel,spin} at the managed release. False
      # when the directory or a link could not be written (the toolchain
      # itself still works: cybertrain puts bin_dir on PATH by itself).
      def self.link_stable_bin
        return false unless system("mkdir -p #{Shell.quote(stable_bin_dir)} 2>/dev/null")

        ok = true
        ["spinel", "spin"].each do |name|
          ok = false unless system("ln -sfn #{Shell.quote(File.join(bin_dir, name))} #{Shell.quote(File.join(stable_bin_dir, name))} 2>/dev/null")
        end
        ok
      end

      # `linked`: whether link_stable_bin succeeded; otherwise the hint names
      # the release directory itself.
      def self.print_path_hint(linked)
        if linked
          puts "cybertrain uses it by itself; `cybertrain spin ...` runs spin with it, or put it on PATH:"
          puts "  export PATH=\"#{stable_bin_dir}:$PATH\""
        else
          puts "cybertrain uses it by itself; `cybertrain spin ...` runs spin with it."
          puts "note: could not write the links in #{stable_bin_dir}; to run spin directly, put the release on PATH:"
          puts "  export PATH=\"#{bin_dir}:$PATH\""
        end
      end

      # The note for a spinel of another release on PATH, which is left
      # alone (the framework is tested against one release); "" when PATH
      # has none or has the pinned one.
      def self.other_release_note
        spinel = spinel_on_path
        return "" if spinel == ""

        release = release_at(spinel)
        return "" if release == tag

        shown = release == "" ? "an unknown release" : "release #{release}"
        "note: #{spinel} is #{shown}; cybertrain #{Cybertrain::VERSION} is pinned to Spinel #{tag} and keeps its own copy in #{prefix}"
      end

      def self.note_other_release
        note = other_release_note
        puts note unless note == ""
      end

      # ---- installing ----------------------------------------------------

      # Builds and installs the pinned release into prefix. Returns false
      # after printing why when a prerequisite is missing or a step fails.
      def self.install(force)
        unless home_problem == ""
          puts "error: cannot build Spinel #{tag}: missing #{home_problem}"
          return false
        end
        problems = missing_requirements
        unless problems.empty?
          puts "error: cannot build Spinel #{tag}: missing #{problems.join(", ")}"
          install_hints.each { |line| puts "  #{line}" }
          return false
        end
        note_other_release
        return false unless take_lock("Spinel #{tag}")

        begin
          return true if !force && managed_ok? # another process finished it while we waited

          puts "Installing Spinel #{tag} into #{prefix} (one-time; a few minutes)"
          puts "  log: #{log_path}"
          system("mkdir -p #{Shell.quote(File.dirname(log_path))} #{Shell.quote(File.dirname(src_dir))} 2>/dev/null")
          system("rm -rf #{Shell.quote(src_dir)}")
          unless prepare_files
            puts "error: cannot write under #{home} (#{log_path}); set CYBERTRAIN_HOME to a writable directory"
            return false
          end
          steps = [
            ["clone", "git clone -q --depth 1 --branch #{tag} #{SPINEL_GIT} #{Shell.quote(src_dir)}"],
            ["deps", "cd #{Shell.quote(src_dir)} && make deps"],
            ["build", "cd #{Shell.quote(src_dir)} && make -j#{jobs}"],
            ["install", "cd #{Shell.quote(src_dir)} && make install PREFIX=#{Shell.quote(prefix)}"]
          ]
          steps.each do |step|
            return false unless still_holding_lock
            puts "  #{step[0]}: #{step[1]}"
            next if system("(#{step[1]}) >> #{Shell.quote(log_path)} 2>&1")

            puts "error: Spinel #{step[0]} failed; the last lines of #{log_path}:"
            tail(log_path, 25).each { |line| puts "  | #{line}" }
            return false
          end
          unless ENV["CYBERTRAIN_KEEP_SRC"].to_s == "1"
            system("rm -rf #{Shell.quote(src_dir)}")
            system("rmdir #{Shell.quote(File.dirname(src_dir))} 2>/dev/null")
          end
          unless usable?(bin_dir)
            puts "error: the install finished but #{bin_dir} does not hold spinel #{tag} and spin (see #{log_path})"
            return false
          end
          return false unless still_holding_lock
          unless write_stamp
            puts "error: cannot write #{stamp}; set CYBERTRAIN_HOME to a writable directory"
            return false
          end
          linked = link_stable_bin
          puts ""
          puts "installed spinel #{tag} in #{bin_dir}"
          print_path_hint(linked)
          true
        ensure
          release_lock
        end
      end

      # ---- Fluxpinel (cybertrain console) -------------------------------

      # Fluxpinel, the Ruby interpreter on Spinel's runtime, runs
      # `cybertrain console` (docs/design.md D142). Spinel's `make install`
      # does not install it, so the managed copy has its own prefix beside
      # Spinel's: fluxpinel/'s `make install` puts `ruby` and `irb` links
      # beside it too, which must never shadow the CRuby on PATH.
      def self.fluxpinel_prefix
        File.join(prefix, "fluxpinel")
      end

      def self.managed_fluxpinel
        File.join(fluxpinel_prefix, "bin", "fluxpinel")
      end

      # The fluxpinel to run, "" when none: CYBERTRAIN_FLUXPINEL, else one
      # beside the spinel on PATH (a Spinel checkout after `make
      # fluxpinel`), else the managed copy. Call after ensure!, which puts
      # the pinned spinel on PATH.
      def self.fluxpinel
        given = ENV["CYBERTRAIN_FLUXPINEL"].to_s
        return File.expand_path(given) unless given == ""

        spinel = spinel_on_path
        unless spinel == ""
          beside = File.join(File.dirname(spinel), "fluxpinel")
          return beside if File.file?(beside) && File.executable?(beside)
        end
        managed = managed_fluxpinel
        return managed if File.file?(managed) && File.executable?(managed)

        ""
      end

      # The fluxpinel to run, installing the managed copy when there is
      # none. "" after explaining when it could not.
      def self.ensure_fluxpinel!
        found = fluxpinel
        unless found == ""
          return found if File.file?(found) && File.executable?(found)

          puts "error: CYBERTRAIN_FLUXPINEL=#{ENV["CYBERTRAIN_FLUXPINEL"]} is not an executable file"
          return ""
        end
        return "" unless install_fluxpinel

        managed_fluxpinel
      end

      # Builds the pinned release's Fluxpinel into fluxpinel_prefix: a fresh
      # clone of the tag (the Spinel install removes its source), Spinel's
      # build, which Fluxpinel links, then fluxpinel_steps. A step that fails
      # takes the prefix away again: `make install` copies the binary first,
      # and `fluxpinel` would take one without its libraries for installed.
      def self.install_fluxpinel
        unless home_problem == ""
          puts "error: cannot build Fluxpinel: missing #{home_problem}"
          return false
        end
        problems = missing_requirements
        problems << "the libffi headers and library" unless problems.include?("a C compiler (#{cc})") || ffi_ok?
        unless problems.empty?
          puts "error: cannot build Fluxpinel: missing #{problems.join(", ")}"
          install_hints.each { |line| puts "  #{line}" }
          return false
        end
        return false unless take_lock("Fluxpinel (Spinel #{tag})")

        begin
          managed = managed_fluxpinel
          return true if File.file?(managed) && File.executable?(managed) # built while we waited

          src = "#{src_dir}-fluxpinel"
          puts "Installing Fluxpinel (Spinel #{tag}) into #{fluxpinel_prefix} (one-time; a few minutes)"
          puts "  log: #{log_path}"
          system("mkdir -p #{Shell.quote(File.dirname(log_path))} #{Shell.quote(File.dirname(src))} 2>/dev/null")
          system("rm -rf #{Shell.quote(src)}")
          begin
            File.write(log_path, "")
          rescue StandardError
            puts "error: cannot write #{log_path}; set CYBERTRAIN_HOME to a writable directory"
            return false
          end
          steps = [
            ["clone", "git clone -q --depth 1 --branch #{tag} #{SPINEL_GIT} #{Shell.quote(src)}"],
            ["deps", "cd #{Shell.quote(src)} && make deps"],
            ["build", "cd #{Shell.quote(src)} && make -j#{jobs}"]
          ] + fluxpinel_steps(src)
          steps.each do |step|
            return false unless still_holding_lock

            puts "  #{step[0]}: #{step[1]}"
            next if system("(#{step[1]}) >> #{Shell.quote(log_path)} 2>&1")

            puts "error: Fluxpinel #{step[0]} failed; the last lines of #{log_path}:"
            tail(log_path, 25).each { |line| puts "  | #{line}" }
            system("rm -rf #{Shell.quote(fluxpinel_prefix)}")
            return false
          end
          system("rm -rf #{Shell.quote(src)}") unless ENV["CYBERTRAIN_KEEP_SRC"].to_s == "1"
          unless File.file?(managed) && File.executable?(managed)
            puts "error: the install finished but #{managed} is not there (see #{log_path})"
            return false
          end
          puts "installed fluxpinel in #{File.dirname(managed)}"
          true
        ensure
          release_lock
        end
      end

      # The steps, name and command, that build and install Fluxpinel in the
      # built Spinel checkout `src`. `make libs` fetches IRB's libraries from
      # rubygems.org, which `make install` copies and does not fetch. Its
      # tools read their sources as UTF-8, so both run under a UTF-8 locale.
      # @param src [String]
      # @return [Array<Array<String>>]
      def self.fluxpinel_steps(src)
        make = "cd #{Shell.quote(src)}/fluxpinel && LANG=C.UTF-8 LC_ALL=C.UTF-8 make"
        [
          ["libs", "#{make} libs"],
          ["install", "#{make} install PREFIX=#{Shell.quote(fluxpinel_prefix)}"]
        ]
      end

      # libffi's header and library, which Fluxpinel's FFI calls through.
      def self.ffi_ok?
        return true if compiles?("ffi.h", "ffi_prep_cif != 0 ? 0 : 1", "-lffi")

        flags = sh_read("pkg-config --cflags --libs libffi 2>/dev/null")
        flags != "" && compiles?("ffi.h", "ffi_prep_cif != 0 ? 0 : 1", flags)
      end

      # What stops the managed copy from living under `home`: no home at
      # all, or a path Spinel's Makefile or PATH cannot take. "" when fine.
      def self.home_problem
        return "a directory to keep Spinel in (set CYBERTRAIN_HOME or HOME)" if home == ""
        return "" if prefix.match(/[\s'"`$\\;&|<>()*?:]/).nil?

        "a CYBERTRAIN_HOME without spaces, quotes, $ or : in its path (now #{home})"
      end

      # Drops the old stamp and empties the log; false when either cannot
      # be written (a read-only log/ or prefix left by another user) or the
      # source directory's parent is missing.
      def self.prepare_files
        begin
          File.delete(stamp) if File.exist?(stamp)
          File.write(log_path, "")
        rescue StandardError
          return false
        end
        File.directory?(File.dirname(src_dir))
      end

      def self.write_stamp
        begin
          stamp_text = "#{tag}\n" # made before `stamp` is called (rule 65)
          File.write(stamp, stamp_text)
        rescue StandardError
          return false
        end
        true
      end

      # False, after explaining, when this process no longer holds the lock
      # (someone removed it by hand and another cybertrain took it): this
      # build stops instead of racing the other into the same prefix.
      def self.still_holding_lock
        return true if holding_lock?

        puts "error: #{lock_dir} is no longer this cybertrain's lock (another build of Spinel #{tag} took it over); stopping"
        false
      end

      def self.holding_lock?
        lock_pid == Process.pid.to_s
      end

      # One build at a time per home. The lock is a directory holding the
      # builder's pid, taken by renaming a staging directory (already
      # holding the pid) onto the lock path: rename is atomic and refuses to
      # replace a non-empty directory, so a lock is never seen half-made.
      #
      # A lock whose holder is gone (lock_stale?) gets taken over. Removing
      # a lock, whether by its holder or by a waiter taking it over, first
      # needs the `reclaim` marker inside it: an atomic mkdir that only one
      # process wins per lock directory. A waiter that saw a stale lock
      # therefore cannot move a fresh lock that replaced it in the meantime
      # (it holds no marker in that one), and it checks the staleness again
      # once it holds the marker, when nothing else can touch the directory.
      # A marker left behind by a killed process keeps that lock in place
      # until someone removes the lock by hand, as the waiting message says.
      # what is what this process installs under the lock: a process that
      # waits for it says so.
      def self.take_lock(what)
        parent = File.dirname(lock_dir)
        unless system("mkdir -p #{Shell.quote(parent)} 2>/dev/null") && File.directory?(parent)
          puts "error: cannot create #{parent}; set CYBERTRAIN_HOME to a writable directory"
          return false
        end
        staging = "#{lock_dir}.#{Process.pid}"
        system("rm -rf #{Shell.quote(staging)}")
        begin
          Dir.mkdir(staging)
          File.write(File.join(staging, "pid"), Process.pid.to_s)
          File.write(File.join(staging, "start"), process_start(Process.pid.to_s))
          File.write(File.join(staging, "what"), what)
        rescue StandardError
          puts "error: cannot write in #{parent}; set CYBERTRAIN_HOME to a writable directory"
          return false
        end
        waited = 0
        while true
          taken = false
          begin
            File.rename(staging, lock_dir)
            taken = true
          rescue StandardError
            taken = false # held by someone: rename cannot replace a non-empty directory
          end
          return true if taken
          next if reclaim_stale_lock

          puts waiting_message if waited == 0
          if waited >= LOCK_WAIT_SECONDS
            puts "error: gave up waiting; remove #{lock_dir} if no cybertrain is installing anything"
            system("rm -rf #{Shell.quote(staging)}")
            return false
          end
          sleep 5
          waited += 5
        end
      end

      def self.waiting_message
        if lock_stale?
          "a stale lock (#{lock_dir}) is being removed by another cybertrain; waiting (remove it if nothing is running)"
        else
          "another cybertrain (pid #{lock_pid}) is installing #{lock_what}; waiting (remove #{lock_dir} if no build is running)"
        end
      end

      # What the lock's holder installs. A cybertrain that does not record
      # it installs Spinel.
      def self.lock_what
        what = ""
        begin
          what = File.read(File.join(lock_dir, "what")).strip
        rescue StandardError
          what = ""
        end
        what == "" ? "Spinel #{tag}" : what
      end

      # Removes the lock when it is stale and this process wins its marker;
      # true when it did, and the lock path is free for the moment.
      def self.reclaim_stale_lock
        return false unless lock_stale?
        return false unless mark_lock
        # Checked again with the marker held: the directory at lock_dir is
        # now the marked one, and only this process can move it.
        return remove_lock if lock_stale?

        unmark_lock
        false
      end

      def self.marker
        File.join(lock_dir, "reclaim")
      end

      # True when this process now holds the lock's marker.
      def self.mark_lock
        begin
          Dir.mkdir(marker)
        rescue StandardError
          return false # marked by another process, or the lock is gone
        end
        true
      end

      def self.unmark_lock
        begin
          Dir.rmdir(marker)
        rescue StandardError
          nil
        end
      end

      # Moves the (marked) lock aside and deletes it; true when it was there.
      def self.remove_lock
        aside = "#{lock_dir}.old.#{Process.pid}"
        system("rm -rf #{Shell.quote(aside)}")
        begin
          File.rename(lock_dir, aside)
        rescue StandardError
          return false
        end
        system("rm -rf #{Shell.quote(aside)}")
        true
      end

      # The lock exists but its holder is gone or unrecorded. A holder that
      # is alive keeps the lock however long its build takes: waiters wait
      # LOCK_WAIT_SECONDS, then say which lock to remove by hand.
      def self.lock_stale?
        return false unless File.directory?(lock_dir)

        pid = lock_pid
        return true if pid.match(/\A[1-9][0-9]*\z/).nil?

        !holder_alive?(pid, lock_start)
      end

      # Whether the process that took the lock is still running. When ps can
      # say when pid started, that must be the start time the lock recorded:
      # a pid another process got after the holder died is not the holder.
      # Without ps, or without a recorded start, the pid existing has to do.
      def self.holder_alive?(pid, start)
        now = process_start(pid)
        return now == start unless now == "" || start == ""

        system("kill -0 #{pid} 2>/dev/null")
      end

      # When pid started, as ps prints it; "" when there is no such process,
      # or no ps that can tell.
      def self.process_start(pid)
        sh_read("ps -o lstart= -p #{pid}")
      end

      # Releases the lock this process holds. Like any removal it needs the
      # marker; a waiter that marked the lock while checking its staleness
      # unmarks it right away, so a few short retries cover that. A marker
      # that stays means a taker-over owns the lock now and removes it.
      def self.release_lock
        return unless holding_lock?

        tries = 0
        while tries < 5
          if mark_lock
            if holding_lock?
              remove_lock
            else
              unmark_lock
            end
            return
          end
          return unless File.directory?(lock_dir)

          sleep 0.2
          tries += 1
        end
      end

      # The pid recorded in the lock, and its holder's start time; "" when
      # there is none (or the lock went away while being looked at).
      def self.lock_pid
        lock_file("pid")
      end

      def self.lock_start
        lock_file("start")
      end

      def self.lock_file(name)
        path = File.join(lock_dir, name)
        return "" unless File.exist?(path)

        begin
          File.read(path).strip
        rescue StandardError
          ""
        end
      end

      # `make -j` width: the CPU count, at least 1.
      def self.jobs
        n = sh_read("nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null").to_i
        n < 1 ? 1 : n
      end

      # ---- requirements --------------------------------------------------

      # The C compiler command, possibly with arguments ("ccache gcc").
      def self.cc
        given = ENV["CC"].to_s
        given == "" ? "cc" : given
      end

      def self.cc_program
        cc.split(" ")[0].to_s
      end

      def self.have_command?(name)
        sh_read("command -v #{Shell.quote(name)}") != ""
      end

      # A C program using `include` and `link` compiles and links: the
      # header and the library are both installed.
      def self.compiles?(include, body, link)
        dir = sh_read("mktemp -d 2>/dev/null")
        return false if dir == ""

        source = File.join(dir, "probe.c")
        File.write(source, "#include <#{include}>\nint main(void) { return #{body}; }\n")
        ok = system("#{cc} #{Shell.quote(source)} -o #{Shell.quote(File.join(dir, "probe"))} #{link} > /dev/null 2>&1")
        system("rm -rf #{Shell.quote(dir)}")
        ok
      end

      def self.sqlite_ok?
        compiles?("sqlite3.h", "sqlite3_libversion_number() > 0 ? 0 : 1", "-lsqlite3")
      end

      # zlib's header and library: Request#decoded_body inflates gzip request
      # bodies through the system zlib (spinel-http's spinel-http/gzip.rb),
      # so an application does not build without them.
      def self.zlib_ok?
        compiles?("zlib.h", "zlibVersion() != 0 ? 0 : 1", "-lz")
      end

      # OpenSSL's header and library: every application links Spinel's
      # openssl package (the session cookie is encrypted), which Spinel
      # builds only when it finds them. Spinel's own Makefile finds a
      # Homebrew OpenSSL by itself; this probe also tries that prefix.
      def self.openssl_ok?
        return true if compiles?("openssl/ssl.h", "TLS_client_method() != 0 ? 0 : 1", "-lssl -lcrypto")

        brew = sh_read("brew --prefix openssl@3 2>/dev/null")
        return false if brew == ""

        compiles?("openssl/ssl.h", "TLS_client_method() != 0 ? 0 : 1",
                  "-I#{Shell.quote(File.join(brew, "include"))} -L#{Shell.quote(File.join(brew, "lib"))} " \
                  "-lssl -lcrypto")
      end

      # What a Spinel build cannot do without, by name. OpenSSL comes with
      # the application requirements below: without its headers Spinel
      # still builds, only without its openssl package, which every
      # application links (the session cookie is encrypted).
      def self.missing_requirements
        missing = Array.new(0) { "" }
        if platform == "darwin" && !system("xcode-select -p > /dev/null 2>&1")
          missing << "the Xcode Command Line Tools (xcode-select --install)"
          return missing
        end
        missing << "git" unless have_command?("git")
        missing << "make" unless have_command?("make")
        missing << "curl" unless have_command?("curl")
        missing << PRISM_REQUIREMENT unless prism_ok?
        missing_app_requirements.each { |name| missing << name }
        missing
      end

      PRISM_REQUIREMENT = "a Ruby that loads the prism gem (Ruby 3.3 or newer, or `gem install prism`)"

      # Spinel's build runs tools/gen_respond_to_tables.rb, which requires
      # the prism gem: bundled with Ruby 3.3 and newer, a `gem install` (with
      # Ruby's development headers, for its extension) on 3.2. Only building
      # Spinel needs it. Applications never run on CRuby in production;
      # in development `cybertrain server` runs them under CRuby until the
      # compiled binary is built (the CRuby preview, design record D87), and
      # `cybertrain test` runs their tests there (D228),
      # which needs fiddle (fiddle_ok?), not prism.
      def self.prism_ok?
        system("ruby -e 'require \"prism\"' > /dev/null 2>&1")
      end

      # `cybertrain test` without --compiled and `cybertrain server`'s CRuby
      # preview give the application its FFI through fiddle, under the
      # `ruby` on PATH (the one their children run); without it the server
      # runs the compiled loop only and the tests need --compiled. Not a
      # missing requirement: the compiled application needs no ruby.
      def self.fiddle_ok?
        system("ruby -e 'require \"fiddle\"' > /dev/null 2>&1")
      end

      NO_CRUBY_RUNS = "cybertrain server runs the compiled loop only, and tests need `cybertrain test --compiled`"

      # A ruby that cannot be found is said as such: the fix is another,
      # not a fiddle for this one.
      def self.fiddle_detail(ok)
        return "the fiddle library loads (cybertrain test and the CRuby preview need it)" if ok
        return "no ruby on PATH: #{NO_CRUBY_RUNS}" unless have_command?("ruby")

        "ruby cannot load fiddle: #{NO_CRUBY_RUNS}"
      end

      # What building an application needs even once Spinel is installed.
      def self.missing_app_requirements
        missing = Array.new(0) { "" }
        unless have_command?(cc_program)
          missing << "a C compiler (#{cc})"
          return missing
        end
        missing << "the SQLite 3 headers and library" unless sqlite_ok?
        missing << "the zlib headers and library" unless zlib_ok?
        missing << "the OpenSSL headers and library" unless openssl_ok?
        missing
      end

      # "linux", "darwin" or "" from uname, plus the distribution family from
      # /etc/os-release (debian, rhel, arch, alpine, suse) for the hint.
      def self.platform
        os = sh_read("uname -s").downcase
        return "darwin" if os.start_with?("darwin")
        return "" unless os.start_with?("linux")

        os_release = File.exist?("/etc/os-release") ? File.read("/etc/os-release").downcase : ""
        return "debian" if os_release.include?("debian") || os_release.include?("ubuntu")
        return "rhel" if os_release.include?("rhel") || os_release.include?("fedora") || os_release.include?("centos")
        return "arch" if os_release.include?("arch")
        return "alpine" if os_release.include?("alpine")
        return "suse" if os_release.include?("suse")

        "linux"
      end

      # The command that installs every requirement on this platform.
      def self.install_hints
        hints = platform_install_hints
        hints << prism_install_hint unless prism_ok?
        hints
      end

      # Ruby 3.2's prism is a gem with a C extension: Ruby's development
      # headers first (the package names below), then the gem.
      def self.prism_install_hint
        os = platform
        headers = ""
        headers = "sudo apt-get install -y ruby-dev && " if os == "debian"
        headers = "sudo dnf install -y ruby-devel && " if os == "rhel"
        headers = "sudo zypper install -y ruby-devel && " if os == "suse"
        headers = "sudo apk add ruby-dev && " if os == "alpine"
        "#{headers}gem install --user-install prism     # or use Ruby 3.3 or newer, which has it"
      end

      def self.platform_install_hints
        case platform
        when "debian"
          ["sudo apt-get update && sudo apt-get install -y build-essential git curl libsqlite3-dev zlib1g-dev libssl-dev"]
        when "rhel"
          ["sudo dnf install -y gcc make git curl sqlite-devel zlib-devel openssl-devel"]
        when "arch"
          ["sudo pacman -S --needed base-devel git curl sqlite zlib openssl"]
        when "alpine"
          ["sudo apk add build-base git curl sqlite-dev zlib-dev openssl-dev"]
        when "suse"
          ["sudo zypper install -y gcc make git curl sqlite3-devel zlib-devel libopenssl-devel"]
        when "darwin"
          ["xcode-select --install     # cc, make, git, curl, the SQLite and zlib headers",
           "brew install openssl@3     # the OpenSSL headers every app links"]
        else
          ["install git, make, curl, a C compiler and the SQLite 3, zlib and OpenSSL development headers with your package manager"]
        end
      end

      # ---- doctor --------------------------------------------------------

      # `cybertrain doctor`: prints one line per check. The exit code is 0
      # when a Spinel of the pinned release is usable and applications can
      # be built, or when nothing stops `cybertrain setup` from building
      # one; 1 otherwise (the fiddle line is not counted: without it the
      # server still runs, compiled).
      def self.doctor
        puts "cybertrain #{Cybertrain::VERSION}, pinned to Spinel #{tag}"
        puts "home      #{home == "" ? "(unset: set CYBERTRAIN_HOME or HOME)" : home}"
        report("git", have_command?("git"), sh_read("command -v git"))
        report("make", have_command?("make"), sh_read("command -v make"))
        report("curl", have_command?("curl"), sh_read("command -v curl"))
        report("prism", prism_ok?, prism_ok? ? "the prism gem loads (building Spinel needs it)" : "ruby cannot load the prism gem (building Spinel needs it)")
        fiddle = fiddle_ok?
        report("fiddle", fiddle, fiddle_detail(fiddle))
        report("cc", have_command?(cc_program), sh_read("#{cc} --version 2>/dev/null | head -n 1"))
        if have_command?(cc_program)
          report("sqlite3", sqlite_ok?, sqlite_ok? ? "headers and library found" : "sqlite3.h or -lsqlite3 missing")
          report("zlib", zlib_ok?, zlib_ok? ? "headers and library found" : "zlib.h or -lz missing")
          report("openssl", openssl_ok?, openssl_ok? ? "headers and library found" : "openssl/ssl.h or -lssl -lcrypto missing")
        end
        ready = doctor_spinel
        problems = doctor_problems(ready)
        return 0 if problems.empty?

        puts ""
        puts "missing: #{problems.join(", ")}"
        install_hints.each { |line| puts "  #{line}" }
        1
      end

      # What `cybertrain setup` would still miss: with a usable Spinel
      # (ready), only what building an application needs; without one, the
      # build tools and somewhere to keep the managed copy.
      def self.doctor_problems(ready)
        return missing_app_requirements if ready

        problems = missing_requirements
        problems << "a usable CYBERTRAIN_SPINEL_HOME" unless explicit_bin_dir == ""
        problems << home_problem unless home_problem == ""
        problems
      end

      # The spinel lines; true when one of the pinned release is usable.
      def self.doctor_spinel
        explicit = explicit_bin_dir
        unless explicit == ""
          ok = usable?(explicit) && path_problem(explicit) == ""
          detail = "#{explicit} (CYBERTRAIN_SPINEL_HOME, #{release_label(File.join(explicit, "spinel"))})"
          detail = "#{detail}; #{path_problem(explicit)}" unless path_problem(explicit) == ""
          report("spinel", ok, detail)
          return ok
        end
        found = false
        on_path = spinel_on_path
        if on_path != ""
          if on_path?
            report("spinel", true, "#{on_path} on PATH (#{release_label(on_path)})")
            found = true
          else
            info("spinel", "#{on_path} on PATH is #{release_label(on_path)}; not used (pinned to #{tag})")
          end
        end
        if managed_ok?
          report("spinel", true, "#{bin_dir} (managed, #{tag})")
          found = true
        elsif !found && home == ""
          info("spinel", "not installed; set CYBERTRAIN_HOME or HOME, then `cybertrain setup` builds #{tag}")
        elsif !found
          info("spinel", "not installed; `cybertrain setup` builds #{tag} into #{prefix}")
        end
        found
      end

      def self.release_label(spinel)
        release = release_at(spinel)
        release == "" ? "release unknown" : "release #{release}"
      end

      def self.report(name, ok, detail)
        puts "#{name.ljust(9)} #{(ok ? "ok" : "MISSING").ljust(7)}   #{detail}"
      end

      def self.info(name, detail)
        puts "#{name.ljust(9)} #{"--".ljust(7)}   #{detail}"
      end

      # ---- shell helpers -------------------------------------------------

      # stdout of a shell command (a pipeline or an `a || b` list too),
      # stripped; "" when the command fails, whatever it printed (a spinel
      # that prints its version and then dies is not a usable one).
      def self.sh_read(command)
        `out=$( (#{command}) 2>/dev/null ) && printf '%s' "$out"`.strip
      end

      def self.tail(path, count)
        return Array.new(0) { "" } unless File.exist?(path)

        lines = File.read(path).split("\n")
        from = lines.size > count ? lines.size - count : 0
        lines[from, lines.size - from]
      end
    end
  end
end
