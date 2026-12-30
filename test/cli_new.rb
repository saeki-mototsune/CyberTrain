require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require "cybertrain/feature_catalog"
require "cybertrain/generator/locale_yaml"
require_relative "support/file_tree"

# Every path below is relative to a fresh temp dir so the output (and the
# `create <path>` lines the generator prints) is the same on every machine.
TMP = Dir.mktmpdir("cybertrain-cli-new")
Dir.chdir(TMP)

# Test.run! exits the process, so the temp tree is removed at exit.
at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

EXPECTED_FILES = [
  "spin.toml", ".gitignore", ".env.example", "README.md", "AGENTS.md", "CLAUDE.md",
  "config/app.rb", "config/environments/development.rb", "config/environments/test.rb",
  "config/environments/production.rb", "config/routes.rb", "config/locales/en.yml",
  "db/schema.rb", "db/migrate/.keep",
  "app/controllers/application_controller.rb", "app/models/application_record.rb", "app/helpers/.keep", "app/jobs/.keep", "lib/tasks/.keep",
  "app/assets/stylesheets/application.css", "app/assets/images/.keep", "app/javascript/application.js",
  "config/importmap.rb",
  "app/views/layouts/application.html.erb",
  "public/404.html", "public/500.html", "public/up.html",
  "bin/blog.rb", "bin/gen.rb", "bin/db.rb",
  "Dockerfile", ".dockerignore", "config/deploy.yml", ".kamal/secrets", ".github/workflows/ci.yml",
  "gen/.keep", "gen/route_files.rb", "storage/.keep", "tmp/.keep",
  "test/test_helper.rb", "test/integration/health_test.rb", "test/fixtures/.keep", "test/support/.keep"
]

def read(path)
  File.read(path)
end

test "new writes the app skeleton and returns the created paths" do
  created = Cybertrain::CLI::NewApp.create("blog", "{ path = \"../cybertrain\" }")
  assert_equal EXPECTED_FILES, created
  EXPECTED_FILES.each { |f| assert(File.exist?("blog/#{f}"), "missing #{f}") }
end

test "spin.toml names the package and references the framework" do
  assert_equal <<~TOML, read("blog/spin.toml")
    [package]
    name = "blog"
    version = "0.1.0"
    # jemalloc is another malloc for a server: between no gain and 1.4 times
    # the requests per second on examples/blog, depending on the run
    # (docs/benchmark.md). Building then needs its development package
    # (libjemalloc-dev on Debian/Ubuntu, `brew install jemalloc` on macOS).
    # allocator = "jemalloc"

    [dependencies]
    cybertrain = { path = "../cybertrain" }
  TOML
end

test "config/routes.rb and db/schema.rb are empty DSL blocks (routes with the jobs page commented out)" do
  assert_equal "Rails.application.routes.draw do\n  # jobs_page \"/admin/jobs\", before_action: :require_admin\nend\n", read("blog/config/routes.rb")
  assert_equal "Cybertrain::Schema.define(version: \"0\") do |s|\nend\n", read("blog/db/schema.rb")
end

test "config/locales/en.yml is a dictionary gen's reader accepts, with hello" do
  text = read("blog/config/locales/en.yml")
  entries = Cybertrain::Gen::LocaleYaml.parse(text, "config/locales/en.yml")
  assert_equal 1, entries.size
  assert_equal "en.hello", entries[0].entry_key
  assert_equal "Hello world", entries[0].entry_text
  assert(text.include?("docs/guide/i18n.md"))
end

test "config/app.rb documents the i18n settings, commented" do
  text = read("blog/config/app.rb")
  assert(text.include?("  # c.i18n_default_locale = :en\n"))
  assert(text.include?("  # c.i18n_available_locales = [:en, :ja]\n"))
  assert(text.include?("docs/guide/i18n.md"))
end

test "config/app.rb ends its settings with the environment's file, and each environment has one" do
  assert_includes read("blog/config/app.rb"), "end\n\n# Then config/environments/<CYBERTRAIN_ENV>.rb"
  assert_includes read("blog/config/app.rb"), "\nrequire_relative \"../gen/environments\"\n"
  %w[development test production].each do |name|
    assert_includes read("blog/config/environments/#{name}.rb"), "Cybertrain.configure do |c|\n"
  end
  assert_includes read("blog/config/environments/production.rb"), "  # c.session_secure = false\n"
end

test "bin/blog.rb is the app's one binary: server, migrate, db; it requires the core alone" do
  assert_equal <<~RUBY, read("blog/bin/blog.rb")
    # The framework without its optional subsystems. Uncomment the ones the
    # application uses, here and in bin/db.rb: what is not required is not
    # compiled, so the build is shorter. `generate job`, `generate mailer`
    # and `generate authentication` uncomment theirs; `spin run gen` names
    # the line a view's helper needs. `require "cybertrain"` in place of
    # the core's line loads all of them but cybertrain/streams and
    # cybertrain/agent, which are in packages: cybertrain-hotwire and
    # cybertrain-agent.
    require "cybertrain/core"
    # require "cybertrain/jobs"          # job classes, Scheduler, the worker role
    # require "cybertrain/streams"       # Turbo Stream broadcasts, turbo_stream_from (cybertrain-hotwire)
    # require "cybertrain/feeds"         # WebSocket feeds
    # require "cybertrain/mailer"        # sending mail
    # require "cybertrain/mailer/later"  # deliver_later (loads the mailer and jobs)
    # require "cybertrain/cache"         # Cybertrain::Cache
    # require "cybertrain/rate_limit"    # rate_limit in controllers (loads the cache)
    # require "cybertrain/agent"         # tokens with which programs act for users (cybertrain-agent)
    # require "cybertrain/telemetry"     # error reports to a collector (this file only)
    require_relative "../gen/views"      # embedded build: sets CYBERTRAIN_ENV=production by default
    require_relative "../config/app"     # so it comes before the config
    require_relative "../gen/app"
    require_relative "../gen/migrations"

    # Tasks: lib/tasks/*.rake (Rake's namespace, desc and task; `cybertrain
    # generate task NAME ACTION` writes one), which gen/app.rb loads, run as
    # `./blog NAME ARGS...` with Cybertrain::DB connected (pool of 1);
    # `./blog -T` lists them.

    exit(Cybertrain::Main.run("blog", ARGV,
                              router: Gen::Routes.build(Cybertrain::Router.new),
                              url_resolver: Gen::Routes.url_resolver,
                              views: Gen::Views::SOURCES))
  RUBY
end

test "bin/gen.rb drives the generator" do
  assert_equal <<~RUBY, read("blog/bin/gen.rb")
    require "cybertrain/generator"
    require_relative "../gen/route_files"
    require_relative "../config/routes"
    require_relative "../db/schema"

    exit(Cybertrain::Gen::Runner.run(".", ARGV))
  RUBY
  refute File.exist?("blog/bin/server.rb")
end

test "bin/db.rb runs migrations in development without the app's models" do
  assert_equal <<~RUBY, read("blog/bin/db.rb")
    # The same subsystem lines as bin/<app>.rb: config/app.rb may name
    # them (a Scheduler.cron task needs cybertrain/jobs).
    require "cybertrain/core"
    # require "cybertrain/jobs"          # job classes, Scheduler, the worker role
    # require "cybertrain/streams"       # Turbo Stream broadcasts, turbo_stream_from (cybertrain-hotwire)
    # require "cybertrain/feeds"         # WebSocket feeds
    # require "cybertrain/mailer"        # sending mail
    # require "cybertrain/mailer/later"  # deliver_later (loads the mailer and jobs)
    # require "cybertrain/cache"         # Cybertrain::Cache
    # require "cybertrain/rate_limit"    # rate_limit in controllers (loads the cache)
    # require "cybertrain/agent"         # tokens with which programs act for users (cybertrain-agent)
    require_relative "../config/app"
    require_relative "../gen/migrations"

    exit(Cybertrain::DB::CLI.run(ARGV))
  RUBY
end

test "bin/blog.rb has a commented line for every subsystem, bin/db.rb for all but telemetry" do
  # Receiving mail has none: gen/app.rb requires it for app/mailboxes.
  specs = Cybertrain::FeatureCatalog::ROWS.map { |row| row[1] } - ["cybertrain/mailbox"]
  commented = read("blog/bin/blog.rb").lines.select { |l| l.start_with?("# require \"") }.map { |l| l.split("\"")[1].to_s }
  assert_equal specs, commented
  commented = read("blog/bin/db.rb").lines.select { |l| l.start_with?("# require \"") }.map { |l| l.split("\"")[1].to_s }
  assert_equal specs - ["cybertrain/telemetry"], commented
  # gen takes none of them for a require.
  assert_equal ["cybertrain/core"], Cybertrain::Gen::Dialect.framework_requires(read("blog/bin/blog.rb"))
end

test "the layout renders csrf_meta_tags, the flash and yield" do
  layout = read("blog/app/views/layouts/application.html.erb")
  assert_includes layout, "<title>Blog</title>"
  assert_includes layout, "<%= csrf_meta_tags %>"
  assert_includes layout, "<% if flash[:notice] %>"
  assert_includes layout, "<%= flash[:notice] %>"
  assert_includes layout, "<%= flash[:alert] %>"
  assert_includes layout, "<%= yield %>"
  assert_includes layout, "<%= csp_meta_tag %>"
  assert_includes layout, "<%= stylesheet_link_tag \"application\" %>"
  assert_includes layout, "<%= javascript_importmap_tags %>"
  assert_equal false, File.exist?("blog/public/style.css")
  assert_includes read("blog/config/importmap.rb"), "pin \"application\"\n"
  assert_includes read("blog/app/javascript/application.js"), "// import \"@hotwired/turbo\"\n"
  assert_includes read("blog/app/assets/stylesheets/application.css"), "body { font-family"
  assert_includes read("blog/config/app.rb"), "# c.content_security_policy_report_only = true\n"
  assert_includes read("blog/config/app.rb"), '# c.permissions_policy = "camera=(), microphone=(), geolocation=()"'
  assert_includes read("blog/.env.example"), "# CYBERTRAIN_FORCE_SSL=1\n"
  assert_includes read("blog/.env.example"), "# CYBERTRAIN_HOSTS=app.example.com\n"
  assert_includes read("blog/Dockerfile"), "libjemalloc-dev libssl-dev"
  assert_includes read("blog/Dockerfile"), "libjemalloc2 libssl3t64"
  assert_includes read("blog/config/deploy.yml"), "asset_path: /app/public/assets\n"
end

test "application_controller.rb and config/app.rb are ready to edit" do
  controller = read("blog/app/controllers/application_controller.rb")
  assert_equal "class ApplicationController < Cybertrain::Controller\nend\n", controller
  assert_includes read("blog/config/app.rb"), "Cybertrain.configure do |c|"
  assert_includes read("blog/config/app.rb"), 'c.allowed_hosts << "my-preview.example.com"'
  # The commented cron example prunes the done jobs every app now leaves;
  # it says which require it needs.
  assert_includes read("blog/config/app.rb"), "# old (failed ones are kept for the jobs command). It needs\n# require \"cybertrain/jobs\" in bin/<app>.rb and bin/db.rb\n"
  assert_includes read("blog/config/app.rb"),
                  "# Cybertrain::Scheduler.cron(\"0 4 * * *\", \"prune done jobs\") do\n" \
                  "#   Cybertrain::Job.prune_done(Time.now.to_i - 7 * 86_400)\n# end\n"
  # The scheduler's zone follows c.time_zone unless set (Config#scheduler_tz).
  assert_includes read("blog/config/app.rb"), "# A scheduled task: a cron expression (read in c.scheduler_tz, which\n# follows c.time_zone, UTC by default, unless set)"
  assert_nil read("blog/config/app.rb").index("UTC by default), a unique name")
  assert_includes read("blog/.gitignore"), "/build/"
  assert_includes read("blog/.gitignore"), "/storage/*.sqlite3*"
  assert_includes read("blog/.gitignore"), "/storage/uploads/\n"
  assert_includes read("blog/.gitignore"), "/dist/"
  # gen's list of kept digests: local state, never committed.
  assert_includes read("blog/.gitignore"), "/public/assets/\n"
end

test "README.md gives the cybertrain command sequence" do
  readme = read("blog/README.md")
  assert_includes readme, "cybertrain db migrate"
  assert_includes readme, "cybertrain server"
  assert_includes readme, "cybertrain build"
  assert_includes readme, "bin/db.rb"
  assert_includes readme, "`bin/blog.rb` and `bin/db.rb` require `cybertrain/core`"
  assert_nil readme.index("spin run db")
  # Where it tells how to run the tests, and what CI runs.
  assert_includes readme, "`cybertrain test` runs the tests under `test/`"
  assert_includes readme, "`cybertrain test --compiled` runs the same tests as Spinel compiles"
  assert_includes readme, "`ci:compiled`"
  assert_nil readme.index("spin test")
end

test "AGENTS.md tells an AI agent where the app is not Rails; CLAUDE.md imports it" do
  agents = read("blog/AGENTS.md")
  assert(agents.start_with?("# AGENTS.md\n\nInstructions for AI coding agents working on Blog."))
  # The checks before a change is done, and the binary they name.
  assert_includes agents, "SPIN_DEBUG=1 cybertrain spin run gen -- --check"
  assert_includes agents, "`bin/blog.rb`: the test program requires the subsystems that file\n   requires"
  assert_includes agents, "- `gen/`: **generated, never edit by hand.**"
  # The Rails habits that do not compile or mean something else.
  assert_includes agents, "`before_action { head :ok }`) becomes a method of the model or the\n  controller"
  assert_includes agents, "`posts = posts.where(...)`"
  assert_nil agents.index("base.dup")
  assert_includes agents, "use `button_to`"
  assert_includes agents, "both** files"
  # A pass under CRuby is the loop's, not the end of a change.
  assert_includes agents, "1. `cybertrain test --compiled` passes."
  assert_includes agents, "cybertrain test                             # every test under CRuby: seconds, nothing compiled"
  ["cybertrain-hotwire", "cybertrain-agent"].each do |package|
    assert_includes agents, "from\n  the package `#{package}`\n  (`#{Cybertrain::FeatureCatalog.add_command(package)}`)\n"
  end
  # The sign-in's generator is a package's: the commands name it apart.
  assert_includes agents, "  # also: attachment, job, component, helper\n"
  assert_includes agents, "`cybertrain generate\nauthentication`, from the package `cybertrain-authentication`\n" \
                          "(`#{Cybertrain::FeatureCatalog.add_command("cybertrain-authentication")}`)."
  assert_equal "@AGENTS.md\n", read("blog/CLAUDE.md")
  assert_includes read("blog/README.md"), "`AGENTS.md` tells AI coding agents"
end

test "ApplicationRecord is written as Rails writes it" do
  assert_includes read("blog/app/models/application_record.rb"),
                  "class ApplicationRecord < ActiveRecord::Base\n  primary_abstract_class\nend\n"
end

test "the Dockerfile builds dist/ in the image and runs it on 0.0.0.0:3000" do
  dockerfile = read("blog/Dockerfile")
  assert_includes dockerfile, "RUN gem install cybertrain -v #{Cybertrain::VERSION} --no-document && cybertrain setup"
  assert_includes dockerfile, "RUN cybertrain build"
  assert_includes dockerfile, "COPY --from=build --chown=app:app /src/dist/ /app/"
  # The runtime stage has the zone files a configured time zone is read from.
  assert_includes dockerfile, "libsqlite3-0 zlib1g libjemalloc2 libssl3t64 tzdata"
  assert_includes dockerfile, "CYBERTRAIN_HOST=0.0.0.0"
  assert_includes dockerfile, "EXPOSE 3000"
  # the ENV line itself, not the comment above it
  assert_includes dockerfile, "\n    SPINEL_GC_FULL_INTERVAL=8\n"
  assert_includes dockerfile, "CMD [\"sh\", \"-c\", \"./blog migrate && exec ./blog\"]"
  # Both stages are the same release: the binary links its libc and SQLite.
  assert_equal 2, dockerfile.scan("FROM docker.io/library/ubuntu:$UBUNTU_VERSION").size
  ignored = read("blog/.dockerignore")
  ["/.git/", "/.kamal/", "/build/", "/dist/", "/storage/*", "/tmp/*"].each { |path| assert_includes ignored, "#{path}\n" }
end

test "config/deploy.yml and .kamal/secrets configure Kamal for the app" do
  deploy = read("blog/config/deploy.yml")
  assert_includes deploy, "service: blog\n"
  assert_includes deploy, "image: your-user/blog\n"
  assert_includes deploy, "  app_port: 3000\n"
  assert_includes deploy, "    path: /up.html\n"
  assert_includes deploy, "\ndeploy_timeout: 30\n"
  assert_includes deploy, "    - CYBERTRAIN_SECRET_KEY_BASE\n"
  # kamal-proxy connects from the Docker network, not loopback (PR #79 review).
  assert_includes deploy, "    CYBERTRAIN_TRUSTED_PROXIES: 172.16.0.0/12\n"
  assert_includes deploy, "  - \"blog_storage:/app/storage\"\n"
  assert_includes deploy, "db_status: app exec --reuse \"./blog db status\""
  # The roles: web, and commented a worker on the same image (it needs
  # cybertrain/jobs, which a new app does not require: `./blog worker`
  # would exit 1 and its container restart forever) and a feeds role.
  assert_includes deploy, "  web:\n    hosts:\n      - 192.168.0.1\n"
  assert_includes deploy, "  # worker:\n  #   hosts:\n  #     - 192.168.0.1\n  #   cmd: ./blog worker\n"
  assert_includes deploy, "  # It needs require \"cybertrain/jobs\" in bin/blog.rb and bin/db.rb;\n"
  assert_nil deploy.index("\n  worker:")
  assert_includes deploy, "  #   cmd: ./blog feeds trades\n"
  secrets = read("blog/.kamal/secrets")
  assert_includes secrets, "KAMAL_REGISTRY_PASSWORD=$KAMAL_REGISTRY_PASSWORD\n"
  assert_includes secrets, "CYBERTRAIN_SECRET_KEY_BASE=$CYBERTRAIN_SECRET_KEY_BASE\n"
  # The encryption key, needed only once a model declares `encrypts`:
  # commented in both files, like .env.example's line.
  assert_includes deploy, "    # - CYBERTRAIN_ENCRYPTION_KEY\n"
  assert_includes secrets, "\n# CYBERTRAIN_ENCRYPTION_KEY=$CYBERTRAIN_ENCRYPTION_KEY\n"
  assert_includes read("blog/public/up.html"), "OK"
  assert_includes read("blog/README.md"), "kamal setup"
end

# The toolchain steps live in the repository's setup-cybertrain action, at
# this CLI's release tag; the workflow only adds the app's own checks.
test ".github/workflows/ci.yml sets up the toolchain and runs the app's checks" do
  ci = read("blog/.github/workflows/ci.yml")
  assert_includes ci, "runs-on: ubuntu-latest\n"
  assert_includes ci, "- uses: actions/checkout@v4\n"
  assert_includes ci, "- uses: saeki-mototsune/cybertrain/.github/actions/setup-cybertrain@v#{Cybertrain::VERSION}\n"
  assert_includes ci, "run: spin lock && git diff --exit-code spin.lock\n"
  # gen in the mode the CLI builds it in, so the check does not compile a
  # release gen as well.
  assert_includes ci, "run: SPIN_DEBUG=1 spin run gen -- --check\n"
  assert ci.index("setup-cybertrain") < ci.index("spin lock"), "the toolchain comes first"
end

# A new app has a test (test/integration/health_test.rb), so the steps run
# `cybertrain test` unconditionally, through the CLI of the framework commit
# the action fetched (the action does not put cybertrain on PATH). What each
# job is for, and when it runs, test/cruby/ci_workflow.rb reads as YAML.
test "ci.yml has two stages: the tests under CRuby, then compiled" do
  ci = read("blog/.github/workflows/ci.yml")
  assert_includes ci, "@v#{Cybertrain::VERSION}\n        id: cybertrain\n        with:\n          spinel: false\n"
  run = "        env:\n" \
        "          CYBERTRAIN_PATH: ${{ steps.cybertrain.outputs.framework-path }}\n" \
        "        run: ruby -I \"$CYBERTRAIN_PATH\" \"$CYBERTRAIN_PATH/exe/cybertrain\""
  assert_includes ci, "      - name: The rules pass, and spin.lock and gen/ are current\n#{run} check\n"
  assert_includes ci, "      - name: Tests\n#{run} test\n"
  assert_includes ci, "    if: github.event_name == 'push' || contains(github.event.pull_request.labels.*.name, 'ci:compiled')\n"
  assert ci.end_with?("      - name: Tests (compiled)\n#{run} test --compiled\n"), "the compiled tests are the last step"
  assert_nil ci.index("spin test")
end

test "new writes test_helper and the health test and no test/.keep" do
  assert_equal <<~RUBY, read("blog/test/test_helper.rb")
    ENV["CYBERTRAIN_ENV"] ||= "test"
    require_relative "../config/app"
    require "cybertrain/test_help"

    class ActiveSupport::TestCase
      fixtures :all
      self.use_transactional_tests = true

      # Helper methods used by all tests go here.
    end
  RUBY
  assert_includes read("blog/test/test_helper.rb"), "\n#{Cybertrain::CLI::Templates::TEST_HELPER_MARKER}\n"
  assert_equal <<~RUBY, read("blog/test/integration/health_test.rb")
    require "test_helper"

    class HealthTest < ActionDispatch::IntegrationTest
      test "the health check answers" do
        get "/up"
        assert_response :success
      end
    end
  RUBY
  assert_equal "", read("blog/test/fixtures/.keep")
  assert_equal "", read("blog/test/support/.keep")
  refute File.exist?("blog/test/.keep")
  refute File.exist?("blog/test/support/app_test.rb")
end

test "CLI new --path expands a relative DIR against the current directory" do
  assert_equal 0, Cybertrain::CLI.run(["new", "shop", "--path", "../../cybertrain", "--skip-spin"])
  # spin resolves `path =` from the app's directory, so the CLI writes the
  # absolute path the user meant (relative to where they ran the command).
  expected = File.join(File.dirname(File.dirname(Dir.pwd)), "cybertrain")
  assert expected.start_with?("/"), "not absolute: #{expected}"
  assert_includes read("shop/spin.toml"), "cybertrain = { path = \"#{expected}\" }"
  assert_includes read("shop/spin.toml"), "name = \"shop\""
end

test "CLI new --path keeps an absolute DIR and works for a nested app dir" do
  assert_equal 0, Cybertrain::CLI.run(["new", "sub/store", "--path", "/opt/cybertrain", "--skip-spin"])
  assert_includes read("sub/store/spin.toml"), "cybertrain = { path = \"/opt/cybertrain\" }"
  assert_includes read("sub/store/spin.toml"), "name = \"store\""
end

# `public`, `storage` and `tmp` are identifiers, but `cybertrain build` keeps
# those names in dist/ (Build.dist_name_problem): refused before any file is
# written, by the CLI and by NewApp.create alike.
test "new refuses an app named like a dist/ entry, writing nothing" do
  ["public", "storage", "tmp"].each do |name|
    assert_equal 1, Cybertrain::CLI.run(["new", name, "--skip-spin"])
    refute File.exist?(name), name
    message = assert_raises("Cybertrain::CLI::InvalidArgument") { Cybertrain::CLI::NewApp.create("sub/#{name}", "\"~> 0.1\"") }
    assert_includes message, "'#{name}' is not a valid app name: it collides with what `cybertrain build` keeps in dist/"
    refute File.exist?(name), name
    refute File.exist?("sub/#{name}"), name
  end
  # A different letter case is the same directory entry on a case-insensitive
  # filesystem (macOS APFS): refused too. (`cybertrain new` itself accepts
  # lowercase names only; NewApp.create is the check a caller that skipped
  # that sees.)
  ["Public", "STORAGE", "Tmp"].each do |name|
    message = assert_raises("Cybertrain::CLI::InvalidArgument") { Cybertrain::CLI::NewApp.create("sub/#{name}", "\"~> 0.1\"") }
    assert_includes message, "'#{name}' is not a valid app name: it collides with what `cybertrain build` keeps in dist/"
    refute File.exist?("sub/#{name}"), name
  end
  # Similar spellings are different entries and still fine.
  assert_equal "", Cybertrain::CLI::Build.dist_name_problem("tmp2")
  assert_equal "", Cybertrain::CLI::Build.dist_name_problem("my_public")
  assert_equal "", Cybertrain::CLI::Build.dist_name_problem("blog")
end

test "CLI new rejects --path together with --version" do
  assert_equal 1, Cybertrain::CLI.run(["new", "both", "--path", "/opt/cybertrain", "--version", "~> 0.1"])
  refute File.exist?("both")
end

test "CLI new --version writes an index constraint" do
  assert_equal 0, Cybertrain::CLI.run(["new", "wiki", "--version", "~> 0.1", "--skip-spin"])
  assert_includes read("wiki/spin.toml"), "cybertrain = \"~> 0.1\""
end

# spin selects the lowest release a constraint matches (docs/design.md
# D11): one release is the form to write, and anything else gets a note.
# The note is printed after the files (the snapshot shows it once per `new`
# below that is not exact) and the value is written as given either way.
# The sample numbers are a past release, never the current one:
# script/bump-version rewrites the current number in the snapshot, and only
# what Cybertrain::VERSION prints may move with it.
test "CLI new --version notes that a range selects the lowest matching release" do
  assert_equal "", Cybertrain::CLI.version_note("")
  assert_equal "", Cybertrain::CLI.version_note("0.4.0")
  assert_equal "", Cybertrain::CLI.version_note("10.20.30")
  note = "note: spin selects the lowest release that satisfies \"~> 0.4\" and spin.lock pins it, " \
         "so a range does not follow new releases; name one release (--version X.Y.Z) to choose it"
  assert_equal note, Cybertrain::CLI.version_note("~> 0.4")
  ["~> 0.4.0", ">= 0.4.0", "*", "0.4", "0.4.0.2", "v0.4.0", "0..1", ".4.0", "0.4.", "0.4.x", " 0.4.0"].each do |v|
    refute Cybertrain::CLI.version_note(v) == "", v
  end

  assert_equal 0, Cybertrain::CLI.run(["new", "exact", "--version", "0.4.0", "--skip-spin"])
  assert_includes read("exact/spin.toml"), "cybertrain = \"0.4.0\""
  assert_equal 0, Cybertrain::CLI.run(["new", "ranged", "--version", ">= 0.4.0", "--skip-spin"])
  assert_includes read("ranged/spin.toml"), "cybertrain = \">= 0.4.0\""
end

test "CLI new --git writes a git dependency, with or without --ref" do
  assert_equal 0, Cybertrain::CLI.run(["new", "fork", "--git", "https://example.com/x/cybertrain", "--skip-spin"])
  assert_includes read("fork/spin.toml"), "cybertrain = { git = \"https://example.com/x/cybertrain\" }"
  assert_equal 0, Cybertrain::CLI.run(["new", "pinned", "--git", "https://example.com/x/cybertrain", "--ref", "main", "--skip-spin"])
  assert_includes read("pinned/spin.toml"), "cybertrain = { git = \"https://example.com/x/cybertrain\", ref = \"main\" }"
  assert_equal 1, Cybertrain::CLI.run(["new", "bad", "--ref", "main", "--skip-spin"])
  refute File.exist?("bad")
  assert_equal 1, Cybertrain::CLI.run(["new", "bad", "--git", "--ref", "main", "--skip-spin"])
  refute File.exist?("bad")
  assert_equal 1, Cybertrain::CLI.run(["new", "bad", "--git", "", "--skip-spin"])
  refute File.exist?("bad")
  assert_equal 1, Cybertrain::CLI.run(["new", "bad", "--git", "https://example.com/x/cybertrain", "--path", "/opt/cybertrain", "--skip-spin"])
  refute File.exist?("bad")
end

# A quote or a backslash in a path, URL or ref must not break spin.toml;
# a control character is refused before anything is written.
test "CLI new writes dependency values as TOML strings" do
  assert_equal "\"plain\"", Cybertrain::CLI.toml_string("plain")
  assert_equal "\"a\\\"b\\\\c\"", Cybertrain::CLI.toml_string("a\"b\\c")
  assert_equal 0, Cybertrain::CLI.run(["new", "odd", "--git", "file:///srv/my \"repos\"/cybertrain", "--ref", "v0.2.0", "--skip-spin"])
  assert_includes read("odd/spin.toml"), "cybertrain = { git = \"file:///srv/my \\\"repos\\\"/cybertrain\", ref = \"v0.2.0\" }"
  assert_equal 1, Cybertrain::CLI.run(["new", "bad", "--git", "https://example.com/x/cybertrain", "--ref", "main\n", "--skip-spin"])
  refute File.exist?("bad")
end

# The default is the release this CLI belongs to, so the templates it wrote
# and the framework the app compiles against are the same version.
test "CLI new defaults to this version's release tag" do
  assert_equal 0, Cybertrain::CLI.run(["new", "notes", "--skip-spin"])
  assert_includes read("notes/spin.toml"),
                  "cybertrain = { git = \"https://github.com/saeki-mototsune/cybertrain\", ref = \"v#{Cybertrain::VERSION}\" }"
end

# gen after the lock is Build.run_tool's (test/cli_tool_binary.rb).
test "new bootstraps the app with spin lock, then gen built in debug mode" do
  assert_equal "cd 'notes' && spin lock", Cybertrain::CLI::NewApp.lock_command("notes")
  assert_equal "cd 'it'\\''s' && spin lock", Cybertrain::CLI::NewApp.lock_command("it's")
  assert_equal "SPIN_DEBUG=1 spin build gen", Cybertrain::CLI::ToolBinary.build_command("gen")
  assert_equal "cd 'notes' && cybertrain spin lock && SPIN_DEBUG=1 cybertrain spin run gen", Cybertrain::CLI::NewApp.recovery_command("notes")
end

test "CLI spin needs arguments" do
  assert_equal 1, Cybertrain::CLI.run(["spin"])
  assert_equal 1, Cybertrain::CLI.run(["doctor", "extra"])
  assert_equal 1, Cybertrain::CLI.run(["setup", "--frce"])
end

test "CLI new refuses an existing directory and a bad name" do
  assert_equal 1, Cybertrain::CLI.run(["new", "blog"])
  assert_equal 1, Cybertrain::CLI.run(["new", "Bad Name"])
  refute File.exist?("Bad Name")
  assert_equal 1, Cybertrain::CLI.run(["new"])
end

test "CLI version, help and unknown commands" do
  assert_equal 0, Cybertrain::CLI.run(["version"])
  assert_equal 0, Cybertrain::CLI.run(["help"])
  assert_equal 1, Cybertrain::CLI.run(["frobnicate"])
  assert_equal 1, Cybertrain::CLI.run([])
end

test ".env.example lists the secrets, commented, with how to make each" do
  text = read("blog/.env.example")
  assert_includes text, "# CYBERTRAIN_SECRET_KEY_BASE=\n"
  assert_includes text, "# CYBERTRAIN_ENCRYPTION_KEY=  # cybertrain secret --hex\n"
  # The zone, and the scheduler's following it unless set (Config#scheduler_tz).
  assert_includes text, "# CYBERTRAIN_TIME_ZONE=Asia/Tokyo\n"
  assert_includes text, "# The IANA zone cron expressions are read in; the time zone above\n# when unset.\n# CYBERTRAIN_SCHEDULER_TZ=Asia/Tokyo\n"
  assert_nil text.index("UTC when unset.\n# CYBERTRAIN_SCHEDULER_TZ")
  print text
end

# The lines `cybertrain new` writes for logs and error reports, block by
# block, exactly: every one of them a comment (or blank), so a new
# application behaves as before until a line is uncommented.
def indented(text, spaces)
  out = +""
  text.each_line { |line| out << (line == "\n" ? line : "#{" " * spaces}#{line}") }
  out
end

LOGGING_BLOCKS = [
  ["blog/.env.example", <<~TEXT],
    # Logs and error reports: settings, except the DSN, which holds a
    # key and is kept out of the repository like a secret.
    # The least important log line written: debug, info, warn, error,
    # fatal or none (info; none also turns the request log off).
    # CYBERTRAIN_LOG_LEVEL=info
    # How each line is written: text (the default) or json, one JSON
    # object per line, for a log collector.
    # CYBERTRAIN_LOG_FORMAT=json
    # Where error reports are sent, a collector's DSN; empty sends
    # nothing. It holds a key: set it in the environment (or your
    # deploy's secrets), never in a file you commit. It needs
    # require "cybertrain/telemetry" in bin/<app>.rb.
    # CYBERTRAIN_TELEMETRY_DSN=https://<public key>@<host>/<project id>
    # The share of error reports sent, 0.0 to 1.0 (1.0, all of them).
    # CYBERTRAIN_ERROR_SAMPLE_RATE=1.0
    # The release sent with each error report: a version or a commit.
    # CYBERTRAIN_RELEASE=
    # With the DSN: also send every log line, each request's summary and
    # each SQL statement as log records (off), a share of the requests as
    # transactions with their SQL (0.0) and a share of those with a profile.
    # CYBERTRAIN_TELEMETRY_LOGS=1
    # CYBERTRAIN_TRACES_SAMPLE_RATE=0.0
    # CYBERTRAIN_PROFILES_SAMPLE_RATE=0.0
  TEXT
  ["blog/config/app.rb", indented(<<~TEXT, 2)],

    # The request's tags on every log line it causes: :request_id (the
    # default) and :remote_ip (personal data, so off by default).
    # c.log_tags = [:request_id]
  TEXT
  ["blog/config/environments/production.rb", indented(<<~TEXT, 2)],
    # Log lines as JSON objects (one per line), for a log collector.
    # CYBERTRAIN_LOG_FORMAT sets the format too, but an assignment here
    # wins over the variable.
    # c.log_format = :json
  TEXT
  ["blog/config/app.rb", <<~TEXT],
    # Error reports go to a collector's DSN (CYBERTRAIN_TELEMETRY_DSN,
    # with require "cybertrain/telemetry" in bin/<app>.rb) and to
    # the subscribers added here. A subscriber is a class you write: a
    # subclass of Cybertrain::ErrorSubscriber that defines report(event),
    # which receives each Cybertrain::ErrorEvent on the reporter's own
    # thread. bin/<app>.rb loads this file before app/, so define the
    # class in this file, above the line that subscribes it (or in a
    # file this one requires): a class under app/ is not loaded yet here.
    # Cybertrain.error.subscribe(AuditSubscriber.new)

  TEXT
  ["blog/config/deploy.yml", indented(<<~TEXT, 4)],
    # One JSON object per log line, for a log collector.
    # CYBERTRAIN_LOG_FORMAT: json
  TEXT
  ["blog/config/deploy.yml", indented(<<~TEXT, 4)],
    # Where error reports are sent (a collector's DSN); also list
    # it in .kamal/secrets.
    # - CYBERTRAIN_TELEMETRY_DSN
  TEXT
  ["blog/.kamal/secrets", <<~TEXT]

    # Where error reports are sent (a collector's DSN, which holds a
    # key). Add it to env: secret: in config/deploy.yml too.
    # CYBERTRAIN_TELEMETRY_DSN=$CYBERTRAIN_TELEMETRY_DSN
  TEXT
]

test "new writes the logging and reporting variables, all commented" do
  LOGGING_BLOCKS.each do |pair|
    path = pair[0]
    block = pair[1]
    assert_includes read(path), block
    # Every added line: nothing is uncommented.
    block.each_line do |line|
      text = line.strip
      assert text.empty? || text.start_with?("#"), "#{path}: #{line.inspect} is not a comment"
    end
  end
  # Nor anywhere else in those files does a line set one of them.
  names = ["TELEMETRY_DSN", "SENTRY", "CYBERTRAIN_LOG_LEVEL", "CYBERTRAIN_LOG_FORMAT", "ERROR_SAMPLE_RATE",
           "CYBERTRAIN_RELEASE", "TELEMETRY_LOGS", "TRACES_SAMPLE_RATE", "PROFILES_SAMPLE_RATE", "log_format", "log_tags", "error.subscribe"]
  ["blog/.env.example", "blog/config/app.rb", "blog/config/deploy.yml", "blog/.kamal/secrets"].each do |path|
    read(path).each_line do |line|
      named = names.any? { |name| line.include?(name) }
      refute named && !line.lstrip.start_with?("#"), "#{path}: #{line.inspect} is not a comment"
    end
  end
end

test "CLI secret prints a session secret, secret --hex an encryption key (64 hex digits each)" do
  [[], ["--hex"]].each do |args|
    secret = Cybertrain::CLI.secret_text(args)
    assert_equal 64, secret.size
    secret.each_char { |ch| assert("0123456789abcdef".include?(ch)) }
    refute secret == Cybertrain::CLI.secret_text(args)
  end
  assert_equal 1, Cybertrain::CLI.run(["secret", "--bin"])
  assert_equal 1, Cybertrain::CLI.run(["secret", "--hex", "32"])
  assert_includes Cybertrain::CLI::USAGE, "cybertrain secret [--hex]"
end

Cybertrain::Test.run!
