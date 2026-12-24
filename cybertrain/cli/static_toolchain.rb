# What `cybertrain build --static` and `--target=` link: one directory per
# target under CYBERTRAIN_HOME/static, with
#   bin/       cc, ar and ranlib, the scripts that run zig for the target,
#              and build-cc, which compiles what runs during the install
#   lib/, include/   static OpenSSL, zlib and SQLite
#   spinel/    the installed Spinel, laid out as `make install` lays it out,
#              with its runtime archives and package objects compiled for
#              the target instead of the installed ones
#   licenses/  the license text of each part, from its sources
# and beside them zig/, the C compiler (`zig cc`) with its C libraries and
# its compiler-rt, one for every target.
# An application is built by that Spinel with that compiler (StaticBuild).
# The Spinel cybertrain builds everything else with is only read.
#
# Every download is pinned here with what it must be: the zig wheel by the
# SHA-256 PyPI publishes, the libraries by git commit, Spinel's sources by
# the revision the installed one says it was built from. The directory is
# named after all of it (key), so a changed pin, option or Spinel is
# another directory; the older one stays, and the install names it
# (older_note). In a finished one only the caches grow (cache/, and
# packages/, the objects of the packages' C).
#
# A target is a CPU and an operating system: Linux with musl, linked
# statically, and macOS, where a program always takes the system's own
# library (libSystem) from the machine. zig brings what both need, so
# neither the target's machine nor Apple's SDK takes part in a build.
#
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel.
require "digest"
require "cybertrain/crypto"
require "cybertrain/shell"
require "cybertrain/cli/toolchain"

module Cybertrain
  module CLI
    module StaticToolchain
      ZIG_VERSION = "0.15.2"
      ZIG_WHEELS = "https://files.pythonhosted.org/packages"
      ZIG_X86_64_URL = "#{ZIG_WHEELS}/db/81/f9f5c7fd68d80b8edff2a641a1c95ac4125356387d298374227040b8e1e8/" \
                       "ziglang-0.15.2-py3-none-manylinux_2_12_x86_64.manylinux2010_x86_64.musllinux_1_1_x86_64.whl"
      ZIG_X86_64_SHA256 = "806316453d1ede7174ed3fefb8e5348154629089c3bb5fe812dfd0e172fac130"
      ZIG_AARCH64_URL = "#{ZIG_WHEELS}/53/7d/8c277208250ffa72f12a10f52dfc1d45850f08244093065b40c5f4628260/" \
                        "ziglang-0.15.2-py3-none-manylinux_2_17_aarch64.manylinux2014_aarch64.musllinux_1_1_aarch64.whl"
      ZIG_AARCH64_SHA256 = "edc0aa60ec964a4cf462d40f68d7de242ddf37fd9a80f2afaee6397059463230"
      ZIG_MACOS_ARM64_URL = "#{ZIG_WHEELS}/d7/2e/42c49a5b539a595ff5f2293de0bd339636875e44b4c69f51470bdf1d599d/" \
                            "ziglang-0.15.2-py3-none-macosx_12_0_arm64.whl"
      ZIG_MACOS_ARM64_SHA256 = "acae2a9ce67ed249ad68d42c21bc73b5f9d51a33ba5ea42f609f78683e8d9bb7"
      ZIG_MACOS_X86_64_URL = "#{ZIG_WHEELS}/c4/c7/151df628321266a38da133d481c5e929bd36d9d0424e8c2b7a9c4964c172/" \
                             "ziglang-0.15.2-py3-none-macosx_12_0_x86_64.whl"
      ZIG_MACOS_X86_64_SHA256 = "47af4f85e3e59bd672126cc026d3a01b516cad24b9a9ea075abfe8532f4c6bc1"

      # The libraries: the tag's name, for messages, and the commit it names.
      OPENSSL_VERSION = "3.5.9"
      OPENSSL_GIT = "https://github.com/openssl/openssl"
      OPENSSL_COMMIT = "45e844fa2a14ec92d146bd8f5778ac130b6625fb"
      ZLIB_VERSION = "1.3.2"
      ZLIB_GIT = "https://github.com/madler/zlib"
      ZLIB_COMMIT = "da607da739fa6047df13e66a2af6b8bec7c2a498"
      SQLITE_VERSION = "3.53.7"
      SQLITE_GIT = "https://github.com/sqlite/sqlite"
      SQLITE_COMMIT = "4acb64fbd3de908425d9c87f428cbc7f3359f548"

      # Nothing is loaded at run time (a static binary has no dlopen), and
      # certificates are looked for where distributions keep them.
      OPENSSL_OPTIONS = "no-shared no-tests no-apps no-docs no-dso no-engine no-legacy no-module " \
                        "--prefix=/usr --openssldir=/etc/ssl --libdir=lib"

      # What Debian's libsqlite3 enables that SQL can reach, so that a
      # statement which works against the system library works here. Left
      # out: loading extensions (no dlopen), and what only a C program can
      # call (the session extension, the pre-update hook, unlock-notify,
      # fts3_tokenizer). UPDATE and DELETE with LIMIT is an option of the
      # amalgamation too (`--update-limit`, build_steps).
      SQLITE_OPTIONS = "-DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_ENABLE_FTS3 " \
                       "-DSQLITE_ENABLE_FTS3_PARENTHESIS -DSQLITE_ENABLE_FTS4 -DSQLITE_ENABLE_FTS5 " \
                       "-DSQLITE_ENABLE_RTREE -DSQLITE_ENABLE_MATH_FUNCTIONS -DSQLITE_ENABLE_COLUMN_METADATA " \
                       "-DSQLITE_ENABLE_DBSTAT_VTAB -DSQLITE_ENABLE_STMTVTAB -DSQLITE_ENABLE_UPDATE_DELETE_LIMIT " \
                       "-DSQLITE_SOUNDEX -DSQLITE_SECURE_DELETE -DSQLITE_USE_URI -DSQLITE_LIKE_DOESNT_MATCH_BLOBS " \
                       "-DSQLITE_MAX_VARIABLE_NUMBER=250000 -DHAVE_ISNAN"

      # OpenSSL takes macOS's random bytes through CommonCrypto, whose
      # headers only Apple's SDK has; without it, from /dev/urandom.
      OPENSSL_MACOS_OPTIONS = "-DOPENSSL_NO_APPLE_CRYPTO_RANDOM"

      # The words bin/cc gives `zig cc` before its caller's. zig turns the
      # undefined-behaviour sanitizer on by itself, and writes debug
      # information by itself.
      CC_OPTIONS = "-mcpu=baseline -g0 -fno-sanitize=undefined -Wno-unused-command-line-argument"
      # musl gives a thread 128 KB of stack unless the binary says otherwise.
      CC_LINUX_OPTIONS = "-static -Wl,-z,stack-size=8388608"

      # The oldest macOS a binary starts on, zig 0.15's own oldest.
      MACOS_VERSION = "13.0"

      # Raised when what the steps do changes and nothing above does.
      RECIPE = 4

      # The variables the scripts read besides CYBERTRAIN_ZIG: a file of sh
      # that puts further words before the caller's (`set -- WORD "$@"`), and
      # the directory zig keeps what it compiled in. StaticBuild sets both.
      WORDS_ENV = "CYBERTRAIN_STATIC_CC_WORDS"
      CACHE_ENV = "CYBERTRAIN_STATIC_CC_CACHE"

      # ---- the target ----------------------------------------------------

      # The names `--target=` takes, and the target each is.
      TARGETS = [["linux-x86_64", "x86_64-linux-musl"], ["linux-arm64", "aarch64-linux-musl"],
                 ["macos-arm64", "aarch64-macos"], ["macos-x86_64", "x86_64-macos"]].freeze

      # The target `--target=name` asks for, "" for a name that is none.
      def self.target_named(name)
        found = ""
        TARGETS.each { |pair| found = pair[1] if pair[0] == name }
        found
      end

      # The `--target=` name of a target.
      def self.target_name(target)
        found = ""
        TARGETS.each { |pair| found = pair[0] if pair[1] == target }
        found
      end

      def self.target_names
        TARGETS.map { |pair| pair[0] }
      end

      def self.macos?(target)
        target.end_with?("-macos")
      end

      # This machine's CPU as the targets spell it: "x86_64", "aarch64", or
      # what uname answers.
      def self.host_cpu
        cpu = Toolchain.sh_read("uname -m")
        return "x86_64" if cpu == "amd64"
        return "aarch64" if cpu == "arm64"

        cpu
      end

      def self.host_macos?
        Toolchain.sh_read("uname -s") == "Darwin"
      end

      # The target whose binaries run on this machine: `--static`'s.
      def self.target
        "#{host_cpu}-#{host_macos? ? "macos" : "linux-musl"}"
      end

      # "x86_64-linux-musl" as a message says it.
      def self.target_label(target)
        cpu = target.split("-")[0].to_s
        return "Linux on #{cpu == "aarch64" ? "arm64" : cpu}" unless macos?(target)

        "macOS #{MACOS_VERSION} or later on #{cpu == "aarch64" ? "Apple silicon" : "Intel"}"
      end

      # zig's word for the target.
      def self.zig_target(target)
        macos?(target) ? "#{target}.#{MACOS_VERSION}" : target
      end

      # Why this machine cannot make a static build, or "".
      def self.unsupported
        os = Toolchain.sh_read("uname -s")
        cpu = host_cpu
        return "" if ["Linux", "Darwin"].include?(os) && ["x86_64", "aarch64"].include?(cpu)

        "static binaries cannot be built on #{os} on #{cpu}: Linux and macOS on x86_64 and arm64 are supported"
      end

      # The wheel of the zig that runs on this machine: [address, SHA-256].
      def self.zig_wheel
        case target
        when "aarch64-linux-musl" then [ZIG_AARCH64_URL, ZIG_AARCH64_SHA256]
        when "aarch64-macos" then [ZIG_MACOS_ARM64_URL, ZIG_MACOS_ARM64_SHA256]
        when "x86_64-macos" then [ZIG_MACOS_X86_64_URL, ZIG_MACOS_X86_64_SHA256]
        else [ZIG_X86_64_URL, ZIG_X86_64_SHA256]
        end
      end

      # bin/cc's words for the target, but for the directories.
      def self.cc_options(target)
        macos?(target) ? CC_OPTIONS : "#{CC_OPTIONS} #{CC_LINUX_OPTIONS}"
      end

      # Configure's name for the target, and the options.
      def self.openssl_words(target)
        cpu = target.split("-")[0].to_s
        return "linux-#{cpu} #{OPENSSL_OPTIONS}" unless macos?(target)

        "darwin64-#{cpu == "aarch64" ? "arm64" : cpu} #{OPENSSL_OPTIONS} #{OPENSSL_MACOS_OPTIONS}"
      end

      # ---- locations -----------------------------------------------------

      # Everything the directory's contents follow from, as text.
      def self.pins(target)
        [
          "recipe #{RECIPE}", "target #{target}", "spinel #{Toolchain.tag} #{spinel_revision}",
          "zig #{ZIG_VERSION} #{zig_wheel[1]} #{zig_target(target)} #{cc_options(target)}",
          "openssl #{OPENSSL_VERSION} #{OPENSSL_COMMIT} #{openssl_words(target)}",
          "zlib #{ZLIB_VERSION} #{ZLIB_COMMIT}",
          "sqlite #{SQLITE_VERSION} #{SQLITE_COMMIT} #{SQLITE_OPTIONS}"
        ].join("\n")
      end

      # The directory's name: the Spinel release, for people, and the digest
      # of the pins.
      def self.key(target)
        digest = Crypto.hex(Digest::SHA256.digest(pins(target)))
        "#{Toolchain.tag}-#{digest[0, 12]}"
      end

      # (A name made of parts is made before `home` is called: see
      # Toolchain.src_dir.)
      def self.prefix(target)
        name = key(target)
        File.join(Toolchain.home, "static", target, name)
      end

      def self.stamp(target)
        "#{prefix(target)}/#{STAMP}"
      end

      # Written last, with the pins as its text (write_stamp).
      STAMP = ".cybertrain-complete"

      def self.src_dir(target)
        name = "static-#{target}-#{key(target)}"
        File.join(Toolchain.home, "src", name)
      end

      def self.log_path(target)
        name = "static-#{target}-#{key(target)}-build.log"
        File.join(Toolchain.home, "log", name)
      end

      # ---- zig -----------------------------------------------------------

      # Where the downloaded zig is, for every target.
      def self.zig_dir
        name = "#{ZIG_VERSION}-#{zig_wheel[1][0, 12]}"
        File.join(Toolchain.home, "static", "zig", name)
      end

      # The zig CYBERTRAIN_ZIG names, absolute; "" when unset.
      # It is a zig as released, with its LICENSE and lib/ beside it: their
      # notices go into licenses/ (runtime_command).
      def self.given_zig
        given = ENV["CYBERTRAIN_ZIG"].to_s
        given == "" ? "" : File.expand_path(given)
      end

      # Why CYBERTRAIN_ZIG cannot be used, or "" (it is unset, or the zig it
      # names is the pinned release).
      def self.given_zig_problem
        zig = given_zig
        return "" if zig == ""

        version = Toolchain.sh_read("#{Shell.quote(zig)} version")
        return "" if version == ZIG_VERSION

        found = version == "" ? "is not a zig that runs" : "is zig #{version}"
        "CYBERTRAIN_ZIG=#{zig} #{found}; static binaries are built with zig #{ZIG_VERSION} " \
          "(unset CYBERTRAIN_ZIG to let cybertrain download it)"
      end

      # ---- ensuring ------------------------------------------------------

      def self.complete?(target)
        return false unless File.file?(stamp(target))

        given_zig != "" || File.executable?("#{zig_dir}/zig")
      end

      # Makes the target's directory complete, installing it the first time.
      # Call after Toolchain.ensure!, whose Spinel it copies. Returns false,
      # after explaining, when it could not.
      def self.ensure!(target)
        problem = given_zig_problem
        unless problem == ""
          puts "error: #{problem}"
          return false
        end
        zig = given_zig
        ENV["CYBERTRAIN_ZIG"] = zig unless zig == "" # absolute: bin/cc runs in any directory
        complete?(target) || set_up(target)
      end

      # What a first static build cannot do without, by name.
      def self.missing_tools
        missing = Array.new(0) { "" }
        ["git", "make", "curl"].each { |name| missing << name unless Toolchain.have_command?(name) }
        missing << "sha256sum (or shasum)" if sha256_command == ""
        missing << PERL_REQUIREMENT unless perl_ok?
        missing << UNZIP_REQUIREMENT if given_zig == "" && unzip_command("x", "y") == ""
        missing
      end

      PERL_REQUIREMENT = "perl with its core modules (OpenSSL's Configure)"
      UNZIP_REQUIREMENT = "unzip (or python3, or bsdtar)"

      # The command that prints a file's SHA-256 first on its line: coreutils',
      # or perl's, which macOS has. "" when neither is there.
      def self.sha256_command
        return "sha256sum" if Toolchain.have_command?("sha256sum")
        return "shasum -a 256" if Toolchain.have_command?("shasum")

        ""
      end

      # Distributions package some of perl's own modules apart; these are
      # the ones OpenSSL's Configure and its build scripts load.
      def self.perl_ok?
        modules = "-MFindBin -MIPC::Cmd -MFile::Compare -MFile::Copy -MFile::Path -MPOSIX -MTime::Piece"
        system("perl #{modules} -e 1 > /dev/null 2>&1")
      end

      # The command that unpacks a zip into the empty directory dir, with
      # the first of the programs that is there; "" when none is.
      def self.unzip_command(zip, dir)
        from = Shell.quote(zip)
        into = Shell.quote(dir)
        return "unzip -q #{from} -d #{into}" if Toolchain.have_command?("unzip")
        return "python3 -I -m zipfile -e #{from} #{into}" if Toolchain.have_command?("python3")
        return "bsdtar -xf #{from} -C #{into}" if Toolchain.have_command?("bsdtar")

        ""
      end

      def self.tool_hints
        case Toolchain.platform
        when "debian"
          ["sudo apt-get update && sudo apt-get install -y git make curl perl unzip"]
        when "rhel"
          ["sudo dnf install -y git make curl perl-core unzip"]
        when "arch"
          ["sudo pacman -S --needed git make curl perl unzip"]
        when "alpine"
          ["sudo apk add git make curl perl unzip"]
        when "suse"
          ["sudo zypper install -y git make curl perl unzip"]
        when "darwin"
          ["xcode-select --install     # git and make; macOS has the others"]
        else
          ["install git, make, curl, coreutils, perl and unzip with your package manager"]
        end
      end

      # The directory that holds the spinel on PATH: lib/spinel of an
      # installed one, bin/ of a checkout. "" when there is none.
      def self.spinel_dir
        spinel = Toolchain.spinel_on_path
        spinel == "" ? "" : File.dirname(File.realpath(spinel))
      end

      # Installs the target's directory. The lock is Toolchain's: one build
      # of cybertrain's at a time per home, and none of Spinel itself while
      # its files are copied.
      def self.set_up(target)
        problems = missing_tools
        problems << Toolchain.home_problem unless Toolchain.home_problem == ""
        unless problems.empty?
          puts "error: cannot set up static builds: missing #{problems.join(", ")}"
          tool_hints.each { |line| puts "  #{line}" }
          return false
        end
        if spinel_revision == ""
          puts "error: a static build needs the sources of the Spinel in use, and #{spinel_dir}/spinel " \
               "does not say which revision it was built from (spinel --version)"
          puts "  use the release cybertrain installs: take that spinel off PATH and run cybertrain setup"
          return false
        end
        return false unless Toolchain.take_lock("the toolchain of static builds for #{target_label(target)}")

        begin
          return true if complete?(target) # another process finished it while we waited

          into = prefix(target)
          log = log_path(target)
          src = src_dir(target)
          puts "Setting up static builds for #{target_label(target)} in #{into} (one-time; several minutes)"
          puts "  log: #{log}"
          unless start_clean(into, src, log)
            puts "error: cannot write under #{Toolchain.home} (#{log}); set CYBERTRAIN_HOME to a writable directory"
            return false
          end
          done = fetch_all(target, src, log) && build_all(target, src, log) && Toolchain.still_holding_lock
          done = write_stamp(target) if done
          unless done
            system("rm -rf #{Shell.quote(into)}")
            return false
          end
          system("rm -rf #{Shell.quote(src)}") unless ENV["CYBERTRAIN_KEEP_SRC"].to_s == "1"
          puts "static builds for #{target_label(target)} are set up"
          older = older_note(target)
          puts older unless older == ""
          true
        ensure
          Toolchain.release_lock
        end
      end

      # Empty prefix and source directories and an empty log; false when
      # they cannot be written.
      def self.start_clean(into, src, log)
        dirs = "#{Shell.quote("#{into}/lib")} #{Shell.quote("#{into}/licenses")} #{Shell.quote(src)}"
        return false unless system("rm -rf #{Shell.quote(into)} #{Shell.quote(src)} && mkdir -p #{dirs} " \
                                   "#{Shell.quote(File.dirname(log))} 2>/dev/null")

        begin
          File.write(log, "")
        rescue StandardError
          return false
        end
        true
      end

      def self.write_stamp(target)
        begin
          text = "#{pins(target)}\n"
          File.write(stamp(target), text)
        rescue StandardError
          puts "error: cannot write #{stamp(target)}"
          return false
        end
        true
      end

      # The line that names the target's other finished directories, which
      # another release or other pins made and which take hundreds of
      # megabytes each; "" without any. They are only named: another
      # application may be building with one.
      def self.older_note(target)
        current = prefix(target)
        parent = File.dirname(current)
        dirs = [""]
        dirs.clear
        Dir.children(parent).sort.each do |name|
          dir = "#{parent}/#{name}"
          dirs << dir unless dir == current || File.symlink?(dir) || !stamped?(dir)
        end
        return "" if dirs.empty?

        "Other static toolchains, which can be deleted when no application builds with them: #{dirs.join(", ")}"
      end

      def self.stamped?(dir)
        path = "#{dir}/#{STAMP}"
        File.file?(path) && File.read(path).start_with?("recipe ")
      end

      # Runs one step with its command and its output in the log; false, after
      # showing the log's end, when it fails.
      def self.run_logged(name, command, log)
        puts "  #{name}"
        system("printf '%s\\n' #{Shell.quote("+ #{command}")} >> #{Shell.quote(log)}")
        return true if system("(#{command}) >> #{Shell.quote(log)} 2>&1")

        puts "error: static builds: #{name} failed; the last lines of #{log}:"
        Toolchain.tail(log, 25).each { |line| puts "  | #{line}" }
        false
      end

      # ---- downloads -----------------------------------------------------

      # Everything that comes over the network, each checked against its pin
      # before anything is built. src is removed when a check fails.
      def self.fetch_all(target, src, log)
        fetched = (given_zig != "" || fetch_zig(src, log)) &&
                  fetch_commit("openssl", OPENSSL_VERSION, OPENSSL_GIT, OPENSSL_COMMIT, src, log) &&
                  fetch_commit("zlib", ZLIB_VERSION, ZLIB_GIT, ZLIB_COMMIT, src, log) &&
                  fetch_commit("sqlite", SQLITE_VERSION, SQLITE_GIT, SQLITE_COMMIT, src, log) &&
                  fetch_spinel(src, log)
        system("rm -rf #{Shell.quote(src)}") unless fetched
        fetched
      end

      # Nothing to do when another target's install fetched it.
      def self.fetch_zig(src, log)
        zig = zig_dir
        return true if File.executable?("#{zig}/zig")

        pin = zig_wheel
        wheel = "#{src}/zig.whl"
        file = Shell.quote(wheel)
        fetch = "curl -fsSL --proto '=https' -o #{file} #{pin[0]}"
        return false unless run_logged("fetch zig #{ZIG_VERSION}", fetch, log)

        sum = Toolchain.sh_read("#{sha256_command} #{file}").split(" ")[0].to_s
        return false unless pinned?("the zig wheel", "SHA-256", sum, pin[1])

        # The wheel holds one directory, ziglang; a zip does not have to
        # keep the executable bit. Renamed into place last: zig_dir is
        # either whole or not there. One that is there by now is kept:
        # another Spinel release's install, whose lock is not this one's,
        # is building with it.
        open_dir = "#{src}/wheel"
        run_logged("unpack zig", "mkdir #{Shell.quote(open_dir)} && #{unzip_command(wheel, open_dir)} && " \
                                 "chmod +x #{Shell.quote("#{open_dir}/ziglang/zig")} && " \
                                 "mkdir -p #{Shell.quote(File.dirname(zig))} && " \
                                 "{ [ -x #{Shell.quote("#{zig}/zig")} ] || { rm -rf #{Shell.quote(zig)} && " \
                                 "mv #{Shell.quote("#{open_dir}/ziglang")} #{Shell.quote(zig)}; }; }", log)
      end

      def self.fetch_commit(name, version, url, commit, src, log)
        dir = Shell.quote("#{src}/#{name}")
        fetch = "git init -q #{dir} && git -C #{dir} fetch -q --depth 1 #{url} #{commit}"
        return false unless run_logged("fetch #{name} #{version}", fetch, log)
        return false unless pinned?(name, "commit", Toolchain.sh_read("git -C #{dir} rev-parse FETCH_HEAD"), commit)

        run_logged("check out #{name}", "git -C #{dir} checkout -q FETCH_HEAD", log)
      end

      # The sources of the Spinel in use: its tag's, at the revision that
      # Spinel says it was built from (its generated header goes with them).
      def self.fetch_spinel(src, log)
        dir = Shell.quote("#{src}/spinel")
        return false unless run_logged("fetch spinel #{Toolchain.tag}", "git clone -q --depth 1 --branch " \
                                       "#{Toolchain.tag} #{Toolchain::SPINEL_GIT} #{dir}", log)

        built = spinel_revision
        head = Toolchain.sh_read("git -C #{dir} rev-parse HEAD")
        pinned?("spinel", "commit", head[0, built.size].to_s, built)
      end

      # The revision the Spinel in use was built from, "" when there is none
      # or it does not say.
      def self.spinel_revision
        dir = spinel_dir
        dir == "" ? "" : revision_of(Toolchain.sh_read("#{Shell.quote("#{dir}/spinel")} --version"))
      end

      # The revision in "spinel 2026.12.22.1 (955e161b) [...]", "" when the
      # line has none.
      def self.revision_of(version_line)
        match = version_line.match(/\Aspinel \S+ \(([0-9a-f]{7,40})\)/)
        match.nil? ? "" : match[1].to_s
      end

      # Whether a download is what its pin says; explains when it is not.
      def self.pinned?(what, kind, got, want)
        return true if got == want

        puts "error: #{what} is not the pinned one: its #{kind} is #{got == "" ? "unknown" : got}, not #{want}"
        puts "  nothing was installed; if this repeats, the download is being changed on its way here"
        false
      end

      # ---- building ------------------------------------------------------

      # The steps that fill the prefix from src, then a program that links
      # the three libraries and runs.
      def self.build_all(target, src, log)
        into = prefix(target)
        write_scripts(target, into)
        build_steps(target, src, into).each do |step|
          return false unless run_logged(step[0], step[1], log)
        end
        true
      end

      # zig's sub-command for each script of bin/. The names are the plain
      # ones: OpenSSL writes the compiler's into the library.
      def self.write_scripts(target, into)
        Dir.mkdir("#{into}/bin")
        words = "-target #{zig_target(target)} #{cc_options(target)} -I#{into}/include -L#{into}/lib " \
                "-ffile-prefix-map=#{into}=cybertrain-static"
        write_script(into, "cc", "cc #{words}", macos?(target) ? add_thread_data(into) : "")
        write_script(into, "ar", "ar")
        write_script(into, "ranlib", "ranlib")
        host = self.target
        write_script(into, "build-cc", "cc -target #{zig_target(host)} #{cc_options(host)}")
        write_getsect(into) if macos?(target)
      end

      # The one header of Apple's that Spinel's runtime includes
      # (lib/sp_fiber.c) and zig does not carry, with the one function the
      # runtime calls. The system's library has it, and zig knows it does.
      GETSECT = "#include <stdint.h>\n#include <mach-o/loader.h>\n" \
                "extern uint8_t *getsectiondata(const struct mach_header_64 *, const char *, const char *, unsigned long *);\n"

      def self.write_getsect(into)
        Templates.mkdir_p("#{into}/include/mach-o")
        File.write("#{into}/include/mach-o/getsect.h", GETSECT)
        nil
      end

      # zig 0.15 lays a program's thread-local variables out from an address
      # that is a multiple of what the initialized ones need, and macOS gives
      # each thread a copy that starts at a multiple of 16: with a start of 8
      # past one, a variable that needs 16 is not on a multiple of it, and the
      # Intel instructions that rely on it end the program. One initialized
      # variable that needs 16 itself moves the start
      # (StaticBuild.macho_problem checks it).
      THREAD_DATA = "_Thread_local char cybertrain_thread_data[16] __attribute__((aligned(16), used)) = {1};"

      def self.thread_data_command(into, env)
        "echo '#{THREAD_DATA}' > #{into}/lib/thread_data.c && " \
          "#{env} cc -c #{into}/lib/thread_data.c -o #{into}/lib/thread_data.o"
      end

      # The lines that give it to each command that links.
      def self.add_thread_data(into)
        "case \" $* \" in\n" \
          "  *\" -c \"* | *\" -S \"* | *\" -E \"*) ;;\n" \
          "  *\" -o \"*) [ ! -f #{into}/lib/thread_data.o ] || set -- \"$@\" #{into}/lib/thread_data.o ;;\n" \
          "esac\n"
      end

      def self.write_script(into, name, words, before = "")
        path = "#{into}/bin/#{name}"
        File.write(path, "#!/bin/sh\n" \
                         "ZIG_GLOBAL_CACHE_DIR=#{into}/cache\n" \
                         "ZIG_LOCAL_CACHE_DIR=${#{CACHE_ENV}:-#{into}/cache}\n" \
                         "export ZIG_GLOBAL_CACHE_DIR ZIG_LOCAL_CACHE_DIR\n" \
                         "if [ -n \"$#{WORDS_ENV}\" ]; then . \"$#{WORDS_ENV}\"; fi\n#{before}" \
                         "exec \"${CYBERTRAIN_ZIG:-#{zig_dir}/zig}\" #{words} \"$@\"\n")
        File.chmod(0o755, path)
        nil
      end

      # What a compiler or make reads of the user's settings, which are for
      # this machine and its C library.
      HOST_VARIABLES = ["CPPFLAGS", "CFLAGS", "CXXFLAGS", "LDFLAGS", "LDLIBS", "CPATH", "C_INCLUDE_PATH",
                        "CPLUS_INCLUDE_PATH", "LIBRARY_PATH", "COMPILER_PATH", "MAKEFLAGS"].freeze

      # The environment of the build steps: bin/ first, so that `cc` is the
      # target's, the user's compiler settings out of the way, and a fixed
      # date for OpenSSL's "built on".
      def self.step_env(into, cache)
        "env #{HOST_VARIABLES.map { |name| "-u #{name}" }.join(" ")} " \
          "PATH=#{into}/bin:\"$PATH\" CC=cc AR=ar RANLIB=ranlib SOURCE_DATE_EPOCH=0 " \
          "#{WORDS_ENV}= #{CACHE_ENV}=#{Shell.quote(cache)}"
      end

      # Name and command of each step. src and into need no quoting here:
      # Toolchain.home_problem refused a home that would.
      def self.build_steps(target, src, into)
        env = step_env(into, "#{src}/cache")
        jobs = Toolchain.jobs
        first = macos?(target) ? [["align thread-local data", thread_data_command(into, env)]] : []
        first + [
          ["build openssl", "cd #{src}/openssl && #{env} perl Configure #{openssl_words(target)} && " \
                            "#{env} make -j#{jobs} build_libs && cp libssl.a libcrypto.a #{into}/lib/ && " \
                            "mkdir -p #{into}/include && cp -R include/openssl #{into}/include/ && " \
                            "cp LICENSE.txt #{into}/licenses/openssl.txt"],
          # On a Mac zlib's configure writes Apple's libtool into its Makefile
          # whatever AR is; only a word of make's own overrides that.
          ["build zlib", "cd #{src}/zlib && #{env} ./configure --static && " \
                         "#{env} make -j#{jobs} AR=ar ARFLAGS=rc RANLIB=ranlib libz.a && " \
                         "cp libz.a #{into}/lib/ && cp zlib.h zconf.h #{into}/include/ && " \
                         "cp LICENSE #{into}/licenses/zlib.txt"],
          # sqlite3.c is written by programs its Makefile compiles and runs.
          ["build sqlite", "cd #{src}/sqlite && #{env} CC=build-cc CC_FOR_BUILD=build-cc ./configure --disable-tcl --update-limit && " \
                           "#{env} make B.cc=build-cc sqlite3.c && #{env} cc -O2 #{SQLITE_OPTIONS} -c sqlite3.c -o sqlite3.o && " \
                           "#{env} ar rcs #{into}/lib/libsqlite3.a sqlite3.o && cp sqlite3.h #{into}/include/ && " \
                           "cp LICENSE.md #{into}/licenses/sqlite.txt"],
          ["copy spinel", copy_spinel_command(spinel_dir, into)],
          ["build spinel's runtime", runtime_command(target, src, into, env, jobs)],
          ["check", probe_command(target, src, env)]
        ]
      end

      # The Spinel in use, in the layout of an installed one whichever it
      # has, without what was compiled for this machine's C library: an
      # object the next step does not make again is then missing, not
      # linked. from is spinel_dir.
      def self.copy_spinel_command(from, into)
        base = File.file?("#{from}/lib/spinel_rt.h") ? from : File.dirname(from)
        dirs = ["builtins", "include", "lib", "packages", "tools"].map { |name| Shell.quote("#{base}/#{name}") }
        programs = ["spin", "spinel"].map { |name| Shell.quote("#{from}/#{name}") }
        optional = ["spinel_rbs_extract", "spinel-cext-build"].map { |name| Shell.quote("#{from}/#{name}") }
        "mkdir #{into}/spinel && cp -R #{dirs.join(" ")} #{into}/spinel/ && " \
          "cp -L #{programs.join(" ")} #{into}/spinel/ && " \
          "for f in #{optional.join(" ")}; do [ ! -f \"$f\" ] || cp -L \"$f\" #{into}/spinel/ || exit 1; done && " \
          "rm -rf #{into}/spinel/packages/*/build && " \
          "find #{into}/spinel -type f \\( -name '*.o' -o -name '*.a' -o -name '*.gch' \\) -exec rm -f {} +"
      end

      # Spinel's own Makefile compiles the runtime archives and each bundled
      # package's C, threaded and not, and the objects spinel links by name:
      # the markers (lib/textmark) without which a call on nil that reads
      # through a null pointer ends the program instead of raising, and what
      # stands in for the big integers (packages/ffi is left out: it needs
      # libffi, and calls libraries opened at run time). The generated
      # header comes from the installed Spinel and is taken as current (-o):
      # its rule needs a Ruby with prism.
      def self.runtime_command(target, src, into, env, jobs)
        musl = macos?(target) ? "" : " && cp \"$zig/lib/libc/musl/COPYRIGHT\" #{into}/licenses/musl.txt"
        "cd #{src}/spinel && cp #{into}/spinel/lib/spinel_rt_responds_generated.h lib/ && " \
          "goals=\"lib/libspinel_rt.a lib/libspinel_rt_mt.a\" && for c in packages/*/sp_*.c; do " \
          "[ \"$c\" = packages/ffi/sp_ffi.c ] || goals=\"$goals ${c%.c}.o ${c%.c}_mt.o\"; done && " \
          "for c in lib/textmark/*.c lib/nobigint/*.c; do " \
          "[ ! -f \"$c\" ] || goals=\"$goals lib/$(basename \"$c\" .c).o\"; done && " \
          "#{env} make -j#{jobs} -o lib/spinel_rt_responds_generated.h CC=cc AR=ar $goals && " \
          "for f in $goals; do cp \"$f\" \"#{into}/spinel/$f\" || exit 1; done && " \
          "cp LICENSE #{into}/licenses/spinel.txt && " \
          "zig=\"${CYBERTRAIN_ZIG:-#{zig_dir}/zig}\" && zig=$(dirname \"$(readlink -f \"$zig\")\") && " \
          "cp \"$zig/LICENSE\" #{into}/licenses/zig.txt#{musl}"
      end

      PROBE = "#include <openssl/ssl.h>\\n#include <sqlite3.h>\\n#include <zlib.h>\\n" \
              "int main(void) { return TLS_client_method() && zlibVersion() && sqlite3_libversion() ? 0 : 1; }\\n"

      # Run only where it can: a program for another system is linked.
      def self.probe_command(target, src, env)
        run = target == self.target ? " && ./probe" : ""
        "cd #{src} && printf '#{PROBE}' > probe.c && " \
          "#{env} cc -O2 probe.c -o probe -lssl -lcrypto -lsqlite3 -lz -lm -lpthread#{run}"
      end
    end
  end
end
