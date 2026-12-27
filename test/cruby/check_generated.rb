require_relative "support/check_app"

# `cybertrain check` finds nothing, warnings included, in what the
# generators write: a new application with one of everything, where there is
# no Spinel. What they write is the code most applications start from.

WORK = CheckApp::ROOT
HOME = File.join(WORK, "home")

# A ruby and the system's tools, and no spin; the packages spin.lock pins,
# from this program's own load path, so nothing is fetched
# (test/cruby/test_command.rb does the same).
FileUtils.mkdir_p([File.join(WORK, "bin"), File.join(HOME, "packages")])
File.write(File.join(WORK, "bin/ruby"), "#!/bin/sh\nexec '#{RbConfig.ruby}' \"$@\"\n")
File.chmod(0o755, File.join(WORK, "bin/ruby"))
File.read(File.join(CheckApp::REPO, "spin.lock")).scan(/^\[lock\.([\w-]+)\]\n.*?^ref = "(\h+)"/m) do |name, sha|
  dir = $LOAD_PATH.map(&:to_s).find { |path| File.file?(File.join(path, "#{name}.rb")) }
  dir ||= File.join(WORK, name).tap { |empty| FileUtils.mkdir_p(empty) }
  File.symlink(File.expand_path(dir), File.join(HOME, "packages", "#{name}-#{sha}"))
end

def cybertrain(dir, *args)
  env = { "PATH" => "#{WORK}/bin:/usr/bin:/bin", "CYBERTRAIN_HOME" => HOME, "XDG_CACHE_HOME" => File.join(WORK, "cache"),
          "CYBERTRAIN_ENV" => nil, "DATABASE_URL" => nil, "RUBYOPT" => nil }
  out, status = Open3.capture2e(env, RbConfig.ruby, "-I", CheckApp::REPO, File.join(CheckApp::REPO, "exe/cybertrain"),
                                *args, chdir: dir)
  raise "cybertrain #{args.join(" ")} failed: #{out}" unless status.success?
end

# The package whose generator writes the sign-in, at the commit the blog's
# spin.lock pins (script/test-cruby puts it on the load path): the
# applications depend on it by path.
AUTHENTICATION = $LOAD_PATH.map(&:to_s).find do |path|
  File.file?(File.join(path, "cybertrain/generators/authentication_generator.rb"))
end
raise "cybertrain-authentication is not on the load path (script/test-cruby puts it there)" if AUTHENTICATION.nil?

# A new application that depends on that package, these generators run in it.
def generated(name, *generators)
  cybertrain(WORK, "new", name, "--path", CheckApp::REPO, "--skip-spin")
  dir = File.join(WORK, name)
  File.write(File.join(dir, "spin.toml"), "cybertrain-authentication = { path = \"#{File.expand_path(AUTHENTICATION)}\" }\n", mode: "a")
  generators.each { |words| cybertrain(dir, "generate", *words.split) }
  CheckApp::Copy.new(dir)
end

test "a new application, with one of everything" do
  assert_equal [], generated("empty").findings
  app = generated("shop", "authentication --confirmable", "scaffold Product name:string price:integer",
                  "scaffold Review body:text product:references photo:attachment", "mailer UserMailer welcome",
                  "component Card title", "helper prices", "job sweep", "task sweep", "active_storage", "action_text")
  assert File.file?(app.path("app/views/reviews/_form.html.erb"))
  assert_equal [], app.findings
  # Its tables, which say what its records have, are there once it is migrated.
  app.migrate
  assert_equal [[], 0], [app.findings, app.unjudged]
  assert app.text("db/schema.rb").include?('create_table "reviews"')
end

test "the other ways to sign in" do
  assert_equal [], generated("open", "authentication").findings
  assert_equal [], generated("invited", "authentication --invite-only").findings
end

Cybertrain::Test.run!
