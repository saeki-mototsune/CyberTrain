require "tmpdir"
require "cybertrain/test"
require "cybertrain/cli"
require_relative "support/file_tree"

# The toolchain of `cybertrain build --static` and `--target=`
# (CLI::StaticToolchain) and
# its compile step (CLI::StaticBuild) without a network or a compiler: the
# programs both run are stand-ins first on PATH, which log how they were
# called and write what the real ones would. sha256sum is one too, since
# the pin is that of the real wheel. perl is the machine's: it runs the
# script that rewrites paths. Paths are compared, never printed.
# CRuby-portable.
ROOT = File.realpath(Dir.mktmpdir("cybertrain-cli-static"))
FAKE = "#{ROOT}/fake"
CALLS = "#{ROOT}/calls"
ORIGINAL_PATH = ENV["PATH"].to_s
StaticToolchain = Cybertrain::CLI::StaticToolchain
StaticBuild = Cybertrain::CLI::StaticBuild
DesktopBundle = Cybertrain::CLI::DesktopBundle
MacSignature = Cybertrain::CLI::MacSignature
TARGET = "x86_64-linux-musl"

at_exit do
  ENV["PATH"] = ORIGINAL_PATH
  Dir.chdir("/")
  FileTree.remove(ROOT)
end

def mkdir_p(dir)
  Cybertrain::CLI::Templates.mkdir_p(dir)
end

def program(path, body)
  mkdir_p(File.dirname(path))
  text = "#!/bin/sh\n#{body}"
  File.write(path, text)
  File.chmod(0o755, path)
end

# What the stand-in zig does: `version`, and `cc ... -o OUT`, which writes a
# program that succeeds.
ZIG = "if [ \"$1\" = version ]; then echo \"${FAKE_ZIG_VERSION:-0.15.2}\"; exit 0; fi\n" \
      "echo \"zig $*\" >> #{CALLS}\nout=\nwhile [ $# -gt 0 ]; do [ \"$1\" = -o ] && out=$2; shift; done\n" \
      "[ -z \"$out\" ] || { printf '#!/bin/sh\\nexit 0\\n' > \"$out\"; chmod +x \"$out\"; }\n"

# A zip holds what fake unzip makes: ziglang/ with zig, without the
# executable bit.
def write_fakes
  program("#{FAKE}/zigprog", ZIG)
  program("#{FAKE}/uname", "if [ \"$1\" = -m ]; then echo \"${FAKE_CPU:-x86_64}\"; else echo \"${FAKE_OS:-Linux}\"; fi\n")
  program("#{FAKE}/curl", "echo \"curl $*\" >> #{CALLS}\nwhile [ $# -gt 0 ]; do [ \"$1\" = -o ] && echo wheel > \"$2\"; shift; done\n")
  program("#{FAKE}/sha256sum", "echo \"${FAKE_SHA:-#{StaticToolchain::ZIG_X86_64_SHA256}}  $1\"\n")
  program("#{FAKE}/unzip", "mkdir -p \"$4/ziglang/lib/libc/musl\"\ncat #{FAKE}/zigprog > \"$4/ziglang/zig\"\n" \
                           "echo zig > \"$4/ziglang/LICENSE\"\necho musl > \"$4/ziglang/lib/libc/musl/COPYRIGHT\"\n")
  program("#{FAKE}/git", <<~SH)
    echo "git $*" >> #{CALLS}
    if [ "$1" = clone ]; then
      for d in "$@"; do :; done
      mkdir -p "$d/packages/json" "$d/packages/ffi" "$d/lib"
      mkdir -p "$d/lib/textmark"; : > "$d/lib/textmark/sp_mark.c"; : > "$d/packages/json/sp_json.c"; : > "$d/packages/ffi/sp_ffi.c"; echo spinel > "$d/LICENSE"
      exit 0
    fi
    if [ "$1" = init ]; then mkdir -p "$3"; exit 0; fi
    dir=$2
    case "$3" in
    fetch) echo "$8" > "$dir/fetched" ;;
    rev-parse)
      if [ "$4" = HEAD ]; then echo "${FAKE_SPINEL_HEAD:-abc123def}4567"; exit 0; fi
      if [ "$(basename "$dir")" = "$FAKE_BAD" ]; then echo 0000; else cat "$dir/fetched"; fi ;;
    checkout)
      [ "$(basename "$dir")" != "$FAKE_INTERRUPT" ] || exit 1
      mkdir -p "$dir/include/openssl"; : > "$dir/include/openssl/ssl.h"
      for f in LICENSE LICENSE.txt LICENSE.md libssl.a libcrypto.a libz.a zlib.h zconf.h sqlite3.h Configure; do
        echo "$(basename "$dir")" > "$dir/$f"
      done
      printf 'exit 0\\n' > "$dir/Configure"
      printf '#!/bin/sh\\nexit 0\\n' > "$dir/configure"; chmod +x "$dir/configure" ;;
    esac
  SH
  # make writes the goals that are files of Spinel's runtime.
  program("#{FAKE}/make", "echo \"make $*\" >> #{CALLS}\nfor g in \"$@\"; do case \"$g\" in *_responds_generated.h) ;; " \
                          "lib/*|packages/*) echo target > \"$g\" ;; esac; done\n")
  nil
end

# An installed Spinel, its release the pinned one: `bin/spinel` a link into
# lib/spinel as `make install` leaves it, with a runtime and an object of
# this machine's C library.
def write_spinel
  home = "#{ROOT}/spinel/lib/spinel"
  program("#{home}/spinel", "if [ \"$1\" = --version ]; then echo \"spinel #{Cybertrain::SPINEL_TAG} (${FAKE_REVISION:-abc123def}) " \
                            "[cc 13.3.0]\"; exit 0; fi\necho \"spinel $* CPATH=$CPATH CFLAGS=$CFLAGS\" >> #{CALLS}\n" \
                            "while [ $# -gt 0 ]; do [ \"$1\" = -o ] && cat \"#{ROOT}/${FAKE_BINARY:-static}.elf\" > \"$2\"; shift; done\n")
  program("#{home}/spin", "echo \"spin $* CC=$CC cache=$SPIN_NATIVE_CACHE CPATH=$CPATH CFLAGS=$CFLAGS\" >> #{CALLS}\n" \
                          "[ -z \"$FAKE_SPIN_FAILS\" ] || exit 1\necho \"--strict-require -I #{ROOT}/fw -I #{ROOT}/app\"\n")
  ["builtins", "include", "lib", "packages/json", "packages/ffi", "tools"].each { |dir| mkdir_p("#{home}/#{dir}") }
  ["lib/spinel_rt.h", "lib/spinel_rt_responds_generated.h", "lib/libspinel_rt.a", "lib/libspinel_cext_rt.a",
   "packages/json/sp_json.o", "packages/ffi/sp_ffi.o", "packages/json/json.rb"].each do |name|
    File.write("#{home}/#{name}", "host\n")
  end
  mkdir_p("#{ROOT}/spinel/bin")
  File.symlink("#{home}/spinel", "#{ROOT}/spinel/bin/spinel")
  File.symlink("#{home}/spin", "#{ROOT}/spinel/bin/spin")
  nil
end

# The start of a 64-bit little-endian ELF file, of program headers with
# these types: 1 is what is loaded, 3 names the interpreter (ld.so).
def write_elf(name, types, machine = 0x3e)
  bytes = [0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, machine, 0, 1, 0, 0, 0]
  bytes.concat(Array.new(8, 0)) # e_entry
  bytes.concat([64] + Array.new(7, 0)) # e_phoff
  bytes.concat(Array.new(14, 0)) # e_shoff, e_flags, e_ehsize
  bytes.concat([56, 0, types.size, 0] + Array.new(6, 0)) # e_phentsize, e_phnum
  types.each { |type| bytes.concat([type] + Array.new(55, 0)) }
  File.binwrite("#{ROOT}/#{name}.elf", bytes.pack("C*"))
  nil
end

# The start of a Mach-O file for arm64 that loads these libraries, after a
# command that is none's (LC_SEGMENT_64, whose first bytes are a name).
def macho(libraries)
  commands = [[0x19, 0, 0, 0, 24, 0, 0, 0] + Array.new(16, 0x5f)]
  libraries.each do |library|
    text = "#{library}\0"
    text += "\0" until text.bytesize % 8 == 0
    commands << [0x0c, 0, 0, 0, 24 + text.bytesize, 0, 0, 0, 24, 0, 0, 0] + Array.new(12, 0) + text.bytes
  end
  header = [0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0, commands.size, 0, 0, 0] + Array.new(12, 0)
  commands.each { |command| header.concat(command) }
  header.pack("C*")
end

# One for arm64 whose one segment has a list of thread-local variables, then
# those with a value and those without at these addresses.
def threaded(data, zeroed)
  names = ["__thread_vars", "__thread_data", "__thread_bss"]
  places = [8, data, zeroed]
  segment = [0x19, 0, 0, 0, 72 + (80 * 3), 1, 0, 0] + Array.new(56, 0) + [3, 0, 0, 0] + Array.new(4, 0)
  names.each_with_index do |name, i|
    segment.concat(name.bytes + Array.new(32 - name.size, 0) + [places[i], 0, 0, 0, 1, 0, 0, 0] + Array.new(40, 0))
  end
  header = [0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0] + Array.new(12, 0)
  (header + segment).pack("C*")
end

def write_app
  mkdir_p("#{ROOT}/app/bin")
  mkdir_p("#{ROOT}/fw")
  File.write("#{ROOT}/app/spin.toml", "[package]\nname = \"shop\"\nversion = \"0.1.0\"\n")
  File.write("#{ROOT}/fw/spin.toml", "[package]\nname = \"cybertrain\"\nversion = \"0.0.1\"\n")
  nil
end

write_fakes
write_spinel
write_elf("static", [1, 1])
write_elf("dynamic", [1, 3, 1])
write_elf("arm64", [1, 1], 183)
File.write("#{ROOT}/text.elf", "not a program\n")
write_app
Dir.chdir("#{ROOT}/app")

def reset(home)
  ENV["PATH"] = "#{FAKE}:#{ROOT}/spinel/bin:#{ORIGINAL_PATH}"
  ENV["CYBERTRAIN_HOME"] = "#{ROOT}/#{home}"
  ENV["CYBERTRAIN_SPINEL_HOME"] = ""
  ENV["CYBERTRAIN_ZIG"] = ""
  ENV["CYBERTRAIN_KEEP_SRC"] = ""
  ["FAKE_OS", "FAKE_CPU", "FAKE_SHA", "FAKE_BAD", "FAKE_INTERRUPT"].each { |name| ENV[name] = "" }
  ENV["FAKE_SPINEL_HEAD"] = ""
  ENV["FAKE_ZIG_VERSION"] = ""
  ENV["FAKE_SPIN_FAILS"] = ""
  ENV["FAKE_REVISION"] = ""
  ENV["FAKE_BINARY"] = ""
  clear_calls
end

def clear_calls
  File.write(CALLS, "")
  nil
end

def calls
  File.read(CALLS)
end

# What the code under test prints names directories and the Spinel release,
# which differ by machine and by release: it goes to the file OUT (its
# children's output too), which the tests read (printed).
OUT = "#{ROOT}/out"

def hide_output
  $stdout.flush
  saved = $stdout.dup
  $stdout.reopen(OUT, "w")
  saved
end

def show_output(saved)
  $stdout.flush
  $stdout.reopen(saved)
  saved.close
  nil
end

def printed
  File.read(OUT)
end

def ensure_quietly
  saved = hide_output
  done = false
  begin
    done = StaticToolchain.ensure!(TARGET)
  ensure
    show_output(saved)
  end
  done
end

def build_quietly(runner, static)
  saved = hide_output
  code = 1
  begin
    code = Cybertrain::CLI::Build.run(".", "shop", runner, true, static)
  ensure
    show_output(saved)
  end
  code
end

def command_quietly(argv)
  saved = hide_output
  code = -1
  begin
    code = Cybertrain::CLI.run(argv)
  ensure
    show_output(saved)
  end
  code
end

test "a static build is for this machine, or for a target --target= names" do
  reset("home")
  assert_equal TARGET, StaticToolchain.target
  assert_equal "Linux on x86_64", StaticToolchain.target_label(TARGET)
  assert_equal "", StaticToolchain.unsupported
  ENV["FAKE_CPU"] = "arm64"
  assert_equal "aarch64-linux-musl", StaticToolchain.target
  ENV["FAKE_OS"] = "Darwin"
  assert_equal "aarch64-macos", StaticToolchain.target
  assert_equal "", StaticToolchain.unsupported
  ENV["FAKE_CPU"] = "riscv64"
  ENV["FAKE_OS"] = ""
  assert_equal "static binaries cannot be built on Linux on riscv64: Linux and macOS on x86_64 and arm64 are supported",
               StaticToolchain.unsupported
  ENV["FAKE_CPU"] = ""
  ENV["FAKE_OS"] = "FreeBSD"
  assert_includes StaticToolchain.unsupported, "static binaries cannot be built on FreeBSD on x86_64: "

  assert_equal ["linux-x86_64", "linux-arm64", "macos-arm64", "macos-x86_64"], StaticToolchain.target_names
  targets = StaticToolchain.target_names.map { |name| StaticToolchain.target_named(name) }
  assert_equal ["x86_64-linux-musl", "aarch64-linux-musl", "aarch64-macos", "x86_64-macos"], targets
  assert_equal StaticToolchain.target_names, targets.map { |target| StaticToolchain.target_name(target) }
  assert_equal ["Linux on x86_64", "Linux on arm64", "macOS 13.0 or later on Apple silicon", "macOS 13.0 or later on Intel"],
               targets.map { |target| StaticToolchain.target_label(target) }
  assert_equal "", StaticToolchain.target_named("windows-x86_64")
end

test "zig's words are the target's: a static musl one for Linux, the oldest macOS for macOS" do
  assert_equal TARGET, StaticToolchain.zig_target(TARGET)
  assert_equal "aarch64-macos.13.0", StaticToolchain.zig_target("aarch64-macos")
  assert_includes StaticToolchain.cc_options(TARGET), " -static "
  refute StaticToolchain.cc_options("aarch64-macos").include?("-static")
  assert StaticToolchain.openssl_words("aarch64-linux-musl").start_with?("linux-aarch64 no-shared ")
  assert StaticToolchain.openssl_words("aarch64-macos").start_with?("darwin64-arm64 no-shared ")
  assert StaticToolchain.openssl_words("x86_64-macos").start_with?("darwin64-x86_64 no-shared ")
end

test "each machine has its own wheel, by address and SHA-256" do
  reset("home")
  sums = Array.new(0) { "" }
  [["", "", "_x86_64.whl"], ["", "arm64", "_aarch64.whl"], ["Darwin", "", "macosx_12_0_x86_64.whl"],
   ["Darwin", "arm64", "macosx_12_0_arm64.whl"]].each do |machine|
    ENV["FAKE_OS"] = machine[0]
    ENV["FAKE_CPU"] = machine[1]
    wheel = StaticToolchain.zig_wheel
    assert wheel[0].start_with?("https://files.pythonhosted.org/packages/")
    assert wheel[0].end_with?(machine[2])
    assert_includes wheel[0], "ziglang-#{StaticToolchain::ZIG_VERSION}-"
    refute wheel[1].match(/\A[0-9a-f]{64}\z/).nil?
    sums << wheel[1]
  end
  assert_equal 4, sums.uniq.size
end

test "the directory is named after the Spinel release and the digest of every pin" do
  reset("home")
  pins = StaticToolchain.pins(TARGET)
  [Cybertrain::SPINEL_TAG, StaticToolchain::ZIG_X86_64_SHA256, StaticToolchain::OPENSSL_COMMIT,
   StaticToolchain::ZLIB_COMMIT, StaticToolchain::SQLITE_COMMIT, StaticToolchain::SQLITE_OPTIONS,
   StaticToolchain::OPENSSL_OPTIONS, StaticToolchain::CC_OPTIONS].each { |pin| assert_includes pins, pin }
  key = StaticToolchain.key(TARGET)
  assert key.start_with?("#{Cybertrain::SPINEL_TAG}-")
  assert_equal Cybertrain::SPINEL_TAG.size + 13, key.size
  assert_equal "#{ROOT}/home/static/#{TARGET}/#{key}", StaticToolchain.prefix(TARGET)
  refute key == StaticToolchain.key("aarch64-linux-musl")
  # Another build of the same release has another directory.
  assert_includes pins, "spinel #{Cybertrain::SPINEL_TAG} abc123def\n"
  ENV["FAKE_REVISION"] = "abc123de0"
  refute key == StaticToolchain.key(TARGET)
end

test "missing build tools are named before anything is downloaded" do
  reset("missing")
  mkdir_p("#{ROOT}/few")
  ["uname", "git"].each { |name| program("#{ROOT}/few/#{name}", "exec #{FAKE}/#{name} \"$@\"\n") }
  ENV["PATH"] = "#{ROOT}/few"
  missing = StaticToolchain.missing_tools
  refute missing.include?("git")
  ["make", "curl", "sha256sum (or shasum)", StaticToolchain::PERL_REQUIREMENT, StaticToolchain::UNZIP_REQUIREMENT].each do |name|
    assert_includes missing, name
  end
  refute ensure_quietly
  ENV["PATH"] = ORIGINAL_PATH
  refute File.exist?("#{ROOT}/missing")
  assert_includes printed, "error: cannot set up static builds: missing make, curl, sha256sum (or shasum), perl "
  assert_equal "", calls
  assert StaticToolchain.tool_hints.size >= 1
end

test "a wheel unpacks with unzip, else python3, else bsdtar" do
  reset("home")
  assert_equal "unzip -q '/a.whl' -d '/d'", StaticToolchain.unzip_command("/a.whl", "/d")
  ["bsdtar", "python3"].each { |name| program("#{ROOT}/#{name}/#{name}", "exit 0\n") }
  ENV["PATH"] = "#{ROOT}/python3:#{ROOT}/bsdtar"
  assert_equal "python3 -I -m zipfile -e '/a.whl' '/d'", StaticToolchain.unzip_command("/a.whl", "/d")
  ENV["PATH"] = "#{ROOT}/bsdtar"
  assert_equal "bsdtar -xf '/a.whl' -C '/d'", StaticToolchain.unzip_command("/a.whl", "/d")
  ENV["PATH"] = ORIGINAL_PATH
end

test "the first static build installs the target's directory, the stamp last; the next finds it" do
  reset("home")
  refute StaticToolchain.complete?(TARGET)
  assert ensure_quietly
  into = StaticToolchain.prefix(TARGET)
  assert StaticToolchain.complete?(TARGET)
  assert_equal "#{StaticToolchain.pins(TARGET)}\n", File.read("#{into}/.cybertrain-complete")
  log = calls
  assert_includes log, "curl -fsSL --proto =https -o #{StaticToolchain.src_dir(TARGET)}/zig.whl #{StaticToolchain::ZIG_X86_64_URL}\n"
  [StaticToolchain::OPENSSL_COMMIT, StaticToolchain::ZLIB_COMMIT, StaticToolchain::SQLITE_COMMIT].each do |commit|
    assert_includes log, " #{commit}\n"
  end
  assert_includes log, "git clone -q --depth 1 --branch #{Cybertrain::SPINEL_TAG} "
  ["libssl.a", "libcrypto.a", "libz.a"].each { |name| assert File.file?("#{into}/lib/#{name}") }
  licenses = ["musl", "openssl", "spinel", "sqlite", "zig", "zlib"]
  assert_equal licenses, licenses.map { |name| File.read("#{into}/licenses/#{name}.txt").strip }
  # The sources go; the lock too.
  refute File.exist?(StaticToolchain.src_dir(TARGET))
  assert_equal "", Cybertrain::CLI::Toolchain.lock_pid
  # Nothing runs the second time.
  clear_calls
  assert ensure_quietly
  assert_equal "", calls
end

test "its Spinel is the installed one with the runtime compiled again, and no object of this machine's" do
  reset("home")
  tree = "#{StaticToolchain.prefix(TARGET)}/spinel"
  ["spin", "spinel", "lib/spinel_rt.h", "packages/json/json.rb"].each { |name| assert File.file?("#{tree}/#{name}") }
  refute File.symlink?("#{tree}/spinel")
  ["lib/libspinel_rt.a", "lib/libspinel_rt_mt.a", "packages/json/sp_json.o", "packages/json/sp_json_mt.o",
   "lib/sp_mark.o"].each do |name|
    assert_equal "target\n", File.read("#{tree}/#{name}")
  end
  refute File.exist?("#{tree}/lib/libspinel_cext_rt.a")
  refute File.exist?("#{tree}/packages/ffi/sp_ffi.o")
  # The installed one is only read.
  assert_equal "host\n", File.read("#{ROOT}/spinel/lib/spinel/lib/libspinel_rt.a")
  assert_equal "host\n", File.read("#{ROOT}/spinel/lib/spinel/packages/ffi/sp_ffi.o")
end

test "bin/cc runs zig for the target, with the words of a file first" do
  reset("home")
  cc = "#{StaticToolchain.prefix(TARGET)}/bin/cc"
  words = "#{ROOT}/words"
  File.write(words, "set -- '-ffile-prefix-map=/a b=.' \"$@\"\n")
  assert system("#{StaticToolchain::WORDS_ENV}=#{words} #{cc} -c x.c")
  line = calls
  assert line.start_with?("zig cc -target #{TARGET} #{StaticToolchain.cc_options(TARGET)} ")
  assert line.end_with?(" -ffile-prefix-map=/a b=. -c x.c\n")
  clear_calls
  assert system("#{cc} -c x.c")
  refute calls.include?("/a b")
end

test "a wheel with another SHA-256 stops the install and leaves nothing" do
  reset("bad_wheel")
  ENV["FAKE_SHA"] = "0" * 64
  refute ensure_quietly
  refute File.exist?(StaticToolchain.prefix(TARGET))
  refute File.exist?(StaticToolchain.src_dir(TARGET))
  assert_includes printed, "error: the zig wheel is not the pinned one: its SHA-256 is 0000"
  refute calls.include?("git ")
  assert_equal "", Cybertrain::CLI::Toolchain.lock_pid
end

test "sources at another commit stop the install before anything is built, and leave nothing" do
  reset("bad_commit")
  ["openssl", "zlib", "sqlite"].each do |name|
    ENV["FAKE_BAD"] = name
    clear_calls
    refute ensure_quietly
    assert_includes printed, "error: #{name} is not the pinned one: its commit is 0000, not "
    refute calls.include?("make ")
    refute File.exist?(StaticToolchain.prefix(TARGET))
    refute File.exist?(StaticToolchain.src_dir(TARGET))
  end
  ENV["FAKE_BAD"] = ""
  # Spinel's sources must be those of the spinel in use.
  ENV["FAKE_SPINEL_HEAD"] = "fff999fff"
  refute ensure_quietly
  refute File.exist?(StaticToolchain.prefix(TARGET))
  ENV["FAKE_SPINEL_HEAD"] = ""
  # And a Spinel that does not say which it is cannot be compared.
  ENV["FAKE_REVISION"] = "unknown"
  clear_calls
  refute ensure_quietly
  assert_includes printed, "error: a static build needs the sources of the Spinel in use, and #{ROOT}/spinel/lib/spinel/spinel " \
                           "does not say which revision it was built from"
  assert_equal "", calls
  refute File.exist?(StaticToolchain.prefix(TARGET))
  assert_equal "955e161b", StaticToolchain.revision_of("spinel 2026.12.22.1 (955e161b) [gcc 13.3.0 (cc)]")
  assert_equal "", StaticToolchain.revision_of("spinel 2026.12.22.1 (unknown)")
end

test "a failed step leaves nothing that counts, and the next build starts over" do
  reset("interrupted")
  ENV["FAKE_INTERRUPT"] = "sqlite"
  refute ensure_quietly
  assert_includes printed, "error: static builds: check out sqlite failed; the last lines of "
  refute StaticToolchain.complete?(TARGET)
  # What a killed install leaves: files and no stamp.
  mkdir_p("#{StaticToolchain.prefix(TARGET)}/lib")
  File.write("#{StaticToolchain.prefix(TARGET)}/lib/half.a", "half")
  refute StaticToolchain.complete?(TARGET)
  ENV["FAKE_INTERRUPT"] = ""
  assert ensure_quietly
  refute File.exist?("#{StaticToolchain.prefix(TARGET)}/lib/half.a")
end

test "a finished install names the target's other finished ones, and removes nothing" do
  reset("older")
  parent = "#{ROOT}/older/static/#{TARGET}"
  other_target = "#{ROOT}/older/static/aarch64-linux-musl/2020.1.1-abc"
  ["#{parent}/2020.1.1-abc", "#{parent}/2021.1.1-def", "#{parent}/foreign", "#{parent}/unfinished", other_target].each { |dir| mkdir_p(dir) }
  File.write("#{parent}/2020.1.1-abc/.cybertrain-complete", "recipe 1\ntarget #{TARGET}\n")
  File.write("#{parent}/2021.1.1-def/.cybertrain-complete", "recipe 1\n")
  File.write("#{other_target}/.cybertrain-complete", "recipe 1\n")
  File.write("#{parent}/foreign/.cybertrain-complete", "something else\n")
  assert ensure_quietly
  assert_includes printed, "can be deleted when no application builds with them: #{parent}/2020.1.1-abc, #{parent}/2021.1.1-def\n"
  assert_equal ["2020.1.1-abc", "2021.1.1-def", "foreign", "unfinished", StaticToolchain.key(TARGET)].sort, Dir.children(parent).sort
  assert File.directory?(other_target)
  assert StaticToolchain.complete?(TARGET)
end

test "CYBERTRAIN_ZIG is used instead of the download, and only at the pinned version" do
  reset("own_zig")
  program("#{ROOT}/own/zig", ZIG)
  mkdir_p("#{ROOT}/own/lib/libc/musl")
  File.write("#{ROOT}/own/LICENSE", "own\n")
  File.write("#{ROOT}/own/lib/libc/musl/COPYRIGHT", "musl\n")
  ENV["CYBERTRAIN_ZIG"] = "#{ROOT}/own/zig"
  ENV["FAKE_ZIG_VERSION"] = "0.16.0"
  assert_equal "CYBERTRAIN_ZIG=#{ROOT}/own/zig is zig 0.16.0; static binaries are built with zig #{StaticToolchain::ZIG_VERSION} " \
               "(unset CYBERTRAIN_ZIG to let cybertrain download it)", StaticToolchain.given_zig_problem
  refute ensure_quietly
  assert_equal "", calls
  ENV["FAKE_ZIG_VERSION"] = ""
  assert ensure_quietly
  refute calls.include?("curl ")
  assert_equal "own\n", File.read("#{StaticToolchain.prefix(TARGET)}/licenses/zig.txt")
  # Unset again, there is none in the home.
  ENV["CYBERTRAIN_ZIG"] = ""
  refute StaticToolchain.complete?(TARGET)
  ENV["CYBERTRAIN_ZIG"] = "#{ROOT}/none"
  assert_includes StaticToolchain.given_zig_problem, "is not a zig that runs"
end

test "an allocator in spin.toml is refused by name" do
  reset("home")
  assert_equal "", StaticBuild.problem(".")
  mkdir_p("alloc")
  File.write("alloc/spin.toml", "[package]\nname = \"a\"\n# allocator = \"jemalloc\"\n")
  assert_equal "", StaticBuild.problem("alloc")
  File.write("alloc/spin.toml", "[package]\nname = \"a\"\nallocator = \"system\"\n")
  assert_equal "", StaticBuild.problem("alloc")
  File.write("alloc/spin.toml", "[package]\nname = \"a\"\nallocator = \"jemalloc\" # faster\n\n[other]\nallocator = \"x\"\n")
  assert_equal "a static binary cannot have allocator = \"jemalloc\" (spin.toml): it holds no such library; " \
               "comment the line out to build with --static or --target", StaticBuild.problem("alloc")
end

test "a C extension among the packages and a require of ffi are refused, naming them" do
  reset("home")
  mkdir_p("#{ROOT}/native/bin")
  File.write("#{ROOT}/native/spin.toml", "[package]\nname = \"native\"\n")
  File.write("#{ROOT}/native/bin/native.rb", "require \"lib\"\n")
  File.write("#{ROOT}/fw/lib.rb", "# require \"ffi\"\n")
  assert_equal "", StaticBuild.native_problem("#{ROOT}/native", "native")
  File.write("#{ROOT}/fw/lib.rb", "require \"ffi\"\n")
  assert_equal "a static binary cannot have \"ffi\", which #{ROOT}/fw/lib.rb requires: it calls shared libraries " \
               "opened at run time",
               StaticBuild.native_problem("#{ROOT}/native", "native")
  File.delete("#{ROOT}/fw/lib.rb")
  refused = "a static binary cannot have cybertrain (#{ROOT}/fw): it is a C extension, which such a binary has no runtime for"
  mkdir_p("#{ROOT}/fw/ext/fast")
  File.write("#{ROOT}/fw/ext/fast/extconf.rb", "")
  assert_equal refused, StaticBuild.native_problem("#{ROOT}/native", "native")
  FileTree.remove("#{ROOT}/fw/ext")
  manifest = File.read("#{ROOT}/fw/spin.toml")
  File.write("#{ROOT}/fw/spin.toml", "#{manifest}\n[[cext]]\nsources = [\"fast.c\"]\n")
  assert_equal refused, StaticBuild.native_problem("#{ROOT}/native", "native")
  File.write("#{ROOT}/fw/spin.toml", manifest)
end

test "the binary is told that it is static, and the licenses of the libraries in it" do
  reset("home")
  mkdir_p("#{ROOT}/parts/cybertrain")
  File.write("#{ROOT}/parts/cybertrain/static_parts.rb", StaticBuild.parts_source(StaticToolchain.prefix(TARGET), TARGET))
  File.write("#{ROOT}/parts/main.rb", "require \"cybertrain/static_parts\"\n" \
                                      "print Cybertrain::StaticParts::LINKED, Cybertrain::StaticParts::OPENS_LIBRARIES, " \
                                      "Cybertrain::StaticParts::NOTICES\n")
  assert system("ruby -I #{ROOT}/parts #{ROOT}/parts/main.rb > #{ROOT}/parts/out")
  assert_equal "truefalse== OpenSSL\n\nopenssl\n\n== zlib\n\nzlib\n\n== SQLite\n\nsqlite\n\n" \
               "== musl (the C library)\n\nmusl\n\n== zig (compiler-rt)\n\nzig\n\n", File.read("#{ROOT}/parts/out")
  # On macOS the C library is the machine's, and a library can be opened.
  macos = StaticBuild.parts_source(StaticToolchain.prefix(TARGET), "aarch64-macos")
  assert_includes macos, "OPENS_LIBRARIES = true\n"
  refute macos.include?("== musl")
end

test "source paths are mapped to the application, the packages and Spinel, the inner directory last" do
  reset("home")
  mkdir_p("vendor/fw")
  File.write("vendor/fw/spin.toml", "[package]\nname = \"vendored\"\n")
  File.symlink("#{ROOT}/fw", "#{ROOT}/link")
  app = "#{ROOT}/app"
  maps = StaticBuild.prefix_maps(app, ["#{ROOT}/link", "#{app}/vendor/fw", app], "/st")
  assert_equal ["/st=cybertrain-static", "/st/spinel=spinel", "#{ROOT}/fw=cybertrain", "#{app}=.", "#{app}/=",
                "#{ROOT}/link=cybertrain", "#{app}/vendor/fw=vendored"].sort, maps.sort
  assert_equal maps.map { |map| map.index("=") }.sort, maps.map { |map| map.index("=") }
  assert_equal "set -- '-ffile-prefix-map=/a b=.' '-ffile-prefix-map=/it'\\''s=x' \"$@\"\n",
               StaticBuild.c_words(["/a b=.", "/it's=x"])
  assert StaticBuild.mappable?(maps)
  saved = hide_output
  odd = StaticBuild.mappable?(["/a=b/app=."])
  show_output(saved)
  refute odd
  assert printed.end_with?("a directory whose path contains '=': /a=b/app\n")
end

# The C below has the shapes of the pinned Spinel's output.
test "the paths Spinel's own mapping leaves in the C are rewritten, an application's strings are not" do
  reset("home")
  File.write("maps", "/w/app=.\n/w/app/=\n/w/fw=cybertrain\n/w/\u00e9=e\n")
  File.write("paths.pl", StaticBuild::REST_OF_PATHS)
  File.write("in.c", <<~'C')
    static const sp_LoadCand sp_load_candidates[] = {{(&("\xff" "/w/app/gen/app")[1]), NULL, &sp_loaded_1, f, 1}, {(&("\xff" "/w/fw/x")[1]), (&("\xff" "fw/x")[1]), &sp_loaded_2, g, 1}, {NULL, NULL, NULL, NULL} };
    { const char *_wt = sp_upl_warn_text((&("\xff" "/w/app/app/a.rb:3: warning: ")[1]), sp_box_str((&("\xff" "/w/app/uploads:3: warning: ")[1]))); }
    { int _uM1 = sp_upl_call(({ static const char *const _uL1[] = { (&("\xff" "/w/fw/b.rb:12: warning: ")[1]), (&("\xff" "/w/app/c.rb:1: warning: ")[1]) }; f("/w/app/x:1: warning: "); }), 2); }
    { const char *_wt = sp_upl_warn_text((&("\xff" "/w/\303\251/c.rb:1: warning: ")[1]), _t1); }
    static const struct { sp_str_hdr h; unsigned char m; char d[32]; } _fzl_3a80fe2f = { { 0, 32, 31, 0x4660bbe43f2dee2eULL }, 0xf1, "see /w/app/README:3: warning: " };
    static const struct { sp_str_hdr h; unsigned char m; char d[28]; } _fzl_47083426 = { { 0, 28, 27, 0xb787f706af6889cfULL }, 0xf1, "/w/app/README:3: warning: " };
    { static const char *const _lp[] = {(&("\xff" "/w/fw")[1]), (&("\xff" "/w/app")[1])}; g("/w/fw"); }
    sp_require_search(n, sp_load_candidates, sp_nload_candidates, (&("\xff" "/w/app/lib")[1]), 1, 1, sp_Kernel_require_relative); g("/w/app/x");
    sp_require_search(n, (const sp_LoadCand[]){{(&("\xff" "/w/app/lib/a")[1]), NULL, &sp_loaded_3, f}}, 1, (&("\xff" "/w/app/bin")[1]), 1, 0, sp_Kernel_require_relative);
    puts("/w/app/db");
  C
  assert system("perl paths.pl maps in.c")
  assert_equal <<~'C', File.read("in.c")
    static const sp_LoadCand sp_load_candidates[] = {{(&("\xff" "/cybertrain-build/app/gen/app")[1]), NULL, &sp_loaded_1, f, 1}, {(&("\xff" "/cybertrain-build/packages/cybertrain/x")[1]), (&("\xff" "fw/x")[1]), &sp_loaded_2, g, 1}, {NULL, NULL, NULL, NULL} };
    { const char *_wt = sp_upl_warn_text((&("\xff" "app/a.rb:3: warning: ")[1]), sp_box_str((&("\xff" "/w/app/uploads:3: warning: ")[1]))); }
    { int _uM1 = sp_upl_call(({ static const char *const _uL1[] = { (&("\xff" "cybertrain/b.rb:12: warning: ")[1]), (&("\xff" "c.rb:1: warning: ")[1]) }; f("/w/app/x:1: warning: "); }), 2); }
    { const char *_wt = sp_upl_warn_text((&("\xff" "e/c.rb:1: warning: ")[1]), _t1); }
    static const struct { sp_str_hdr h; unsigned char m; char d[32]; } _fzl_3a80fe2f = { { 0, 32, 31, 0x4660bbe43f2dee2eULL }, 0xf1, "see /w/app/README:3: warning: " };
    static const struct { sp_str_hdr h; unsigned char m; char d[28]; } _fzl_47083426 = { { 0, 28, 27, 0xb787f706af6889cfULL }, 0xf1, "/w/app/README:3: warning: " };
    { static const char *const _lp[] = {(&("\xff" "/cybertrain-build/packages/cybertrain")[1]), (&("\xff" "/cybertrain-build/app")[1])}; g("/w/fw"); }
    sp_require_search(n, sp_load_candidates, sp_nload_candidates, (&("\xff" "/cybertrain-build/app/lib")[1]), 1, 1, sp_Kernel_require_relative); g("/w/app/x");
    sp_require_search(n, (const sp_LoadCand[]){{(&("\xff" "/cybertrain-build/app/lib/a")[1]), NULL, &sp_loaded_3, f}}, 1, (&("\xff" "/cybertrain-build/app/bin")[1]), 1, 0, sp_Kernel_require_relative);
    puts("/w/app/db");
  C
end

# /app is the usual directory in a container, and a short one comes again
# in the names below it.
test "a path is rewritten once, at its start and at the end of a name" do
  reset("home")
  File.write("maps", "/app=.\n/app/=\n/app/vendor/fw=fw\n")
  File.write("paths.pl", StaticBuild::REST_OF_PATHS)
  File.write("in.c", <<~'C')
    static const sp_LoadCand sp_load_candidates[] = {{(&("\xff" "/app/lib/app/x")[1]), NULL, &sp_loaded_1, f, 1}, {(&("\xff" "/app/lib/application_x")[1]), NULL, &sp_loaded_2, g, 1}, {(&("\xff" "/appliance/tax")[1]), NULL, &sp_loaded_3, h, 1}, {(&("\xff" "/app/vendor/fw/app/x")[1]), NULL, &sp_loaded_4, h, 1}, {(&("\xff" "/app/vendor/fw2/x")[1]), NULL, &sp_loaded_5, h, 1}};
    { static const char *const _lp[] = {(&("\xff" "/app")[1]), (&("\xff" "/app/vendor/fw")[1]), (&("\xff" "/app/lib/app")[1]), (&("\xff" "/appliance")[1])}; }
    sp_require_search(n, c, 1, (&("\xff" "/app/lib/app")[1]), 1, 1, sp_Kernel_require_relative);
    sp_require_search(n, c, 1, (&("\xff" "/app")[1]), 1, 1, sp_Kernel_require_relative);
    sp_upl_warn_text((&("\xff" "/app/app/app/a.rb:3: warning: ")[1]), _t1); sp_upl_warn_text((&("\xff" "/appliance/tax.rb:3: warning: ")[1]), _t1);
  C
  assert system("perl paths.pl maps in.c")
  assert_equal <<~'C', File.read("in.c")
    static const sp_LoadCand sp_load_candidates[] = {{(&("\xff" "/cybertrain-build/app/lib/app/x")[1]), NULL, &sp_loaded_1, f, 1}, {(&("\xff" "/cybertrain-build/app/lib/application_x")[1]), NULL, &sp_loaded_2, g, 1}, {(&("\xff" "/appliance/tax")[1]), NULL, &sp_loaded_3, h, 1}, {(&("\xff" "/cybertrain-build/packages/fw/app/x")[1]), NULL, &sp_loaded_4, h, 1}, {(&("\xff" "/cybertrain-build/app/vendor/fw2/x")[1]), NULL, &sp_loaded_5, h, 1}};
    { static const char *const _lp[] = {(&("\xff" "/cybertrain-build/app")[1]), (&("\xff" "/cybertrain-build/packages/fw")[1]), (&("\xff" "/cybertrain-build/app/lib/app")[1]), (&("\xff" "/appliance")[1])}; }
    sp_require_search(n, c, 1, (&("\xff" "/cybertrain-build/app/lib/app")[1]), 1, 1, sp_Kernel_require_relative);
    sp_require_search(n, c, 1, (&("\xff" "/cybertrain-build/app")[1]), 1, 1, sp_Kernel_require_relative);
    sp_upl_warn_text((&("\xff" "app/app/a.rb:3: warning: ")[1]), _t1); sp_upl_warn_text((&("\xff" "/appliance/tax.rb:3: warning: ")[1]), _t1);
  C
end

# Runs the compile step's script; gen's is a stand-in's business.
class CliStaticRunner < Cybertrain::CLI::Build::Runner
  attr_reader :steps

  def initialize
    @steps = Array.new(0) { "" }
  end

  def run_step(root, command)
    @steps << command
    return true if command.start_with?("./build/bin/gen")

    Cybertrain::CLI::Build.run_in(root, command)
  end

  def tool_fresh?(root, tool)
    true
  end
end

test "a static build compiles with the target's Spinel into its own directory and leaves build/bin alone" do
  reset("home")
  app = "#{ROOT}/app"
  into = StaticToolchain.prefix(TARGET)
  # This machine's headers are not the target's.
  ENV["CPATH"] = "/host/include"
  ENV["CFLAGS"] = "-march=native"
  mkdir_p("build/bin")
  File.write("build/bin/shop", "ordinary\n")
  runner = CliStaticRunner.new
  assert_equal 0, build_quietly(runner, TARGET)
  ENV.delete("CPATH")
  ENV.delete("CFLAGS")
  assert_equal ["./build/bin/gen --embed-views --embed-public", "sh build/static/#{TARGET}/build.sh", "./build/bin/gen"],
               runner.steps
  assert_equal File.binread("#{ROOT}/static.elf"), File.binread("dist/shop")
  assert_equal "ordinary\n", File.read("build/bin/shop")
  assert_includes calls, "spin flags CC=#{into}/bin/cc cache=#{into}/packages CPATH= CFLAGS=\n"
  line = calls.split("\n").find { |text| text.start_with?("spinel ") }.to_s
  assert line.start_with?("spinel #{app}/bin/shop.rb -I #{app}/build/static/#{TARGET}/ruby --strict-require " \
                          "-I #{ROOT}/fw -I #{app} --cc=#{into}/bin/cc ")
  assert_includes line, " --file-prefix-map #{app}/= "
  assert line.end_with?(" -o #{app}/build/static/#{TARGET}/shop CPATH= CFLAGS=")
  refute File.exist?("build/static/#{TARGET}/cache")
  assert_includes printed, "dist/shop is static: it runs on Linux on x86_64, whatever the distribution, " \
                           "and needs no shared library\nrun:  cd dist"
end

test "an ordinary build after a static one ships build/bin's binary, and the reverse" do
  reset("home")
  assert_equal 0, build_quietly(CliStaticRunner.new, TARGET)
  assert_equal File.binread("#{ROOT}/static.elf"), File.binread("dist/shop")
  ordinary = CliStaticRunner.new
  program("#{ROOT}/ordinary/spin", "[ \"$1\" = build ] && echo ordinary > build/bin/shop\nexit 0\n")
  ENV["PATH"] = "#{ROOT}/ordinary:#{ENV["PATH"]}"
  assert_equal 0, build_quietly(ordinary, "")
  assert_equal "spin build shop", ordinary.steps[1]
  assert_equal "ordinary\n", File.read("dist/shop")
  refute printed.include?("static")
  assert_equal 0, build_quietly(CliStaticRunner.new, TARGET)
  assert_equal File.binread("#{ROOT}/static.elf"), File.binread("dist/shop")
end

test "a binary that names an interpreter, or is no ELF file, is not shipped as static" do
  reset("home")
  FileTree.remove("dist")
  ENV["FAKE_BINARY"] = "dynamic"
  assert_equal 1, build_quietly(CliStaticRunner.new, TARGET)
  assert_includes printed, "error: build/static/#{TARGET}/shop is not static: it asks for a dynamic loader"
  refute printed.include?("dist/shop is static")
  refute File.exist?("dist")
  ENV["FAKE_BINARY"] = "text"
  assert_equal 1, build_quietly(CliStaticRunner.new, TARGET)
  assert_includes printed, "error: build/static/#{TARGET}/shop is not static: it is not a 64-bit ELF program"
  refute File.exist?("dist")
end

test "a program for macOS may load the system's libraries and no other" do
  arm64 = "aarch64-macos"
  libsystem = "/usr/lib/libSystem.B.dylib"
  assert_equal "", StaticBuild.macho_problem(macho([libsystem]), arm64)
  assert_equal "", StaticBuild.macho_problem(macho([libsystem, "/System/Library/Frameworks/Security.framework/Security"]), arm64)
  assert_equal "it asks for /opt/homebrew/opt/openssl@3/lib/libssl.3.dylib",
               StaticBuild.macho_problem(macho([libsystem, "/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib"]), arm64)
  assert_equal "it asks for @rpath/libz.dylib", StaticBuild.macho_problem(macho(["@rpath/libz.dylib"]), arm64)
  assert_equal "it is for another CPU", StaticBuild.macho_problem(macho([libsystem]), "x86_64-macos")
  assert_equal "its load commands cannot be read", StaticBuild.macho_problem(macho([libsystem]).byteslice(0, 60).to_s, arm64)
  assert_equal "it is not a 64-bit Mach-O program", StaticBuild.macho_problem(File.binread("#{ROOT}/static.elf"), arm64)
  assert_equal "", StaticBuild.macho_problem(threaded(0x10, 0x28), arm64)
  assert_equal "its thread-local data does not start at a multiple of 16", StaticBuild.macho_problem(threaded(0x18, 0x30), arm64)
end

test "--target= builds dist/NAME-OS-ARCH beside this machine's binary, with the one zig" do
  reset("home")
  target = "aarch64-linux-musl"
  saved = hide_output
  done = StaticToolchain.ensure!(target)
  show_output(saved)
  assert done
  # The wheel is there already; what is compiled on the way runs here, the
  # last check does not.
  refute calls.include?("curl ")
  into = StaticToolchain.prefix(target)
  assert_includes File.read("#{into}/bin/cc"), "#{StaticToolchain.zig_dir}/zig}\" cc -target #{target} "
  assert_includes File.read("#{into}/bin/build-cc"), " cc -target #{TARGET} "
  refute File.exist?("#{into}/include/mach-o/getsect.h")
  mkdir_p("#{ROOT}/mac")
  StaticToolchain.write_scripts("aarch64-macos", "#{ROOT}/mac")
  assert_includes File.read("#{ROOT}/mac/include/mach-o/getsect.h"), "getsectiondata("
  # What links gets the object that aligns the thread-local data.
  assert_includes File.read("#{ROOT}/mac/bin/cc"), "|| set -- \"$@\" #{ROOT}/mac/lib/thread_data.o ;;"
  refute File.read("#{into}/bin/cc").include?("thread_data")
  assert_equal "align thread-local data", StaticToolchain.build_steps("aarch64-macos", "/s", "/i")[0][0]
  assert_equal "build openssl", StaticToolchain.build_steps(target, "/s", "/i")[0][0]
  assert StaticToolchain.probe_command(TARGET, "/s", "env").end_with?(" && ./probe")
  assert StaticToolchain.probe_command(target, "/s", "env").end_with?(" -lpthread")

  mkdir_p("dist")
  File.write("dist/shop", "this machine's\n")
  ENV["FAKE_BINARY"] = "arm64"
  saved = hide_output
  code = Cybertrain::CLI::Build.run(".", "shop", CliStaticRunner.new, true, target, "-linux-arm64")
  show_output(saved)
  assert_equal 0, code
  assert_equal File.binread("#{ROOT}/arm64.elf"), File.binread("dist/shop-linux-arm64")
  assert_equal "this machine's\n", File.read("dist/shop")
  assert_includes printed, "dist/shop-linux-arm64 is static: it runs on Linux on arm64, whatever the distribution, " \
                           "and needs no shared library\nrun:  copy dist/shop-linux-arm64 there && ./shop-linux-arm64 migrate"
  # Another CPU's binary is not shipped under the target's name.
  ENV["FAKE_BINARY"] = ""
  saved = hide_output
  code = Cybertrain::CLI::Build.run(".", "shop", CliStaticRunner.new, true, target, "-linux-arm64")
  show_output(saved)
  assert_equal 1, code
  assert_includes printed, "error: build/static/#{target}/shop is not static: it is for another CPU"
  assert_equal "dist/shop-macos-arm64 runs on macOS 13.0 or later on Apple silicon and needs no library besides the system's",
               Cybertrain::CLI::Build.static_line("shop-macos-arm64", "aarch64-macos")
end

# ---- --desktop -----------------------------------------------------------

test "--desktop hands out one file: the binary for Linux, an archive of NAME.app for macOS" do
  reset("home")
  target = "aarch64-linux-musl"
  saved = hide_output
  done = StaticToolchain.ensure!(target)
  ENV["FAKE_BINARY"] = "arm64"
  code = Cybertrain::CLI::Build.run(".", "shop", CliStaticRunner.new, true, target, "-desktop-linux-arm64", true)
  show_output(saved)
  assert done
  assert_equal 0, code
  assert_equal File.binread("#{ROOT}/arm64.elf"), File.binread("dist/shop-desktop-linux-arm64")
  assert_includes printed, "dist/shop-desktop-linux-arm64       (the one file to hand out, for Linux on arm64)\n"
  parts = File.read("build/static/#{target}/ruby/cybertrain/static_parts.rb")
  assert_includes parts, "    DESKTOP = \"shop\"\n    SYSTEM = \"linux\"\n"
  assert_includes StaticBuild.parts_source(StaticToolchain.prefix(target), target), "    DESKTOP = \"\"\n"
  ENV["FAKE_BINARY"] = ""

  File.write("spin.toml", "[package]\nname = \"shop\"\nversion = \"1.2.3\"\n")
  path = DesktopBundle.assemble(".", "shop", "#{ROOT}/arm64.elf", "aarch64-macos", "shop-desktop-macos-arm64")
  assert_equal "dist/shop-desktop-macos-arm64.tar.gz", path
  mkdir_p("#{ROOT}/unpacked")
  assert system("tar -xzf #{path} -C #{ROOT}/unpacked")
  app = "#{ROOT}/unpacked/shop.app/Contents"
  assert_equal ["shop.app"], Dir.children("#{ROOT}/unpacked")
  assert_equal File.binread("#{ROOT}/arm64.elf"), File.binread("#{app}/MacOS/shop")
  assert File.executable?("#{app}/MacOS/shop")
  plist = File.read("#{app}/Info.plist")
  assert_includes plist, "<key>CFBundleExecutable</key>\n  <string>shop</string>"
  assert_includes plist, "<key>CFBundleShortVersionString</key>\n  <string>1.2.3</string>"
  assert_includes plist, "<key>CYBERTRAIN_DESKTOP_APP</key>"
  assert_equal MacSignature::RESOURCES, File.read("#{app}/_CodeSignature/CodeResources")
  listed = `tar -tvzf #{path}`
  assert listed.lines.all? { |line| line.include?(" 0/0 ") || line.include?(" 0      0 ") }, listed
  refute system("(#{DesktopBundle.archive_command("dist", "not there", "broken")}) 2> /dev/null")
  assert_equal [], Dir.children("dist").select { |entry| entry.start_with?(".") }
  assert_includes DesktopBundle.info_plist("a_b", "1"), "<string>local.a-b</string>"
end

# A small Mach-O program: __TEXT of two pages of 16 KB, __LINKEDIT with 112
# bytes and the linker's signature.
def little_program
  pack = ->(value, size) { MacSignature.little_bytes(value, size) }
  name = ->(text) { text.b + ("\0".b * (16 - text.size)) }
  segment = lambda do |label, offset, size|
    pack.call(MacSignature::SEGMENT, 4) + pack.call(72, 4) + name.call(label) + pack.call(4_294_967_296 + offset, 8) +
      pack.call(32_768, 8) + pack.call(offset, 8) + pack.call(size, 8) + pack.call(0, 8) + pack.call(0, 8)
  end
  head = "\xcf\xfa\xed\xfe".b + pack.call(0x0100000c, 4) + pack.call(0, 4) + pack.call(2, 4) + pack.call(3, 4) +
         pack.call(160, 4) + pack.call(0, 8)
  head << segment.call("__TEXT", 0, 32_768) << segment.call("__LINKEDIT", 32_768, 148)
  head << pack.call(MacSignature::SIGNATURE, 4) << pack.call(16, 4) << pack.call(32_880, 4) << pack.call(36, 4)
  head + ("x".b * (32_880 - head.bytesize)) + ("s".b * 36)
end

test "NAME.app's program is signed with its Info.plist, by no one" do
  program = little_program
  signed = MacSignature.sign(program, "local.shop", "the plist")
  # The limit, the pages of 16 KB and the length of the last segment.
  at = MacSignature.find(signed, MacSignature::SIGNATURE, "")
  size = MacSignature.little(signed, at + 12, 4)
  assert_equal 32_880 + size, signed.bytesize
  segment = MacSignature.find(signed, MacSignature::SEGMENT, "__LINKEDIT")
  assert_equal signed.bytesize - 32_768, MacSignature.little(signed, segment + 48, 8)
  assert_equal 16_384, MacSignature.little(signed, segment + 32, 8)

  blob = signed.byteslice(32_880, size).to_s
  assert_equal "fade0cc0", blob.byteslice(0, 4).to_s.unpack1("H*")
  directory = blob.byteslice(36, 300).to_s
  assert_equal "fade0c02", directory.byteslice(0, 4).to_s.unpack1("H*")
  assert_equal "local.shop\0", directory.byteslice(88, 11).to_s
  hashes = 88 + 11 + 96
  assert_equal Digest::SHA256.digest("the plist"), directory.byteslice(hashes - 32, 32).to_s
  assert_equal Digest::SHA256.digest(MacSignature::RESOURCES), directory.byteslice(hashes - 96, 32).to_s
  assert_equal Digest::SHA256.digest(signed.byteslice(0, 16_384).to_s), directory.byteslice(hashes, 32).to_s
  assert_equal Digest::SHA256.digest(signed.byteslice(32_768, 112).to_s), directory.byteslice(hashes + 64, 32).to_s
  assert_equal "fade0b0100000008", blob.byteslice(36 + hashes + 96 + 12, 8).to_s.unpack1("H*")
  # Without the linker's signature (Intel) it stays as it is.
  assert_equal "\xcf\xfa\xed\xfe".b + ("\0".b * 60), MacSignature.sign("\xcf\xfa\xed\xfe".b + ("\0".b * 60), "a", "b")
end

test "--desktop is refused for an application on MySQL, and with --no-embed-public" do
  mkdir_p("bin")
  File.write("bin/shop.rb", "require \"cybertrain/core/mysql\"\n")
  assert_equal "a desktop build keeps its data in SQLite, and bin/shop.rb requires the MySQL adapter",
               DesktopBundle.problem(".", "shop")
  File.write("bin/shop.rb", "require \"cybertrain\"\n")
  assert_equal "", DesktopBundle.problem(".", "shop")
  message = assert_raises("Cybertrain::CLI::InvalidArgument") do
    Cybertrain::CLI.run_build(["build", "--desktop", "--no-embed-public"], false)
  end
  assert_equal "--desktop makes one file, which has public/ in it", message
end

test "--target= takes one known name" do
  assert_equal "", Cybertrain::CLI.build_target_name(["--static"])
  assert_equal "macos-arm64", Cybertrain::CLI.build_target_name(["--static", "--target=macos-arm64"])
  message = assert_raises("Cybertrain::CLI::InvalidArgument") { Cybertrain::CLI.build_target_name(["--target=windows-x86_64"]) }
  assert_equal "no target 'windows-x86_64': --target=OS-ARCH is one of linux-x86_64, linux-arm64, macos-arm64, macos-x86_64", message
  message = assert_raises("Cybertrain::CLI::InvalidArgument") do
    Cybertrain::CLI.build_target_name(["--target=linux-arm64", "--target=macos-arm64"])
  end
  assert_includes message, "one --target= per build; "
end

test "a static build whose packages do not compile fails and does not ship the last binary" do
  reset("home")
  FileTree.remove("dist")
  ENV["FAKE_SPIN_FAILS"] = "1"
  runner = CliStaticRunner.new
  assert_equal 1, build_quietly(runner, TARGET)
  # gen still puts the empty tables back.
  assert_equal ["./build/bin/gen --embed-views --embed-public", "./build/bin/gen"], runner.steps
  refute File.exist?("dist")
  refute File.exist?("build/static/#{TARGET}/shop")
end

test "the command refuses --static before the toolchain on another system or CPU, for an allocator or another zig" do
  reset("untouched")
  ENV["PATH"] = "#{FAKE}:#{ORIGINAL_PATH}"
  ENV["FAKE_OS"] = "FreeBSD"
  assert_equal 1, command_quietly(["build", "--static"])
  assert_equal 1, command_quietly(["build", "--target=linux-arm64"])
  ENV["FAKE_OS"] = ""
  ENV["FAKE_CPU"] = "riscv64"
  assert_equal 1, command_quietly(["build", "--no-embed-public", "--static"])
  ENV["FAKE_CPU"] = ""
  saved = File.read("spin.toml")
  File.write("spin.toml", "#{saved}allocator = \"jemalloc\"\n")
  assert_equal 1, command_quietly(["build", "--static"])
  File.write("spin.toml", saved)
  assert printed.start_with?("error: a static binary cannot have allocator = \"jemalloc\"")
  ENV["CYBERTRAIN_ZIG"] = "#{FAKE}/zigprog"
  ENV["FAKE_ZIG_VERSION"] = "0.14.1"
  message = assert_raises("Cybertrain::CLI::InvalidArgument") { Cybertrain::CLI.static_target("") }
  assert_includes message, "zigprog is zig 0.14.1; "
  refute File.exist?("#{ROOT}/untouched")
  assert_equal "", calls
end

Cybertrain::Test.run!
