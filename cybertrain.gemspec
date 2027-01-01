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
    "cybertrain/spin_stamp.rb",
    "cybertrain/cli.rb",
    "cybertrain/crypto.rb",
    "cybertrain/cli/new_app.rb",
    "cybertrain/cli/scaffold.rb",
    "cybertrain/cli/source_edit.rb",
    "cybertrain/cli/authentication.rb",
    "cybertrain/cli/agent_token_edits.rb",
    "cybertrain/cli/line_diff.rb",
    "cybertrain/cli/attachment.rb",
    "cybertrain/cli/active_storage.rb",
    "cybertrain/cli/action_text.rb",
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
    "cybertrain/cli/test_build.rb",
    "cybertrain/cli/cruby_test.rb",
    "cybertrain/cli/packages.rb",
    "cybertrain/cli/update.rb",
    "cybertrain/cli/ci_migration.rb",
    "cybertrain/cli/package_migration.rb",
    "cybertrain/cli/importmap.rb",
    "cybertrain/cli/console.rb",
    "cybertrain/cli/generator_base.rb",
    "cybertrain/cli/generator_gems.rb",
    "cybertrain/cli/port.rb",
    "cybertrain/cli/port/analysis.rb",
    "cybertrain/cli/port/compare.rb",
    "cybertrain/cli/port/compare/accepted.rb",
    "cybertrain/cli/port/compare/body.rb",
    "cybertrain/cli/port/compare/cookies.rb",
    "cybertrain/cli/port/compare/differ.rb",
    "cybertrain/cli/port/compare/entities.rb",
    "cybertrain/cli/port/compare/headers.rb",
    "cybertrain/cli/port/compare/hunks.rb",
    "cybertrain/cli/port/compare/isolation.rb",
    "cybertrain/cli/port/compare/json_lines.rb",
    "cybertrain/cli/port/compare/line.rb",
    "cybertrain/cli/port/compare/markup.rb",
    "cybertrain/cli/port/compare/times.rb",
    "cybertrain/cli/port/compare/recording.rb",
    "cybertrain/cli/port/compare/replayer.rb",
    "cybertrain/cli/port/compare/report.rb",
    "cybertrain/cli/port/compare/route_filter.rb",
    "cybertrain/cli/port/compare/server.rb",
    "cybertrain/cli/port/compare/values.rb",
    "cybertrain/cli/port/estimate.rb",
    "cybertrain/cli/port/json_report.rb",
    "cybertrain/cli/port/record.rb",
    "cybertrain/cli/port/recorder.rb",
    "cybertrain/cli/port/report.rb",
    "cybertrain/cli/port/resources.rb",
    "cybertrain/cli/port/rule.rb",
    "cybertrain/cli/port/rules/controllers.rb",
    "cybertrain/cli/port/rules/gems.rb",
    "cybertrain/cli/port/rules/models.rb",
    "cybertrain/cli/port/rules/ruby.rb",
    "cybertrain/cli/port/rules/services.rb",
    "cybertrain/cli/port/rules/views.rb",
    "cybertrain/cli/port/runbook.md",
    "cybertrain/cli/port/scan/assets.rb",
    "cybertrain/cli/port/scan/association_forms.rb",
    "cybertrain/cli/port/scan/association_inverses.rb",
    "cybertrain/cli/port/scan/constants.rb",
    "cybertrain/cli/port/scan/controllers.rb",
    "cybertrain/cli/port/scan/database.rb",
    "cybertrain/cli/port/scan/declaration_forms.rb",
    "cybertrain/cli/port/scan/encoded_text.rb",
    "cybertrain/cli/port/scan/form_objects.rb",
    "cybertrain/cli/port/scan/leftovers.rb",
    "cybertrain/cli/port/scan/migrations.rb",
    "cybertrain/cli/port/scan/model_index.rb",
    "cybertrain/cli/port/scan/models.rb",
    "cybertrain/cli/port/scan/names.rb",
    "cybertrain/cli/port/scan/queries.rb",
    "cybertrain/cli/port/scan/route_objects.rb",
    "cybertrain/cli/port/scan/routes.rb",
    "cybertrain/cli/port/scan/ruby.rb",
    "cybertrain/cli/port/scan/schema_reader.rb",
    "cybertrain/cli/port/scan/services.rb",
    "cybertrain/cli/port/scan/services/channels.rb",
    "cybertrain/cli/port/scan/services/class_bodies.rb",
    "cybertrain/cli/port/scan/services/config.rb",
    "cybertrain/cli/port/scan/services/gems.rb",
    "cybertrain/cli/port/scan/services/jobs.rb",
    "cybertrain/cli/port/scan/services/mail.rb",
    "cybertrain/cli/port/scan/services/tests.rb",
    "cybertrain/cli/port/scan/template.rb",
    "cybertrain/cli/port/scan/template_helpers.rb",
    "cybertrain/cli/port/scan/view_files.rb",
    "cybertrain/cli/port/scan/view_helpers.rb",
    "cybertrain/cli/port/scan/views.rb",
    "cybertrain/cli/port/setup.rb",
    "cybertrain/cli/port/source.rb",
    "cybertrain/cli/port/tables.rb",
    "cybertrain/cli/port/worksheets.rb",
    "cybertrain/test_files.rb",
    "cybertrain/test/args.rb",
    "cybertrain/generator/association_options.rb",
    "cybertrain/generator/inflector.rb",
    "cybertrain/generator/dialect.rb",
    "cybertrain/generator/route_files.rb",
    "cybertrain/generator/recurring_emitter.rb",
    "cybertrain/generator/recurring_schedule.rb",
    "cybertrain/generator/recurring_tasks.rb",
    "cybertrain/generator/locale_yaml.rb",
    "cybertrain/generator/source_text.rb",
    "cybertrain/cron.rb",
    "cybertrain/time_zone.rb",
    "cybertrain/route_pattern.rb",
    "cybertrain/ident.rb",
    "cybertrain/feature_catalog.rb",
    "exe/cybertrain",
    "README.md"
  ]
  spec.require_paths = ["."]
  spec.bindir = "exe"
  spec.executables = ["cybertrain"]
end
