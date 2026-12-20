module Cybertrain
  module Stream
    # The one thread per process that turns rows of `cybertrain_messages`
    # into deliveries: every {Config#stream_poll_ms} ms it reads
    # `SELECT MAX(id)` (one B-tree descent on the primary key) and, when that
    # passed the last id it delivered, the new rows, which it hands to
    # the process's subscribers. Every minute it also deletes the rows
    # older than {Config#stream_retention} seconds; the one place that
    # prunes. Started
    # by Application#serve before it binds the port (so no subscription can
    # come before the start position) and stopped with the server; the
    # endpoint answers 503 while it is not running. It
    # starts at the current MAX(id): a message is delivered live only to
    # the subscribers present when it is polled; a reconnecting client asks
    # for what it missed (Stream.replay).
    # @api public
    module Poller
      PRUNE_INTERVAL = 60

      LOCK = Mutex.new
      @running = false
      @generation = 0
      @last_id = 0
      @last_prune = 0
      # Config#stream_retention, copied by start! (late ids are kept no
      # longer than the rows).
      @retention = 60

      # Starts the thread unless it runs; true when it started it.
      # @param config [Config]
      # @return [Boolean]
      # @api public
      def self.start!(config = Cybertrain.config)
        return false if @running

        # Read before anything is marked running: a database that fails
        # here leaves the poller stopped, not "running" with no thread.
        # (Stream.max_id creates the table on a fresh database.)
        head = Stream.max_id
        started = false
        generation = 0
        LOCK.synchronize do
          unless @running
            @running = true
            @generation += 1
            generation = @generation
            started = true
          end
        end
        return false unless started

        @last_id = head
        @last_prune = Clock.monotonic.to_i
        @retention = config.stream_retention
        Gaps.clear!
        Poller.spawn_loop(config.stream_poll_ms, config.stream_retention, generation)
        true
      end

      # Asks the thread to end; it does after its current tick.
      # @return [nil]
      # @api public
      def self.stop!
        LOCK.synchronize { @running = false }
        nil
      end

      # @return [Boolean]
      # @api public
      def self.running?
        @running
      end

      # The last message id handed to the hub.
      # @return [Integer]
      def self.last_id
        @last_id
      end

      # What start! does to the position, for a test that ticks by hand:
      # the next run_once delivers only rows written after this call.
      # @return [nil]
      def self.reset!
        @last_id = Stream.max_id
        Gaps.clear!
        nil
      end

      # Moves last_id up to `id` (never down); Hub#deliver_polled calls it
      # under the hub's lock.
      def self.advance_to(id)
        @last_id = id if id > @last_id
        nil
      end

      # Sets where the next tick starts (tests).
      def self.last_id=(id)
        @last_id = id
      end

      # One tick: delivers the rows above last_id to `hub`, in id order.
      # The thread calls it; tests call it instead of waiting. last_id is
      # "the highest row already delivered": it moves to a row's id inside
      # Hub#deliver_polled, under the hub's lock and after the row went to
      # the subscribers, so a subscription taken while a row is in flight
      # gets a boundary below it and receives it.
      # @param hub [Hub]
      # @return [Integer] how many rows it delivered
      # @api public
      def self.run_once(hub)
        return Poller.run_once_bounded(hub) unless DB::Dialect.stream_ids_in_commit_order?

        last = @last_id
        return 0 if Stream.max_id <= last

        rows = Stream.messages_after(last, 1000)
        i = 0
        while i < rows.size
          msg = rows[i]
          hub.deliver_polled(msg.message_id, msg.message_stream, msg.message_payload)
          i += 1
        end
        rows.size
      end

      # run_once where a lower id can become visible after a higher one
      # (MySQL): the rows above last_id, delivered only up to
      # Stream.delivery_bound, so the cursor never passes a broadcast of
      # this process that may still commit, and up to Gaps.bound, so it
      # never passes another process's either (D173). Pending ids are
      # resolved first (Stream.resolve_pending), and late ones delivered
      # (Gaps.deliver_late). A read held back by an INSERT that has not
      # answered yet is tried again after 2 ms, at most three times in one
      # tick; the next tick goes on from there.
      def self.run_once_bounded(hub)
        attempt = 0
        delivered = Gaps.deliver_late(hub, @retention)
        while attempt < 3
          last = @last_id
          Stream.ensure_installed
          Stream.resolve_pending(last)
          return delivered if Stream.max_id <= last

          rows = Stream.messages_after(last, 1000)
          bound = Stream.delivery_bound(last)
          gap = Gaps.bound(last, rows)
          bound = gap if gap > 0 && (bound < 0 || gap < bound)
          i = 0
          while i < rows.size
            msg = rows[i]
            break if bound >= 0 && msg.message_id >= bound

            hub.deliver_polled(msg.message_id, msg.message_stream, msg.message_payload)
            delivered += 1
            i += 1
          end
          return delivered unless bound == 0

          attempt += 1
          sleep 0.002 if attempt < 3
        end
        delivered
      end

      # Through a method, so the closure captures the parameters
      # (spikes/NOTES.md rule 21).
      def self.spawn_loop(poll_ms, retention, generation)
        Thread.new { Poller.run_loop(poll_ms, retention, generation) }
      end

      def self.run_loop(poll_ms, retention, generation)
        pause = poll_ms / 1000.0
        while @running && @generation == generation
          Poller.tick(retention)
          sleep pause
        end
        nil
      end

      # run_once and the minute's prune, with the rescue in a plain method
      # (rules 32/45). A database that is gone (a DB::Error, which is a
      # StandardError) is logged and polled again.
      def self.tick(retention)
        Poller.run_once(Stream.hub)
        # The interval between prunes on the monotonic clock; the cut-off
        # from the current time, which follows a travel.
        mono = Clock.monotonic.to_i
        if mono - @last_prune >= PRUNE_INTERVAL
          @last_prune = mono
          Stream.prune(SharedClock.shared_seconds - retention)
        end
        nil
      rescue StandardError => e
        Cybertrain.logger.error("stream poller: #{e.class.name}: #{e.message}")
        nil
      end
    end
  end
end
