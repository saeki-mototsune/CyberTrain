# Cybertrain::DB -- database access: one process-wide connection pool.
#
# The adapter-independent part: the entry of an adapter ("cybertrain/db/sqlite",
# "cybertrain/db/mysql") supplies the Connection class. `require "cybertrain/db"`
# is base plus the SQLite adapter.
#
#   Cybertrain::DB.connect("storage/development.sqlite3")
#   rows = Cybertrain::DB.with { |c| c.execute("SELECT * FROM posts WHERE id = ?", [1]) }
#   Cybertrain::DB.transaction(immediate: true) { |c| c.execute("UPDATE ...", [...]) }
require "cybertrain/db/error"
require "cybertrain/db/pool"

module Cybertrain
  # SQLite access: the process-wide connection pool and its transactions.
  module DB
    # A module-level ivar, not @@pool: see spikes/NOTES.md rule 18.
    @pool = nil
    # Counts connects, so that code which prepares a database once (Job's
    # table) can tell a new database from the one it prepared.
    @generation = 0

    def self.connect(path, size: 4)
      # Another pool would write outside the sandbox's transaction.
      raise Error, "DB.connect is refused in the console's sandbox" if @sandbox

      disconnect
      @generation += 1
      @pool = Pool.new(path, size)
    end

    # How many times {DB.connect} has run in this process.
    def self.generation
      @generation
    end

    def self.pool
      @pool
    end

    # Whether the calling thread is connected and not inside a
    # {DB.transaction}: what a module asks before it remembers that it
    # created its table for this {generation}. SQLite's DDL is
    # transactional: a table created inside a DB.transaction that later
    # rolls back is gone again, so only a CREATE outside one is remembered.
    # Not {in_transaction?}, which asks the connection (a BEGIN run by hand
    # counts there) and raises when not connected.
    # @return [Boolean]
    # @api private
    def self.outside_transaction?
      current = @pool
      !current.nil? && current.held_index < 0
    end

    # Whether a framework table that {Dialect.framework_table_install}
    # found or created now stays for this {generation}: outside a
    # transaction, or on a dialect whose DDL is not transactional (MySQL,
    # which refuses the CREATE inside a transaction, so the table was
    # there already; inside a transactional test, D165, it was created
    # before the test's BEGIN). What the framework's modules ask before
    # they remember that their table is installed.
    # @return [Boolean]
    # @api private
    def self.install_lasts?
      outside_transaction? || !Dialect.transactional_ddl?
    end

    # Whether the calling thread is outside any transaction the
    # application opened: {outside_transaction?}, except that a
    # transactional test's own transaction (D165) does not count. What
    # Model asks before it opens a transaction of its own for after_commit
    # (D139), so that a save in a transactional test runs its callbacks as
    # it would outside the test.
    # @return [Boolean]
    # @api private
    def self.outside_app_transaction?
      outside_transaction? || test_level?
    end

    # --- transactional tests (docs/design.md D165) ---------------------------
    # The pool slot of the transactional test's connection (-1: none), and
    # how many DB.transaction levels the application has opened on it.
    @test_index = -1
    @test_levels = 0
    @test_pool = nil
    # The connection generation whose framework tables were prepared for
    # test transactions (Dialect.prepare_test_transaction; -1: none yet).
    @test_tables_generation = -1

    # Opens the transaction a transactional test runs in, on a connection
    # this thread holds until {rollback_test_transaction}: everything the
    # test does on this thread joins it. A DB.transaction the application
    # opens inside it is a SAVEPOINT that behaves as an outermost
    # transaction (its Rollback undoes its own writes, its end runs the
    # after_commit / after_rollback callbacks), as Rails' test transaction
    # is not joinable.
    # @return [nil]
    # @raise [Cybertrain::DB::Error] when not connected, when one is already
    #   open, or when this thread is inside a transaction
    # @api private
    def self.begin_test_transaction
      current = @pool
      raise NotConnected, "not connected: call Cybertrain::DB.connect first" if current.nil?
      raise Error, "begin_test_transaction: a test transaction is already open" if @test_index >= 0
      raise Error, "begin_test_transaction: this thread is inside a transaction" if current.held_index >= 0

      # MySQL: the framework's tables first, outside the transaction (once
      # per connection generation).
      if @test_tables_generation != @generation
        with { |c| Dialect.prepare_test_transaction(c) }
        @test_tables_generation = @generation
      end
      open_test_level(current)
    end

    # The held transaction itself: a connection of `current` checked out for
    # this thread, a BEGIN on it, and the level the application's
    # transactions are savepoints of. {begin_test_transaction}'s and
    # {begin_sandbox}'s.
    # @return [nil]
    # @api private
    def self.open_test_level(current)
      conn = current.checkout_transaction
      begin
        conn.begin!
      rescue StandardError => e
        current.checkin_transaction(conn)
        raise e
      end
      @test_index = current.held_index
      @test_levels = 0
      @test_pool = current
      nil
    end

    # Rolls the test's transaction back and returns its connection to the
    # pool. Answers whether the transaction was still open: false when
    # something committed it during the test (a COMMIT by hand, or on
    # MySQL a CREATE TABLE, which commits), so the test's writes stayed
    # and the caller must clear the database before the next test.
    # @return [Boolean]
    # @api private
    def self.rollback_test_transaction
      current = @test_pool
      index = @test_index
      @test_index = -1
      @test_levels = 0
      @test_pool = nil
      # A DB.connect during the test closed the pool, and the transaction
      # with it: what the test did on the new pool is not known, so the
      # caller clears.
      return false if current.nil? || index < 0 || !current.equal?(@pool)

      conn = current.connection_at(index)
      open = false
      begin
        open = conn.in_transaction?
      rescue StandardError
        open = false
      end
      conn.abandon_transaction!
      current.checkin_transaction(conn)
      open
    end

    # --- the console's sandbox (docs/design.md D217) --------------------------
    @sandbox = false

    # Opens the transaction `console --sandbox` runs in: a transactional
    # test's (D165), held by this thread until {end_sandbox}, and guarded,
    # so that nothing this process sends to the database outlives it. The
    # connection refuses what would end it (Connection#enter_sandbox!), the
    # pool every other checkout (Pool#reserve!: another thread, or this one
    # once the connection is lost), and {connect} a second pool. Unlike a
    # test's, it does not first create the framework tables MySQL would
    # commit: a sandbox leaves nothing behind.
    # @return [nil]
    # @raise [Cybertrain::DB::Error] when not connected, or when this thread
    #   is inside a transaction
    # @api private
    def self.begin_sandbox
      current = @pool
      raise NotConnected, "not connected: call Cybertrain::DB.connect first" if current.nil?
      raise Error, "begin_sandbox: a transaction is already open" if @test_index >= 0 || current.held_index >= 0

      open_test_level(current)
      current.connection_at(@test_index).enter_sandbox!
      current.reserve!
      @sandbox = true
      nil
    end

    # Rolls the sandbox's transaction back. The pool stays reserved, so what
    # still runs until {disconnect} cannot write either.
    # @return [nil]
    # @api private
    def self.end_sandbox
      return nil unless @sandbox

      current = @test_pool
      unless current.nil? || @test_index < 0
        current.connection_at(@test_index).leave_sandbox!
        rollback_test_transaction
      end
      @sandbox = false
      nil
    end

    # Whether the console's sandbox is on.
    # @return [Boolean]
    # @api private
    def self.sandbox?
      @sandbox
    end

    # Whether this thread is in a transactional test's transaction and in
    # no transaction the application opened inside it.
    # @api private
    def self.test_level?
      current = @pool
      @test_index >= 0 && @test_levels == 0 && !current.nil? && current.equal?(@test_pool) &&
        current.held_index == @test_index
    end

    def self.connected?
      !@pool.nil?
    end

    # The path the pool was connected to ("" before {DB.connect}): what
    # Test::Database checks before it empties anything. On MySQL it is the
    # whole URL, password included: not for messages or log lines
    # (Connection.target_label gives the printable form).
    # @return [String]
    # @api private
    def self.connected_path
      current = @pool
      current.nil? ? "" : current.pool_path
    end

    # Runs the block with a connection from the pool and answers the block's
    # value:
    # `rows = Cybertrain::DB.with { |c| c.execute("SELECT * FROM posts WHERE id = ?", [1]) }`.
    #
    # Inside a `transaction` block on the same thread, the block gets the
    # transaction's connection rather than a second one from the pool, so
    # what it runs (a Model's save, a Relation's query) is part of that
    # transaction, and a one-connection pool (":memory:") does not wait on
    # itself forever.
    # @yieldparam connection [DB::Connection]
    # @return [Object] the block's value
    # @raise [Cybertrain::DB::Error] when the database is not connected
    # @api public
    def self.with(&block)
      # The block is forwarded with &block, not re-yielded from an inner
      # block. (A small program that re-yields answers the block's value
      # on Spinel 2026.11.04.7026 as under CRuby; the pool's own chain was
      # not tried in that form.)
      #
      # The value may be an instance of an application class
      # (`Cybertrain::DB.with { |c| AUTH.login(c, name) }.ok?`). Spinel
      # 2026.10.26.7019 lost that class, so a method call on it raised
      # NoMethodError; the pinned release carries the fix (spikes/NOTES.md
      # rule 77).
      current = @pool
      raise NotConnected, "not connected: call Cybertrain::DB.connect first" if current.nil?
      current.with(&block)
    end

    # DB.with for a read that may go to the replica: inside
    # connected_to(role: :reading), with a replica connected and no
    # transaction held by this thread, the block gets a replica connection
    # (which refuses writes); otherwise this is DB.with. What Relation's
    # SELECTs (Model.where, find, count, pluck ...) run through; DB.with
    # itself, and so every write and the framework's own tables (jobs,
    # cache, streams, leases), stays on the primary (docs/design.md D178).
    # @yieldparam connection [DB::Connection]
    # @return [Object] the block's value
    # @api public
    def self.with_reading(&block)
      current = @pool
      raise NotConnected, "not connected: call Cybertrain::DB.connect first" if current.nil?
      replica = @replica
      return replica.with(&block) if !replica.nil? && DB.reading_role? && current.held_index < 0

      current.with(&block)
    end

    # --- read replicas (docs/design.md D178) --------------------------------

    @replica = nil

    # The Thread.current key of the role connected_to set: 1 reading, 2
    # writing, nil outside any connected_to (writing).
    ROLE_KEY = :cybertrain_db_role

    # Opens a pool on a read replica of the database (same adapter):
    # connected_to(role: :reading) blocks read from it. Its connections
    # refuse writes (Connection#read_only!). DB.connect and DB.disconnect
    # close it.
    # @param path [String] the SQLite file, or the MySQL URL, of the replica
    # @param size [Integer]
    # @return [DB::Pool]
    # @api public
    def self.connect_replica(path, size: 4)
      disconnect_replica
      made = Pool.new(path, size, true)
      @replica = made
      made
    end

    # Closes the replica's pool; reads go to the primary again.
    # @return [nil]
    # @api public
    def self.disconnect_replica
      replica = @replica
      replica.close_all unless replica.nil?
      @replica = nil
      nil
    end

    # Whether a replica is connected.
    # @return [Boolean]
    # @api public
    def self.replica_connected?
      !@replica.nil?
    end

    # Runs the block with this thread in `role`, as Rails' connected_to:
    # `:reading` sends model reads (Relation's SELECTs, DB.with_reading) to
    # the replica, `:writing` back to the primary inside a reading block.
    # Writes, DB.with and DB.transaction (and every query inside one) stay
    # on the primary in either role; without a replica both roles use the
    # primary. The block's value is answered.
    # @param role [Symbol] :reading or :writing
    # @return [Object] the block's value
    # @raise [ArgumentError] for another role
    # @api public
    def self.connected_to(role: :writing)
      unless role == :reading || role == :writing
        raise ArgumentError, "connected_to takes role: :reading or :writing, not #{role.inspect}"
      end

      saved = Thread.current[ROLE_KEY]
      Thread.current[ROLE_KEY] = role == :reading ? 1 : 2
      begin
        result = yield
      ensure
        Thread.current[ROLE_KEY] = saved
      end
      result
    end

    # Whether this thread is inside connected_to(role: :reading) (and not
    # in a writing block nested in it).
    # @return [Boolean]
    # @api public
    def self.reading_role?
      Thread.current[ROLE_KEY] == 1
    end

    # :reading or :writing, as connected_to set it for this thread.
    # @return [Symbol]
    # @api public
    def self.current_role
      DB.reading_role? ? :reading : :writing
    end

    # Whether the connection this thread's DB.with would use has a
    # transaction open: true inside a {DB.transaction} block (or after a
    # BEGIN run by hand in the same DB.with), false otherwise.
    # @return [Boolean]
    # @raise [Cybertrain::DB::Error] when not connected
    # @api public
    def self.in_transaction?
      return false if test_level?

      with { |c| c.in_transaction? }
    end

    # Checks a connection out, opens a transaction on it (BEGIN, or BEGIN
    # IMMEDIATE), yields the connection, COMMITs when the block returns and
    # ROLLBACKs and re-raises when it raises; the connection goes back to the
    # pool either way. Callable wherever `with` is, including from a
    # controller action and from a method that also calls DB.with.
    #
    #   Cybertrain::DB.transaction(immediate: true) do |c|
    #     c.execute("UPDATE accounts SET balance = balance - ? WHERE id = ?", [amount, from_id])
    #     c.execute("UPDATE accounts SET balance = balance + ? WHERE id = ?", [amount, to_id])
    #   end
    #
    # Everything on this thread that goes through DB.with while the block
    # runs (Model#save, Relation queries) uses the transaction's connection
    # and so joins the transaction. A DB.transaction (or a `c.begin!` ...
    # `c.commit!` pair) nested in the block joins it as one more level, with
    # the depth count of Connection#transaction: only the outermost level
    # COMMITs, and a raise anywhere rolls the whole transaction back once it
    # reaches the outermost block; see `requires_new:` below. A nested level
    # raises Cybertrain::DB::Error when SQLite already rolled the transaction
    # back on its own (SQLITE_FULL / IOERR / BUSY rescued inside the block).
    # Not `c.transaction { }` on the block's `c`: like DB.with's, it is a
    # boxed value under Spinel, and a yielding method cannot be called on one
    # (spikes/NOTES.md rule 67).
    #
    # `immediate: true` takes SQLite's write lock at BEGIN: use it for a
    # transaction that reads and then writes, so that a concurrent writer
    # makes it wait at the start (SQLite's busy handler, about five seconds)
    # instead of failing with "database is locked" at its first write. It has
    # no effect on a nested call. On MySQL it has no effect at all: MySQL
    # has no write lock to take at BEGIN, so both forms send BEGIN, and two
    # such blocks are not run one after the other. Each reads a snapshot
    # (REPEATABLE READ) that takes no lock, so two blocks that check a row
    # (or its absence) and then write can both pass the check: a read that
    # must hold until the COMMIT has to lock what it read, with SQL of its
    # own (`SELECT ... FOR UPDATE`; on an empty result it locks the gap the
    # row would go in), or the write must carry the check (a unique index,
    # an UPDATE's WHERE). A thread started inside the block is not
    # part of the transaction, and neither is a DB.with block that encloses
    # the call: called from inside `DB.with { |c| ... }`, DB.transaction checks
    # out a second connection (on a one-connection pool such as ":memory:"
    # it then waits forever, as a nested DB.with does), so open the
    # transaction first and do the work inside it.
    #
    # `durable: true` makes this transaction's COMMIT sync the WAL to disk
    # (SQLite's `PRAGMA synchronous = FULL`, set before the BEGIN and put
    # back when the connection returns to the pool, also when the block
    # raises). By default (D92, `synchronous = NORMAL`) a commit survives a
    # crash of the process but a power loss or an OS crash can lose the
    # commits since the last checkpoint; a durable commit survives those too,
    # at the cost of one fsync of the WAL per commit (a few tenths of a
    # millisecond, holding the thread's worker meanwhile). Only the
    # transaction's connection changes: other connections of the pool, and
    # other threads, keep NORMAL. Nested in a durable transaction it changes
    # nothing; nested in one that is not durable it raises
    # Cybertrain::DB::Error before the block runs (SQLite syncs at the
    # outermost COMMIT, and cannot change the level inside a transaction),
    # so put it on the outermost transaction. On MySQL it has no effect: a
    # COMMIT is flushed according to the server's
    # `innodb_flush_log_at_trx_commit` (1, every commit, by default).
    #
    # Answers the block's value, or nil when the block raised
    # Cybertrain::DB::Rollback (D158): that rolls the outermost transaction
    # back without an error; nested without `requires_new`, it rolls nothing
    # back, as in Rails. `requires_new: true` on a nested call opens a
    # SAVEPOINT: an exception out of its block rolls back to it (and goes
    # on, unless it is a Rollback); outermost, it changes nothing. Do not
    # `break` or `return` out of the block (see Connection#transaction).
    # @param immediate [Boolean] BEGIN IMMEDIATE instead of BEGIN (SQLite;
    #   ignored on MySQL, above)
    # @param durable [Boolean] sync this transaction's COMMIT to disk
    #   (SQLite's `synchronous = FULL` for this transaction; ignored on
    #   MySQL, above)
    # @param requires_new [Boolean] a savepoint when nested (above)
    # @param isolation [Symbol, nil] on MySQL, `:read_uncommitted`,
    #   `:read_committed`, `:repeatable_read` or `:serializable` for this
    #   transaction alone
    # @yieldparam conn [Cybertrain::DB::Connection] the transaction's connection
    # @return [Object, nil] the block's value
    # @raise [Cybertrain::DB::Error] when not connected, when BEGIN or COMMIT
    #   fails (the transaction is rolled back), or as above; and whatever the
    #   block raised (but a Rollback), after the rollback
    # @raise [Cybertrain::DB::IsolationError] for `isolation:` inside a
    #   transaction (a transactional test's too) or on SQLite, as in Rails
    # @api public
    def self.transaction(immediate: false, durable: false, requires_new: false, isolation: nil, &block)
      if !isolation.nil? && DB.in_transaction_here?
        raise IsolationError, "cannot set transaction isolation in a nested transaction"
      end

      # Each takes the block straight from here: a Proc passed on twice
      # loses its parameter's class (spikes/NOTES.md rule 69).
      return run_test_level(block) if DB.test_level?
      return run_savepoint(durable, block) if requires_new && DB.in_transaction_here?

      run_transaction(immediate, durable, isolation, block)
    end

    # Whether this thread holds a transaction's connection (a DB.transaction
    # block is running on it).
    # @api private
    def self.in_transaction_here?
      current = @pool
      !current.nil? && current.held_index >= 0
    end

    # DB.transaction's body, taking the block as a plain Proc, the shape of
    # Controller#process and #run_action. A method that takes `&block` and
    # calls it is inlined at every call site like a yielding one, and there
    # the rescue below hits NOTES rules 32/45 and the ensure fails in the C
    # ("returning 'sp_RbVal' but 'sp_int' was expected"); one level down,
    # as a plain parameter, it compiles. Not two levels down: a Proc passed
    # on once more (to a Pool or Connection method that calls it) reached
    # `block.call` without the class of the connection, and every method
    # called on the block's parameter raised NoMethodError (NOTES rule 69).
    # So the checkout, the transaction and the block call all live here.
    #
    # The outermost transaction ends by calling the {after_transaction}
    # hooks with whether it committed, after its connection is back in the
    # pool: Model's after_commit / after_rollback callbacks run there
    # (docs/design.md D139), so they may open transactions of their own.
    def self.run_transaction(immediate, durable, isolation, block)
      current = @pool
      raise NotConnected, "not connected: call Cybertrain::DB.connect first" if current.nil?
      i = current.held_index
      joined = i >= 0
      install_framework_tables if @callbacks_write && !joined && @framework_generation != @generation
      conn = joined ? current.connection_at(i) : current.checkout_transaction
      failure = nil
      rolled_back = false
      value = nil
      hooks_ran = false
      # Whether this level is still counted in the connection's depth.
      counted = false
      begin
        begin
          # Before the BEGIN: SQLite refuses the PRAGMA inside a transaction.
          # The check-in below puts the level back.
          conn.durable! if durable
          conn.isolate!(isolation) unless isolation.nil?
          conn.begin!(immediate: immediate)
          counted = true
          begin
            value = block.call(conn)
            run_before_commit_hooks unless joined
          rescue Rollback
            # Outermost: ROLLBACK. Nested: one level counted down, nothing
            # undone (Rails' behaviour, D158).
            counted = false
            conn.rollback!
            rolled_back = true
          rescue StandardError => e
            counted = false
            conn.rollback!
            raise e
          end
          counted = false
          conn.commit! unless rolled_back
        rescue StandardError => e
          failure = e
        ensure
          # A `throw` out of a nested block (a model's `throw :abort`) ends
          # its level only: the transaction it joined goes on.
          conn.commit! if joined && counted
          current.checkin_transaction(conn) unless joined
        end
        hooks_ran = true
        run_after_transaction_hooks(failure.nil? && !rolled_back) unless joined
      ensure
        # Left by an exception that is not a StandardError (or, under
        # CRuby, a break): the check-in rolled back, so the hooks hear it.
        run_after_transaction_hooks(false) unless joined || hooks_ran
      end
      raise failure unless failure.nil?

      rolled_back ? nil : value
    end

    # A `requires_new: true` transaction nested in an open one (D158): one
    # more level of conn's depth around a SAVEPOINT, released when the
    # block returns, rolled back to (and released) when it raises; the
    # exception goes on unless it is a Rollback. The SQL is the same on
    # SQLite and MySQL. A durable one inside a transaction that is not
    # raises, as a joined one does (conn.durable! refuses it).
    def self.run_savepoint(durable, block)
      current = @pool
      raise NotConnected, "not connected: call Cybertrain::DB.connect first" if current.nil?

      conn = current.connection_at(current.held_index)
      conn.durable! if durable
      serial = next_savepoint__db
      name = "cybertrain_sp_#{serial}"
      conn.begin!
      value = nil
      rolled_back = false
      begin
        conn.exec_script("SAVEPOINT #{name}")
        begin
          value = block.call(conn)
        rescue Rollback
          rolled_back = true
        rescue StandardError => e
          conn.exec_script("ROLLBACK TO SAVEPOINT #{name}")
          conn.exec_script("RELEASE SAVEPOINT #{name}")
          run_savepoint_rollback_hooks(serial)
          raise e
        end
        conn.exec_script("ROLLBACK TO SAVEPOINT #{name}") if rolled_back
        conn.exec_script("RELEASE SAVEPOINT #{name}")
        run_savepoint_rollback_hooks(serial) if rolled_back
      ensure
        conn.commit!
      end
      rolled_back ? nil : value
    end

    SAVEPOINT_SERIAL_KEY = :cybertrain_savepoint_serial

    # The number of this thread's last savepoint: what is noted with it was
    # written in the savepoint n or after it when it is n or more.
    # @api private
    def self.savepoint_serial
      serial = Thread.current[SAVEPOINT_SERIAL_KEY]
      serial.nil? ? 0 : serial.to_i
    end

    def self.next_savepoint__db
      serial = savepoint_serial + 1
      Thread.current[SAVEPOINT_SERIAL_KEY] = serial
      serial
    end

    # Registers a block that a `requires_new: true` transaction calls after
    # it was rolled back to, with its number, inside the transaction that
    # goes on: Model puts the records written in it back.
    # @return [nil]
    # @api private
    def self.after_savepoint_rollback(&block)
      SAVEPOINT_ROLLBACK_HOOKS << block
      nil
    end

    SAVEPOINT_ROLLBACK_HOOKS = []

    def self.run_savepoint_rollback_hooks(serial)
      SAVEPOINT_ROLLBACK_HOOKS.each { |hook| hook.call(serial) }
      nil
    end

    # A DB.transaction opened directly inside a transactional test's
    # transaction (D165): a SAVEPOINT standing in for an outermost
    # transaction. Its end runs the after_transaction hooks, with true when
    # it was released and false when it was rolled back to; a Rollback
    # undoes its writes quietly, another exception after undoing them goes
    # on. Every DB.transaction nested in it joins it as usual. immediate:
    # and durable: change nothing here (the test's transaction is open).
    def self.run_test_level(block)
      current = @pool
      raise NotConnected, "not connected: call Cybertrain::DB.connect first" if current.nil?

      conn = current.connection_at(current.held_index)
      name = "cybertrain_sp_#{next_savepoint__db}"
      value = nil
      rolled_back = false
      failure = nil
      @test_levels += 1
      begin
        conn.exec_script("SAVEPOINT #{name}")
        begin
          value = block.call(conn)
          run_before_commit_hooks
        rescue Rollback
          rolled_back = true
        rescue StandardError => e
          failure = e
        end
        conn.exec_script("ROLLBACK TO SAVEPOINT #{name}") if rolled_back || !failure.nil?
        conn.exec_script("RELEASE SAVEPOINT #{name}")
      ensure
        @test_levels -= 1
      end
      run_after_transaction_hooks(failure.nil? && !rolled_back)
      raise failure unless failure.nil?

      rolled_back ? nil : value
    end

    # Registers a block that the outermost {DB.transaction} calls before its
    # COMMIT, inside the transaction, on the thread that runs it; a hook
    # raising rolls it back. Model's before_commit callbacks stand on it.
    # @return [nil]
    # @api private
    def self.before_commit(&block)
      BEFORE_COMMIT_HOOKS << block
      nil
    end

    BEFORE_COMMIT_HOOKS = []

    def self.run_before_commit_hooks
      BEFORE_COMMIT_HOOKS.each { |hook| hook.call }
      nil
    end

    # Registers a block that the outermost {DB.transaction} calls when it
    # ends, with true after its COMMIT and false after a ROLLBACK (or a
    # failed BEGIN / COMMIT), outside the transaction, on the thread that
    # ran it. What Model's after_commit / after_rollback stand on
    # (docs/design.md D139); a hook raising propagates out of the
    # transaction call, which has already committed or rolled back.
    # @yieldparam committed [Boolean]
    # @return [nil]
    # @api private
    def self.after_transaction(&block)
      AFTER_TRANSACTION_HOOKS << block
      nil
    end

    AFTER_TRANSACTION_HOOKS = []

    # Every hook runs, also after one that raised; the first error goes on.
    def self.run_after_transaction_hooks(committed)
      failure = nil
      AFTER_TRANSACTION_HOOKS.each do |hook|
        failed = run_after_transaction_hook(hook, committed)
        failure = failed if failure.nil?
      end
      reinstall_tables(committed)
      raise failure unless failure.nil?

      nil
    end

    # The error the hook raised, nil for none.
    def self.run_after_transaction_hook(hook, committed)
      hook.call(committed)
      nil
    rescue StandardError => e
      e
    end

    # --- the framework's tables and transactions -----------------------------

    # What creates each table a callback may need (jobs, streams, cache,
    # leases): only those of the parts the program loads.
    FRAMEWORK_INSTALLS = []
    # Whether a model has callbacks that run in a transaction.
    @callbacks_write = false
    # The connection generation install_framework_tables ran for.
    @framework_generation = -1
    # The last failure it logged.
    @framework_warned = ""

    # Registers the block that creates a framework table a model's callback
    # may be the first to use.
    # @return [nil]
    # @api private
    def self.framework_table(&install)
      FRAMEWORK_INSTALLS << install
      nil
    end

    # Told by a model that declares callbacks (Model.add_line__callbacks).
    # @api private
    def self.callbacks_write!
      @callbacks_write = true
      nil
    end

    INSTALLING_KEY = :cybertrain_installing_tables

    # MySQL cannot create a table inside a transaction, and a model's
    # callbacks run in one: the tables are created before the first
    # transaction of a program that has such a model, once per connection
    # generation. One that cannot be created here (an account without
    # CREATE, a lock that is held) is logged, tried again before the next
    # transaction, and left for its first use to report. SQLite creates them
    # where they are first used.
    def self.install_framework_tables
      if Dialect.transactional_ddl?
        @framework_generation = @generation
        return nil
      end
      # An install may open a transaction of its own.
      return nil if Thread.current[INSTALLING_KEY] == true

      Thread.current[INSTALLING_KEY] = true
      failure = ""
      begin
        FRAMEWORK_INSTALLS.each do |install|
          failed = try_install(install)
          failure = failed unless failed == ""
        end
      ensure
        Thread.current[INSTALLING_KEY] = nil
      end
      if failure == ""
        @framework_generation = @generation
      elsif @framework_warned != failure
        # Once per reason, not once per transaction.
        @framework_warned = failure
        Cybertrain.logger.warn("a table that callbacks may need could not be created: #{failure}")
      end
      nil
    end

    # What was wrong, "" when the install ran.
    def self.try_install(install)
      install.call
      ""
    rescue Error => e
      e.message
    end

    REINSTALL_KEY = :cybertrain_tables_in_transaction

    # Called by an install that ran inside a transaction (SQLite), which a
    # rollback, of a savepoint too, would undo: runs the block again after
    # the outermost COMMIT, where the table is found and remembered.
    # @return [nil]
    # @api private
    def self.reinstall_after_commit(table, &install)
      list = Thread.current[REINSTALL_KEY]
      if list.nil?
        list = {}
        Thread.current[REINSTALL_KEY] = list
      end
      list[table] = install
      nil
    end

    def self.reinstall_tables(committed)
      list = Thread.current[REINSTALL_KEY]
      return nil if list.nil?

      Thread.current[REINSTALL_KEY] = nil
      # In a transactional test the table goes with the test.
      return nil unless committed && outside_transaction?

      list.each_value { |install| try_install(install) }
      nil
    end

    def self.disconnect
      current = @pool
      current.close_all unless current.nil?
      @pool = nil
      disconnect_replica
    end
  end
end
