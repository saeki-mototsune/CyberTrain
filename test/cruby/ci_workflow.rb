require "cybertrain/test"
require "cybertrain/cli"
require "yaml"

# The two-stage workflow `cybertrain new` writes, read as GitHub reads it
# (docs/design.md D227): `test` on every pull request without Spinel,
# `compiled` on a push to main and on a pull request labelled ci:compiled.
# And what setup-cybertrain leaves out with `spinel: false`. Not preview
# code: it is here because Spinel has no YAML. The file's text is
# test/cli_new.rb's.

ACTION = YAML.load_file(".github/actions/setup-cybertrain/action.yml")

def workflow(database)
  YAML.safe_load(Cybertrain::CLI::Templates.ci_workflow("shop", database))
end

# YAML 1.1 reads the key `on` as true.
def triggers(ci) = ci["on"] || ci[true]

# A job's steps that run something, by their commands.
def commands(job)
  job["steps"].filter_map { |step| step["run"] }
end

CLI = "ruby -I \"$CYBERTRAIN_PATH\" \"$CYBERTRAIN_PATH/exe/cybertrain\""

%w[sqlite mysql].each do |database|
  test "#{database}: pull requests run on each push and when a label is added" do
    on = triggers(workflow(database))
    assert_equal({ "branches" => ["main"] }, on["push"])
    assert_equal({ "types" => %w[opened synchronize reopened labeled] }, on["pull_request"])
  end

  test "#{database}: test runs always, without Spinel: check, then the tests under CRuby" do
    job = workflow(database)["jobs"]["test"]
    refute job.key?("if")
    setup = job["steps"].find { |step| step["uses"].to_s.include?("setup-cybertrain@") }
    assert_equal "false", setup["with"]["spinel"].to_s
    assert_equal ["#{CLI} check", "#{CLI} test"], commands(job).last(2)
    refute commands(job).any? { |command| command.include?("spin ") }
  end

  test "#{database}: compiled runs on a push or with the label, and compiles" do
    job = workflow(database)["jobs"]["compiled"]
    assert_equal "github.event_name == 'push' || contains(github.event.pull_request.labels.*.name, 'ci:compiled')", job["if"]
    setup = job["steps"].find { |step| step["uses"].to_s.include?("setup-cybertrain@") }
    refute setup.key?("with")
    assert_equal ["spin lock && git diff --exit-code spin.lock", "SPIN_DEBUG=1 spin run gen -- --check",
                  "#{CLI} test --compiled"], commands(job).last(3)
  end
end

test "mysql: both jobs have the server, the root user's step and DATABASE_URL on the tests" do
  workflow("mysql")["jobs"].each_value do |job|
    assert_equal "shop_test", job["services"]["mysql"]["env"]["MYSQL_DATABASE"]
    assert_equal "MySQL accepts root without TLS", job["steps"][1]["name"]
    assert_equal "mysql://root:cybertrain@127.0.0.1:3306/shop_test?ssl_mode=disabled", job["steps"].last["env"]["DATABASE_URL"]
  end
  workflow("sqlite")["jobs"].each_value { |job| refute job.key?("services") }
end

test "every step that runs the CLI has the framework's path" do
  %w[sqlite mysql].each do |database|
    workflow(database)["jobs"].each_value do |job|
      job["steps"].select { |step| step["run"].to_s.start_with?("ruby ") }.each do |step|
        assert_equal "${{ steps.cybertrain.outputs.framework-path }}", step["env"]["CYBERTRAIN_PATH"]
      end
      assert_equal 1, job["steps"].count { |step| step["id"] == "cybertrain" }
    end
  end
end

test "setup-cybertrain installs Spinel unless `spinel` is false" do
  input = ACTION["inputs"]["spinel"]
  assert_equal ["true", false], [input["default"], input["required"]]
  steps = ACTION["runs"]["steps"]
  without = steps.reject { |step| step["if"].to_s.include?("inputs.spinel != 'false'") }.map { |step| step["name"] || step["uses"][/\A[^@]+/] }
  assert_equal ["Install SQLite, zlib and OpenSSL headers (Linux)", "Point the compiler at Homebrew's OpenSSL (macOS)",
                "ruby/setup-ruby", "Read the framework commit from spin.lock", "Fetch the framework at the locked commit",
                "Locate the framework and its Spinel release"], without
  assert_equal 3, steps.size - without.size
end

Cybertrain::Test.run!
