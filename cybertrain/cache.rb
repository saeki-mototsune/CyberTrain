require "json"
require "cybertrain/cast"
require "cybertrain/clock"
require "cybertrain/config"
require "cybertrain/db/base"
require "cybertrain/shared_clock"
require "cybertrain/params"
require "cybertrain/feature"

module Cybertrain
  # Cybertrain::Cache -- a cache store in the application's own SQLite
  # database: "keep this answer for a while, so the next request does not
  # ask the slow API again".
  #
  #   require "cybertrain/cache"   # bin/<app>.rb, or a file it requires
  #
  #   text = Cybertrain::Cache.fetch("defillama/tvl", expires_in: 21_600, race_condition_ttl: 30) do
  #     client.get("https://api.llama.fi/tvl").body
  #   end
  #   data = Cybertrain::Cache.fetch_hash("prices/eth", expires_in: 60) { { "usd" => price } }
  #   Cybertrain::Cache.write("import-lock", "1", expires_in: 300, unless_exist: true) # true when written
  #
  # Values are Strings ({Cache.fetch_hash}, {Cache.fetch_array} and
  # {Cache.fetch_int} store JSON or Integer text and parse it back). Times
  # are epoch seconds from {Cache.now}. `expires_in: 0`, the default,
  # never expires; a row with `expires_at` E is live up to and including
  # second E and expired from E + 1 on.
  #
  # The rows live in `cybertrain_cache`, which the framework creates itself
  # (`CREATE TABLE IF NOT EXISTS`, on first use) and leaves out of
  # `db/schema.rb`, like `cybertrain_jobs`. Every write takes the
  # application's SQLite writer lock, which requests writing their own
  # rows wait for: cache what the jobs produce rather than in request
  # paths that write often. Nothing is kept in memory: every read is a
  # SELECT, which SQLite answers from its page cache. The expired rows are
  # deleted every {Config#cache_prune_interval} seconds ({Cache.prune}):
  # with `require "cybertrain/jobs"`, by the scheduled task
  # `"cybertrain cache prune"` (requiring both registers it); without
  # jobs, by the writes ({Cache.write}, {Cache.increment}): the first of
  # the process and the first once that interval has passed, at most
  # 1000 rows per write.
  # @api public
  module Cache
    # The table is the adapter's (DB::Dialect.cache_table_sql), created by
    # DB::Dialect.framework_table_install.
    TABLE = "cybertrain_cache"

    # The name of the scheduled task that prunes the table.
    PRUNE_TASK = "cybertrain cache prune"

    # Cache.prune deletes at most this many rows per statement, so the
    # locks a statement takes (SQLite's write lock, MySQL's row locks) are
    # released between batches.
    PRUNE_BATCH = 1000

    # The column `key` is written with its table's name: a reserved word in
    # MySQL, which needs no quotes after a period, on any adapter.

    # A live row: one with no expiry, or whose expiry is now or later.
    LIVE_SQL = "SELECT value FROM cybertrain_cache WHERE cybertrain_cache.key = ? " \
               "AND (expires_at IS NULL OR expires_at >= ?)"

    # race_condition_ttl: an expired row is given `n` more seconds; of the
    # callers that see it expired, the one whose UPDATE changed it
    # recomputes.
    EXTEND_SQL = "UPDATE cybertrain_cache SET expires_at = ? WHERE cybertrain_cache.key = ? " \
                 "AND expires_at IS NOT NULL AND expires_at < ?"

    # The write, increment and prune statements are the adapter's
    # (DB::Dialect.cache_write, cache_increment, cache_prune).

    # The DB.generation the table was last ensured for; -1 for never (as
    # Job's and Lease's).
    @installed_generation = -1

    # Without jobs: the Cache.now of the last prune a write ran that
    # deleted less than a full batch; -1 before it (a typed initial value:
    # NOTES rule 7), which makes the first write prune.
    @last_self_prune = -1

    # Creates the table if it is missing. Every other method calls it once
    # per connected database; call it yourself only to create the table
    # ahead of time.
    # @return [nil]
    # @api public
    def self.install!
      DB.with { |c| DB::Dialect.framework_table_install(c, TABLE, DB::Dialect.cache_table_sql) }
      # A CREATE inside a transaction that rolls back is undone, so only one
      # outside a transaction is remembered (as Job.install! does).
      if DB.install_lasts?
        @installed_generation = DB.generation
      else
        DB.reinstall_after_commit(TABLE) { Cache.install! }
      end
      nil
    end

    # install! unless it already ran since the last DB.connect.
    def self.ensure_installed
      install! unless @installed_generation == DB.generation
      nil
    end

    # The current time as the cache sees it: {SharedClock.shared_seconds} in epoch
    # seconds ({Clock.now} on SQLite and while a test travels), so a test
    # moves it with `travel_to` / `travel` instead of sleeping, and hosts
    # sharing a MySQL database agree on when an entry expires.
    # @return [Integer] epoch seconds
    # @api public
    def self.now
      SharedClock.shared_seconds
    end

    # The value stored under `key`, or the block's value, which is then
    # stored. A live row is answered without running the block. On a miss
    # (no row, or an expired one) the block runs and its value, a String
    # (anything else is stored as its `to_s`), is written with
    # `expires_in`.
    #
    # With `race_condition_ttl: n`, a caller that finds the row expired
    # first extends it by `n` seconds; only the caller whose extension
    # changed the row runs the block, and the others answer the stale
    # value meanwhile (Rails' semantics). When that block raises, nothing
    # is written and the exception propagates: the stale value is served
    # until the extension runs out. Without it, every caller of an expired
    # key runs the block. A missing row is always computed.
    # @param key [String]
    # @param expires_in [Integer] seconds the value stays live; 0 (the
    #   default) never expires (Rails' `nil`: an Integer keyword takes 0)
    # @param race_condition_ttl [Integer] seconds to serve an expired value
    #   while one caller recomputes it; 0 for none
    # @yield on a miss
    # @yieldreturn [String] the value to store
    # @return [String]
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.fetch(key, expires_in: 0, race_condition_ttl: 0)
      hit = fetch_hit(key, race_condition_ttl)
      return hit.to_s unless hit.nil?

      # The block's value in a local first: an argument expression may be
      # evaluated once per branch of the inlined cast, running the block
      # twice.
      computed = yield
      value = Cast.str(computed)
      write(key, value, expires_in: expires_in)
      value
    end

    # {Cache.fetch} for a Hash, stored as JSON and parsed back with
    # {Cast.json_hash}: a corrupt cell (not a JSON object) reads as `{}`
    # until it expires and the block runs again.
    # @param key [String]
    # @param expires_in [Integer] as {Cache.fetch}'s; 0 never expires
    # @param race_condition_ttl [Integer] as {Cache.fetch}'s
    # @yield on a miss
    # @yieldreturn [Hash] the value to store
    # @return [Hash{String => Object}]
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.fetch_hash(key, expires_in: 0, race_condition_ttl: 0)
      hit = fetch_hit(key, race_condition_ttl)
      return Cast.json_hash(hit.to_s) unless hit.nil?

      computed = yield
      text = JSON.generate(computed)
      write(key, text, expires_in: expires_in)
      Cast.json_hash(text)
    end

    # {Cache.fetch} for an Array, stored as JSON and parsed back with
    # {Cast.array}: a corrupt cell (not a JSON array) reads as `[]` until
    # it expires and the block runs again.
    # @param key [String]
    # @param expires_in [Integer] as {Cache.fetch}'s; 0 never expires
    # @param race_condition_ttl [Integer] as {Cache.fetch}'s
    # @yield on a miss
    # @yieldreturn [Array] the value to store
    # @return [Array<Object>]
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.fetch_array(key, expires_in: 0, race_condition_ttl: 0)
      hit = fetch_hit(key, race_condition_ttl)
      return Cast.array(Cast.parse_json(hit.to_s)) unless hit.nil?

      computed = yield
      text = JSON.generate(computed)
      write(key, text, expires_in: expires_in)
      Cast.array(Cast.parse_json(text))
    end

    # {Cache.fetch} for an Integer, stored as its decimal text: a corrupt
    # cell (not an integer, or one too long to be one) reads as 0 until it
    # expires and the block runs again.
    # @param key [String]
    # @param expires_in [Integer] as {Cache.fetch}'s; 0 never expires
    # @param race_condition_ttl [Integer] as {Cache.fetch}'s
    # @yield on a miss
    # @yieldreturn [Integer] the value to store
    # @return [Integer]
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.fetch_int(key, expires_in: 0, race_condition_ttl: 0)
      hit = fetch_hit(key, race_condition_ttl)
      return Params.parse_int(hit.to_s, 0) unless hit.nil?

      computed = yield
      value = Cast.int(computed)
      write(key, value.to_s, expires_in: expires_in)
      value
    end

    # What a fetch answers without running its block: the live value; or,
    # with race_ttl, the stale value another caller is recomputing. nil
    # when this caller computes: no row, or an expired one it extended
    # (or no race_ttl).
    def self.fetch_hit(key, race_ttl)
      now = Cache.now
      live = live_value(key, now)
      return live unless live.nil?
      return nil if race_ttl <= 0
      return nil if extend_stale(key, now, race_ttl)

      live_value(key, now)
    end

    # The live row's value, nil when there is none.
    def self.live_value(key, now)
      ensure_installed
      rows = DB.with { |c| c.execute(LIVE_SQL, Cast.binds(key, now)) }
      return nil if rows.empty?

      Cast.str(rows[0]["value"])
    end

    # Extends the expired row `key` to now + race_ttl; true when this call
    # changed it.
    def self.extend_stale(key, now, race_ttl)
      binds = Cast.binds(now + race_ttl, key, now)
      changed = 0
      DB.with do |c|
        c.execute(EXTEND_SQL, binds)
        changed = c.changes
      end
      changed == 1
    end

    # The live value stored under `key`; nil when there is none or it has
    # expired.
    # @param key [String]
    # @return [String, nil]
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.read(key)
      live_value(key, Cache.now)
    end

    # Stores `value` under `key`, replacing any row. With `unless_exist:
    # true` a live row is left alone and the answer is false (an expired
    # one is replaced): a lock for `expires_in` seconds that one process
    # gets.
    # @param key [String]
    # @param value [String]
    # @param expires_in [Integer] seconds the value stays live; 0 (the
    #   default) never expires (Rails' `nil`: an Integer keyword takes 0)
    # @param unless_exist [Boolean] keep a live row instead of replacing it
    # @return [Boolean] true when written; false only when `unless_exist`
    #   found a live row
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.write(key, value, expires_in: 0, unless_exist: false)
      ensure_installed
      now = Cache.now
      prune_if_due(now)
      lifetime = expires_in.to_i
      expires_at = lifetime > 0 ? now + lifetime : 0
      DB.with { |c| DB::Dialect.cache_write(c, key, value, expires_at, now, unless_exist) }
    end

    # Removes the row of `key`, live or expired.
    # @param key [String]
    # @return [Boolean] true when there was a row
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.delete(key)
      ensure_installed
      changed = 0
      DB.with do |c|
        c.execute("DELETE FROM cybertrain_cache WHERE cybertrain_cache.key = ?", [key])
        changed = c.changes
      end
      changed > 0
    end

    # Whether a live row is stored under `key`.
    # @param key [String]
    # @return [Boolean]
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.exist?(key)
      !live_value(key, Cache.now).nil?
    end

    # Adds `by` to the Integer stored under `key` in one statement, and
    # answers the sum. A missing or expired row starts at `by`; a value
    # that is not a number counts as 0. `expires_in` sets the expiry of a
    # new or expired row, and of a live row that has none; a live row that
    # has one keeps it, so the counter's window is fixed from its first
    # increment (as Rails' stores do) and does not slide with every call.
    # The count is a 64-bit integer on SQLite; on MySQL it must stay within
    # -2**62 ... 2**62 - 1. Past the top the statement fails with DB::Error
    # (MySQL 1690) and nothing is written; past the bottom the new count is
    # written and the call raises DB::ConnectionLost, since the client
    # cannot read the insert id that carries it back. A stored value beyond
    # the 64-bit range (a long digit string written with Cache.write) is
    # read as SQLite reads it, saturated to the end it passed, so adding to
    # it is outside the counter's range, with the errors above (1690 for a
    # value past the top).
    # @example A counter for the current minute
    #   Cybertrain::Cache.increment("hits/#{ip}", expires_in: 60)
    # @param key [String]
    # @param by [Integer] may be negative
    # @param expires_in [Integer] seconds the value stays live from the
    #   counter's start; 0 (the default) leaves the expiry as it is (a new
    #   row never expires)
    # @return [Integer] the new value
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.increment(key, by: 1, expires_in: 0)
      ensure_installed
      now = Cache.now
      prune_if_due(now)
      lifetime = expires_in.to_i
      expires_at = lifetime > 0 ? now + lifetime : 0
      DB.with { |c| DB::Dialect.cache_increment(c, key, by, expires_at, now) }
    end

    # Removes every row.
    # @return [nil]
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.clear
      ensure_installed
      DB.with { |c| c.execute("DELETE FROM cybertrain_cache") }
      nil
    end

    # Deletes the rows expired at `now` (an `expires_at` before it), at
    # most 1000 per statement so the locks a statement takes (SQLite's write
    # lock, MySQL's row locks) are released between batches, outside a
    # caller's transaction. The scheduled task `"cybertrain cache prune"` calls it with
    # {Cache.now}.
    # @param now [Integer] epoch seconds
    # @return [Integer] how many rows were deleted
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.prune(now)
      ensure_installed
      total = 0
      batch = PRUNE_BATCH
      while batch == PRUNE_BATCH
        batch = prune_batch(now)
        total += batch
      end
      total
    end

    # One statement of {Cache.prune}: deletes at most PRUNE_BATCH of the
    # rows expired at `now`.
    # @param now [Integer] epoch seconds
    # @return [Integer] how many rows were deleted
    # @api private
    def self.prune_batch(now)
      DB.with { |c| DB::Dialect.cache_prune(c, now, PRUNE_BATCH) }
    end

    # Without jobs (no loaded feature runs periodic work:
    # Features.periodic_scheduler?), the prune the scheduled task would
    # run, one batch at a time: the writing caller deletes at most
    # PRUNE_BATCH expired rows when a prune is due, so a large backlog
    # drains over several writes rather than in one request. A prune is due
    # on the first write of the process (a console, a one-shot command or
    # the dev loop's re-exec prunes too), once {Config#cache_prune_interval}
    # seconds have passed since the last one, when the clock went
    # backwards, and after a full batch (more rows may be waiting: the
    # clock is not advanced, so the next write continues). With jobs it
    # does nothing: the scheduler prunes, or, with CYBERTRAIN_WORKER=0, the
    # process that runs it does. Two writers may both prune at the edge;
    # the second deletes what the first left.
    #
    # A DB::Error of the prune is logged and the caller's write goes on
    # (the next due write retries, an interval later). Inside a caller's
    # transaction the prune commits or rolls back with it: a rolled-back
    # prune is retried by the next due write, which is acceptable.
    # @param now [Integer] epoch seconds ({Cache.now})
    # @return [nil]
    # @api private
    def self.prune_if_due(now)
      return nil if Features.periodic_scheduler?

      last = @last_self_prune
      return nil if last >= 0 && now >= last && now - last < prune_interval

      begin
        deleted = prune_batch(now)
        @last_self_prune = now if deleted < PRUNE_BATCH
      rescue DB::Error => e
        @last_self_prune = now
        Cybertrain.logger.warn("cache: pruning the expired rows failed, the write goes on: #{e.message}")
      end
      nil
    end

    # Seconds between two prunes: {Config#cache_prune_interval}, at least
    # 1 (boot refuses less: {Config#scheduler_error}). It does not create
    # {Cybertrain.config}: `require "cybertrain"` reads it while
    # registering the task, and a config made then would keep the
    # environment of that moment (`development`), before a test sets
    # `CYBERTRAIN_ENV` or an embedded build's gen/views.rb defaults it to
    # production. Until the config exists, the interval comes from the
    # variable as {Config#cache_prune_interval} would read it.
    # @return [Integer]
    # @api private
    def self.prune_interval
      interval = 0
      if Cybertrain.config_loaded?
        interval = Cybertrain.config.cache_prune_interval
      else
        interval = Config.default_cache_prune_interval
      end
      interval = 1 if interval < 1
      interval
    end

    # Registers the scheduled task `"cybertrain cache prune"`, every
    # {Config#cache_prune_interval} seconds, when cybertrain/jobs is loaded and no
    # task of that name is registered already
    # (Features.schedule_all_periodic: JobsFeature takes on CacheFeature's
    # periodic hook). Requiring this file and cybertrain/jobs, in either order,
    # registers it; calling it again adds nothing.
    # @return [nil]
    # @api public
    def self.register_prune_task
      Features.schedule_all_periodic
      nil
    end
  end

  # The cache's feature (cybertrain/feature.rb): its prune as a periodic
  # hook, which the jobs feature runs on the scheduler.
  # @api private
  class CacheFeature < Feature
    def feature_name
      "cache"
    end

    def feature_rank
      40
    end

    def periodic_name
      Cache::PRUNE_TASK
    end

    def periodic_interval
      Cache.prune_interval
    end

    # The template helpers cache, cache_if and cache_unless (D153).
    def feature_helper?(name)
      case name
      when "cache", "cache_if", "cache_unless" then true
      else false
      end
    end

    def feature_helper(helpers, name, args, kwargs, block, interp, env)
      helpers.fragment_cache_helper(name, args, kwargs, block, interp, env)
    end

    # The cache's own clock (Cache.now, which reads Clock), not the
    # scheduler's `now`, as the task always did.
    def periodic(now)
      Cache.prune(Cache.now)
      nil
    end
  end
end

Cybertrain::DB.framework_table { Cybertrain::Cache.install! }
Cybertrain::Features.register_feature(Cybertrain::CacheFeature.new)

require "cybertrain/template/cache_helpers"
