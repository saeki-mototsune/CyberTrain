# cybertrain/active_record: the class a Rails application's models inherit
# from, and the exceptions they raise, by Rails' names (docs/design.md D267).
# gen/app.rb requires it when a file of the application names one of them. A
# file that runs before gen/app.rb and names one outside a method or a block
# (config/app.rb) requires it itself.
require "cybertrain/exception_lineage"
require "cybertrain/migration"
require "cybertrain/model"
require "cybertrain/rails_error_names"

# A String of `rescue_from` may be one of these names too.
Cybertrain::RailsErrorNames::OWN.each { |name, own| Cybertrain::ExceptionLineage::OTHER_NAMES[name] = own }

# Rails' namespace of the models, as far as CyberTrain has it.
#
# An exception's name here is another name of CyberTrain's class: `rescue
# ActiveRecord::RecordNotUnique` and `rescue Cybertrain::DB::UniqueViolation`
# are the same, and the class answers `name` with the second.
# @api public
module ActiveRecord
  # Another name of {Cybertrain::Model} to inherit from:
  # `class ApplicationRecord < ActiveRecord::Base`. A class of its own, not an
  # alias: to Spinel a class opened again with its superclass under another
  # name is a superclass mismatch (spikes/NOTES.md rule 135).
  # @api public
  class Base < Cybertrain::Model
    # {Cybertrain::DB.connected_to}: the block's reads go to the replica with
    # `role: :reading`. There are no shards.
    # @param role [Symbol] :reading or :writing
    # @return [Object] the block's value
    # @api public
    def self.connected_to(role: :writing, &block) = Cybertrain::DB.connected_to(role: role, &block)
  end

  # Everything below but {UnknownAttributeError}.
  # @api public
  ActiveRecordError = Cybertrain::RecordError

  # Every error of the database. Rails' ConnectionNotEstablished is not a
  # StatementInvalid; here it is one.
  # @api public
  StatementInvalid = Cybertrain::DB::Error
  # @api public
  AdapterError = Cybertrain::DB::Error
  # @api public
  WrappedDatabaseException = Cybertrain::DB::KeyViolation
  # @api public
  RecordNotUnique = Cybertrain::DB::UniqueViolation
  # @api public
  InvalidForeignKey = Cybertrain::DB::ForeignKeyViolation
  # @api public
  NotNullViolation = Cybertrain::DB::NotNullViolation
  # Rails 8.1's name; until then a CHECK constraint raises StatementInvalid.
  # @api public
  CheckViolation = Cybertrain::DB::CheckViolation
  # @api public
  ValueTooLong = Cybertrain::DB::ValueTooLong
  # @api public
  RangeError = Cybertrain::DB::ValueOutOfRange
  # Deadlocked's parent. MySQL has no other error of this kind.
  # @api public
  TransactionRollbackError = Cybertrain::DB::Deadlock
  # @api public
  Deadlocked = Cybertrain::DB::Deadlock
  # @api public
  LockWaitTimeout = Cybertrain::DB::LockTimeout
  # @api public
  StatementTimeout = Cybertrain::DB::StatementTimeout
  # The connection went away. Here it is also the parent of
  # {ConnectionNotEstablished}.
  # @api public
  ConnectionFailed = Cybertrain::DB::ConnectionLost
  # @api public
  ConnectionNotEstablished = Cybertrain::DB::NotConnected
  # @api public
  TransactionIsolationError = Cybertrain::DB::IsolationError
  # @api public
  Rollback = Cybertrain::DB::Rollback

  # @api public
  RecordNotFound = Cybertrain::RecordNotFound
  # @api public
  RecordInvalid = Cybertrain::RecordInvalid
  # @api public
  RecordNotSaved = Cybertrain::RecordNotSaved
  # @api public
  RecordNotDestroyed = Cybertrain::RecordNotDestroyed
  # @api public
  SoleRecordExceeded = Cybertrain::SoleRecordExceeded
  # @api public
  StaleObjectError = Cybertrain::StaleObjectError
  # @api public
  DeleteRestrictionError = Cybertrain::DeleteRestrictionError
  # @api public
  ReadonlyAttributeError = Cybertrain::ReadonlyAttributeError
  # @api public
  UnknownAttributeError = Cybertrain::UnknownAttributeError
  # @api public
  MigrationError = Cybertrain::Migration::MigrationError
  # @api public
  IrreversibleMigration = Cybertrain::Migration::IrreversibleMigration
end
