module Cybertrain
  module Stream
    # The ids missing from the poller's read where a lower id can become
    # visible after a higher one (MySQL), whoever inserted them
    # (docs/design.md D173). Stream.delivery_bound holds the cursor below
    # this process's own broadcasts still in flight; Gaps does the same for
    # every other process's. Between the poller's cursor and the highest id
    # it read, an id with no row is either a broadcast whose transaction has
    # not committed (its row is locked: DB::Dialect.stream_message_state
    # answers -1), one that rolled back, or one whose INSERT has taken its
    # id and not yet written the row (both answer 0). The poller delivers
    # in id order up to the first gap that is not settled:
    #
    # - committed (1): it is in the next read, so the poller stops there and
    #   reads again;
    # - gone (0) since {grace} seconds: settled, skipped (a rolled-back
    #   broadcast, or an AUTO_INCREMENT hole);
    # - in flight (-1) since {wait} seconds: given up on, so one long
    #   transaction does not hold every stream; it is kept as late, and
    #   delivered out of order (with a warning) if it commits later.
    #
    # Ids of this process's own broadcasts in flight are left to
    # Stream.delivery_bound, which waits for them as before. Called by the
    # poller thread only; the state is module ivars it alone writes.
    # @api private
    module Gaps
      # Seconds an id must stay gone before it is skipped.
      GRACE = 1.0
      # Seconds an id may stay in flight before the poller goes past it.
      WAIT = 10.0
      # Probes one tick makes at most; the rest wait for the next tick.
      MAX_PROBES = 64
      # Late ids kept at most (the oldest are forgotten past it).
      MAX_LATE = 1000

      @grace = GRACE
      @wait = WAIT
      # The gaps seen and not settled: id and Clock.monotonic first seen.
      @gap_ids = Array.new(0) { 0 }
      @gap_seen = Array.new(0) { 0.0 }
      # Ids given up on while in flight, and when.
      @late_ids = Array.new(0) { 0 }
      @late_seen = Array.new(0) { 0.0 }
      # This process's own broadcasts seen rolled back (Stream.resolve_pending):
      # settled at once, without the grace.
      @gone_ids = Array.new(0) { 0 }

      # @return [Float]
      def self.grace
        @grace
      end

      # @return [Float]
      def self.wait
        @wait
      end

      # Sets {grace} and {wait} (tests).
      # @return [nil]
      def self.set_limits(grace, wait)
        @grace = grace
        @wait = wait
        nil
      end

      # Forgets every gap and late id (Poller.reset!, a new start).
      # @return [nil]
      def self.clear!
        @gap_ids = Array.new(0) { 0 }
        @gap_seen = Array.new(0) { 0.0 }
        @late_ids = Array.new(0) { 0 }
        @late_seen = Array.new(0) { 0.0 }
        @gone_ids = Array.new(0) { 0 }
        @grace = GRACE
        @wait = WAIT
        nil
      end

      # The ids given up on and not yet delivered or settled.
      # @return [Array<Integer>]
      def self.late_ids
        @late_ids
      end

      # The lowest id above `last` and below the highest of `rows` that has
      # no row and is not settled, -1 when every gap below the highest row
      # is settled. `rows` is the poller's read, in id order. Settled gaps
      # are forgotten.
      # @param last [Integer] the poller's cursor
      # @param rows [Array<Message>]
      # @return [Integer]
      def self.bound(last, rows)
        now = Clock.monotonic
        Gaps.forget_through(last)
        # Every gap of the read is timed from when it was first seen, so the
        # graces of several rolled-back ids run at once, not one after the
        # other.
        Gaps.note_gaps(last, rows, now)
        probes = 0
        expected = last + 1
        i = 0
        while i < rows.size
          id = rows[i].message_id
          while expected < id
            unless Stream.pending_id?(expected)
              # (This process's own pending ids are Stream.delivery_bound's.)
              return expected if probes >= MAX_PROBES

              probes += 1
              return expected unless Gaps.settled?(expected, now)
            end
            expected += 1
          end
          expected = id + 1
          i += 1
        end
        -1
      end

      # Records `now` as the first sight of each gap of `rows` above `last`
      # not seen before.
      def self.note_gaps(last, rows, now)
        expected = last + 1
        i = 0
        while i < rows.size
          id = rows[i].message_id
          while expected < id
            Gaps.first_seen(expected, now)
            expected += 1
          end
          expected = id + 1
          i += 1
        end
        nil
      end

      # Whether the gap `id` is settled now (and so may be passed), after
      # one probe. One given up on in flight is moved to the late ids.
      def self.settled?(id, now)
        return true if Stream.int_in?(@gone_ids, id)

        seen = Gaps.first_seen(id, now)
        state = DB.with { |c| DB::Dialect.stream_message_state(c, id) }
        return false if state > 0
        return now - seen >= @grace if state == 0
        return false if now - seen < @wait

        Gaps.add_late(id, now)
        Cybertrain.logger.warn("stream poller: message #{id} is still uncommitted after #{@wait}s; " \
                               "delivering the messages after it (it will arrive late, out of order, if it commits)")
        true
      end

      # Records that `id`, a broadcast of this process, rolled back.
      # @param id [Integer]
      # @return [nil]
      def self.note_gone(id)
        @gone_ids.delete_at(0) if @gone_ids.size >= MAX_LATE
        @gone_ids << id
        nil
      end

      # When `id` was first seen missing, recording `now` the first time.
      def self.first_seen(id, now)
        i = 0
        while i < @gap_ids.size
          return @gap_seen[i] if @gap_ids[i] == id

          i += 1
        end
        @gap_ids << id
        @gap_seen << now
        now
      end

      # Forgets the gaps at or below `id` (the poller is about to pass them).
      def self.forget_through(id)
        ids = Array.new(0) { 0 }
        seen = Array.new(0) { 0.0 }
        i = 0
        while i < @gap_ids.size
          if @gap_ids[i] > id
            ids << @gap_ids[i]
            seen << @gap_seen[i]
          end
          i += 1
        end
        @gap_ids = ids
        @gap_seen = seen
        gone = Array.new(0) { 0 }
        @gone_ids.each { |g| gone << g if g > id }
        @gone_ids = gone
        nil
      end

      def self.add_late(id, now)
        if @late_ids.size >= MAX_LATE
          @late_ids.delete_at(0)
          @late_seen.delete_at(0)
        end
        @late_ids << id
        @late_seen << now
        nil
      end

      # Delivers to `hub` each late id that has committed since, out of id
      # order, and forgets those gone (or late for longer than
      # `retention` seconds, when the prune would have taken them). Returns
      # how many it delivered.
      # @param hub [Hub]
      # @param retention [Integer] seconds
      # @return [Integer]
      def self.deliver_late(hub, retention)
        return 0 if @late_ids.empty?

        now = Clock.monotonic
        ids = Array.new(0) { 0 }
        seen = Array.new(0) { 0.0 }
        delivered = 0
        i = 0
        while i < @late_ids.size
          id = @late_ids[i]
          state = DB.with { |c| DB::Dialect.stream_message_state(c, id) }
          if state > 0
            msg = Stream.message_by_id(id)
            if msg.message_id > 0
              hub.deliver_polled(msg.message_id, msg.message_stream, msg.message_payload)
              delivered += 1
              Cybertrain.logger.warn("stream poller: delivered message #{id} late, out of order")
            end
          elsif state < 0 && now - @late_seen[i] < retention
            ids << id
            seen << @late_seen[i]
          end
          i += 1
        end
        @late_ids = ids
        @late_seen = seen
        delivered
      end
    end
  end
end
