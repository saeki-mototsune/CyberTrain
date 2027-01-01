# Cybertrain::DB::Connection for MySQL: cybertrain's MySQL adapter over
# a session of spinel-mysql, the MySQL driver cybertrain depends on
# (SpinelMysql::Session; docs/design.md D100).
#
# Its public methods are the SQLite Connection's (cybertrain/db/sqlite/
# connection.rb), with the same names and return types, so that the pool,
# DB.transaction and everything above them run unchanged; the SQLite-only
# ones (journal_mode) are not here. Each one is the session's method of
# the same name (spinel-mysql's session.rb says what MySQL does differently: the URL, the
# session settings, prepared statements, a session reopened once after it
# ended in the pool, the transaction rules), with two things added here:
#
# - The driver's errors become cybertrain's: a SpinelMysql::UniqueViolation is
#   raised as a DB::UniqueViolation with the same message, and so on for
#   ForeignKeyViolation, Deadlock, LockTimeout and ConnectionLost, every
#   other SpinelMysql::Error as a DB::Error (Connection.raise_as_db). A rescue of
#   Cybertrain::DB::Error catches what the SQLite Connection would raise.
# - Binds are made into the list the session sends here, once
#   (Connection.wire_binds): a DB::Blob as the driver's SpinelMysql::Blob, a Time
#   as Cast.sql_datetime writes it.
#
# `create:` is accepted and ignored: creating the database is `db
# create`'s, never a connection's.
require "cybertrain/cast"
require "cybertrain/db/blob"
require "cybertrain/db/error"
require "cybertrain/trace_sink"
require "cybertrain/static_binary"
require "spinel-mysql"

module Cybertrain
  module DB
    # One MySQL session. Not thread-safe on its own: threads share
    # connections through Cybertrain::DB::Pool, which hands each one to a
    # single thread at a time.
    class Connection
      # Never: a MySQL database lives in its server, and every connection
      # to the URL sees it. The Pool asks (SQLite answers true for
      # ":memory:"), so it may hold its full size and reopen a closed slot.
      # @return [Boolean]
      def self.private_database?(_target)
        false
      end

      # The target as a message or log line may show it: the URL without
      # its password (Url#to_s, "mysql://app@db.internal:3306/shop"), or
      # "the MySQL database" for a URL that does not parse (its text could
      # hold the password anywhere). Pool's log lines name the target
      # through this, never the raw DATABASE_URL.
      # @param target [String]
      # @return [String]
      # @api private
      def self.target_label(target)
        SpinelMysql::Url.parse(target.to_s).to_s
      rescue ArgumentError
        "the MySQL database"
      end

      # The name of the database the URL selects, `""` for none or for a
      # URL that does not parse (#initialize then refuses it).
      # @param target [String]
      # @return [String]
      # @api private
      def self.database_label(target)
        SpinelMysql::Url.parse(target.to_s).database.to_s
      rescue ArgumentError
        ""
      end

      # Connects to the server the URL names, authenticates and sets the
      # session.
      # @param target [String] mysql://USER[:PASSWORD]@HOST[:PORT][/DATABASE][?...]
      # @param create [Boolean] ignored (the SQLite Connection's parameter)
      # @raise [Cybertrain::DB::NotConnected] for a bad URL, a refused login
      #   or session setting, and when the server cannot be reached (refused,
      #   unreachable, timed out, TLS failed)
      def initialize(target, create: true)
        # The console's sandbox (#enter_sandbox!), and how many #begin!
        # levels are open inside its transaction.
        @sandboxed = false
        @sandbox_levels = 0
        # The database's name on a statement's log record (docs/design.md D221).
        @db_name = Connection.database_label(target)
        @session = open_mysql_session(target.to_s)
      rescue SpinelMysql::Error => e
        raise Cybertrain::DB::NotConnected, StaticBinary.tls_failure(e.message)
      end

      # The driver's session for target: #initialize opens it here, so a
      # test can run a Connection over a scripted session
      # (test/db_mysql_driver.rb).
      # @return [SpinelMysql::Session]
      # @api private
      def open_mysql_session(target)
        SpinelMysql::Session.new(target)
      end

      # Runs one statement with positional `?` binds and returns its rows as
      # Hashes keyed by column name (an empty Array for DDL/DML).
      # @param sql [String]
      # @param binds [Array<Object>] one value per `?` (build them with
      #   {Cast.binds}): nil, true / false (1 / 0), Integer, Float, Time (UTC
      #   text), Date, DB::Blob (its bytes), anything else as its to_s
      # @param statement_name [String] what a log record calls it, `""` for
      #   none (the models' own: `Article Load`)
      # @return [Array<Hash{String => Object}>]
      # @raise [Cybertrain::DB::Error] when the statement fails, or the
      #   connection is closed
      # @api public
      def execute(sql, binds = [], statement_name = "")
        run_statement(sql, binds, false, statement_name)
      end

      # execute for the ORM: a DATETIME or TIMESTAMP column comes back as a
      # UTC Time (with microseconds; Cast.time_or_nil takes it as is)
      # instead of its text, before 1970 too; a value that does not read as
      # one (a zero date) stays text. Relation reads its rows through this; execute
      # keeps returning the text.
      def execute_models(sql, binds = [], statement_name = "")
        run_statement(sql, binds, true, statement_name)
      end

      # {run_statement_now}, timed for the telemetry sink when it observes
      # SQL (docs/design.md D119): one question to the sink otherwise.
      def run_statement(sql, binds, epoch, statement_name)
        sink = Cybertrain.trace_sink
        return run_statement_now(sql, binds, epoch) unless sink.observes_sql?

        sink.sql_started(sql)
        # When it started on the sink's clock; how long it took on the
        # monotonic one, which a test's travel_to does not stop (D81).
        started = sink.sink_micros
        mono = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond)
        begin
          rows = run_statement_now(sql, binds, epoch)
        rescue StandardError => e
          elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) - mono
          sink.statement_ran(sql, statement_name, "mysql", @db_name, started, elapsed)
          raise e
        end
        elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC, :microsecond) - mono
        sink.statement_ran(sql, statement_name, "mysql", @db_name, started, elapsed)
        rows
      end

      def run_statement_now(sql, binds, epoch)
        # Before the binds are made into the wire list, as the old
        # Connection checked it: a bind whose to_s raises must not hide it.
        raise Cybertrain::DB::NotConnected, "connection closed (sql: #{sql})" if @session.closed?
        refuse_in_sandbox(sql) if @sandboxed
        @session.run_statement(sql, Connection.wire_binds(binds), epoch)
      rescue SpinelMysql::Error => e
        Connection.raise_as_db(e)
        raise e # not reached
      end

      # Runs a semicolon-separated script (schema DDL, SET); no binds, no
      # rows. COM_QUERY with multi-statements: the script stops at the
      # first statement that fails, as SQLite's exec does.
      def exec_script(sql)
        raise Cybertrain::DB::NotConnected, "connection closed (sql: #{sql})" if @session.closed?
        refuse_in_sandbox(sql) if @sandboxed
        @session.exec_script(sql)
      rescue SpinelMysql::Error => e
        Connection.raise_as_db(e)
        raise e # not reached
      end

      # The rows the last INSERT, UPDATE or DELETE changed (matched, for an
      # UPDATE: the session counts found rows, as SQLite does).
      def changes
        raise Cybertrain::DB::NotConnected, "connection closed (changes)" if @session.closed?
        @session.changes
      end

      # The AUTO_INCREMENT id of the last INSERT that made one.
      def last_insert_id
        raise Cybertrain::DB::NotConnected, "connection closed (last_insert_id)" if @session.closed?
        @session.last_insert_id
      end

      # Forgets the kept insert id, so that last_insert_id answers 0 after a
      # statement that reports none, not an earlier statement's id
      # (Dialect.cache_increment: its counter at -2**62 is insert id 0).
      # @return [nil]
      def forget_last_insert_id
        raise Cybertrain::DB::NotConnected, "connection closed (forget_last_insert_id)" if @session.closed?
        @session.forget_last_insert_id
      end

      # The most `?` binds one statement may carry (65535).
      # @return [Integer]
      # @raise [Cybertrain::DB::Error] when the connection is closed
      # @api public
      def variable_limit
        raise Cybertrain::DB::NotConnected, "connection closed (variable_limit)" if @session.closed?
        @session.variable_limit
      end

      # How many statements #execute and #execute_models have run on this
      # connection (exec_script's are not counted).
      # @return [Integer]
      # @api public
      def statements_run
        @session.statements_run
      end

      # Whether a transaction is open on this connection, however it was
      # opened ({#begin!}, a `transaction` block or a BEGIN run as SQL): the
      # server's status flags of its last answer.
      # @return [Boolean]
      # @raise [Cybertrain::DB::Error] when the connection is closed
      # @api public
      def in_transaction?
        raise Cybertrain::DB::NotConnected, "connection closed (in_transaction?)" if @session.closed?
        @session.in_transaction?
      end

      # BEGIN / COMMIT around the block, ROLLBACK and re-raise when it
      # raises; a nested call joins the outer transaction. The SQLite
      # Connection's method, with the same caveats (do not break or return
      # out of the block; it returns nil).
      def transaction
        begin!
        begin
          yield
        rescue StandardError => e
          rollback!
          raise e
        end
        commit!
        nil
      end

      # Opens a transaction, or one more nesting level of the open one.
      # `immediate:` is the SQLite Connection's parameter: MySQL takes its
      # row locks statement by statement, so both forms send BEGIN.
      # @param immediate [Boolean] ignored on MySQL
      # @return [nil]
      # @raise [Cybertrain::DB::Error] when the connection is closed, when the
      #   enclosing transaction is gone (MySQL rolled it back, or a statement
      #   committed it), or when the BEGIN fails
      # @api public
      def begin!(immediate: false)
        raise Cybertrain::DB::NotConnected, "connection closed (begin!)" if @session.closed?
        @session.begin!
        @sandbox_levels += 1 if @sandboxed
        nil
      rescue SpinelMysql::Error => e
        Connection.raise_as_db(e)
        raise e # not reached
      end

      # What `isolation:` of a transaction may be.
      ISOLATION_LEVELS = {
        read_uncommitted: "READ UNCOMMITTED", read_committed: "READ COMMITTED",
        repeatable_read: "REPEATABLE READ", serializable: "SERIALIZABLE"
      }.freeze

      # The isolation level of the next {#begin!}'s transaction alone.
      # @return [nil]
      # @api private
      def isolate!(level)
        name = ISOLATION_LEVELS.fetch(level, "")
        raise ArgumentError, "unknown transaction isolation level: #{level.inspect}" if name == ""

        exec_script("SET TRANSACTION ISOLATION LEVEL #{name}")
        nil
      end

      # Ends one level opened by {#begin!}. A nested level only counts down;
      # the outermost one COMMITs. A failed COMMIT is rolled back before its
      # error is re-raised.
      # @return [nil]
      # @raise [Cybertrain::DB::Error] when the connection is closed, when no
      #   transaction is open, when the server no longer has it open (rolled
      #   back after an error, or committed by a DDL statement), or when the
      #   COMMIT fails
      # @api public
      def commit!
        raise Cybertrain::DB::NotConnected, "connection closed (commit!)" if @session.closed?
        if @sandboxed
          raise Cybertrain::DB::Error, SANDBOX_REFUSAL if @sandbox_levels == 0

          @sandbox_levels -= 1
        end
        @session.commit!
      rescue SpinelMysql::Error => e
        Connection.raise_as_db(e)
        raise e # not reached
      end

      # Ends one level opened by {#begin!} after an error: the outermost
      # level ROLLBACKs, a nested one only counts down. Never raises. The
      # console sandbox's own transaction is left alone.
      # @return [nil]
      # @api public
      def rollback!
        if @sandboxed
          return nil if @sandbox_levels == 0

          @sandbox_levels -= 1
        end
        @session.rollback!
      end

      # Rolls back whatever was left open and resets the depth; never raises.
      # Returns what happened, for Pool#check_in's log line: :clean,
      # :rolled_back or :failed (Session#abandon_transaction!).
      def abandon_transaction!
        @session.abandon_transaction!
      end

      # The SQLite Connection's method, here so that DB.transaction(durable:
      # true) runs on either: a no-op. MySQL's flush at COMMIT
      # (innodb_flush_log_at_trx_commit, 1 by default: every commit is
      # written and synced) is a server-wide setting a session cannot change.
      # @return [nil]
      # @api private
      def durable!
        raise Cybertrain::DB::NotConnected, "connection closed (durable!)" if @session.closed?
        nil
      end

      # The SQLite Connection's method (see #durable!): nothing to restore.
      # @return [Boolean]
      # @api private
      def restore_synchronous!
        true
      end

      # Ends the session (COM_QUIT) and closes the stream. The server drops
      # the session's prepared statements and rolls back what it left open.
      def close
        @session.close
      end

      def closed?
        @session.closed?
      end

      # The Pool hands this connection to a caller (Pool#with,
      # Pool#checkout_transaction): it was idle until now, so the session
      # may have ended under it; the next command is the one allowed to
      # reopen it and run again (Session#run_command). The SQLite
      # Connection's is a no-op.
      # @return [nil]
      # @api private
      def checked_out!
        @session.checked_out!
      end

      # Pool#transaction_notes' question, asked only on SQLite (the slow
      # lock wait report, DB.report_lock_wait): MySQL's lock waits happen
      # in the server, which reports them itself.
      # @api private
      def transaction_note(index, now)
        ""
      end

      # Makes the session refuse writes (SET SESSION TRANSACTION READ ONLY):
      # a replica's (DB.connect_replica, docs/design.md D178). A session the
      # driver reopens after a lost connection is not read-only again: the
      # replica server's own read_only (or a user with SELECT only) is what
      # holds then.
      # @return [nil]
      # @api private
      def read_only!
        exec_script("SET SESSION TRANSACTION READ ONLY")
        nil
      end

      # What a statement that would end the console sandbox's transaction
      # raises.
      SANDBOX_REFUSAL = "refused in the console's sandbox: it would end the transaction " \
                        "that is rolled back on exit"

      # Makes this connection, inside the transaction {#begin!} opened,
      # refuse to end it until {#leave_sandbox!} (DB.begin_sandbox,
      # docs/design.md D217). MySQL commits the open transaction by itself
      # at most statements that are not a query or a row write (every DDL
      # statement, SET autocommit, LOCK TABLES, GRANT ...), so the sandbox
      # runs the ones it knows ({.sandbox_statement?}) and refuses the
      # rest; and once the server has no transaction open (a deadlock
      # rolled it back) it refuses every one.
      # @return [nil]
      # @api private
      def enter_sandbox!
        @sandboxed = true
        @sandbox_levels = 0
        nil
      end

      # Ends {#enter_sandbox!}: the transaction may be rolled back.
      # @return [nil]
      # @api private
      def leave_sandbox!
        @sandboxed = false
        nil
      end

      # @api private
      def refuse_in_sandbox(sql)
        unless Connection.sandbox_script?(sql)
          raise Cybertrain::DB::Error, "refused in the console's sandbox, which runs queries, INSERT, UPDATE, " \
                                       "DELETE, REPLACE and savepoints only: MySQL commits the transaction at " \
                                       "most other statements (sql: #{sql})"
        end
        return nil if @session.closed? || @session.in_transaction?

        raise Cybertrain::DB::Error, "the sandbox's transaction is gone (MySQL rolled it back after an error): " \
                                     "nothing was committed; leave the console and start it again (not run: #{sql})"
      end

      # Whether every statement of sql is one the sandbox runs. An
      # executable comment (`/*! ... */`) is refused whatever it holds:
      # which of them run depends on the server's version.
      # @param sql [String]
      # @return [Boolean]
      # @api private
      def self.sandbox_script?(sql)
        return false if sql.include?("/*!")

        SpinelMysql::Session.statement_starts(sql, -1).each do |at|
          words = SpinelMysql::Session.words_at(sql, at, 3, -1)
          # `(SELECT ...) UNION (SELECT ...)`: only a query starts with "(".
          return false unless sql.getbyte(at) == 40 || Connection.sandbox_statement?(words)
        end
        true
      end

      # A statement's first words, upcased: a query, a row write, or a
      # savepoint's. Not CALL (a procedure may COMMIT), nor PREPARE.
      # @param words [Array<String>]
      # @return [Boolean]
      # @api private
      def self.sandbox_statement?(words)
        return false if words.empty?

        case words[0]
        when "SELECT", "WITH", "TABLE", "VALUES", "SHOW", "EXPLAIN", "DESCRIBE", "DESC",
             "INSERT", "UPDATE", "DELETE", "REPLACE", "SAVEPOINT"
          true
        when "RELEASE"
          words.size > 1 && words[1] == "SAVEPOINT"
        when "ROLLBACK"
          words.include?("TO")
        else
          false
        end
      end

      # The binds as the session sends them (Session.wire_binds): nil,
      # Integer, Float and String as they are; true and false as 1 and 0; a
      # DB::Blob as the driver's Blob; a Time as its UTC text
      # (Cast.sql_datetime); anything else, a Date included, as its to_s. As
      # the SQLite Connection binds.
      def self.wire_binds(binds)
        out = SpinelMysql::Session.no_binds
        binds.each do |value|
          case value
          when nil then out << nil
          when true then out << 1
          when false then out << 0
          when Integer then out << value
          when Float then out << value
          when String then out << value
          when Cybertrain::DB::Blob then out << SpinelMysql::Blob.new(value.blob_bytes)
          when Time then out << Cast.sql_datetime(value)
          else out << value.to_s
          end
        end
        out
      end

      # Raises the driver's error `e` as cybertrain's class of the same
      # name, with its message; an Error of the driver by the server's code
      # (.raise_by_code). `e` is raised again into the rescue ladder:
      # exceptions are told apart by rescue clause (spikes/NOTES.md rule
      # 47), each class named in full (rule 70), the narrow ones first.
      # Errors are rare, so the second raise costs nothing that matters.
      # @api private
      def self.raise_as_db(e)
        begin
          raise e
        rescue SpinelMysql::UniqueViolation => x
          raise Cybertrain::DB::UniqueViolation, x.message
        rescue SpinelMysql::ForeignKeyViolation => x
          raise Cybertrain::DB::ForeignKeyViolation, x.message
        rescue SpinelMysql::Deadlock => x
          raise Cybertrain::DB::Deadlock, x.message
        rescue SpinelMysql::LockTimeout => x
          raise Cybertrain::DB::LockTimeout, x.message
        rescue SpinelMysql::ConnectionLost => x
          raise Cybertrain::DB::ConnectionLost, StaticBinary.tls_failure(x.message)
        rescue SpinelMysql::Error => x
          Connection.raise_by_code(StaticBinary.tls_failure(x.message))
        end
        nil
      end

      # A server error as the driver ends its text, before the statement:
      # "Column 'title' cannot be null (MySQL 1048, 23000) (sql: ...".
      SERVER_CODE = /\(MySQL (\d+), \w+\)\z/

      # Raises DB::Error, or its subclass for the server's code in message.
      # @api private
      def self.raise_by_code(message)
        at = message.index(" (sql: ")
        found = (at.nil? ? message : message[0, at].to_s).match(SERVER_CODE)
        code = found.nil? ? 0 : found[1].to_i
        case code
        when 1048, 1364 then raise Cybertrain::DB::NotNullViolation, message
        when 3819 then raise Cybertrain::DB::CheckViolation, message
        when 1406 then raise Cybertrain::DB::ValueTooLong, message
        when 1264 then raise Cybertrain::DB::ValueOutOfRange, message
        when 1028, 1317, 3024 then raise Cybertrain::DB::StatementTimeout, message
        end
        raise Cybertrain::DB::Error, message
      end
    end
  end
end
