# The directory of a spin package cybertrain depends on (spinel-http, the
# HTTP layer, docs/design.md D91; spinel-mysql, the MySQL driver, D100;
# spinel-telemetry, the error reports' sender, D117),
# for the scripts that read or load its source under CRuby: the root of the
# checkout spin.lock pins, the directory that holds NAME.rb and NAME/*.rb,
# so it goes on $LOAD_PATH (`-I`) as it does for `spin build`. Or that of a
# package the examples alone depend on (EXAMPLE_PACKAGES: cybertrain-hotwire,
# the Turbo Streams; cybertrain-agent, the agent access;
# cybertrain-authentication, the generator of the sign-in), at the commit
# examples/blog/spin.lock pins.
#
# With spin on PATH it is the `-I` directory of `spin flags` that holds
# NAME.rb (or the file EXAMPLE_PACKAGES names): spin fetches the locked
# commit into its cache first when it is missing. Without spin (the Gate workflow runs CRuby alone), or when `spin
# flags` fails (offline with a cold cache, say), the commit spin.lock pins
# is fetched with git into tmp/NAME-<sha>/ (ignored by git), once. Two
# processes may do that at once: each fetches into a directory of its own
# and renames it into place, and the one whose rename finds the directory
# already there uses it.
#
# Every git (and spin, which fetches with git) runs without the GIT_*
# variables that name a repository (GIT_ENV): inside a git hook, git sets
# GIT_DIR and GIT_INDEX_FILE for the repository being committed to, and a
# `git init` or `git checkout` in the scratch directory would otherwise act
# on that repository (re-initialising it bare, writing the package's files
# into its index).
#
# usage: require_relative "spin_package_path"; SpinPackagePath.root("spinel-mysql")
#        ruby script/spin_package_path.rb NAME   prints the directory
# (script/spinel_http_path.rb and script/spinel_mysql_path.rb each name one.)
require "open3"
require "fileutils"
require "tmpdir"

module SpinPackagePath
  ROOT = File.expand_path("..", __dir__)

  # The environment of every git and spin this runs: the variables that
  # point git at a repository other than the one in its directory, unset.
  GIT_ENV = %w[
    GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY
    GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_PREFIX
    GIT_IMPLICIT_WORK_TREE GIT_SHALLOW_FILE GIT_GRAFT_FILE GIT_NAMESPACE
  ].to_h { |name| [name, nil] }.freeze

  # The packages the framework does not depend on and the examples do: where
  # the application is whose spin.toml and spin.lock name the package, and a
  # file the package holds, which has no NAME.rb.
  EXAMPLE_PACKAGES = {
    "cybertrain-hotwire" => ["examples/blog", "cybertrain/streams.rb"],
    "cybertrain-agent" => ["examples/blog", "cybertrain/agent.rb"],
    "cybertrain-authentication" => ["examples/blog", "cybertrain/generators/authentication_generator.rb"]
  }.freeze

  # The directory whose spin.lock pins package `name`.
  # @return [String]
  def self.home(name)
    File.join(ROOT, EXAMPLE_PACKAGES.fetch(name, ["."])[0])
  end

  # The file, relative to its root, that package `name` is known by.
  # @return [String]
  def self.entry(name)
    EXAMPLE_PACKAGES.fetch(name, [nil, "#{name}.rb"])[1]
  end

  # The directory of package `name`, fetched when needed; aborts with the
  # reason when it cannot be had.
  # @param name [String] the package, e.g. "spinel-mysql"
  # @return [String]
  def self.root(name)
    @roots ||= {}
    @roots[name] ||= from_spin(name) || from_lock(name)
  end

  # The `-I` directory of `spin flags` holding the package's entry; nil without
  # spin, or when `spin flags` fails (then the lock decides).
  def self.from_spin(name)
    out, status = Open3.capture2e(GIT_ENV, "spin", "flags", chdir: home(name))
    unless status.success?
      warn "spin_package_path: `spin flags` failed, fetching the commit spin.lock pins instead:\n#{out}"
      return nil
    end

    found = include_dirs(out).find { |d| File.file?(File.join(d, entry(name))) }
    abort "spin_package_path: no -I directory of `spin flags` holds #{entry(name)}: #{out.strip}" if found.nil?

    found
  rescue Errno::ENOENT
    nil
  end

  # The `-I` directories in `spin flags` output. spin prints the flags on
  # one line, space-separated and unquoted, so the line is cut only at a
  # space that starts another flag (` -`): a directory whose name holds a
  # space survives, one that holds " -" does not.
  # @param out [String]
  # @return [Array<String>]
  def self.include_dirs(out)
    out.strip.split(/ (?=-)/).filter_map { |flag| flag.delete_prefix("-I ") if flag.start_with?("-I ") }
  end

  # The commit spin.lock pins, fetched with git into tmp/.
  def self.from_lock(name)
    lock = File.read(File.join(home(name), "spin.lock"))
    pin = lock[/^\[lock\.#{Regexp.escape(name)}\]\n((?:[^\[\n].*\n?)*)/, 1].to_s
    url = pin[/^git = "([^"]+)"/, 1]
    sha = pin[/^ref = "([0-9a-f]{40})"/, 1]
    abort "spin_package_path: spin.lock pins no git commit of #{name}" if url.nil? || sha.nil?

    fetch(url, sha, File.join(ROOT, "tmp", "#{name}-#{sha}"), name)
  end

  # Commit `sha` of the repository at `url`, checked out into `dir` unless
  # it already holds the package's entry.
  # @param url [String]
  # @param sha [String] a full commit id
  # @param dir [String]
  # @param name [String]
  # @return [String] dir
  def self.fetch(url, sha, dir, name)
    return dir if File.file?(File.join(dir, entry(name)))

    FileUtils.mkdir_p(File.dirname(dir))
    work = Dir.mktmpdir("#{name}-#{sha}.fetch-", File.dirname(dir))
    [%w[init -q], ["fetch", "-q", "--depth", "1", url, sha], %w[checkout -q FETCH_HEAD]].each do |args|
      out, status = Open3.capture2e(GIT_ENV, "git", *args, chdir: work)
      next if status.success?

      FileUtils.rm_rf(work)
      abort "spin_package_path: git #{args.join(" ")} failed:\n#{out}"
    end
    place(work, dir, name)
  end

  # Renames the finished fetch into place. Another process may have put
  # its own there first: then that one is used and this one dropped.
  def self.place(work, dir, name)
    File.rename(work, dir)
    dir
  rescue Errno::EEXIST, Errno::ENOTEMPTY
    FileUtils.rm_rf(work)
    return dir if File.file?(File.join(dir, entry(name)))

    abort "spin_package_path: #{dir} exists but holds no #{entry(name)}; remove it and run again"
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: ruby script/spin_package_path.rb NAME" unless ARGV.size == 1

  puts SpinPackagePath.root(ARGV[0])
end
