# The `cybertrain` command as a gem. Only the CLI (the `cybertrain`
# command) ships here and runs under CRuby; the framework itself is a spin package that `cybertrain new`
# points the app's spin.toml at (the git tag v#{VERSION}), so the two are
# released from the same tag. Spinel is not in the gem either: the CLI
# builds the pinned release into ~/.cybertrain the first time it needs it.
require_relative "cybertrain/version"

Gem::Specification.new do |spec|
  spec.name = "cybertrain"
  spec.version = Cybertrain::VERSION
  spec.authors = ["Saeki Mototsune"]
  spec.summary = "The cybertrain CLI: scaffold Rails-shaped apps for the Spinel AOT Ruby compiler"
  spec.description = <<~TEXT
    cybertrain is a Rails-shaped web framework written for Spinel, which
    compiles an application into a native binary. This gem installs the
    `cybertrain` command (`cybertrain new`, `generate scaffold`,
    `db migrate`, `server`, `build`). The first command that needs Spinel
    builds the pinned release into ~/.cybertrain (a C compiler, make, git,
    curl and the SQLite, zlib and OpenSSL headers are required);
    `cybertrain doctor` checks.
  TEXT
  spec.license = "MIT"
  spec.homepage = Cybertrain::REPOSITORY
  spec.metadata = {
    "source_code_uri" => Cybertrain::REPOSITORY,
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.2"

  # The CLI and exactly what it requires (checked by script/gate, which
  # the Gate workflow runs). The rest of cybertrain/ is the framework,
  # which only compiles under Spinel.
  spec.files = [
    "cybertrain/version.rb",
    "cybertrain/app_name.rb",
    "cybertrain/shell.rb",
    "cybertrain/cli.rb",
    "cybertrain/crypto.rb",
    "cybertrain/cli/new_app.rb",
    "cybertrain/cli/scaffold.rb",
    "cybertrain/cli/source_edit.rb",
    "cybertrain/cli/authentication.rb",
    "cybertrain/cli/authentication_tests.rb",
    "cybertrain/cli/line_diff.rb",
    "cybertrain/cli/attachment.rb",
    "cybertrain/cli/active_storage.rb",
    "cybertrain/cli/action_text.rb",
    "cybertrain/cli/action_mailbox.rb",
    "cybertrain/cli/helper.rb",
    "cybertrain/cli/component.rb",
    "cybertrain/cli/job.rb",
    "cybertrain/cli/mailer.rb",
    "cybertrain/cli/task.rb",
    "cybertrain/cli/templates.rb",
    "cybertrain/cli/build.rb",
    "cybertrain/cli/build_lock.rb",
    "cybertrain/cli/tool_binary.rb",
    "cybertrain/cli/toolchain.rb",
    "cybertrain/cli/static_toolchain.rb",
    "cybertrain/cli/static_build.rb",
    "cybertrain/cli/desktop_bundle.rb",
    "cybertrain/cli/mac_signature.rb",
    "cybertrain/licenses.rb",
    "cybertrain/static_parts.rb",
    "cybertrain/cli/framework_version.rb",
    "cybertrain/cli/dev_server.rb",
    "cybertrain/cli/dev_server/machine.rb",
    "cybertrain/cli/dev_server/process_table.rb",
    "cybertrain/cli/dev_server/owned_run.rb",
    "cybertrain/cli/dev_server/processes.rb",
    "cybertrain/cli/dev_server/holding.rb",
    "cybertrain/cli/dev_server/watch.rb",
    "cybertrain/cli/dev_server/rule_check.rb",
    "cybertrain/cli/test_command.rb",
    "cybertrain/cli/cruby_test.rb",
    "cybertrain/cli/packages.rb",
    "cybertrain/cli/update.rb",
    "cybertrain/cli/ci_migration.rb",
    "cybertrain/cli/importmap.rb",
    "cybertrain/cli/console.rb",
    "cybertrain/cli/generator_base.rb",
    "cybertrain/cli/generator_gems.rb",
    "cybertrain/test_files.rb",
    "cybertrain/test/args.rb",
    "cybertrain/generator/inflector.rb",
    "cybertrain/generator/dialect.rb",
    "cybertrain/ident.rb",
    "exe/cybertrain",
    "README.md"
  ]
  spec.require_paths = ["."]
  spec.bindir = "exe"
  spec.executables = ["cybertrain"]
end
