# Required by cybertrain/job.rb, after the registry it reads.
module Cybertrain
  module Job
    # The queue's rows: every SQL statement on `cybertrain_jobs` is here
    # (or, where the adapters differ, in DB::Dialect's job_* methods), and
    # nothing else is. A method is one storage operation (create the
    # table, insert a row, claim the oldest due row, write a claimed
    # attempt's outcome, touch heartbeats, requeue stale rows, count,
    # prune), atomic where the queue's guarantees need it: the claim is one
    # BEGIN IMMEDIATE transaction (on MySQL, BEGIN and a SELECT ... FOR
    # UPDATE of the row: DB::Dialect.job_claim_lock) and the outcome write
    # is one UPDATE fenced by the claim. It starts no thread, sleeps
    # nowhere, calls no handler and does not know whether a pool runs:
    # {Job::Executor} and {Job::Worker} call it, and it reads the registry ({Job::HANDLERS},
    # through Job's lookups) only for what a statement depends on, the
    # concurrency limits and keys. A claim carries its caller's ticket,
    # which the store hands back to {Job.claim_open?} once it holds the
    # write lock, without knowing what the ticket stands for (D78). The
    # public entry points and their
    # documentation are the `Job.*` methods of cybertrain/job.rb, which
    # delegate here.
    module Store
      TABLE = "cybertrain_jobs"

      # Times are Integer epoch seconds (UTC), not DATETIME text: the worker
      # compares run_at with `now` in SQL and needs no parsing. The index
      # serves the worker's "oldest due queued row" query.
      # claimed_by is the claiming process's {Job.process_label} and
      # heartbeat_at the last time that process said the job still runs
      # ({Job.heartbeat!}); both are NULL until the first claim.
      # concurrency_key is what the row is counted under for a concurrency
      # limit, written at enqueue; "" for a kind without one. queue is the
      # name a worker may be told to take, priority the order between due
      # rows, the smallest first. request_id is the id of the
      # request the job was enqueued in (the enqueuing thread's log Scope),
      # the parent's for a job enqueued by a job, "" outside both; the
      # job's log lines carry it. A table made before these columns
      # existed gets them from install! (ALTER_COLUMNS), last, so an upgraded
      # table lists the same columns in the same order as a new one.
      # The CREATE TABLE is the adapter's
      # (DB::Dialect.job_table_sql), run by
      # DB::Dialect.framework_table_install.

      # The columns added after the table's first release, each with the
      # ALTER TABLE that adds it to an older table.
      ALTER_COLUMNS = [
        ["claimed_by", "ALTER TABLE cybertrain_jobs ADD COLUMN claimed_by TEXT"],
        ["heartbeat_at", "ALTER TABLE cybertrain_jobs ADD COLUMN heartbeat_at INTEGER"],
        ["concurrency_key", "ALTER TABLE cybertrain_jobs ADD COLUMN concurrency_key TEXT NOT NULL DEFAULT ''"],
        ["request_id", "ALTER TABLE cybertrain_jobs ADD COLUMN request_id TEXT NOT NULL DEFAULT ''"],
        ["queue", "ALTER TABLE cybertrain_jobs ADD COLUMN queue VARCHAR(255) NOT NULL DEFAULT 'default'"],
        ["priority", "ALTER TABLE cybertrain_jobs ADD COLUMN priority BIGINT NOT NULL DEFAULT 0"]
      ].freeze

      # What a worker that was given no queues takes ({.claim}).
      EVERY_QUEUE = ["*"].freeze

      # The DB.generation the table was last ensured for; -1 for never.
      @installed_generation = -1

      # Test hook: how many outcome writes still fail on purpose.
      @failing_outcome_writes = 0

      # Inserts a `queued` row and returns its id ({Job.enqueue}, which has
      # checked the kind, and {Job::Base#enqueue}). `attempts` is not 0 for a
      # job that failed outside the queue and is retried in it. With `limit`
      # above 0 the kind discards on a conflict: nothing is inserted, and the
      # answer is -1, when that many rows of `key` run or are due.
      def self.insert(kind, payload, run_at, key, request_id, queue, priority, attempts, limit)
        ensure_installed
        now = SharedClock.shared_seconds
        at = SharedClock.from_local(run_at)
        id = 0
        if limit > 0 && !key.empty? && at <= now
          ensure_slot_rows if DB::Dialect.job_claim_by_slot?
          DB.transaction(immediate: true) do |c|
            DB::Dialect.job_slot_lock(c, group_of(kind)) if DB::Dialect.job_claim_by_slot?
            id = -1 if unfinished(c, key, now) >= limit
            id = insert_row(c, kind, payload, at, now, key, request_id, queue, priority, attempts) if id == 0
          end
        else
          DB.with { |c| id = insert_row(c, kind, payload, at, now, key, request_id, queue, priority, attempts) }
        end
        id
      end

      def self.insert_row(conn, kind, payload, run_at, now, key, request_id, queue, priority, attempts)
        binds = Cast.binds(kind, payload, run_at, attempts, now, now, key, request_id, queue, priority)
        conn.execute("INSERT INTO cybertrain_jobs (kind, payload, run_at, attempts, created_at, updated_at, " \
                     "concurrency_key, request_id, queue, priority) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", binds)
        conn.last_insert_id
      end

      # How many rows of `key` run, or are queued and due at `now`.
      def self.unfinished(conn, key, now)
        rows = conn.execute("SELECT COUNT(*) AS n FROM cybertrain_jobs WHERE concurrency_key = ? " \
                            "AND (state = 'running' OR (state = 'queued' AND run_at <= ?))", Cast.binds(key, now))
        Cast.int(rows[0]["n"])
      end

      # The group a kind's limit is counted in, "" without a limit.
      def self.group_of(kind)
        index = Job.handler_index(kind)
        index < 0 ? "" : Job::HANDLERS[index].handler_group
      end

      # {Job.install!}: creates the table and its indexes if they are
      # missing, and adds the columns an earlier release's table lacks.
      def self.install!
        DB.with { |c| DB::Dialect.framework_table_install(c, TABLE, DB::Dialect.job_table_sql) }
        DB.with { |c| DB::Dialect.job_slot_install(c) }
        add_missing_columns
        # After the ALTERs: an older table has their columns only now.
        DB.with { |c| DB::Dialect.job_indexes(c) }
        # Only a CREATE outside a transaction is remembered: one inside a
        # transaction that rolls back is gone again
        # ({DB.outside_transaction?}).
        if DB.install_lasts?
          @installed_generation = DB.generation
        else
          DB.reinstall_after_commit(TABLE) { Store.install! }
        end
        nil
      end

      # The ALTER TABLEs of the ALTER_COLUMNS DB::Dialect.column_names does
      # not list. Two processes upgrading at once could both see a column missing:
      # outside a transaction the read and the ALTERs run under the write lock
      # (BEGIN IMMEDIATE), and a "duplicate column name" from a process that
      # still won the race (inside a caller's transaction, or an older
      # release's ALTER) is taken as "already there" and the check runs again.
      # (On MySQL every ALTER commits, so none runs in a transaction, and the
      # race is caught only by this rescue; its message is "Duplicate column name", SQLite's
      # "duplicate column name", hence the comparison without case.)
      def self.add_missing_columns
        add_columns_once
      rescue Cybertrain::DB::Error => e
        raise e unless e.message.downcase.include?("duplicate column")

        add_columns_once
      end

      def self.add_columns_once
        if DB.outside_transaction? && DB::Dialect.transactional_ddl?
          DB.transaction(immediate: true) { |c| alter_missing(c) }
        else
          DB.with { |c| alter_missing(c) }
        end
        nil
      end

      def self.alter_missing(conn)
        present = DB::Dialect.column_names(conn, "cybertrain_jobs")
        ALTER_COLUMNS.each do |pair|
          conn.execute(pair[1]) unless present.include?(pair[0])
        end
        nil
      end

      # install! unless it already ran since the last DB.connect.
      def self.ensure_installed
        install! unless @installed_generation == DB.generation
        nil
      end

      # {Job.recover!}: requeues the `running` rows whose heartbeat is NULL
      # or older than `now - stale`, after failing those whose stopped
      # attempt was their last (fail_exhausted). Returns how many rows were
      # requeued.
      def self.requeue_stale(now, stale)
        ensure_installed
        fail_exhausted(now, stale)
        count = 0
        DB.with do |c|
          c.execute("UPDATE cybertrain_jobs SET state = 'queued', updated_at = ? WHERE state = 'running' " \
                    "AND (heartbeat_at IS NULL OR heartbeat_at < ?)", Cast.binds(now, now - stale))
          count = c.changes
        end
        count
      end

      # The part of recover! for rows whose stopped attempt was their last
      # (the kind's {Job.recovery_limit}; the claim counted it): they become
      # `failed` with last_error "process stopped (heartbeat stale) during
      # attempt N of MAX", logged as a handler's last failure is, rather than
      # queued again, so a payload that kills its process is not retried for
      # ever. Each row is updated only while it is still stale and running
      # (another process may have recovered it in between). No kind's limit
      # is below RetryPolicy::RECOVERIES, so the SELECT reads only rows at
      # that many attempts and each row is checked against its kind's limit.
      def self.fail_exhausted(now, stale)
        cutoff = now - stale
        ids = Array.new(0) { 0 }
        kinds = Array.new(0) { "" }
        messages = Array.new(0) { "" }
        DB.with do |c|
          rows = c.execute("SELECT id, kind, attempts FROM cybertrain_jobs WHERE state = 'running' " \
                           "AND (heartbeat_at IS NULL OR heartbeat_at < ?) AND attempts >= ? ORDER BY id",
                           Cast.binds(cutoff, RetryPolicy::RECOVERIES))
          rows.each do |row|
            kind = Cast.str(row["kind"])
            attempts = Cast.int(row["attempts"])
            max = Job.recovery_limit(kind)
            next if attempts < max

            id = Cast.int(row["id"])
            message = "process stopped (heartbeat stale) during attempt #{attempts} of #{max}"
            c.execute("UPDATE cybertrain_jobs SET state = 'failed', last_error = ?, updated_at = ? WHERE id = ? " \
                      "AND state = 'running' AND (heartbeat_at IS NULL OR heartbeat_at < ?)",
                      Cast.binds(message, now, id, cutoff))
            next unless c.changes > 0

            ids << id
            kinds << kind
            messages << message
          end
        end
        i = 0
        while i < ids.size
          Cybertrain.logger.error("job #{ids[i]} (#{kinds[i]}) failed: #{messages[i]}")
          i += 1
        end
        nil
      end

      # {Job.heartbeat!}: marks as alive at `now` the `running` rows that
      # `label` claimed as one of `claims`, a flat list of the id and then
      # the attempt number of each attempt the caller has in flight. The
      # attempt is part of the predicate as it is of the outcome write's
      # (write_outcome): a row recovered and claimed again by the same
      # label is another claim, and an older attempt still running does
      # not keep it alive (D78). Returns how many rows it touched.
      # (The first design's statement was `WHERE state = 'running'
      # AND claimed_by = ?`; this adds the claims the caller has in flight.)
      def self.touch_heartbeats(now, label, claims)
        ensure_installed
        return 0 if claims.empty?

        binds = Cast.binds(now, label)
        sql = +"UPDATE cybertrain_jobs SET heartbeat_at = ? WHERE state = 'running' AND claimed_by = ? AND ("
        i = 0
        while i + 1 < claims.size
          sql << " OR " if i > 0
          sql << "(id = ? AND attempts = ?)"
          binds << claims[i]
          binds << claims[i + 1]
          i += 2
        end
        sql << ")"
        count = 0
        DB.with do |c|
          c.execute(sql, binds)
          count = c.changes
        end
        count
      end

      # {Job.running_count}.
      def self.running_count(kind)
        ensure_installed
        rows = DB.with do |c|
          c.execute("SELECT COUNT(*) AS n FROM cybertrain_jobs WHERE state = 'running' AND kind = ?", [kind])
        end
        Cast.int(rows[0]["n"])
      end

      # Whether some job is queued, whenever it is due, or running in any
      # process.
      # @return [Boolean]
      def self.any_unfinished?
        ensure_installed
        rows = DB.with do |c|
          c.execute("SELECT id FROM cybertrain_jobs WHERE state IN ('queued', 'running') LIMIT 1", [])
        end
        !rows.empty?
      end

      # Lets the limits hold inside a claim's transaction, from one count of
      # the running rows per key: answers the kind and the key, one after the
      # other, of each kind that may not run another job of a key, and
      # discards the due rows of those that discard on a conflict. Kinds of
      # one group share its keys, each with a limit of its own.
      def self.keys_at_limit(conn, now)
        pairs = Array.new(0) { "" }
        rows = conn.execute("SELECT concurrency_key, COUNT(*) AS n FROM cybertrain_jobs WHERE state = 'running' " \
                            "AND concurrency_key <> '' GROUP BY concurrency_key")
        rows.each do |r|
          key = Cast.str(r["concurrency_key"])
          n = Cast.int(r["n"])
          Job::HANDLERS.each do |handler|
            next unless handler.counts_key?(key) && n >= handler.handler_concurrency

            if handler.handler_discards
              discard_due(conn, now, handler.handler_kind, key)
            else
              pairs << handler.handler_kind
              pairs << key
            end
          end
        end
        pairs
      end

      # Why a row that met its kind's `on_conflict: :discard` was not run.
      CONFLICT = "discarded: as many jobs of its concurrency key as may run at once were running"

      def self.discard_due(conn, now, kind, key)
        conn.execute("UPDATE cybertrain_jobs SET state = 'discarded', last_error = ?, updated_at = ? " \
                     "WHERE state = 'queued' AND kind = ? AND concurrency_key = ? AND run_at <= ?",
                     Cast.binds(CONFLICT, now, kind, key, now))
        nil
      end

      # Where due rows are: a queue ("" for any) and a priority, in the
      # order a claim looks at them.
      class Place
        attr_reader :place_queue, :place_priority

        def initialize(place_queue, place_priority)
          @place_queue = place_queue
          @place_priority = place_priority
        end
      end

      # The places with a row due at `now` among `queues`: the queues in the
      # order given, "*" for all of them together and "mail*" for those whose
      # name starts so; within each the smallest priority first. Plain reads,
      # each a seek in an index, so an idle thread takes no write lock and
      # rows due later are not read one by one.
      def self.due_places(now, queues)
        out = Array.new(0) { Place.new("", 0) }
        DB.with do |c|
          queues.each do |name|
            if name == "*"
              add_places(c, now, "", out)
            elsif name.end_with?("*")
              queues_starting(c, name.delete_suffix("*")).each { |queue| add_places(c, now, queue, out) }
            else
              add_places(c, now, name, out)
            end
          end
        end
        out
      end

      def self.add_places(conn, now, queue, out)
        where = queue == "" ? "state = 'queued'" : "state = 'queued' AND queue = ?"
        binds = queue == "" ? Cast.binds : Cast.binds(queue)
        rows = conn.execute("SELECT MIN(priority) AS p FROM cybertrain_jobs WHERE #{where}", binds)
        while !rows.empty? && !rows[0]["p"].nil?
          priority = Cast.int(rows[0]["p"])
          due = conn.execute("SELECT 1 AS one FROM cybertrain_jobs WHERE #{where} AND priority = ? AND run_at <= ? LIMIT 1",
                             binds + Cast.binds(priority, now))
          out << Place.new(queue, priority) unless due.empty?
          rows = conn.execute("SELECT MIN(priority) AS p FROM cybertrain_jobs WHERE #{where} AND priority > ?",
                              binds + Cast.binds(priority))
        end
        nil
      end

      # The names of the queues with a queued row that start with `prefix`,
      # sorted.
      def self.queues_starting(conn, prefix)
        out = Array.new(0) { "" }
        least = "SELECT MIN(queue) AS q FROM cybertrain_jobs WHERE state = 'queued' AND queue"
        rows = conn.execute("#{least} >= ?", [prefix])
        while !rows.empty? && !rows[0]["q"].nil?
          name = Cast.str(rows[0]["q"])
          break unless name.start_with?(prefix)

          out << name
          rows = conn.execute("#{least} > ?", [name])
        end
        out
      end

      # The first due row of the places, one or none: that of the earliest
      # run_at in the first place that has one whose kind and key are not in
      # `pairs`; locked where the dialect locks rows, past those another claim
      # holds.
      def self.candidate(conn, now, places, pairs)
        rows = conn.execute("SELECT id FROM cybertrain_jobs WHERE 1 = 0")
        places.each do |place|
          binds = Cast.binds(place.place_priority, now)
          sql = +"SELECT id, kind, payload, attempts, request_id, queue, priority, concurrency_key " \
                 "FROM cybertrain_jobs " \
                 "WHERE state = 'queued' AND priority = ? AND run_at <= ?"
          unless place.place_queue == ""
            sql << " AND queue = ?"
            binds << place.place_queue
          end
          j = 0
          while j < pairs.size
            sql << " AND NOT (kind = ? AND concurrency_key = ?)"
            binds << pairs[j]
            binds << pairs[j + 1]
            j += 2
          end
          sql << " ORDER BY run_at, id LIMIT 1"
          sql << DB::Dialect.job_claim_lock
          rows = conn.execute(sql, binds)
          return rows unless rows.empty?
        end
        rows
      end

      # Claims a row due at `now` of one of `queues` for `label`, the
      # smallest priority first and the oldest of those ({.due_places}): the
      # row becomes `running` with one more attempt, `claimed_by` and a first
      # heartbeat, and comes back as the {Job::Run} of that attempt. When
      # nothing is due, or another claimer took the row, the Run's run_id
      # is -1 (a typed "none": NOTES rules 11/56) and nothing was written.
      # `ticket` is the caller's, opaque here: the claim asks
      # {Job.claim_open?} whether the caller still wants a row, and takes
      # none when it does not, once before it reads and again with the row
      # locked, before it writes (SQLite waits for its write lock at the
      # BEGIN IMMEDIATE, before the first question; MySQL at the SELECT,
      # between the two). The wait for the lock can be long (another
      # process's transaction), and what the caller checked before the wait
      # may no longer hold after it.
      def self.claim(now, label, ticket, queues = EVERY_QUEUE)
        ensure_installed
        # Outside any transaction first: an idle thread then takes no
        # write lock (three BEGIN IMMEDIATEs a second per process otherwise,
        # each able to hold an OS worker in the busy handler while another
        # process writes).
        places = due_places(now, queues)
        return no_run(label, now) if places.empty?
        return claim_by_slot(now, label, ticket, places) if DB::Dialect.job_claim_by_slot?

        run = no_run(label, now)
        # The claim is its own short BEGIN IMMEDIATE transaction: the SELECT
        # and the UPDATE run under the write lock, and the `state = 'queued'`
        # guard with the changes check refuses a row another claimer took.
        # The handler runs after the COMMIT, holding no lock.
        # With a concurrency limit, the keys at it are read under the same
        # lock and left out, so no two claimers (threads or processes) can
        # both take the last free slot.
        limited = Job.limits?
        DB.transaction(immediate: true) do |c|
          # The write lock is held from here: the caller's last word.
          if Job.claim_open?(ticket)
            pairs = limited ? keys_at_limit(c, now) : Array.new(0) { "" }
            run = take_first(c, candidate(c, now, places, pairs), label, now)
          end
        end
        run
      end

      # The most candidates one {claim_by_slot} looks at: each one past the
      # first was of a limited key found at its limit.
      SLOT_CANDIDATES = 8

      # {claim} where the dialect claims by candidate (MySQL, D172). Each
      # candidate is its own short transaction: the first due row no other
      # claim holds (`FOR UPDATE SKIP LOCKED`), so claimers on any number
      # of hosts take different rows side by side; when its kind is
      # limited, the slot row of its group is locked (a second claim of the
      # group waits there for the first one's COMMIT) and the running rows of
      # its key are counted after the lock, as that transaction's first
      # consistent read. A kind and key found at the limit is left out of the
      # next candidate's SELECT, and the next candidate is read in a new
      # transaction, so its count is not read from the old one's snapshot.
      # The locks are taken in one order (the job row, which a SKIP LOCKED
      # read never waits for, then the slot), so two claims cannot deadlock
      # on them.
      def self.claim_by_slot(now, label, ticket, places)
        ensure_slot_rows
        pairs = Array.new(0) { "" }
        run = no_run(label, now)
        tries = 0
        while tries < SLOT_CANDIDATES
          tries += 1
          return run unless Job.claim_open?(ticket)

          # 0: taken (or nothing due, or the caller stopped); 1: the
          # candidate's key was at its limit, try another.
          again = 0
          DB.transaction(immediate: true) do |c|
            rows = candidate(c, now, places, pairs)
            unless rows.empty?
              if slot_full?(c, now, rows[0], pairs)
                again = 1
              elsif Job.claim_open?(ticket)
                # Asked again: the wait for the slot came after the first
                # question.
                run = take_first(c, rows, label, now)
              end
            end
          end
          return run if again == 0
        end
        run
      end

      # The DB.generation and the handler count the slot rows were made
      # for; -1 for never.
      @slot_rows_generation = -1
      @slot_rows_handlers = -1

      # Creates the slot rows of the limited kinds' groups once per
      # DB.connect (and again when a handler was registered since), before
      # any claim's transaction (DB::Dialect.job_slot_rows says why).
      def self.ensure_slot_rows
        return nil if @slot_rows_generation == DB.generation && @slot_rows_handlers == Job::HANDLERS.size

        groups = Array.new(0) { "" }
        Job::HANDLERS.each do |h|
          groups << h.handler_group if h.handler_concurrency > 0 && !groups.include?(h.handler_group)
        end
        DB.with { |c| DB::Dialect.job_slot_rows(c, groups) } unless groups.empty?
        if DB.outside_transaction?
          @slot_rows_generation = DB.generation
          @slot_rows_handlers = Job::HANDLERS.size
        end
        nil
      end

      # Whether the candidate `row` has no free slot: false for an unlimited
      # kind. The slot row of its group is locked first, then the running
      # rows of its key counted. When it is full the row is discarded, for a
      # kind that discards on a conflict, or its kind and key are added to
      # `pairs`, for the next candidate.
      def self.slot_full?(conn, now, row, pairs)
        kind = Cast.str(row["kind"])
        key = Cast.str(row["concurrency_key"])
        index = Job.handler_index(kind)
        return false if index < 0

        handler = Job::HANDLERS[index]
        return false unless handler.counts_key?(key)

        DB::Dialect.job_slot_lock(conn, handler.handler_group)
        rows = conn.execute("SELECT COUNT(*) AS n FROM cybertrain_jobs WHERE state = 'running' AND concurrency_key = ?",
                            [key])
        return false if Cast.int(rows[0]["n"]) < handler.handler_concurrency

        if handler.handler_discards
          conn.execute("UPDATE cybertrain_jobs SET state = 'discarded', last_error = ?, updated_at = ? WHERE id = ?",
                       Cast.binds(CONFLICT, now, Cast.int(row["id"])))
        else
          pairs << kind
          pairs << key
        end
        true
      end

      # Claims the queued row with the lowest id above `floor`, of `kind`
      # unless it is "" (a test's inline jobs, {Job.work_one_after}): a row
      # never attempted whatever its run_at, a retry only once its run_at
      # is due at `now`. As {claim} claims a due one: `running` with one
      # more attempt, `claimed_by`, a first heartbeat at `now`. The Run's
      # run_id is -1 when there is none. Ordered by id (enqueue order), not
      # by run_at as a worker claims. Concurrency limits are not consulted:
      # the caller runs one job at a time on its own thread, and its claim
      # is never withdrawn, so it carries no ticket.
      def self.claim_after(floor, kind, now, label)
        ensure_installed
        run = no_run(label, now)
        DB.transaction(immediate: true) do |c|
          sql = +"SELECT id, kind, payload, attempts, request_id, queue, priority FROM cybertrain_jobs WHERE state = 'queued' AND id > ? " \
                 "AND (attempts = 0 OR run_at <= ?)"
          binds = Cast.binds(floor, now)
          unless kind.empty?
            sql << " AND kind = ?"
            binds << kind
          end
          sql << " ORDER BY id LIMIT 1"
          sql << DB::Dialect.job_claim_lock
          run = take_first(c, c.execute(sql, binds), label, now)
        end
        run
      end

      # The Run that says nothing was claimed: run_id -1.
      def self.no_run(label, now)
        Run.new(-1, "", "", 0, label, now, "")
      end

      # Claims the first of `rows` (a claim SELECT's result) for `label` and
      # answers its Run, or {no_run} when there is no row or another claimer
      # took it. Must be called inside the caller's transaction, on its
      # connection (BEGIN IMMEDIATE on SQLite; on MySQL the claim SELECT's
      # FOR UPDATE holds the row): the SELECT and this UPDATE are one claim.
      def self.take_first(conn, rows, label, now)
        return no_run(label, now) if rows.empty?

        row = rows[0]
        id = Cast.int(row["id"])
        # (attempts is counted here; the outcome write and the heartbeat
        # are fenced by it.)
        conn.execute("UPDATE cybertrain_jobs SET state = 'running', attempts = attempts + 1, claimed_by = ?, " \
                     "heartbeat_at = ?, updated_at = ? WHERE id = ? AND state = 'queued'",
                     Cast.binds(label, now, now, id))
        return no_run(label, now) unless conn.changes == 1

        Run.new(id, Cast.str(row["kind"]), Cast.str(row["payload"]), Cast.int(row["attempts"]) + 1, label, now,
                Cast.str(row["request_id"]), Cast.str(row["queue"]), Cast.int(row["priority"]))
      end

      # The index of a worker that is told its queues; the others have none.
      def self.index_queues
        DB.with { |c| DB::Dialect.job_queue_index(c) }
        nil
      end

      # {Job.state_count}.
      def self.state_count(state)
        ensure_installed
        rows = DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM cybertrain_jobs WHERE state = ?", [state]) }
        Cast.int(rows[0]["n"])
      end

      # {Job.prune_done}.
      def self.prune_done(before)
        ensure_installed
        count = 0
        DB.with do |c|
          c.execute("DELETE FROM cybertrain_jobs WHERE state = 'done' AND updated_at < ?", [before])
          count = c.changes
        end
        count
      end

      # {Job.prune_finished}.
      def self.prune_finished(before)
        ensure_installed
        count = 0
        DB.with do |c|
          c.execute("DELETE FROM cybertrain_jobs WHERE state IN ('failed', 'discarded') AND updated_at < ?", [before])
          count = c.changes
        end
        count
      end

      # Writes the outcome of the attempt claimed as (`label`, `attempts`)
      # in one UPDATE that only matches while the row is still `running`
      # under that claim: 1 when written, 0 when the row was reclaimed
      # (nothing written). A database error is raised to the caller, which
      # decides whether to try again ({Job::Executor.record_outcome}).
      def self.write_outcome(id, state, run_at, error, now, label, attempts)
        if @failing_outcome_writes > 0
          @failing_outcome_writes -= 1
          raise Cybertrain::DB::Error, "outcome write failed on purpose (test hook)"
        end
        binds = Cast.binds(state, run_at, error, now, id, label, attempts)
        written = 0
        DB.with do |c|
          c.execute("UPDATE cybertrain_jobs SET state = ?, run_at = ?, last_error = ?, updated_at = ? " \
                    "WHERE id = ? AND state = 'running' AND claimed_by = ? AND attempts = ?", binds)
          written = c.changes == 1 ? 1 : 0
        end
        written
      end

      # Gives the row of the claim (`label`, `attempts`) another queue and
      # priority, for a retry that names them.
      def self.move(id, label, attempts, queue, priority)
        DB.with do |c|
          c.execute("UPDATE cybertrain_jobs SET queue = ?, priority = ? " \
                    "WHERE id = ? AND state = 'running' AND claimed_by = ? AND attempts = ?",
                    Cast.binds(queue, priority, id, label, attempts))
        end
        nil
      end

      # Makes the next `count` outcome writes raise, for tests of a database
      # that stays locked ({Job.fail_outcome_writes}).
      def self.fail_outcome_writes(count)
        @failing_outcome_writes = count
        nil
      end
    end
  end
end

Cybertrain::DB.framework_table { Cybertrain::Job::Store.install! }
