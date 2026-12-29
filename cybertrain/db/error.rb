module Cybertrain
  # The parent of what the models and the database raise: {DB::Error} and its
  # classes, {DB::Rollback}, {RecordNotFound}, {RecordInvalid},
  # {StaleObjectError} and the others, as Rails' ActiveRecord::ActiveRecordError
  # is of Active Record's. Nothing raises it itself. As in Rails, an attribute
  # that is unknown or was not loaded ({UnknownAttributeError},
  # {MissingAttributeError}) is a NoMethodError, and {StrictValidationFailed}
  # a StandardError.
  # @api public
  class RecordError < StandardError
  end

  module DB
    # Raised for every failed database call, on either adapter (a failed
    # statement's message is the database's own followed by `(sql: ...)`:
    # SQLite's text, or MySQL's with "(MySQL CODE, SQLSTATE)"; a failed
    # open names the SQLite path or the MySQL server, never its password),
    # and for misuse of the layer: not connected, a closed connection or
    # pool, a missing database file, an applied version with no migration.
    # The classes below narrow it; each is an Error.
    #
    # An application meets it when the database refuses a statement a model
    # or a query sent: a NOT NULL, unique or foreign key constraint, a
    # missing column, a full disk, a lock that outlasted the busy timeout
    # (SQLite) or innodb_lock_wait_timeout (MySQL). Unhandled
    # in an action it is a 500. Rescue it around one statement (a unique
    # index as the last word on a duplicate), map it with
    # `rescue_from Cybertrain::DB::Error, with: :database_error`, or name it
    # in a job's `retry_on`. Inside a {Cybertrain::DB.transaction} block do
    # not rescue it and carry on: let it leave the block.
    # @api public
    class Error < RecordError
    end

    # Raised in a {Cybertrain::DB.transaction} block to roll it back
    # without an error, as Rails' ActiveRecord::Rollback (docs/design.md
    # D158): the outermost transaction (or a `requires_new: true` savepoint)
    # rolls back, keeps the exception and answers nil. A transaction nested
    # without `requires_new` keeps it too and rolls nothing back, as in
    # Rails. Not an {Error}.
    # @api public
    class Rollback < RecordError
    end

    # The parent of {UniqueViolation} and {ForeignKeyViolation}, as Rails'
    # WrappedDatabaseException. An {Error}; nothing raises it itself.
    # @api public
    class KeyViolation < Error
    end

    # A unique or primary key constraint refused a statement (a duplicate).
    # The message is the database's own, as for {Error}. An {Error}, so
    # rescuing {Error} still catches it.
    # @api public
    class UniqueViolation < KeyViolation
    end

    # A foreign key constraint refused a statement (a missing parent or a
    # row still referenced). An {Error}.
    # @api public
    class ForeignKeyViolation < KeyViolation
    end

    # A NOT NULL column was given NULL, or on MySQL left out without a
    # default. An {Error}.
    # @api public
    class NotNullViolation < Error
    end

    # A CHECK constraint refused a row. An {Error}.
    # @api public
    class CheckViolation < Error
    end

    # A text or a binary value is longer than its column (MySQL; SQLite has
    # no such limit). An {Error}.
    # @api public
    class ValueTooLong < Error
    end

    # A number is outside its column's range (MySQL). An {Error}.
    # @api public
    class ValueOutOfRange < Error
    end

    # The database rolled a statement or transaction back to break a lock
    # cycle; the caller may run the transaction again. An {Error}.
    # @api public
    class Deadlock < Error
    end

    # A statement gave up waiting for a row's lock (MySQL's
    # innodb_lock_wait_timeout). An {Error}.
    # @api public
    class LockTimeout < Error
    end

    # A statement ran out of its time: SQLite's "database is locked" after
    # the busy timeout, MySQL's max_execution_time; or KILL QUERY stopped it.
    # An {Error}.
    # @api public
    class StatementTimeout < Error
    end

    # `transaction(isolation:)` asked for a level where it cannot be set:
    # inside a transaction, or on SQLite. Not an {Error}, as in Rails.
    # @api public
    class IsolationError < RecordError
    end

    # The connection to the database was lost (the server went away). An
    # {Error}.
    # @api public
    class ConnectionLost < Error
    end

    # There is no connection to send a statement on: the database cannot be
    # opened or reached, or the application has closed its connections or
    # opened none. A {ConnectionLost}.
    # @api public
    class NotConnected < ConnectionLost
    end

    # The names of the subclasses of {Error} above. Code that compares a
    # class by name (a String given to `assert_raises`) asks
    # {.error_subclass?}, so that a handler or an expectation for
    # Cybertrain::DB::Error covers them as the `rescue` clause does.
    ERROR_SUBCLASSES = [
      "Cybertrain::DB::KeyViolation", "Cybertrain::DB::UniqueViolation", "Cybertrain::DB::ForeignKeyViolation",
      "Cybertrain::DB::NotNullViolation", "Cybertrain::DB::CheckViolation", "Cybertrain::DB::ValueTooLong",
      "Cybertrain::DB::ValueOutOfRange", "Cybertrain::DB::Deadlock", "Cybertrain::DB::LockTimeout",
      "Cybertrain::DB::StatementTimeout", "Cybertrain::DB::ConnectionLost", "Cybertrain::DB::NotConnected"
    ].freeze

    # Whether the class named `name` is a subclass of {Error}.
    # @api private
    def self.error_subclass?(name)
      ERROR_SUBCLASSES.include?(name)
    end
  end
end
