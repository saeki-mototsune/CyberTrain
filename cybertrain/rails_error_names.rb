# The names Rails gives the exceptions of the models, the database and the jobs, each
# with the class CyberTrain raises in its place (docs/design.md D267). The
# constants are in cybertrain/active_record.rb, active_model.rb and active_job.rb; this list
# is for what compares names: gen, and a String given to `rescue_from`.
# test/rails_error_names.rb holds the two together.
module Cybertrain
  # @api private
  module RailsErrorNames
    OWN = {
      "ActiveRecord::ActiveRecordError" => "Cybertrain::RecordError",
      "ActiveRecord::AdapterError" => "Cybertrain::DB::Error",
      "ActiveRecord::StatementInvalid" => "Cybertrain::DB::Error",
      "ActiveRecord::WrappedDatabaseException" => "Cybertrain::DB::KeyViolation",
      "ActiveRecord::RecordNotUnique" => "Cybertrain::DB::UniqueViolation",
      "ActiveRecord::InvalidForeignKey" => "Cybertrain::DB::ForeignKeyViolation",
      "ActiveRecord::NotNullViolation" => "Cybertrain::DB::NotNullViolation",
      "ActiveRecord::CheckViolation" => "Cybertrain::DB::CheckViolation",
      "ActiveRecord::ValueTooLong" => "Cybertrain::DB::ValueTooLong",
      "ActiveRecord::RangeError" => "Cybertrain::DB::ValueOutOfRange",
      "ActiveRecord::TransactionRollbackError" => "Cybertrain::DB::Deadlock",
      "ActiveRecord::Deadlocked" => "Cybertrain::DB::Deadlock",
      "ActiveRecord::LockWaitTimeout" => "Cybertrain::DB::LockTimeout",
      "ActiveRecord::StatementTimeout" => "Cybertrain::DB::StatementTimeout",
      "ActiveRecord::ConnectionFailed" => "Cybertrain::DB::ConnectionLost",
      "ActiveRecord::ConnectionNotEstablished" => "Cybertrain::DB::NotConnected",
      "ActiveRecord::TransactionIsolationError" => "Cybertrain::DB::IsolationError",
      "ActiveRecord::Rollback" => "Cybertrain::DB::Rollback",
      "ActiveRecord::RecordNotFound" => "Cybertrain::RecordNotFound",
      "ActiveRecord::RecordInvalid" => "Cybertrain::RecordInvalid",
      "ActiveRecord::RecordNotSaved" => "Cybertrain::RecordNotSaved",
      "ActiveRecord::RecordNotDestroyed" => "Cybertrain::RecordNotDestroyed",
      "ActiveRecord::SoleRecordExceeded" => "Cybertrain::SoleRecordExceeded",
      "ActiveRecord::StaleObjectError" => "Cybertrain::StaleObjectError",
      "ActiveRecord::DeleteRestrictionError" => "Cybertrain::DeleteRestrictionError",
      "ActiveRecord::ReadonlyAttributeError" => "Cybertrain::ReadonlyAttributeError",
      "ActiveRecord::UnknownAttributeError" => "Cybertrain::UnknownAttributeError",
      "ActiveRecord::MigrationError" => "Cybertrain::Migration::MigrationError",
      "ActiveRecord::IrreversibleMigration" => "Cybertrain::Migration::IrreversibleMigration",
      "ActiveModel::UnknownAttributeError" => "Cybertrain::UnknownAttributeError",
      "ActiveModel::MissingAttributeError" => "Cybertrain::MissingAttributeError",
      "ActiveModel::StrictValidationFailed" => "Cybertrain::StrictValidationFailed",
      "ActiveModel::ValidationError" => "Cybertrain::ValidationError",
      "ActiveJob::DeserializationError" => "Cybertrain::Job::DeserializationError",
      "ActiveJob::SerializationError" => "Cybertrain::Job::SerializationError"
    }.freeze
  end
end
