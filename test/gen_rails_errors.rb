# Rails' names in an application (docs/design.md D267): which files gen/app.rb
# requires for them, and the exceptions gen refuses.
require "cybertrain/test"
require "cybertrain/generator/manifest"
require "cybertrain/generator/migrations_emitter"
require "cybertrain/generator/rails_errors"
require "cybertrain/generator/rescue_names"
require "tmpdir"
require "fileutils"

Gen = Cybertrain::Gen

# An application of these files.
def with_app(files)
  dir = Dir.mktmpdir("cybertrain-rails-errors")
  files.each do |path, source|
    FileUtils.mkdir_p(File.dirname("#{dir}/#{path}"))
    File.write("#{dir}/#{path}", source)
  end
  yield dir
  FileUtils.rm_rf(dir)
  nil
end

def specs(path, source)
  found = Array.new(0) { "" }
  with_app({ path => source }) { |dir| Gen::Manifest.framework_specs(dir).each { |spec| found << spec } }
  found
end

# What gen refuses in the files, without the directory; "" for nothing.
def refusal(files)
  text = ""
  with_app(files) do |dir|
    Gen::RailsErrors.check(dir)
  rescue ArgumentError => e
    text = e.message.delete_prefix("#{dir}/")
  end
  text
end

RECORD = ["cybertrain/active_record"].freeze
MODEL = ["cybertrain/active_model"].freeze

test "a name in any folder the program loads requires its file" do
  use = "begin\n  work\nrescue ActiveRecord::RecordNotUnique\nend\n"
  %w[app/services/a.rb app/controllers/a_controller.rb app/helpers/a_helper.rb lib/a.rb lib/tasks/a.rake config/app.rb
     config/initializers/a.rb test/models/a_test.rb db/seeds.rb].each { |path| assert_equal RECORD, specs(path, use) }
  assert_equal RECORD, specs("app/services/a.rb", "::ActiveRecord::Base.transaction { work }\n")
  assert_equal RECORD, specs("app/controllers/a_controller.rb", "rescue_from \"ActiveRecord::RecordNotFound\", with: :gone\n")
  assert_equal MODEL, specs("app/services/a.rb", "ActiveModel::Type::Boolean.new.cast(value)\n")
  assert_equal MODEL, specs("app/views/a/index.html.erb", "<%= ActiveModel::Type::Boolean.new.cast(value) %>\n")
  assert_equal RECORD + MODEL, specs("app/a.rb", "[ActiveModel::MissingAttributeError, ActiveRecord::Rollback]\n")
end

test "a comment, another library's name and one CyberTrain has not require nothing" do
  assert_equal [], specs("app/services/a.rb", "# ActiveRecord::Base\nFoo::ActiveRecord::Base\nActiveRecord::Whatever\n")
  assert_equal [], specs("app/services/a.rb", "ActiveModel::ForbiddenAttributesError\n")
  # A template of a generator, which is no Ruby.
  assert_equal RECORD, specs("lib/generators/a.rb", "x = \"<%= ActiveRecord::Base\n")
end

test "an exception CyberTrain has not is refused, with what to write" do
  source = "class A\n  def run\n    work\n  rescue ActiveRecord::QueryCanceled\n    nil\n  end\nend\n"
  assert_equal "app/services/a.rb:4: CyberTrain has no ActiveRecord::QueryCanceled: a statement that ran out of its time " \
               "or was stopped raises ActiveRecord::StatementTimeout", refusal({ "app/services/a.rb" => source })
  assert_equal "lib/tasks/a.rake:1: CyberTrain has no ActiveRecord::ReadOnlyError: a write inside connected_to(role: :reading) " \
               "goes to the primary", refusal({ "lib/tasks/a.rake" => "raise ActiveRecord::ReadOnlyError\n" })
  assert_equal "", refusal({ "lib/tasks/a.rake" => "raise ActiveModel::ValidationError\n" })
  assert_equal "app/views/a.html.erb:2: CyberTrain has no ActiveRecord::NoDatabaseError: what cannot be connected to raises " \
               "ActiveRecord::ConnectionNotEstablished",
               refusal({ "app/views/a.html.erb" => "<p>\n<% rescue ActiveRecord::NoDatabaseError %>\n" })
  assert_equal "", refusal({ "app/views/a.html.erb" => "<p>ActiveRecord::NoDatabaseError</p>\n" })
  # A comment, a String, a guard, a name of the application's own; what
  # else lib/ holds may be loaded by nothing.
  assert_equal "", refusal({ "app/a.rb" => "# ActiveRecord::QueryCanceled\nputs \"ActiveRecord::QueryCanceled\"\n" })
  assert_equal "", refusal({ "app/a.rb" => "x = defined?(ActiveRecord::QueryCanceled)\n" })
  assert_equal "", refusal({ "app/a.rb" => source, "config/app.rb" => "ActiveRecord::QueryCanceled = Class.new(StandardError)\n" })
  assert_equal "", refusal({ "app/a.rb" => source, "lib/b.rb" => "module ActiveRecord\n  class QueryCanceled < StandardError\n" \
                                                                  "  end\nend\n" })
  assert_equal "", refusal({ "lib/a.rb" => source })
end

OWN_DEFINITION = "remove this definition, CyberTrain has the name"
OWN_CLASS = "remove this definition, or leave out the superclass: CyberTrain has the name"

test "the application's own definition of a name CyberTrain has is refused" do
  use = "begin\n  work\nrescue ActiveRecord::RecordNotFound\n  nil\nend\n"
  nested = "module ActiveRecord\n  class RecordNotFound < StandardError\n  end\nend\n"
  assert_equal "config/initializers/names.rb:2: ActiveRecord::RecordNotFound: #{OWN_CLASS}",
               refusal({ "app/a.rb" => use, "config/initializers/names.rb" => nested })
  assert_equal "lib/names.rb:2: ActiveRecord::RecordNotFound: #{OWN_CLASS}", refusal({ "lib/names.rb" => nested })
  assert_equal "app/a.rb:1: ActiveModel::StrictValidationFailed: #{OWN_CLASS}",
               refusal({ "app/a.rb" => "class ActiveModel::StrictValidationFailed < StandardError; end\n" })
  assert_equal "app/a.rb:3: ActiveRecord::RecordInvalid: #{OWN_DEFINITION}",
               refusal({ "app/a.rb" => "module ActiveRecord\n  Other = 1\n  RecordInvalid = Cybertrain::RecordInvalid\nend\n" })
  assert_equal "app/a.rb:1: ActiveRecord::RecordInvalid: #{OWN_DEFINITION}",
               refusal({ "app/a.rb" => "ActiveRecord::RecordInvalid = Class.new(StandardError)\n" })
  assert_equal "lib/a.rb:1: ActiveRecord::RecordNotFound: #{OWN_CLASS}",
               refusal({ "lib/a.rb" => "module ActiveRecord; class RecordNotFound < StandardError; end; end\n" })
  assert_equal "app/a.rb:1: ActiveRecord::Base: #{OWN_DEFINITION}",
               refusal({ "app/a.rb" => "ActiveRecord::Base = Cybertrain::Model\n" })
  assert_equal "test/a.rb:1: ActiveRecord::RecordNotFound: #{OWN_CLASS}",
               refusal({ "test/a.rb" => "class ActiveRecord::RecordNotFound < StandardError; end\n" })
  assert_equal "app/a.rb:2: ActiveRecord::RecordNotFound: #{OWN_CLASS}",
               refusal({ "app/a.rb" => "module Shop\n  class ::ActiveRecord::RecordNotFound < StandardError\n  end\nend\n" })
  assert_equal "app/a.rb:1: ActiveRecord::RecordInvalid: #{OWN_DEFINITION}",
               refusal({ "app/a.rb" => "::ActiveRecord::RecordInvalid = Class.new(StandardError)\n" })
  assert_equal "", refusal({ "app/a.rb" => "class ::ActiveRecord::Base\nend\n" })
end

test "what opens a class of CyberTrain's again, or only looks like a definition, is not refused" do
  assert_equal "", refusal({ "app/a.rb" => "module ActiveRecord\n  class Base\n    def self.many = 1\n  end\nend\n" })
  assert_equal "", refusal({ "app/a.rb" => "class ActiveRecord::Base < Cybertrain::Model\nend\n" })
  assert_equal "", refusal({ "app/a.rb" => "module Shop\n  class RecordNotFound < StandardError\n  end\nend\n" \
                                           "x = ActiveRecord::RecordNotFound\n" })
  assert_equal "", refusal({ "app/a.rb" => "same = ActiveRecord::RecordNotFound == klass\n" })
  assert_equal "", refusal({ "app/a.rb" => "module Shop\n  module ActiveRecord\n    class RecordNotFound < StandardError\n" \
                                           "    end\n  end\nend\n" })
  assert_equal "", refusal({ "app/a.rb" => "# module ActiveRecord\n#   RecordInvalid = 1\n" })
end

test "a name is of what exists or of what is refused, not of both" do
  assert_equal [], Gen::RailsErrors::MISSING.keys.select { |name| Gen::RailsErrors.ours?(name) }
end

test "a job's retry_on and discard_on take the names; the handler names CyberTrain's class" do
  job = "class SyncJob < ApplicationJob\n  retry_on ActiveRecord::Deadlocked, attempts: 2\n" \
        "  discard_on ::ActiveRecord::RecordNotFound\n  def perform\n  end\nend\n"
  base = "class ApplicationJob < Cybertrain::Job::Base\nend\n"
  with_app({ "app/jobs/application_job.rb" => base, "app/jobs/sync_job.rb" => job }) do |dir|
    infos = Gen::JobScan.scan_dir("#{dir}/app/jobs")
    assert_equal [["Cybertrain::DB::Deadlock"], ["Cybertrain::RecordNotFound"]],
                 infos[1].job_body.policies.map { |policy| policy.policy_errors }
    assert_equal RECORD, Gen::Manifest.framework_specs(dir)
  end
  message = ""
  with_app({ "app/jobs/application_job.rb" => base,
             "app/jobs/sync_job.rb" => job.sub("Deadlocked", "SerializationFailure") }) do |dir|
    Gen::JobScan.scan_dir("#{dir}/app/jobs")
  rescue Gen::JobScan::Error => e
    message = e.message.delete_prefix("#{dir}/")
  end
  assert_equal "app/jobs/sync_job.rb:2: CyberTrain has no ActiveRecord::SerializationFailure: MySQL reports it as " \
               "ActiveRecord::Deadlocked", message
end

test "gen/migrations.rb requires cybertrain/active_record for a migration that names it" do
  path = "db/migrate/20260101000000_drop_notes.rb"
  source = "class DropNotes < Cybertrain::Migration\n  def down\n    raise ActiveRecord::IrreversibleMigration\n  end\nend\n"
  with_app({ path => source }) do |dir|
    assert_includes Gen::MigrationsEmitter.emit(dir), "require \"cybertrain/migration\"\nrequire \"cybertrain/active_record\"\n"
  end
  with_app({ path => source.sub("ActiveRecord", "Cybertrain::Migration") }) do |dir|
    refute Gen::MigrationsEmitter.emit(dir).include?("active_record")
  end
end

test "a migration may raise MigrationError, and an error of Rails' runner is refused" do
  path = "db/migrate/20260101000000_drop_notes.rb"
  source = "class DropNotes < ActiveRecord::Migration[7.0]\n  def up\n    raise ActiveRecord::MigrationError, \"no\"\n  end\nend\n"
  with_app({ path => source }) do |dir|
    Gen::RailsErrors.check(dir)
    assert_includes Gen::MigrationsEmitter.emit(dir), "require \"cybertrain/active_record\"\nrequire \"cybertrain/migration/rails\"\n"
  end
  message = ""
  with_app({ path => source.sub("MigrationError", "PendingMigrationError") }) do |dir|
    Gen::RailsErrors.check(dir)
  rescue ArgumentError => e
    message = e.message.delete_prefix("#{dir}/")
  end
  assert_includes message, "#{path}:3: CyberTrain has no ActiveRecord::PendingMigrationError: "
end

test "a rescue_from String of one of the names is known" do
  assert Gen::RescueNames.known?("ActiveRecord::RecordNotFound", [])
  refute Gen::RescueNames.known?("ActiveRecord::Nothing", [])
end

Cybertrain::Test.run!
