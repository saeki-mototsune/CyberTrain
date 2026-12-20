require "cybertrain/db/sqlite_ffi"
require "cybertrain/logger"

module Cybertrain
  module DB
    # Cybertrain::DB::BusyStats (SQLite) -- what the process's statements
    # have waited for other connections' locks, since it started or since
    # the last {DB.reset_busy_stats} (docs/design.md D108):
    #
    #   stats = Cybertrain::DB.busy_stats
    #   stats.busy_waits         # lock waits begun
    #   stats.busy_retries       # tries after a sleep of the busy handler
    #   stats.busy_wait_seconds  # time spent in those waits (Float seconds)
    #   stats.busy_max_wait      # the longest single wait (Float seconds)
    #   stats.busy_timeouts      # waits given up at Connection::BUSY_WAIT_LIMIT
    #
    # The busy handler counts them in C (SQLite3.cybertrain_sqlite_set_busy_
    # handler), on the pool thread of the offloaded call that waits, so a
    # statement that gets its lock at once adds nothing and counting parks
    # no green thread. A wait is one lock: a write in WAL mode waits at most
    # once, a write in a rollback journal can wait for its write lock and
    # again for readers at its commit. A wait that ends in a timeout is in
    # busy_waits and its time is in busy_wait_seconds too; its statement
    # still raises "database is locked". The five values are read one after
    # the other while other threads may add to them, so they need not agree
    # to the last count.
    #
    # The readers carry the busy_ prefix: a framework method shares its
    # name with every method of that name in the program, a model's column
    # reader among them (spikes/NOTES.md rules 10 and 34), and `retries` or
    # `timeouts` are column names an application may have.
    class BusyStats
      # @return [Integer]
      attr_reader :busy_waits
      # @return [Integer]
      attr_reader :busy_retries
      # @return [Float]
      attr_reader :busy_wait_seconds
      # @return [Float]
      attr_reader :busy_max_wait
      # @return [Integer]
      attr_reader :busy_timeouts

      def initialize(waits, retries, wait_ns, max_wait_ns, timeouts)
        @busy_waits = waits
        @busy_retries = retries
        @busy_wait_seconds = wait_ns.to_f / 1_000_000_000.0
        @busy_max_wait = max_wait_ns.to_f / 1_000_000_000.0
        @busy_timeouts = timeouts
      end

      def inspect
        "#<Cybertrain::DB::BusyStats waits=#{@busy_waits} retries=#{@busy_retries} " \
          "wait_seconds=#{@busy_wait_seconds} max_wait=#{@busy_max_wait} timeouts=#{@busy_timeouts}>"
      end
    end

    # The process's lock waits so far (BusyStats). SQLite only: MySQL's
    # lock waits happen in the server, which reports them itself.
    # @return [Cybertrain::DB::BusyStats]
    def self.busy_stats
      BusyStats.new(
        SQLite3.cybertrain_sqlite_busy_stat(SQLite3::BUSY_STAT_WAITS),
        SQLite3.cybertrain_sqlite_busy_stat(SQLite3::BUSY_STAT_RETRIES),
        SQLite3.cybertrain_sqlite_busy_stat(SQLite3::BUSY_STAT_WAIT_NS),
        SQLite3.cybertrain_sqlite_busy_stat(SQLite3::BUSY_STAT_MAX_WAIT_NS),
        SQLite3.cybertrain_sqlite_busy_stat(SQLite3::BUSY_STAT_TIMEOUTS)
      )
    end

    # Logs, as a warning, that a statement has waited `waited` seconds for
    # SQLite's lock (Connection::LOCK_WAIT_REPORT_AFTER, once per wait):
    # the waiting thread and statement, and every transaction this
    # process's pool has open, with its thread, its age and its last
    # statement; the one holding the write lock is among them, unless the
    # holder is another process or a connection outside the pool
    # (saeki-mototsune/CyberTrain#431). A logger that fails (EPIPE at
    # shutdown) does not fail the statement.
    # @api private
    def self.report_lock_wait(thread_id, sql, waited)
      current = @pool
      notes = current.nil? ? "" : current.transaction_notes(Process.clock_gettime(Process::CLOCK_MONOTONIC))
      notes = "none in this process's pool (another process or connection holds the lock)" if notes.empty?
      begin
        Cybertrain.logger.warn("SQLite lock wait passed #{waited.round(3)} s (thread #{thread_id}, sql: #{sql}); " \
                               "open transactions: #{notes}")
      rescue StandardError
        nil
      end
      nil
    end

    # Sets every counter of {DB.busy_stats} back to zero. A wait under way
    # keeps adding to them, so the time it waited before the reset is left
    # out of busy_wait_seconds but not of busy_max_wait.
    # @return [nil]
    def self.reset_busy_stats
      SQLite3.cybertrain_sqlite_busy_clear(SQLite3::BUSY_STAT_WAITS)
      SQLite3.cybertrain_sqlite_busy_clear(SQLite3::BUSY_STAT_RETRIES)
      SQLite3.cybertrain_sqlite_busy_clear(SQLite3::BUSY_STAT_WAIT_NS)
      SQLite3.cybertrain_sqlite_busy_clear(SQLite3::BUSY_STAT_MAX_WAIT_NS)
      SQLite3.cybertrain_sqlite_busy_clear(SQLite3::BUSY_STAT_TIMEOUTS)
      nil
    end
  end
end
