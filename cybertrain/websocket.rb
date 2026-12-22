# Cybertrain::WebSocket -- long-lived subscriptions to outbound WebSocket
# feeds (market ticks, telemetry, event streams) while the server runs.
#
#   # config/app.rb, or a file bin/<app>.rb requires before Main.run:
#   require "cybertrain/websocket"
#   require "cybertrain/net/tls"   # for wss:// only
#
#   Cybertrain::WebSocket.subscribe("trades", ENV["FEED_URL"], stale_after: 30)
#     .on_open    { |conn| conn.send_text(JSON.generate({ "op" => "subscribe" })) }
#     .on_message { |conn, text| Cybertrain::DB.with { |c| c.execute("INSERT INTO trades(raw) VALUES (?)", [text]) } }
#
# Requiring this file registers a Background service, so Application#serve
# starts the feeds ({WebSocket.start!}) after the scheduler and stops them
# ({WebSocket.stop!}) at shutdown; `./<app> migrate`, `db ...`,
# a task and Test::Client never do. Each subscription gets one
# thread, started through a method (spikes/NOTES.md rule 21), that:
#
# 1. connects ({Client.connect}) and calls `on_open` (an exception there is
#    logged and the connection closed: a feed that is not subscribed is of
#    no use);
# 2. calls `receive(1)` in a loop, so it looks at {WebSocket.stop!} and the
#    clock every second, and hands each message to `on_message` (an
#    exception there is logged; the connection stays). A message another
#    thread sends ({WebSocket.send_text}) wakes it and is written then;
#    stop! and unsubscribe wake it too;
# 3. sends a ping once nothing has arrived for `ping_interval` seconds (and
#    then once per `ping_interval`);
# 4. after `stale_after` seconds without any frame, closes the connection
#    and reconnects;
# 5. after any error logs it and waits {WebSocket.retry_delay} seconds (1,
#    2, 4, ... up to 60, +-20 %; back to 1 after a connection that lasted
#    60 s), looking at stop! every second, then goes back to 1;
# 6. between those one-second waits, connected or not, calls `on_tick`
#    every N seconds when the subscription has one
#    ({Subscription#on_tick}; `conn` is nil while disconnected).
#
# A feed's thread that ends anyway (an exception that is not a
# StandardError, or the runtime killing it) is started again by the
# supervisor (cybertrain/background/supervisor.rb), which also writes each
# feed's status into `cybertrain_feeds` (WebSocket::FeedTable, which
# cybertrain/feeds requires, and so this file) every
# Config#feed_status_interval seconds; a `feeds` process whose feed keeps
# dying exits with status 1.
#
# Every wait is bounded and is a wait_readable or a sleep, except one: each
# connect attempt resolves the host name with getaddrinfo (Net.resolve),
# and the feed's thread waits until the resolver answers or times out; the
# other threads run on. An IP address in the URL skips the lookup.
#
# A SQLite read in `on_message` holds the worker while its rows after the
# first are read (as a Scheduler task's does), and messages are handled one
# at a time: keep the work per message small, or collect messages in memory
# and write them from a Scheduler task. A feed is added while the feeds
# run with {WebSocket.subscribe} and {WebSocket.start_feed}, and removed with
# {WebSocket.unsubscribe}, each in this process only (docs/design.md D198).
#
# The Connection a callback receives is valid only during the call. A job, a
# request or any other thread sends with {WebSocket.send_text} and
# {WebSocket.send_binary}, which hand the message to the feed's thread
# (cybertrain/websocket/outbox.rb) and wait for it to be written.
require "json"
require "cybertrain/logger"
require "cybertrain/config"
require "cybertrain/clock"
require "cybertrain/shared_clock"
require "cybertrain/lease"
require "cybertrain/error_reporter"
require "cybertrain/background"
# The feeds subsystem: the server role starts the services, `./<app> feeds`
# runs them, `/up` checks them (FeedsFeature).
require "cybertrain/feeds"
require "cybertrain/http_client"
require "cybertrain/websocket/frame"
require "cybertrain/websocket/client"
require "cybertrain/websocket/outbox"
require "cybertrain/websocket/status_writer"

module Cybertrain
  module WebSocket
    # What a callback uses to talk back on the connection it was called
    # for. Valid only during the call.
    # @api public
    class Connection
      def initialize(client)
        @client = client
        @last_opcode = :text
      end

      # Sends a text message.
      # @param text [String] valid UTF-8
      # @return [nil]
      # @raise [ArgumentError] the bytes are not UTF-8 (nothing is sent)
      # @raise [Error] when the connection is gone (the feed reconnects)
      # @api public
      def send_text(text)
        @client.send_text(text)
      end

      # Sends a binary message.
      # @param data [String]
      # @return [nil]
      # @api public
      def send_binary(data)
        @client.send_binary(data)
      end

      # Closes the connection (close 1000); the feed reconnects after the
      # retry delay.
      # @return [nil]
      # @api public
      def close
        @client.close
      end

      # The kind of the message on_message was last given.
      # @return [Symbol] :text or :binary
      # @api public
      def last_opcode
        @last_opcode
      end

      def conn_opcode!(opcode)
        @last_opcode = opcode
        nil
      end
    end

    # A snapshot of a subscription's state, from {WebSocket.feed_status}.
    # @api public
    class Status
      def initialize(connected, last_message_at, reconnects, restarts, thread_alive)
        @connected = connected
        @last_message_at = last_message_at
        @reconnects = reconnects
        @restarts = restarts
        @thread_alive = thread_alive
      end

      # @return [Boolean] whether the feed is connected now
      # @api public
      def connected?
        @connected
      end

      # @return [Integer] epoch seconds of the last message, 0 for none yet
      # @api public
      def last_message_at
        @last_message_at
      end

      # @return [Integer] how many times the feed connected again after its
      #   first connection
      # @api public
      def reconnects
        @reconnects
      end

      # @return [Integer] how many times the supervisor started the feed's
      #   thread again after it ended
      # @api public
      def restarts
        @restarts
      end

      # @return [Boolean] whether the feed's thread is running (false
      #   before {WebSocket.start!}, after {WebSocket.stop!}, and between
      #   the thread's death and its restart)
      # @api public
      def thread_alive?
        @thread_alive
      end
    end

    # One registered feed, from {WebSocket.subscribe}. Distinctive accessor
    # names and no #call (NOTES rules 10/34/40).
    # @api public
    class Subscription
      attr_reader :sub_url, :sub_headers, :sub_timeout, :sub_max_message,
                  :sub_ping_interval, :sub_stale_after, :sub_allow_private,
                  :sub_open_block, :sub_message_block, :sub_thread, :sub_tick_block, :sub_tick_seconds

      def initialize(name, url, target, headers, timeout, max_message, ping_interval, stale_after, allow_private,
                     lease_mark = "")
        @sub_name = name
        @sub_url = url
        @sub_target = target
        @sub_headers = headers
        @sub_timeout = timeout
        @sub_max_message = max_message
        @sub_ping_interval = ping_interval
        @sub_stale_after = stale_after
        @sub_allow_private = allow_private
        @sub_open_block = nil
        @sub_message_block = nil
        @sub_thread = nil
        # The connection the feed thread has open, nil between connections:
        # only the feed thread touches it (closed on its way out if the
        # thread dies, so a restart never leaves the old socket open).
        @sub_client = nil
        @sub_tick_block = nil
        @sub_tick_seconds = 0
        # When on_tick is next due (Net::Timer.now): only the feed thread
        # touches it.
        @sub_tick_next = 0.0
        # Guarded by WebSocket::LOCK: the feed thread writes them, a request
        # thread reads them through WebSocket.feed_status.
        @connected = false
        @last_message_at = 0
        @reconnects = 0
        @sessions = 0
        # Epoch seconds of the last message or pong, 0 for none; when
        # start! or start_feed started the feed, 0 when it did not; how many times the
        # supervisor started its thread again.
        @last_activity_at = 0
        @started_at = 0
        @restarts = 0
        # When the current connection opened (Net::Timer.now), -1.0 when
        # none is open: only the feed thread touches it.
        @connected_since = -1.0
        # The feed's lease (D174): whether this process holds it, and when
        # it is next renewed (Net::Timer.now); only the feed thread touches
        # them. Standby (another process holds the lease) is guarded by
        # LOCK: publish_status reads it.
        @lease_held = false
        @lease_next = 0.0
        @standby = false
        # The Outbox of the connection that is open, or was last (then
        # ended), nil before the first; guarded by LOCK.
        @outbox = nil
        # What tells this subscription's lease holder from that of an
        # earlier one of the same name: "" until this process removed a
        # subscription, then "#1", "#2", ... (D198).
        @lease_mark = lease_mark
        # Set once by WebSocket.unsubscribe: this feed's own stop signal,
        # beside the generation. Guarded by LOCK. The object is not used
        # again: a new subscription of the name is a new object.
        @removed = false
      end

      def sub_lease_mark
        @lease_mark
      end

      # Whether {WebSocket.unsubscribe} removed the subscription.
      def sub_removed?
        removed = false
        LOCK.synchronize { removed = @removed }
        removed
      end

      def sub_removed!
        LOCK.synchronize { @removed = true }
        nil
      end

      # The Outbox senders outside the callbacks use, nil before the first
      # connection.
      def sub_outbox
        outbox = nil
        LOCK.synchronize { outbox = @outbox }
        outbox
      end

      def sub_outbox!(outbox)
        LOCK.synchronize { @outbox = outbox }
        nil
      end

      def sub_lease_held
        @lease_held
      end

      def sub_lease_held!(held)
        @lease_held = held
        nil
      end

      def sub_lease_next
        @lease_next
      end

      def sub_lease_next!(at)
        @lease_next = at
        nil
      end

      # Whether the feed waits while another process holds its lease: its
      # status row is that process's to write.
      def sub_standby?
        standby = false
        LOCK.synchronize { standby = @standby }
        standby
      end

      def sub_standby!(standby)
        LOCK.synchronize { @standby = standby }
        nil
      end

      # @return [String] the name given to {WebSocket.subscribe}
      # @api public
      def sub_name
        @sub_name
      end

      # Sets the block called after each (re)connect, before any message:
      # send the subscription request here. It receives a {Connection}.
      # @return [Subscription] self
      # @api public
      def on_open(&block)
        @sub_open_block = block
        self
      end

      # Sets the block called with each message: `|conn, data|`, a
      # {Connection} and the bytes (those of a text message are valid
      # UTF-8: a server that sends others is disconnected with close 1007,
      # and the feed reconnects). Required before
      # {WebSocket.start!} and {WebSocket.start_feed}.
      # @return [Subscription] self
      # @api public
      def on_message(&block)
        @sub_message_block = block
        self
      end

      # Sets the block called every `seconds` on the feed's own thread,
      # between its one-second waits, whether or not the feed is connected:
      # `|conn|`, a {Connection} while connected and nil while not (test
      # it). The first call is `seconds` after the feed starts. An
      # exception is logged and the feed goes on, as for on_message. Work
      # that belongs to the feed's thread (flushing what on_message
      # collected, closing a time bucket) goes here, with no lock and no
      # scheduler task.
      # @param seconds [Integer] at least 1 (the granularity is the
      #   one-second receive timeout)
      # @return [Subscription] self
      # @raise [ArgumentError] seconds is not an Integer of at least 1, or
      #   the subscription already has an on_tick
      # @api public
      def on_tick(seconds, &block)
        unless seconds.is_a?(Integer) && seconds >= 1
          message = "WebSocket subscription #{@sub_name.inspect}: on_tick needs whole seconds, at least 1 (got #{seconds.inspect})"
          raise ArgumentError, message
        end
        unless @sub_tick_block.nil?
          message = "WebSocket subscription #{@sub_name.inspect} already has on_tick"
          raise ArgumentError, message
        end
        @sub_tick_block = block
        @sub_tick_seconds = seconds
        self
      end

      # Whether on_tick is due at `now` (Net::Timer.now); false without one.
      # @param now [Float]
      # @return [Boolean]
      def sub_tick_due?(now)
        !@sub_tick_block.nil? && now >= @sub_tick_next
      end

      # The feed's thread started at `now`: the first tick is due
      # sub_tick_seconds later.
      def sub_tick_start!(now)
        @sub_tick_next = now + @sub_tick_seconds
        nil
      end

      # on_tick ran at `now`: the next one is due sub_tick_seconds later.
      def sub_ticked!(now)
        @sub_tick_next = now + @sub_tick_seconds
        nil
      end

      def sub_thread!(thread)
        @sub_thread = thread
        nil
      end

      def sub_client!(client)
        @sub_client = client
        nil
      end

      # Closes the connection the feed thread had open, if any (close
      # never raises, and a second close does nothing), and forgets it.
      def sub_drop_client
        client = @sub_client
        @sub_client = nil
        client.ws_close_within(STOP_CLOSE_SECONDS) unless client.nil?
        nil
      end

      # "ws://host:port" for the start line (no path, no query).
      def sub_origin
        scheme = @sub_target.target_tls ? "wss://" : "ws://"
        "#{scheme}#{@sub_target.target_label}"
      end

      # The status fields, each read under the lock. Status itself is built
      # by WebSocket.feed_status: a method that returns a Status from inside
      # a synchronize block does not compile in a program with the whole
      # framework (Spinel lays Status out as a value type there).
      def sub_connected?
        connected = false
        LOCK.synchronize { connected = @connected }
        connected
      end

      def sub_last_message_at
        last = 0
        LOCK.synchronize { last = @last_message_at }
        last
      end

      def sub_reconnects
        count = 0
        LOCK.synchronize { count = @reconnects }
        count
      end

      # Epoch seconds of the last message or pong, 0 for none yet.
      def sub_last_activity_at
        last = 0
        LOCK.synchronize { last = @last_activity_at }
        last
      end

      # Epoch seconds of when start! or start_feed started this feed, 0 when the feeds
      # that run (or ran last) do not include it.
      def sub_started_at
        at = 0
        LOCK.synchronize { at = @started_at }
        at
      end

      def sub_started!(epoch)
        LOCK.synchronize { @started_at = epoch }
        nil
      end

      def sub_restarts
        count = 0
        LOCK.synchronize { count = @restarts }
        count
      end

      # The supervisor started the thread again; answers the new count.
      def sub_restarted!
        count = 0
        LOCK.synchronize do
          @restarts = @restarts + 1
          count = @restarts
        end
        count
      end

      # A connection opened: a reconnect unless it is the first.
      def sub_connected!(now)
        LOCK.synchronize do
          @reconnects = @reconnects + 1 if @sessions > 0
          @sessions = @sessions + 1
          @connected = true
        end
        @connected_since = now
        nil
      end

      def sub_disconnected!
        LOCK.synchronize { @connected = false }
        nil
      end

      def sub_message!(epoch)
        LOCK.synchronize do
          @last_message_at = epoch
          @last_activity_at = epoch
        end
        nil
      end

      # A pong arrived: the feed is alive though it sent no message.
      def sub_activity!(epoch)
        LOCK.synchronize { @last_activity_at = epoch }
        nil
      end

      # How long the connection that just ended lasted (0.0 when none
      # opened), and forgets it.
      def sub_lasted(now)
        since = @connected_since
        @connected_since = -1.0
        return 0.0 if since < 0.0

        now - since
      end
    end

    # The registry: a constant, which Spinel roots for the collector
    # (NOTES rule 64), seeded and emptied (rule 9).
    SUBSCRIPTIONS = Array.new(0) do
      Subscription.new("", "", HttpClient::Target.new(false, "", 0, "", ""), Client::NO_HEADERS, 5, 1, 15, 45, false)
    end

    # Guards each Subscription's status fields.
    LOCK = Mutex.new

    # Guards SUBSCRIPTIONS, @running with @generation, and the decision to
    # start a feed's thread (so a feed never gets two). Held for a lookup,
    # a change or a Thread.new, never during a join, a database call or a
    # callback: everything that walks the feeds walks a copy
    # ({subscriptions_now}). LOCK and an Outbox's lock may be taken inside
    # it, not the reverse (nothing is locked inside an Outbox's lock).
    REGISTRY_LOCK = Mutex.new

    # A connection that lasted this long resets the retry delay to 1 s.
    STEADY_SECONDS = 60.0

    # How long stop! waits for all the feed threads together.
    STOP_JOIN_SECONDS = 2.0

    # How long a feed that is being stopped waits for the server's close.
    STOP_CLOSE_SECONDS = 1.0

    @running = false
    # Counts start!s: a feed loop left from before a stop! and a new start!
    # sees a newer number and ends instead of running beside the new one.
    @generation = 0
    @random_source = -> { rand }
    # "<hostname>:<pid>", the `process` of the status rows; "" until the
    # first publish_status.
    @process_label = ""
    # The feeds' lease ttl (feed_lease_ttl=).
    @feed_lease_ttl = 30
    # How many subscriptions this process has removed (Subscription's
    # lease mark).
    @removals = 0

    # Registers a feed to keep connected while the server runs. Give it
    # {Subscription#on_message} (and usually {Subscription#on_open}). One
    # registered before the server starts is started with it; one
    # registered later, once its callbacks are set, by
    # {WebSocket.start_feed}.
    # @example
    #   Cybertrain::WebSocket.subscribe("trades", "wss://feed.example.com/v1")
    #     .on_open { |conn| conn.send_text("{\"op\":\"subscribe\"}") }
    #     .on_message { |conn, text| Trade.record(text) }
    # @param name [String] for the log and {WebSocket.feed_status}; unique
    # @param url [String] ws:// or wss://
    # @param headers [Hash{String => String}] extra handshake headers
    # @param timeout [Numeric] seconds per wait while connecting and per write
    # @param max_message [Integer] the largest message accepted, in bytes
    # @param ping_interval [Integer] seconds of quiet before a ping, at least 1
    # @param stale_after [Integer] seconds of quiet before reconnecting,
    #   more than ping_interval
    # @param allow_private [Boolean] allow non-public destinations
    # @return [Subscription]
    # @raise [ArgumentError] an empty, reserved ("status") or taken name, a URL that is not ws://
    #   or wss://, a header the client refuses, a bad interval
    # @api public
    def self.subscribe(name, url, headers: Client::NO_HEADERS, timeout: 5, max_message: 1_048_576,
                       ping_interval: 15, stale_after: 45,
                       allow_private: Cybertrain.config.http_allow_private)
      label = name.to_s
      raise ArgumentError, "WebSocket.subscribe: the name is empty" if label.empty?
      # `./<app> feeds status` is the status command, so no feed can be
      # started by that name.
      raise ArgumentError, "WebSocket.subscribe: the name \"status\" is reserved (./<app> feeds status)" if label == "status"
      raise ArgumentError, "WebSocket.subscribe #{label.inspect}: already registered" if subscription_index(label) >= 0

      target = HttpClient.parse_url_for(url, "ws://", "wss://")
      ping = ping_interval.to_i
      stale = stale_after.to_i
      raise ArgumentError, "WebSocket.subscribe #{label.inspect}: ping_interval must be at least 1" if ping < 1
      if stale <= ping
        raise ArgumentError, "WebSocket.subscribe #{label.inspect}: stale_after must be more than ping_interval"
      end
      raise ArgumentError, "WebSocket.subscribe #{label.inspect}: timeout must be positive" unless timeout.to_f > 0.0
      if max_message.to_i < 1
        raise ArgumentError, "WebSocket.subscribe #{label.inspect}: max_message must be at least 1"
      end

      # The headers are checked now, not at every connect.
      Client.handshake_head(target, "", headers)
      added = false
      sub = Subscription.new(label, url.to_s, target, headers, timeout.to_f, max_message.to_i, ping, stale,
                             allow_private == true, subscription_mark)
      REGISTRY_LOCK.synchronize do
        if index_unlocked(label) < 0
          SUBSCRIPTIONS << sub
          added = true
        end
      end
      # Another thread took the name since the check above.
      raise ArgumentError, "WebSocket.subscribe #{label.inspect}: already registered" unless added

      sub
    end

    # Starts the registered feed named `name` now, in a process whose
    # feeds run: what follows a {WebSocket.subscribe} made after
    # {WebSocket.start!}, once the callbacks are set. The supervisor then
    # restarts it and publishes its status as it does the others'. In a
    # `./<app> feeds NAME...` process it also starts a feed that was not
    # named. Other processes are not told: each one starts its own.
    # @example
    #   Cybertrain::WebSocket.subscribe("quotes", url).on_message { |conn, text| Quote.record(text) }
    #   Cybertrain::WebSocket.start_feed("quotes")
    # @param name [String]
    # @return [Boolean] true when it started the feed's thread; false when
    #   the feed was started already, or the feeds do not run here
    #   (`CYBERTRAIN_WORKER=0`, a task, before {WebSocket.start!}, which
    #   then starts it, or after {WebSocket.stop!})
    # @raise [ArgumentError] when no feed has that name, or it has no
    #   on_message
    # @api public
    def self.start_feed(name)
      label = name.to_s
      found = subscriptions_named(label)
      raise ArgumentError, "WebSocket.start_feed: no subscription named #{label.inspect}" if found.empty?

      sub = found[0]
      if sub.sub_message_block.nil?
        raise ArgumentError, "WebSocket.start_feed: WebSocket subscription #{label.inspect} has no on_message"
      end
      return false unless @running

      started_at = SharedClock.shared_seconds
      started = false
      REGISTRY_LOCK.synchronize do
        if @running && sub.sub_started_at == 0 && !sub.sub_removed?
          launch_feed(sub, started_at)
          started = true
        end
      end
      started
    end

    # Logs the start and spawns the feed's thread; under REGISTRY_LOCK.
    def self.launch_feed(sub, started_at)
      Cybertrain.logger.info("WebSocket started: #{sub.sub_name} (#{sub.sub_origin})")
      sub.sub_started!(started_at)
      sub.sub_thread!(spawn_feed(sub, @generation))
      nil
    end

    # Removes the feed named `name` from this process: its thread is asked
    # to end (a connected feed sends close 1000) and waited for, at most
    # 2 s as in {WebSocket.stop!}; its lease is handed back, so a standby
    # in another process takes the feed over, its status row (if this
    # process wrote it) is deleted, and the name can be subscribed again.
    #
    # It may be called from a request, a job, or a feed's callback. In the
    # feed's own callback it returns at once, and the feed ends when that
    # callback returns. A callback still running after the 2 s finishes on
    # its own, and the lease is handed back then; a new subscription of the
    # same name waits for it (when a database is connected). Do not call it
    # inside a database transaction: the lease and the row are database
    # rows, and the feed's thread needs the database to end.
    #
    # Other processes keep their subscriptions of that name: to end a feed
    # everywhere, unsubscribe in each process that runs feeds.
    # @param name [String]
    # @return [Boolean] true when it removed the feed, false when no feed
    #   has that name (so two calls at once are safe)
    # @api public
    def self.unsubscribe(name)
      label = name.to_s
      found = remove_subscription(label)
      return false if found.empty?

      sub = found[0]
      Cybertrain.logger.info("WebSocket removed: #{label}")
      feed_outbox_stop(sub)
      Background.forget_feed(label)
      thread = sub.sub_thread
      unless thread.nil?
        # From one of its own callbacks: run_feed retires the feed once the
        # callback has returned.
        return true if Thread.current.equal?(thread)

        join_feed(thread, STOP_JOIN_SECONDS)
      end
      sub.sub_disconnected!
      # A thread that still runs hands the lease back itself.
      unless sub_alive?(sub)
        outbox = sub.sub_outbox
        outbox.outbox_end unless outbox.nil?
        feed_lease_release(sub)
      end
      feed_status_forget(sub)
      true
    end

    # Takes the subscription named `name` out of the registry and marks it
    # removed; it alone in an Array, or an empty one.
    def self.remove_subscription(name)
      out = no_subscriptions
      REGISTRY_LOCK.synchronize do
        i = index_unlocked(name)
        if i >= 0
          sub = SUBSCRIPTIONS[i]
          sub.sub_removed!
          SUBSCRIPTIONS.delete_at(i)
          @removals += 1
          out << sub
        end
      end
      out
    end

    # What a feed that was removed leaves behind, given back by its own
    # thread as it ends: the lease and the status row. Nothing for a feed
    # that was not removed.
    def self.feed_retire(sub)
      return nil unless sub.sub_removed?

      feed_lease_release(sub)
      feed_status_forget(sub)
      nil
    end

    # Deletes the removed feed's status row, if this process wrote it;
    # not when a new subscription of the name runs, whose row it now is.
    # The rescue in a plain method (NOTES rules 32/45).
    def self.feed_status_forget(sub)
      return nil if sub.sub_started_at == 0

      current = subscriptions_named(sub.sub_name)
      return nil if !current.empty? && current[0].sub_started_at > 0

      process = status_process
      i = 0
      while i < STATUS_WRITERS.size
        STATUS_WRITERS[i].status_forget(sub.sub_name, process)
        i += 1
      end
      nil
    rescue StandardError => e
      Cybertrain.logger.warn("WebSocket #{sub.sub_name.inspect} status row: #{e.class.name}: #{e.message}")
      nil
    end

    # The lease mark of a subscription made now.
    def self.subscription_mark
      removals = 0
      REGISTRY_LOCK.synchronize { removals = @removals }
      removals == 0 ? "" : "##{removals}"
    end

    # A typed empty list (NOTES rule 9).
    def self.no_subscriptions
      Array.new(0) { SUBSCRIPTIONS[0] }
    end

    # The registered subscriptions as they are now, in a new Array: what
    # to iterate while other threads subscribe and unsubscribe.
    def self.subscriptions_now
      out = no_subscriptions
      REGISTRY_LOCK.synchronize do
        i = 0
        while i < SUBSCRIPTIONS.size
          out << SUBSCRIPTIONS[i]
          i += 1
        end
      end
      out
    end

    # The subscription named `name` alone in an Array, or an empty one.
    def self.subscriptions_named(name)
      out = no_subscriptions
      REGISTRY_LOCK.synchronize do
        i = index_unlocked(name)
        out << SUBSCRIPTIONS[i] if i >= 0
      end
      out
    end

    # The index of the subscription named name, -1 when none (NOTES rules
    # 11/56). Another thread's subscribe or unsubscribe can move it: to use
    # the subscription, take {subscriptions_named}.
    def self.subscription_index(name)
      at = -1
      REGISTRY_LOCK.synchronize { at = index_unlocked(name) }
      at
    end

    # subscription_index, under REGISTRY_LOCK.
    def self.index_unlocked(name)
      i = 0
      while i < SUBSCRIPTIONS.size
        return i if SUBSCRIPTIONS[i].sub_name == name
        i += 1
      end
      -1
    end

    # Sends a text message on the connection of the feed named `name`, from
    # any thread: a job, a request, a scheduler task. Hands it to the feed's
    # own thread and waits until the frame is written to the connection;
    # that says nothing about whether the server has read or accepted it.
    # In one of the feed's own callbacks it writes at once, as
    # {Connection#send_text} does.
    #
    # Works only in the process that runs the feed and only while it is
    # connected. Otherwise it raises at once: nothing is kept for the next
    # connection, where a late message could do harm. A message that raised
    # with {Error#sent?} false was not sent and will not be. With `sent?`
    # true the write had begun: the server may have it, or may still get it.
    # @example
    #   Cybertrain::WebSocket.send_text("orders", JSON.generate(order), wait: 2)
    # @param name [String] the name given to {WebSocket.subscribe}
    # @param text [String] valid UTF-8
    # @param wait [Numeric] seconds to wait for the write, more than 0
    # @return [nil]
    # @raise [ArgumentError] no feed has that name, `wait` is not positive, or
    #   the text is not UTF-8 (nothing is sent, and the connection stays)
    # @raise [ClosedError] this process does not run the feed, it is not
    #   connected (the message says why), or the connection ended first
    # @raise [TimeoutError] not written within `wait` seconds, or the write
    #   timed out (the feed reconnects)
    # @raise [OutboxFullError] too many messages wait already
    # @raise [TLSError] the write failed (the feed reconnects)
    # @api public
    def self.send_text(name, text, wait: 5)
      feed_send(name.to_s, false, text.to_s, wait.to_f)
    end

    # Sends a binary message on the connection of the feed named `name`, as
    # {WebSocket.send_text} does a text one.
    # @param name [String] the name given to {WebSocket.subscribe}
    # @param data [String]
    # @param wait [Numeric] seconds to wait for the write, more than 0
    # @return [nil]
    # @raise (see WebSocket.send_text)
    # @api public
    def self.send_binary(name, data, wait: 5)
      feed_send(name.to_s, true, data.to_s, wait.to_f)
    end

    # The state of the feed named `name`. Not part of `/up`: an
    # application's own health check can use it.
    # @param name [String]
    # @return [Status]
    # @raise [ArgumentError] when no feed has that name
    # @api public
    def self.feed_status(name)
      found = subscriptions_named(name.to_s)
      raise ArgumentError, "WebSocket.feed_status: no subscription named #{name.to_s.inspect}" if found.empty?

      sub = found[0]
      Status.new(sub.sub_connected?, sub.sub_last_message_at, sub.sub_reconnects, sub.sub_restarts, sub_alive?(sub))
    end

    # Whether the thread of the feed named `name` is running.
    # @param name [String]
    # @return [Boolean]
    # @raise [ArgumentError] when no feed has that name
    # @api public
    def self.thread_alive?(name)
      found = subscriptions_named(name.to_s)
      raise ArgumentError, "WebSocket.thread_alive?: no subscription named #{name.to_s.inspect}" if found.empty?

      sub_alive?(found[0])
    end

    # {Status#restarts} for the supervisor: 0 when the feed was removed
    # since it looked.
    def self.feed_restarts(name)
      found = subscriptions_named(name)
      found.empty? ? 0 : found[0].sub_restarts
    end

    def self.sub_alive?(sub)
      thread = sub.sub_thread
      !thread.nil? && thread.alive?
    end

    # The names of the feeds {WebSocket.start!} or {WebSocket.start_feed}
    # started whose thread has ended while the feeds run, for the
    # supervisor to restart.
    # @return [Array<String>]
    # @api public
    def self.dead_feeds
      out = Array.new(0) { "" }
      return out unless @running

      subs = subscriptions_now
      i = 0
      while i < subs.size
        sub = subs[i]
        out << sub.sub_name if sub.sub_started_at > 0 && !sub_alive?(sub)
        i += 1
      end
      out
    end

    # Starts the feed named `name` again on a new thread, when the feeds
    # run, it was started ({WebSocket.start!}, {WebSocket.start_feed}) and
    # its thread has ended; counts it in {Status#restarts}. The supervisor
    # calls it.
    # @param name [String]
    # @return [Boolean] true when it started a thread
    # @api public
    def self.restart_feed(name)
      found = subscriptions_named(name.to_s)
      return false if found.empty?

      sub = found[0]
      restarted = false
      REGISTRY_LOCK.synchronize do
        if @running && sub.sub_started_at > 0 && !sub.sub_removed? && !sub_alive?(sub)
          sub.sub_disconnected!
          # Ended by its thread, unless the runtime killed that.
          outbox = sub.sub_outbox
          outbox.outbox_end unless outbox.nil?
          count = sub.sub_restarted!
          Cybertrain.logger.info("WebSocket restarted: #{sub.sub_name} (restart #{count})")
          sub.sub_thread!(spawn_feed(sub, @generation))
          restarted = true
        end
      end
      restarted
    end

    # Writes one status row per started feed, with
    # `updated_at` = `now`, through the registered {StatusWriter}s (in an
    # application, the `cybertrain_feeds` row of {FeedTable}, when a
    # database is connected); nothing when the feeds do not run. The
    # supervisor calls it every Config#feed_status_interval seconds.
    # @param now [Integer] epoch seconds
    # @return [Integer] how many rows were written
    # @raise [Cybertrain::DB::Error] when the database is not reachable
    # @api public
    def self.publish_status(now)
      return 0 unless @running

      process = status_process
      written = 0
      subs = subscriptions_now
      i = 0
      while i < subs.size
        sub = subs[i]
        started_at = sub.sub_started_at
        if started_at > 0 && !sub.sub_standby? && !sub.sub_removed?
          connected = sub_alive?(sub) && sub.sub_connected?
          last_activity_at = sub.sub_last_activity_at
          restarts = sub.sub_restarts
          j = 0
          while j < STATUS_WRITERS.size
            wrote = STATUS_WRITERS[j].status_write(sub.sub_name, process, connected, started_at, last_activity_at,
                                                   restarts, now)
            written += 1 if wrote
            j += 1
          end
          # Removed while its row was written: unsubscribe's delete may
          # have come before the write.
          feed_status_forget(sub) if sub.sub_removed?
        end
        i += 1
      end
      written
    end

    # "<hostname>:<pid>", the `process` this process writes in its status
    # rows.
    # @return [String]
    # @api public
    def self.status_process
      @process_label = "#{Socket.gethostname}:#{Process.pid}" if @process_label.empty?
      @process_label
    end

    # Deletes the status rows this process wrote, through the registered
    # {StatusWriter}s: a `feeds` process does it after a clean stop
    # (Roles::FeedsRunner#run_feeds_threads), so the health check stops counting
    # feeds nobody runs. A crashed process deletes nothing, and its rows go
    # stale. Does nothing while the feeds run.
    # @return [Integer] how many rows were deleted
    # @api public
    def self.withdraw_status
      return 0 if @running

      process = status_process
      removed = 0
      i = 0
      while i < STATUS_WRITERS.size
        removed += STATUS_WRITERS[i].status_withdraw(process)
        i += 1
      end
      removed
    end

    # Why {WebSocket.start!} would refuse to start: the first subscription
    # without on_message, named. Application#serve asks it (through
    # Background.boot_problem) before binding the port.
    # @return [String] "" when every subscription has on_message
    # @api public
    def self.subscriptions_problem
      subs = subscriptions_now
      i = 0
      while i < subs.size
        sub = subs[i]
        return "WebSocket subscription #{sub.sub_name.inspect} has no on_message" if sub.sub_message_block.nil?

        i += 1
      end
      ""
    end

    # The names of the registered subscriptions, in registration order.
    # @return [Array<String>]
    # @api public
    def self.feed_names
      out = Array.new(0) { "" }
      subs = subscriptions_now
      i = 0
      while i < subs.size
        out << subs[i].sub_name
        i += 1
      end
      out
    end

    # `unknown feed "NAME" (registered: a, b)` for the first of `names`
    # that is not a subscription's name, "" when all are (`./<app> feeds
    # NAME...` checks its arguments with it, through Background).
    # @param names [Array<String>]
    # @return [String]
    # @api public
    def self.unknown_feed(names)
      Background.unknown_name_in(names, feed_names)
    end

    # Starts one thread per subscription (only those named in `only`, when
    # it is not empty), unless {Config#worker} is off or the feeds already
    # run. With nothing subscribed it starts no thread, but the feeds count
    # as running ({WebSocket.running?}), so {WebSocket.start_feed} can add
    # the first one. Application#serve calls it
    # (through the Background service) with every subscription; `./<app>
    # feeds NAME...` with the named ones.
    # @param config [Config]
    # @param only [Array<String>] subscription names; empty for all
    # @return [Boolean] true when it started the threads
    # @raise [ArgumentError] when a subscription has no on_message, or a
    #   name in `only` is not subscribed
    # @api public
    def self.start!(config = Cybertrain.config, only: Background::NO_NAMES)
      return false if @running
      unless config.worker
        Cybertrain.logger.info("Background worker off (CYBERTRAIN_WORKER=0): WebSocket subscriptions run elsewhere")
        return false
      end

      problem = subscriptions_problem
      raise ArgumentError, "WebSocket.start!: #{problem}" unless problem.empty?
      unknown = unknown_feed(only)
      raise ArgumentError, "WebSocket.start!: #{unknown}" unless unknown.empty?

      # spikes/NOTES.md rule 22: before the first Thread.new.
      ENV["SPINEL_WORKERS"] = "1" unless ENV["SPINEL_WORKERS"]
      started_at = SharedClock.shared_seconds
      started = 0
      REGISTRY_LOCK.synchronize do
        unless @running
          @running = true
          @generation += 1
          i = 0
          while i < SUBSCRIPTIONS.size
            sub = SUBSCRIPTIONS[i]
            # One subscribed by another thread since the checks above may
            # not have its on_message yet: start_feed starts it.
            if (only.empty? || only.include?(sub.sub_name)) && !sub.sub_message_block.nil?
              launch_feed(sub, started_at)
              started += 1
            else
              sub.sub_started!(0)
            end
            i += 1
          end
        end
      end
      started > 0
    end

    # Asks every feed to end and waits for them, at most 2 s in all: a
    # connected feed sends close 1000 and waits at most 1 s for the
    # server's answer. Every feed reads as disconnected once it returns
    # (a thread still closing finishes on its own). Does nothing when the
    # feeds do not run.
    # @return [nil]
    # @api public
    def self.stop!
      was_running = false
      REGISTRY_LOCK.synchronize do
        was_running = @running
        @running = false
      end
      return nil unless was_running

      ends_at = Net::Timer.now + STOP_JOIN_SECONDS
      subs = subscriptions_now
      subs.each { |sub| feed_outbox_stop(sub) }
      i = 0
      while i < subs.size
        thread = subs[i].sub_thread
        left = ends_at - Net::Timer.now
        join_feed(thread, left) if !thread.nil? && left > 0.0
        i += 1
      end
      i = 0
      while i < subs.size
        subs[i].sub_disconnected!
        i += 1
      end
      nil
    end

    # Waits at most `wait` seconds for a feed thread. Thread#join raises
    # the exception a thread died of (one that is not a StandardError ends
    # a feed's thread: the supervisor restarts it); stop! must not, so the
    # rescue names Exception, in a method that takes no block (NOTES rules
    # 32/45).
    def self.join_feed(thread, wait)
      thread.join(wait)
      nil
    rescue Exception
      nil
    end

    # @return [Boolean] true between {WebSocket.start!} and {WebSocket.stop!}
    # @api public
    def self.running?
      @running
    end

    # Seconds to wait before connecting again after the `attempt`th failure
    # in a row: min(60, 2 ** (attempt - 1)), times 0.8 to 1.2.
    # @param attempt [Integer] 1 for the first failure
    # @param jitter [Float] 0.0..1.0 (0.5 is the plain doubling)
    # @return [Float]
    # @api public
    def self.retry_delay(attempt, jitter)
      n = attempt.to_i
      base = 1
      if n >= 7
        base = 60
      elsif n > 1
        base = 2**(n - 1)
      end
      j = jitter.to_f
      j = 0.0 if j < 0.0
      j = 1.0 if j > 1.0
      # Tenths, so (1, 1.0) is exactly 1.2 (0.8 + 0.4 is not).
      (base.to_f * (8.0 + 4.0 * j)) / 10.0
    end

    # The source of the retry delay's jitter: a Proc answering a Float in
    # 0.0..1.0. Tests set `-> { 0.5 }`.
    # @param source [Proc]
    # @return [Proc]
    # @api public
    def self.random_source=(source)
      @random_source = source
    end

    # ---- the feed threads ---------------------------------------------------

    # Whether the feed's loop goes on: its start! is the current one and
    # the feed was not removed.
    def self.feed_live?(sub, generation)
      @running && @generation == generation && !sub.sub_removed?
    end

    # Through a method, as Scheduler.spawn_loop does: the closure captures
    # the parameters (NOTES rule 21).
    def self.spawn_feed(sub, generation)
      Thread.new { run_feed_logged(sub, generation) }
    end

    # run_feed, with what ends the thread anyway (an exception that is not
    # a StandardError, from a callback or the loop itself) logged: the
    # thread then ends and the supervisor starts it again. The rescue names
    # Exception, in a method that takes no block (NOTES rules 32/45).
    # The connection the thread had open is closed before the thread ends,
    # so the restart does not leave a second subscriber on the server.
    # The feed's log Scope ({feed_scope}) is swapped in first and stays
    # for the life of the thread (nothing else runs on it): every line of
    # the feed and of its callbacks carries `[feed:<name>]`.
    # The thread's death is reported too (docs/design.md D88), its `where`
    # given ({feed_where}), as in the callbacks' rescues.
    def self.run_feed_logged(sub, generation)
      Logger.swap_scope(feed_scope(sub))
      run_feed(sub, generation)
    rescue Exception => e
      Cybertrain.logger.error("WebSocket #{sub.sub_name.inspect} thread ended: #{e.class.name}: #{e.message}")
      Cybertrain.error.report_unhandled(e, feed_where(sub), ErrorReporter::NO_CONTEXT)
      sub.sub_drop_client
      feed_retire(sub)
      nil
    end

    # A feed's `where` (its log tag and its error reports' `where`):
    # `feed:<name>`.
    # @param sub [Subscription]
    # @return [String]
    # @api private
    def self.feed_where(sub)
      "feed:#{sub.sub_name}"
    end

    # The log Scope of a feed thread (docs/design.md D86): the tag and
    # `where` `feed:<name>`, no request id, no context.
    # @param sub [Subscription]
    # @return [Logger::Scope]
    # @api private
    def self.feed_scope(sub)
      Logger.where_scope(feed_where(sub))
    end

    def self.run_feed(sub, generation)
      sub.sub_tick_start!(Net::Timer.now)
      attempt = 0
      while feed_live?(sub, generation)
        break unless feed_lease_wait(sub, generation)

        failure = feed_session(sub, generation)
        # Closed and forgotten: the normal ways out of feed_session closed
        # it already (a second close does nothing); an error its rescue
        # arms caught may have left it open. A thread left from before a
        # stop! and a new start! leaves the reference alone: it may be the
        # new generation's connection.
        sub.sub_drop_client if @generation == generation
        # After a stop! the state is marked disconnected, but a thread
        # left from before a stop! and a new start! leaves it to the new
        # generation's thread.
        unless feed_live?(sub, generation)
          sub.sub_disconnected! if @generation == generation
          break
        end
        sub.sub_disconnected!
        lasted = sub.sub_lasted(Net::Timer.now)

        attempt = 0 if lasted >= STEADY_SECONDS
        attempt += 1
        delay = retry_delay(attempt, @random_source.call)
        unless failure.empty?
          Cybertrain.logger.warn("WebSocket #{sub.sub_name.inspect} disconnected: #{failure} " \
                                 "(retry in #{delay.round}s)")
        end
        feed_wait(sub, delay, generation)
      end
      # A thread left from before a stop! and a new start! leaves the
      # lease to the new generation's thread (the holder is the same).
      feed_lease_release(sub) if !@running || @generation == generation
      feed_retire(sub)
      nil
    end

    # ---- sending from outside the callbacks (D199) -------------------------

    def self.feed_send(name, binary, data, wait)
      found = subscriptions_named(name)
      raise ArgumentError, "WebSocket send: no subscription named #{name.inspect}" if found.empty?
      unless wait > 0.0 && wait.finite?
        raise ArgumentError, "WebSocket send to #{name.inspect}: wait must be a positive number of seconds"
      end

      # Checked here, on the caller's thread: on the feed's, a refusal by
      # Client#send_text would end the connection.
      unless binary || Frame.valid_text?(data)
        raise ArgumentError, "WebSocket send to #{name.inspect}: a text message must be valid UTF-8 " \
                             "(send_binary sends any bytes)"
      end

      sub = found[0]
      outbox = sub.sub_outbox
      # In the feed's own callback: waiting for its thread would be waiting
      # for this very call to return.
      return feed_write(outbox.outbox_client, binary, data) if !outbox.nil? && outbox.outbox_own_thread?

      problem = feed_send_problem(sub)
      problem = "the feed is not connected" if problem.empty? && outbox.nil?
      feed_send_refuse(name, problem) unless problem.empty?
      feed_send_through(name, outbox, OutboxItem.new(binary, data), wait)
    end

    # Why the feed cannot send now, "" when it is connected.
    def self.feed_send_problem(sub)
      return "the feed was removed" if sub.sub_removed?
      return "the feeds do not run in this process" unless @running
      return "this process does not run the feed" if sub.sub_started_at == 0
      return "another process runs the feed (this one is on standby)" if sub.sub_standby?
      return "the feed's thread has ended (it is started again)" unless sub_alive?(sub)
      return "" if sub.sub_connected?

      "the feed is not connected (connecting, or waiting to reconnect)"
    end

    # The feed was told to end (feed_live? is false): the sends that wait
    # fail now, and its thread leaves its receive to see it.
    def self.feed_outbox_stop(sub)
      outbox = sub.sub_outbox
      outbox.outbox_stop unless outbox.nil?
      nil
    end

    def self.feed_send_refuse(name, problem)
      message = "WebSocket send to #{name.inspect}: #{problem}; the message was not sent"
      raise Cybertrain::WebSocket::ClosedError.new(message, 1006, "", :connect, false)
    end

    # Puts the item in the Outbox, waits and raises what became of it.
    def self.feed_send_through(name, outbox, item, wait)
      offered = outbox.outbox_offer(item)
      feed_send_refuse(name, "the connection has just ended") if offered == :ended
      lead = "WebSocket send to #{name.inspect}"
      if offered == :full
        message = "#{lead}: #{Outbox::OUTBOX_LIMIT} messages wait for the feed already; the message was not sent"
        raise Cybertrain::WebSocket::OutboxFullError.new(message, :queue, false)
      end

      item.item_done.pop(timeout: wait)
      state = outbox.outbox_settle(item)
      return nil if state == :written

      seconds = Net::Timer.format_seconds(wait)
      if state == :waiting
        message = "#{lead}: the feed did not get to it within #{seconds}; the message was not sent"
        raise Cybertrain::WebSocket::TimeoutError.new(message, :queue, false)
      end
      if state == :writing
        message = "#{lead}: the write had not finished after #{seconds}; the message may have been sent, or still be"
        raise Cybertrain::WebSocket::TimeoutError.new(message, :write, true)
      end
      message = "#{lead}: #{item.item_message}; the message #{item.item_sent ? 'may have been sent' : 'was not sent'}"
      stage = item.item_stage
      sent = item.item_sent
      raise Cybertrain::WebSocket::TimeoutError.new(message, stage, sent) if state == :timeout
      raise Cybertrain::WebSocket::TLSError.new(message, stage, sent) if state == :tls

      raise Cybertrain::WebSocket::ClosedError.new(message, item.item_close_code, "", stage, sent)
    end

    def self.feed_write(client, binary, data)
      if binary
        client.send_binary(data)
      else
        client.send_text(data)
      end
      nil
    end

    # On the feed's thread, between two receives: writes the oldest message
    # that waits. One at a time, so that a stream of sends holds up neither
    # what arrives nor the timers.
    def self.feed_send_next(outbox, client)
      item = outbox.outbox_take
      feed_send_item(outbox, client, item) unless item.nil?
      nil
    end

    # Writes the item and tells its sender. A failure closes the connection
    # (Client#ws_write), so it is raised again here, to end the session with
    # its cause in the log. The rescue ladder in a method that takes no block
    # (NOTES rules 32/45), full names in the clauses (rule 70); Exception, so
    # that no sender is left waiting when the thread is about to end.
    def self.feed_send_item(outbox, client, item)
      feed_write(client, item.item_binary, item.item_data)
      outbox.outbox_written(item)
    rescue Cybertrain::WebSocket::TimeoutError => e
      outbox.outbox_failed(item, :timeout, e.message, e.stage, e.sent?, 1006)
      raise e
    rescue Cybertrain::WebSocket::TLSError => e
      outbox.outbox_failed(item, :tls, e.message, e.stage, e.sent?, 1006)
      raise e
    rescue Cybertrain::WebSocket::ClosedError => e
      outbox.outbox_failed(item, :closed, e.message, e.stage, e.sent?, e.close_code)
      raise e
    rescue Exception => e
      outbox.outbox_failed(item, :closed, "#{e.class.name}: #{e.message}", :write, true, 1006)
      raise e
    end

    # ---- the feed's lease (D174) ------------------------------------------

    # Seconds a feed's lease lasts unless renewed; renewed every third.
    FEED_LEASE_TTL = 30

    # The feeds' lease ttl, FEED_LEASE_TTL (30) unless a test sets a
    # shorter one (at least 1).
    # @param seconds [Integer]
    # @return [Integer]
    # @api private
    def self.feed_lease_ttl=(seconds)
      @feed_lease_ttl = seconds < 1 ? 1 : seconds
    end
    # Seconds between attempts of a standby feed to take the lease.
    FEED_STANDBY_RETRY = 5.0

    # The lease that lets one process at a time run a feed: `feed:<name>`.
    # @param sub [Subscription]
    # @return [String]
    # @api private
    def self.feed_lease_name(sub)
      "feed:#{sub.sub_name}"
    end

    # Who the lease says holds it: this process, and the subscription's
    # mark when an earlier one was removed, so that a removed feed whose
    # thread is still ending and a new one of its name exclude each other
    # as two processes do (D198).
    def self.feed_lease_self(sub)
      "#{status_process}#{sub.sub_lease_mark}"
    end

    # Takes the feed's lease, or waits for it while another process holds
    # it (standby: no connection, no on_tick, no status row), trying every
    # FEED_STANDBY_RETRY seconds. True once this process holds it, at once
    # when it already does or no database is connected (a feed without one
    # runs as before); false when stop! or unsubscribe came first. A
    # subscription made after a removal tries every second: the holder may
    # be the removed one, about to end.
    def self.feed_lease_wait(sub, generation)
      return true if sub.sub_lease_held

      name = sub.sub_name
      while feed_live?(sub, generation)
        got = feed_lease_take(sub)
        if got == 1
          sub.sub_lease_held!(true)
          sub.sub_lease_next!(Net::Timer.now + @feed_lease_ttl / 3.0)
          if sub.sub_standby?
            sub.sub_standby!(false)
            Cybertrain.logger.info("WebSocket #{name.inspect} took over the feed")
          end
          return true
        end
        unless sub.sub_standby?
          sub.sub_standby!(true)
          Cybertrain.logger.info("WebSocket #{name.inspect} standby: #{feed_lease_holder(sub)} runs this feed")
        end
        standby_sleep(sub, sub.sub_lease_mark.empty? ? FEED_STANDBY_RETRY : 1.0, generation)
      end
      false
    end

    # Renews the lease when due (every third of its ttl): false when
    # another process took it over, which is logged (the caller ends the
    # connection). A database error keeps the lease as held (logged): the
    # next renewal tells.
    def self.feed_lease_keep(sub)
      return true unless sub.sub_lease_held

      now = Net::Timer.now
      return true if now < sub.sub_lease_next

      sub.sub_lease_next!(now + @feed_lease_ttl / 3.0)
      return true unless feed_lease_take(sub) == 0

      sub.sub_lease_held!(false)
      Cybertrain.logger.warn("WebSocket #{sub.sub_name.inspect} lost the feed to #{feed_lease_holder(sub)}; disconnecting")
      false
    end

    # Lease.acquire of the feed's lease: 1 held, 0 another process holds
    # it, -1 the database failed (logged). 1 when no database is
    # connected. The rescue in a plain method (NOTES rules 32/45).
    def self.feed_lease_take(sub)
      return 1 unless DB.connected?

      now = SharedClock.shared_seconds
      Lease.acquire(feed_lease_name(sub), feed_lease_self(sub), now, ttl: @feed_lease_ttl) ? 1 : 0
    rescue StandardError => e
      Cybertrain.logger.error("WebSocket #{sub.sub_name.inspect} lease: #{e.class.name}: #{e.message}")
      -1
    end

    # Who holds the feed's lease, for the log lines ("another process"
    # when it cannot be read).
    def self.feed_lease_holder(sub)
      holder = Lease.lease_holder(feed_lease_name(sub))
      holder.empty? ? "another process" : holder
    rescue StandardError
      "another process"
    end

    # Hands the lease back when this process holds it, so a standby
    # process takes the feed over without waiting out the ttl.
    def self.feed_lease_release(sub)
      return nil unless sub.sub_lease_held

      sub.sub_lease_held!(false)
      Lease.release(feed_lease_name(sub), feed_lease_self(sub)) if DB.connected?
      nil
    rescue StandardError => e
      Cybertrain.logger.error("WebSocket #{sub.sub_name.inspect} lease release: #{e.class.name}: #{e.message}")
      nil
    end

    # Sleeps `seconds`, a second at a time, ending early on stop! or
    # unsubscribe.
    def self.standby_sleep(sub, seconds, generation)
      ends_at = Net::Timer.now + seconds
      while feed_live?(sub, generation)
        left = ends_at - Net::Timer.now
        return nil if left <= 0.0

        sleep(left < 1.0 ? left : 1.0)
      end
      nil
    end

    # Sleeps `seconds`, a second at a time, ending early on stop! or
    # unsubscribe, and calls on_tick (with no connection) when it is due.
    def self.feed_wait(sub, seconds, generation)
      ends_at = Net::Timer.now + seconds
      while feed_live?(sub, generation)
        tick_if_due(sub, nil)
        feed_lease_keep(sub)
        left = ends_at - Net::Timer.now
        return nil if left <= 0.0

        sleep(left < 1.0 ? left : 1.0)
      end
      nil
    end

    # Calls on_tick when it is due (not once the feed is removed, which
    # its on_message may just have done).
    def self.tick_if_due(sub, conn)
      now = Net::Timer.now
      return nil if !sub.sub_tick_due?(now) || sub.sub_removed?

      sub.sub_ticked!(now)
      run_tick(sub, conn)
      nil
    end

    # One connection, from connect to its end. Answers "" when it ended
    # without an error (stop!, silence, a failed on_open: logged where they
    # happen), else "Class: message" for the disconnect line. The rescue
    # is in a method that takes no block (NOTES rules 32/45).
    def self.feed_session(sub, generation)
      client = Client.connect(sub.sub_url, headers: sub.sub_headers, timeout: sub.sub_timeout,
                                           max_message: sub.sub_max_message, allow_private: sub.sub_allow_private)
      sub.sub_client!(client)
      feed_connected(sub, client, generation)
    rescue StandardError => e
      "#{e.class.name}: #{e.message}"
    end

    # Steps 1 to 4 on an open connection, with its Outbox, which ends when
    # they do, however that is.
    def self.feed_connected(sub, client, generation)
      unless feed_live?(sub, generation)
        client.ws_close_within(STOP_CLOSE_SECONDS)
        return ""
      end
      outbox = Outbox.new(client)
      begin
        client.ws_waker = outbox.outbox_waker
        sub.sub_outbox!(outbox)
        feed_exchange(sub, client, outbox, generation)
      ensure
        outbox.outbox_end
      end
    end

    # The Outbox ends before each wait for the server's close, so that no
    # sender waits for that.
    def self.feed_exchange(sub, client, outbox, generation)
      name = sub.sub_name
      Cybertrain.logger.info("WebSocket #{name.inspect} connected to #{client.ws_label}")
      sub.sub_connected!(Net::Timer.now)
      conn = Connection.new(client)
      unless run_open(sub, conn)
        outbox.outbox_end
        client.close
        return ""
      end

      ping_every = sub.sub_ping_interval.to_f
      stale = sub.sub_stale_after.to_f
      pinged_at = client.last_activity_at
      pongs = client.ws_pongs
      while feed_live?(sub, generation)
        feed_send_next(outbox, client)
        msg = client.receive(1)
        unless msg.nil?
          conn.conn_opcode!(msg.ws_opcode)
          sub.sub_message!(SharedClock.shared_seconds)
          run_message(sub, conn, msg.ws_data)
        end
        if client.ws_pongs != pongs
          pongs = client.ws_pongs
          sub.sub_activity!(SharedClock.shared_seconds)
        end
        tick_if_due(sub, conn)
        unless feed_lease_keep(sub)
          outbox.outbox_end
          client.ws_close_within(STOP_CLOSE_SECONDS)
          return ""
        end
        now = Net::Timer.now
        activity = client.last_activity_at
        if now - activity >= stale
          Cybertrain.logger.warn("WebSocket #{name.inspect} silent for #{sub.sub_stale_after}s; reconnecting")
          outbox.outbox_end
          client.close
          return ""
        end
        quiet_since = activity > pinged_at ? activity : pinged_at
        if now - quiet_since >= ping_every
          client.send_ping
          pinged_at = now
        end
      end
      outbox.outbox_end
      client.ws_close_within(STOP_CLOSE_SECONDS)
      ""
    end

    # Calls on_open; false (logged and reported, `where` {feed_where}) when
    # it raised. Reads the Proc from the Subscription rather than yielding
    # (NOTES rules 32/45/69).
    def self.run_open(sub, conn)
      block = sub.sub_open_block
      block.call(conn) unless block.nil?
      true
    rescue StandardError => e
      callback_failed(sub, "on_open", e)
    end

    # Calls on_message; false (logged and reported) when it raised. The
    # connection stays.
    def self.run_message(sub, conn, data)
      block = sub.sub_message_block
      block.call(conn, data) unless block.nil?
      true
    rescue StandardError => e
      callback_failed(sub, "on_message", e)
    end

    # Calls on_tick; false (logged and reported) when it raised a
    # StandardError. `conn` is nil while the feed is disconnected. Anything
    # else ends the feed's thread, which the supervisor starts again.
    def self.run_tick(sub, conn)
      block = sub.sub_tick_block
      block.call(conn) unless block.nil?
      true
    rescue StandardError => e
      callback_failed(sub, "on_tick", e)
    end

    # A callback raised: logged and reported (`where` {feed_where}); false.
    def self.callback_failed(sub, callback, e)
      Cybertrain.logger.error("WebSocket #{sub.sub_name.inspect} #{callback} failed: #{e.class.name}: #{e.message}")
      Cybertrain.error.report_unhandled(e, feed_where(sub), ErrorReporter::NO_CONTEXT)
      false
    end

    # Starts and stops the feeds from Application#serve
    # (cybertrain/background.rb).
    class WebSocketService < Background::Service
      def service_name
        "websocket"
      end

      def service_start(config)
        WebSocket.start!(config)
      end

      def service_start_only(config, names)
        WebSocket.start!(config, only: names)
      end

      def service_feed_names
        WebSocket.feed_names
      end

      def service_stop
        WebSocket.stop!
      end

      def service_feeds_open?
        WebSocket.running?
      end

      def service_problem
        WebSocket.subscriptions_problem
      end

      def service_dead_feeds
        WebSocket.dead_feeds
      end

      def service_feed_restarts(name)
        WebSocket.feed_restarts(name)
      end

      def service_restart_feed(name)
        WebSocket.restart_feed(name)
      end

      def service_publish_status(now)
        WebSocket.publish_status(now)
      end

      def service_withdraw_status
        WebSocket.withdraw_status
      end
    end
  end
end

Cybertrain::Background.register(Cybertrain::WebSocket::WebSocketService.new)
