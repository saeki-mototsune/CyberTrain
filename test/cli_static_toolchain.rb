require "tmpdir"
require "cybertrain/test"
require "cybertrain/cli"
require_relative "support/file_tree"

# The toolchain of `cybertrain build --static` (CLI::StaticToolchain) and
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
      : > "$d/packages/json/sp_json.c"; : > "$d/packages/ffi/sp_ffi.c"; echo spinel > "$d/LICENSE"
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
  program("#{home}/spinel", "if [ \"$1\" = --version ]; then echo 'spinel #{Cybertrain::SPINEL_TAG} (abc123def) [cc 13.3.0]'; " \
                            "exit 0; fi\necho \"spinel $*\" >> #{CALLS}\nwhile [ $# -gt 0 ]; do " \
                            "[ \"$1\" = -o ] && echo static > \"$2\"; shift; done\n")
  program("#{home}/spin", "echo \"spin $* CC=$CC cache=$SPIN_NATIVE_CACHE\" >> #{CALLS}\n" \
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

def write_app
  mkdir_p("#{ROOT}/app/bin")
  mkdir_p("#{ROOT}/fw")
  File.write("#{ROOT}/app/spin.toml", "[package]\nname = \"shop\"\nversion = \"0.1.0\"\n")
  File.write("#{ROOT}/fw/spin.toml", "[package]\nname = \"cybertrain\"\nversion = \"0.0.1\"\n")
  nil
end

write_fakes
write_spinel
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

test "the target is this machine's CPU with musl, on Linux on x86_64 and aarch64 only" do
  reset("home")
  assert_equal TARGET, StaticToolchain.target
  assert_equal "Linux on x86_64", StaticToolchain.target_label(TARGET)
  assert_equal "", StaticToolchain.unsupported
  ENV["FAKE_CPU"] = "arm64"
  assert_equal "aarch64-linux-musl", StaticToolchain.target
  assert_equal "", StaticToolchain.unsupported
  ENV["FAKE_CPU"] = "riscv64"
  assert_equal "--static cannot build on riscv64: it is supported on Linux on x86_64 and aarch64, " \
               "for the machine's own CPU", StaticToolchain.unsupported
  ENV["FAKE_CPU"] = ""
  ENV["FAKE_OS"] = "Darwin"
  assert_includes StaticToolchain.unsupported, "--static cannot build on macOS: "
end

test "each target has its own wheel, by address and SHA-256" do
  ["x86_64", "aarch64"].each do |cpu|
    target = "#{cpu}-linux-musl"
    url = StaticToolchain.zig_url(target)
    assert url.start_with?("https://files.pythonhosted.org/packages/")
    assert url.end_with?("_#{cpu}.whl")
    assert_includes url, "ziglang-#{StaticToolchain::ZIG_VERSION}-"
    refute StaticToolchain.zig_sha256(target).match(/\A[0-9a-f]{64}\z/).nil?
  end
  refute StaticToolchain.zig_sha256("x86_64-linux-musl") == StaticToolchain.zig_sha256("aarch64-linux-musl")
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
end

test "missing build tools are named before anything is downloaded" do
  reset("missing")
  mkdir_p("#{ROOT}/few")
  ["uname", "git"].each { |name| program("#{ROOT}/few/#{name}", "exec #{FAKE}/#{name} \"$@\"\n") }
  ENV["PATH"] = "#{ROOT}/few"
  missing = StaticToolchain.missing_tools
  refute missing.include?("git")
  ["make", "curl", "sha256sum", StaticToolchain::PERL_REQUIREMENT, StaticToolchain::UNZIP_REQUIREMENT].each do |name|
    assert_includes missing, name
  end
  refute ensure_quietly
  ENV["PATH"] = ORIGINAL_PATH
  refute File.exist?("#{ROOT}/missing")
  assert_includes printed, "error: cannot set up static builds: missing make, curl, sha256sum, perl "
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
  ["lib/libspinel_rt.a", "lib/libspinel_rt_mt.a", "packages/json/sp_json.o", "packages/json/sp_json_mt.o"].each do |name|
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
  assert line.start_with?("zig cc -target #{TARGET} #{StaticToolchain::CC_OPTIONS} ")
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
  assert_equal "CYBERTRAIN_ZIG=#{ROOT}/own/zig is zig 0.16.0; --static builds with zig #{StaticToolchain::ZIG_VERSION} " \
               "(unset CYBERTRAIN_ZIG to let cybertrain download it)", StaticToolchain.given_zig_problem
  refute ensure_quietly
  assert_equal "", calls
  ENV["FAKE_ZIG_VERSION"] = ""
  assert ensure_quietly
  refute calls.include?("curl ")
  assert_equal "own\n", File.read("#{StaticToolchain.prefix(TARGET)}/licenses/zig.txt")
  # Unset again, the directory has no zig of its own.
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
  assert_equal "--static cannot link allocator = \"jemalloc\" (spin.toml): a static binary holds no such library; " \
               "comment the line out to build with --static", StaticBuild.problem("alloc")
end

test "a C extension among the packages and a require of ffi are refused, naming them" do
  reset("home")
  mkdir_p("#{ROOT}/native/bin")
  File.write("#{ROOT}/native/spin.toml", "[package]\nname = \"native\"\n")
  File.write("#{ROOT}/native/bin/native.rb", "require \"lib\"\n")
  File.write("#{ROOT}/fw/lib.rb", "# require \"ffi\"\n")
  assert_equal "", StaticBuild.native_problem("#{ROOT}/native", "native")
  File.write("#{ROOT}/fw/lib.rb", "require \"ffi\"\n")
  assert_equal "--static cannot link \"ffi\", which #{ROOT}/fw/lib.rb requires: it calls shared libraries " \
               "opened at run time, and a static binary cannot open one",
               StaticBuild.native_problem("#{ROOT}/native", "native")
  File.delete("#{ROOT}/fw/lib.rb")
  refused = "--static cannot link cybertrain (#{ROOT}/fw): it is a C extension, which a static binary has no runtime for"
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
  File.write("#{ROOT}/parts/cybertrain/static_parts.rb", StaticBuild.parts_source(StaticToolchain.prefix(TARGET)))
  File.write("#{ROOT}/parts/main.rb", "require \"cybertrain/static_parts\"\n" \
                                      "print Cybertrain::StaticParts::LINKED, Cybertrain::StaticParts::NOTICES\n")
  assert system("ruby -I #{ROOT}/parts #{ROOT}/parts/main.rb > #{ROOT}/parts/out")
  assert_equal "true== OpenSSL\n\nopenssl\n\n== zlib\n\nzlib\n\n== SQLite\n\nsqlite\n\n" \
               "== musl (the C library)\n\nmusl\n\n== zig (compiler-rt)\n\nzig\n\n", File.read("#{ROOT}/parts/out")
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
    f((&("\xff" "/w/app/app/a.rb:3: warning: ")[1]), (&("\xff" "/w/app/uploads")[1]), "/w/fw/b.rb:12: warning: ");
    { static const char *const _lp[] = {(&("\xff" "/w/fw")[1]), (&("\xff" "/w/app")[1])}; g("/w/fw"); }
    h("/w/\303\251/c.rb:1: warning: ");
    sp_require_search(n, sp_load_candidates, sp_nload_candidates, (&("\xff" "/w/app/lib")[1]), 1, 1, sp_Kernel_require_relative); g("/w/app/x");
    sp_require_search(n, (const sp_LoadCand[]){{(&("\xff" "/w/app/lib/a")[1]), NULL, &sp_loaded_3, f}}, 1, (&("\xff" "/w/app/bin")[1]), 1, 0, sp_Kernel_require_relative);
    puts("/w/app/db");
  C
  assert system("perl paths.pl maps in.c")
  assert_equal <<~'C', File.read("in.c")
    static const sp_LoadCand sp_load_candidates[] = {{(&("\xff" "/cybertrain-build/app/gen/app")[1]), NULL, &sp_loaded_1, f, 1}, {(&("\xff" "/cybertrain-build/packages/cybertrain/x")[1]), (&("\xff" "fw/x")[1]), &sp_loaded_2, g, 1}, {NULL, NULL, NULL, NULL} };
    f((&("\xff" "app/a.rb:3: warning: ")[1]), (&("\xff" "/w/app/uploads")[1]), "cybertrain/b.rb:12: warning: ");
    { static const char *const _lp[] = {(&("\xff" "/cybertrain-build/packages/cybertrain")[1]), (&("\xff" "/cybertrain-build/app")[1])}; g("/w/fw"); }
    h("e/c.rb:1: warning: ");
    sp_require_search(n, sp_load_candidates, sp_nload_candidates, (&("\xff" "/cybertrain-build/app/lib")[1]), 1, 1, sp_Kernel_require_relative); g("/w/app/x");
    sp_require_search(n, (const sp_LoadCand[]){{(&("\xff" "/cybertrain-build/app/lib/a")[1]), NULL, &sp_loaded_3, f}}, 1, (&("\xff" "/cybertrain-build/app/bin")[1]), 1, 0, sp_Kernel_require_relative);
    puts("/w/app/db");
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
  mkdir_p("build/bin")
  File.write("build/bin/shop", "ordinary\n")
  runner = CliStaticRunner.new
  assert_equal 0, build_quietly(runner, TARGET)
  assert_equal ["./build/bin/gen --embed-views --embed-public", "sh build/static/#{TARGET}/build.sh", "./build/bin/gen"],
               runner.steps
  assert_equal "static\n", File.read("dist/shop")
  assert_equal "ordinary\n", File.read("build/bin/shop")
  assert_includes calls, "spin flags CC=#{into}/bin/cc cache=#{into}/packages\n"
  line = calls.split("\n").find { |text| text.start_with?("spinel ") }.to_s
  assert line.start_with?("spinel #{app}/bin/shop.rb -I #{app}/build/static/#{TARGET}/ruby --strict-require " \
                          "-I #{ROOT}/fw -I #{app} --cc=#{into}/bin/cc ")
  assert_includes line, " --file-prefix-map #{app}/= "
  assert line.end_with?(" -o #{app}/build/static/#{TARGET}/shop")
  refute File.exist?("build/static/#{TARGET}/cache")
  assert_includes printed, "dist/shop is static: it runs on Linux on x86_64, whatever the distribution, " \
                           "and needs no shared library\nrun:  cd dist"
end

test "an ordinary build after a static one ships build/bin's binary, and the reverse" do
  reset("home")
  assert_equal 0, build_quietly(CliStaticRunner.new, TARGET)
  assert_equal "static\n", File.read("dist/shop")
  ordinary = CliStaticRunner.new
  program("#{ROOT}/ordinary/spin", "[ \"$1\" = build ] && echo ordinary > build/bin/shop\nexit 0\n")
  ENV["PATH"] = "#{ROOT}/ordinary:#{ENV["PATH"]}"
  assert_equal 0, build_quietly(ordinary, "")
  assert_equal "spin build shop", ordinary.steps[1]
  assert_equal "ordinary\n", File.read("dist/shop")
  refute printed.include?("static")
  assert_equal 0, build_quietly(CliStaticRunner.new, TARGET)
  assert_equal "static\n", File.read("dist/shop")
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

test "the command refuses --static before the toolchain on macOS, another CPU, an allocator or another zig" do
  reset("untouched")
  ENV["PATH"] = "#{FAKE}:#{ORIGINAL_PATH}"
  ENV["FAKE_OS"] = "Darwin"
  assert_equal 1, command_quietly(["build", "--static"])
  ENV["FAKE_OS"] = ""
  ENV["FAKE_CPU"] = "riscv64"
  assert_equal 1, command_quietly(["build", "--no-embed-public", "--static"])
  ENV["FAKE_CPU"] = ""
  saved = File.read("spin.toml")
  File.write("spin.toml", "#{saved}allocator = \"jemalloc\"\n")
  assert_equal 1, command_quietly(["build", "--static"])
  File.write("spin.toml", saved)
  assert printed.start_with?("error: --static cannot link allocator = \"jemalloc\"")
  ENV["CYBERTRAIN_ZIG"] = "#{FAKE}/zigprog"
  ENV["FAKE_ZIG_VERSION"] = "0.14.1"
  message = assert_raises("Cybertrain::CLI::InvalidArgument") { Cybertrain::CLI.static_target }
  assert_includes message, "zigprog is zig 0.14.1; "
  refute File.exist?("#{ROOT}/untouched")
  assert_equal "", calls
end

Cybertrain::Test.run!
