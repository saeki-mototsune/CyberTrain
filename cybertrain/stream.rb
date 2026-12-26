require "json"
require "base64"
require "cybertrain/http/query"
require "cybertrain/logger"
require "cybertrain/cast"
require "cybertrain/config"
require "cybertrain/crypto"
require "cybertrain/db/base"
require "cybertrain/shared_clock"
require "cybertrain/html"
require "cybertrain/model"
require "cybertrain/views"
require "cybertrain/turbo"
require "cybertrain/stream/hub"

module Cybertrain
  # Cybertrain::Stream -- the pub/sub behind the realtime endpoint
  # (docs/design.md D37). A broadcast is a row in the application's own
  # database, in the `cybertrain_messages` table the framework creates
  # itself (`CREATE TABLE IF NOT EXISTS`) and leaves out of `db/schema.rb`;
  # every web process polls the table ({Stream::Poller}, every
  # {Config#stream_poll_ms} ms) and hands new rows to the browsers
  # subscribed to their stream through {Stream::Endpoint} (Server-Sent
  # Events or a WebSocket). So a broadcast from a job, a scheduled task, a
  # feed callback or another process reaches every page, in one order.
  #
  #   # in an action, a job or a task:
  #   Cybertrain::Stream.broadcast_append_to("alerts", target: "alerts", html: Cybertrain::Html.safe("<li>Hi</li>"))
  #
  #   <%# in a template: subscribes this page (Turbo picks the messages up) %>
  #   <%= turbo_stream_from "alerts" %>
  #
  # A page may read a stream only when it was rendered with a signed token
  # naming it ({Stream.sign}, what `turbo_stream_from` writes): the endpoint
  # checks the signature, never the session (as Turbo's signed stream
  # names). A per-user stream is `Stream.name_for(current_user)`, rendered
  # only on that user's pages.
  # @api public
  module Stream
    # The table and its (stream, id) index are the adapter's
    # (DB::Dialect.stream_table_sql), created by
    # DB::Dialect.framework_table_install.
    TABLE = "cybertrain_messages"

    # A stream name is 1..MAX_NAME_BYTES bytes, with no control character
    # and no comma (the separator inside a token).
    MAX_NAME_BYTES = 200
    # The most names one token may carry.
    # @return [Integer]
    # @api public
    MAX_NAMES = 16
    # The hex HMAC-SHA256 at the end of a token, and its "--" before it.
    SIGNATURE_LENGTH = 64

    # The DB.generation the table was last ensured for; -1 for never.
    @installed_generation = -1
    # The process's hub: made on first use with Config#stream_max_backlog.
    @hub = nil

    # Adds a message to `name`: one row, delivered to every subscriber of
    # the stream (in this process and every other one polling the same
    # database) within about {Config#stream_poll_ms}. Inside a
    # {DB.transaction} the message is sent only if the transaction commits.
    #
    # On MySQL a row takes its id at the INSERT and is seen at the COMMIT,
    # so a lower id can become visible after a higher one (SQLite has one
    # writer: ids are visible in id order). The poller of this process
    # never moves past a broadcast this process has in flight
    # ({Stream.delivery_bound}): it waits for an INSERT to answer and, for
    # one made inside a transaction, until the transaction commits or rolls
    # back. A broadcast made inside a transaction in another process is not
    # known here: if a higher id commits before it, this process's poller
    # passes it, and its subscribers get it neither live nor by a replay
    # from a later id. Across processes on MySQL, broadcast after the
    # COMMIT (docs/compatibility.md).
    # @param name [String] the stream ({Stream.name_for} for a record)
    # @param payload [String] what the subscribers receive: Turbo Stream
    #   HTML, JSON or any text
    # @return [Integer] the message id
    # @raise [ArgumentError] for an invalid stream name
    # @api public
    def self.broadcast(name, payload)
      stream = name.to_s
      raise ArgumentError, "Stream.broadcast: invalid stream name #{stream.inspect}" unless Stream.valid_name?(stream)

      ensure_installed
      binds = Cast.binds(stream, payload.to_s, SharedClock.shared_seconds)
      return Stream.insert_message(binds) if DB::Dialect.stream_ids_in_commit_order?

      Stream.insert_tracked(binds)
    end

    # The broadcast's INSERT; its id.
    def self.insert_message(binds)
      id = 0
      DB.with do |c|
        c.execute("INSERT INTO cybertrain_messages (stream, payload, created_at) VALUES (?, ?, ?)", binds)
        id = c.last_insert_id
      end
      id
    end

    # --- Commit order (where ids are not visible in id order: MySQL) -----
    #
    # The process's broadcasts in flight, for {Stream.delivery_bound}: a
    # ticket is taken before the INSERT (its id is not known until the
    # INSERT answers) and given back after it; an id inserted inside a
    # transaction then stays pending until the poller sees, by
    # DB::Dialect.stream_message_state, that it was committed or is gone.
    # No database call is made under TRACK.
    TRACK = Mutex.new
    @ticket_seq = 0
    @in_flight = Array.new(0) { 0 }
    @pending = Array.new(0) { 0 }

    # insert_message with the bookkeeping around it. A failed INSERT gives
    # its ticket back and leaves nothing pending.
    def self.insert_tracked(binds)
      ticket = Stream.take_ticket
      id = 0
      begin
        id = Stream.insert_message(binds)
      rescue StandardError => e
        Stream.finish_ticket(ticket, 0)
        raise e
      end
      # Outside a transaction the INSERT has committed when it answers.
      Stream.finish_ticket(ticket, DB.outside_transaction? ? 0 : id)
      id
    end

    # A ticket for an INSERT about to run.
    # @return [Integer]
    # @api private
    def self.take_ticket
      ticket = 0
      TRACK.synchronize do
        @ticket_seq += 1
        ticket = @ticket_seq
        @in_flight << ticket
      end
      ticket
    end

    # The INSERT of `ticket` answered; `pending_id` is its id when it ran
    # inside a transaction, else 0.
    # @return [nil]
    # @api private
    def self.finish_ticket(ticket, pending_id)
      TRACK.synchronize do
        i = 0
        while i < @in_flight.size
          if @in_flight[i] == ticket
            @in_flight.delete_at(i)
            break
          end
          i += 1
        end
        @pending << pending_id if pending_id > 0
      end
      nil
    end

    # Probes the pending ids above `after` in id order (a NOWAIT locking
    # read each, on the caller's connection, which must be outside a
    # transaction) and forgets those committed or gone, up to the first
    # whose transaction is still open; ids at or below `after` are past the
    # cursor and forgotten unprobed. So a rolled-back broadcast holds the
    # poller only until its ROLLBACK. Run before the poller's read: an id
    # seen committed here is in the read that follows.
    # @param after [Integer] the poller's cursor
    # @return [nil]
    # @api private
    def self.resolve_pending(after)
      ids = Array.new(0) { 0 }
      TRACK.synchronize do
        i = 0
        while i < @pending.size
          ids << @pending[i]
          i += 1
        end
      end
      return nil if ids.empty?

      ids.sort!
      done = Array.new(0) { 0 }
      i = 0
      while i < ids.size
        id = ids[i]
        if id > after
          state = DB.with { |c| DB::Dialect.stream_message_state(c, id) }
          break if state < 0

          # Known gone (rolled back): Stream::Gaps need not wait to be sure.
          Gaps.note_gone(id) if state == 0
        end
        done << id
        i += 1
      end
      Stream.forget_pending(done)
    end

    def self.forget_pending(done)
      TRACK.synchronize do
        kept = Array.new(0) { 0 }
        i = 0
        while i < @pending.size
          id = @pending[i]
          kept << id unless Stream.int_in?(done, id)
          i += 1
        end
        @pending = kept
      end
      nil
    end

    # Whether `id` is one of this process's broadcasts still pending (its
    # transaction not yet seen to end): Stream::Gaps leaves those to
    # {delivery_bound}.
    # @param id [Integer]
    # @return [Boolean]
    # @api private
    def self.pending_id?(id)
      found = false
      TRACK.synchronize { found = Stream.int_in?(@pending, id) }
      found
    end

    def self.int_in?(list, value)
      i = 0
      while i < list.size
        return true if list[i] == value

        i += 1
      end
      false
    end

    # Read after the poller's read: the lowest id above `after` that may
    # still become visible (a pending one), 0 while an INSERT of this
    # process has not answered (its id is not known, and may be below a row
    # just read), -1 when nothing holds the poller. Rows from that id on
    # wait for a later tick. An INSERT whose ticket is taken after the read
    # gets an id above every row the read saw (AUTO_INCREMENT only grows),
    # so counting every ticket in flight now is safe.
    # @param after [Integer]
    # @return [Integer]
    # @api private
    def self.delivery_bound(after)
      bound = -1
      TRACK.synchronize do
        if @in_flight.empty?
          i = 0
          while i < @pending.size
            id = @pending[i]
            bound = id if id > after && (bound < 0 || id < bound)
            i += 1
          end
        else
          bound = 0
        end
      end
      bound
    end

    # The stream name of a record, `"articles:12"` (its table and id); a
    # String is returned as it is.
    # @param record_or_string [Model, String]
    # @return [String]
    # @raise [ArgumentError] for a record that is not saved (it has no id)
    # @api public
    def self.name_for(record_or_string)
      case record_or_string
      when Cybertrain::Model
        raise ArgumentError, "Stream.name_for: the record is not saved (it has no id)" if record_or_string.id.to_i == 0

        table = record_or_string.class.table_name
        id = record_or_string.id.to_s
        "#{table}:#{id}"
      else
        record_or_string.to_s
      end
    end

    # A token naming `names`: base64url of the names joined by ",", then
    # "--", then the hex HMAC-SHA256 of that text keyed with a key derived
    # from {Config#secret_key_base} for streams alone (as Rails'
    # "turbo/signed_stream_verifier_key"), so a token never
    # verifies as a session cookie, whose layout is the same. Tokens do not
    # expire; changing the secret invalidates all of them.
    # @param names [Array<String>]
    # @return [String]
    # @raise [ArgumentError] for no names, more than 16 ({MAX_NAMES}), or an
    #   invalid name
    # @api public
    def self.sign(names)
      raise ArgumentError, "Stream.sign: no stream names" if names.empty?
      raise ArgumentError, "Stream.sign: more than #{MAX_NAMES} stream names" if names.size > MAX_NAMES

      i = 0
      while i < names.size
        name = names[i].to_s
        raise ArgumentError, "Stream.sign: invalid stream name #{name.inspect}" unless Stream.valid_name?(name)

        i += 1
      end
      joined = names.join(",")
      encoded = Base64.urlsafe_encode64(joined, padding: false)
      signature = Crypto.hmac_hex(Stream.signing_key, encoded)
      out = +""
      out << encoded
      out << "--"
      out << signature
      out
    end

    # The names a token carries, or nil when its signature is wrong or
    # missing, or a name in it is invalid.
    # @param token [String]
    # @return [Array<String>, nil]
    # @api public
    def self.verify(token)
      names = Stream.verified_names(token)
      return nil if names.empty?

      names
    end

    # Stream.verify as a typed Array: empty when the token does not verify.
    def self.verified_names(token)
      none = Array.new(0) { "" }
      text = token.to_s
      len = text.bytesize
      return none if len < SIGNATURE_LENGTH + 3
      return none unless text.byteslice(len - SIGNATURE_LENGTH - 2, 2) == "--"

      encoded = text.byteslice(0, len - SIGNATURE_LENGTH - 2)
      signature = text.byteslice(len - SIGNATURE_LENGTH, SIGNATURE_LENGTH)
      return none unless Stream.base64?(encoded)

      expected = Crypto.hmac_hex(Stream.signing_key, encoded)
      return none unless Crypto.secure_compare(signature, expected)

      joined = Stream.decode64(encoded)
      return none if joined.empty?

      parts = joined.split(",")
      return none if parts.size > MAX_NAMES

      # The decoded bytes are ASCII-8BIT, as Base64 answers them; each name
      # is read as the UTF-8 it was signed as (split first: a UTF-8 split
      # raises on an invalid byte, NOTES rule 52).
      out = Array.new(0) { "" }
      i = 0
      while i < parts.size
        name = Query.utf8!(parts[i].to_s)
        return none unless Stream.valid_name?(name)

        out << name
        i += 1
      end
      out
    end

    # 1..MAX_NAME_BYTES bytes, valid UTF-8, no control character (bytes
    # 0..31 and 127), no comma.
    # @param name [String]
    # @return [Boolean]
    def self.valid_name?(name)
      s = name.to_s
      n = s.bytesize
      return false if n < 1 || n > MAX_NAME_BYTES
      return false unless Query.utf8!(s).valid_encoding?

      i = 0
      while i < n
        b = s.getbyte(i)
        return false if b < 32 || b == 127 || b == 44

        i += 1
      end
      true
    end

    def self.secret
      Cybertrain.config.resolve_secret!
    end

    # The key tokens are signed with: the hex HMAC-SHA256 of
    # "cybertrain/stream" keyed with the secret. A key of its own keeps a
    # token from being a session cookie (the same "<base64>--<hex HMAC>"
    # layout, signed with the secret itself).
    # @return [String]
    def self.signing_key
      Crypto.hmac_hex(Stream.secret, "cybertrain/stream")
    end

    # The urlsafe alphabet without padding.
    def self.base64?(text)
      i = 0
      while i < text.bytesize
        b = text.getbyte(i)
        ok = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 45 || b == 95
        return false unless ok

        i += 1
      end
      true
    end

    # A Sec-WebSocket-Key: the standard base64 of 16 bytes (24 characters,
    # the last two "==").
    def self.base64_key?(text)
      return false unless text.bytesize == 24 && text.end_with?("==")

      i = 0
      while i < 22
        b = text.getbyte(i)
        ok = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 43 || b == 47
        return false unless ok

        i += 1
      end
      true
    end

    # Pads the text back up (Base64.urlsafe_decode64 is not relied on to
    # accept unpadded input under Spinel, as in Password.decode); "" for
    # text no padding fixes.
    def self.decode64(text)
      padded = text.dup
      padded << "=" while padded.bytesize % 4 != 0
      Base64.urlsafe_decode64(padded)
    rescue ArgumentError
      ""
    end

    # Creates the table and its index if they are missing. {Stream.broadcast}
    # and the poller call it once per connected database.
    # @return [nil]
    # @api public
    def self.install!
      DB.with { |c| DB::Dialect.framework_table_install(c, TABLE, DB::Dialect.stream_table_sql) }
      # As Job.install!: a CREATE inside a transaction that rolls back is
      # gone again, so only one outside a transaction is remembered.
      if DB.install_lasts?
        @installed_generation = DB.generation
      else
        DB.reinstall_after_commit(TABLE) { Stream.install! }
      end
      nil
    end

    # install! unless it already ran since the last DB.connect.
    def self.ensure_installed
      install! unless @installed_generation == DB.generation
      nil
    end

    # Deletes the messages created before `before` (epoch seconds); the
    # poller runs it every minute with {Config#stream_retention}. The
    # newest row is kept whatever its age (docs/design.md D109): it holds
    # the table's head, so {Stream.max_id} never goes back and
    # {Stream.cursor_gap?} can tell a cursor whose rows were pruned from one
    # that is up to date, even after a quiet minute.
    # @param before [Integer] epoch seconds
    # @return [Integer] how many rows were deleted
    # @api public
    def self.prune(before)
      ensure_installed
      count = 0
      DB.with do |c|
        # Bounded by id, the primary key: the newest old row is found with
        # a plain read, and the DELETE then scans the key only up to it. A
        # DELETE by created_at alone, which no index covers, reads (and on
        # MySQL has to lock) every row, so it would wait for the row of a
        # broadcast in a transaction still open on another connection, up
        # to innodb_lock_wait_timeout, and the poller, which prunes, would
        # deliver nothing meanwhile. Below the bound only a transaction
        # open since before `before` can still hold a row. The bound stays
        # below the newest row this read sees, which is kept.
        rows = c.execute("SELECT MAX(id) AS m FROM cybertrain_messages WHERE created_at < ? " \
                         "AND id < (SELECT MAX(id) FROM cybertrain_messages)", [before])
        last = rows.empty? ? 0 : Cast.int(rows[0]["m"])
        if last > 0
          c.execute("DELETE FROM cybertrain_messages WHERE id <= ? AND created_at < ?", [last, before])
          count = c.changes
        end
      end
      count
    end

    # The stream's head: the largest message id, 0 for a table that has
    # never had a broadcast. It never goes back ({Stream.prune} keeps the
    # newest row), so a cursor above it did not come from this database.
    # @return [Integer]
    # @api public
    def self.max_id
      ensure_installed
      rows = DB.with { |c| c.execute("SELECT MAX(id) AS m FROM cybertrain_messages") }
      return 0 if rows.empty?

      Cast.int(rows[0]["m"])
    end

    # The message with `id`, or one whose message_id is 0 when there is no
    # such row (Stream::Gaps' late delivery).
    # @param id [Integer]
    # @return [Message]
    # @api private
    def self.message_by_id(id)
      ensure_installed
      rows = DB.with { |c| c.execute("SELECT id, stream, payload FROM cybertrain_messages WHERE id = ?", [id]) }
      return Message.new(0, "", "") if rows.empty?

      row = rows[0]
      Message.new(Cast.int(row["id"]), Cast.str(row["stream"]), Cast.str(row["payload"]))
    end

    # The messages of every stream after `cursor`, oldest first, at most
    # `limit`: what the poller reads, and the follow-up read of an SSE
    # loop an application writes itself (replay from
    # {Stream.clamp_cursor}, then poll again from the last
    # {Message#message_id} sent). It reads every stream: filter by
    # {Message#message_stream}, or use {Stream.replay} for given names.
    # On MySQL a lower id can become visible after a higher one; see
    # {Stream.broadcast}.
    # @example
    #   cursor = Cybertrain::Stream.clamp_cursor(last_event_id)
    #   Cybertrain::Stream.messages_after(cursor).each { |m| cursor = m.message_id }
    # @param cursor [Integer] the last id the reader has
    # @param limit [Integer]
    # @return [Array<Message>]
    # @api public
    def self.messages_after(cursor, limit = 100)
      ensure_installed
      rows = DB.with do |c|
        c.execute("SELECT id, stream, payload FROM cybertrain_messages WHERE id > ? ORDER BY id LIMIT ?",
                  [cursor, limit])
      end
      out = Array.new(0) { Message.new(0, "", "") }
      i = 0
      while i < rows.size
        row = rows[i]
        out << Message.new(Cast.int(row["id"]), Cast.str(row["stream"]), Cast.str(row["payload"]))
        i += 1
      end
      out
    end

    # A client's cursor (`Last-Event-ID`, `?after=`) clamped to
    # {Stream.max_id}: a cursor above the head (from another database, a
    # recreated one, or made up) becomes the head, so the next broadcast is
    # still read after it; one at or below the head, and -1 (no replay),
    # stay as they are. The standard endpoint clamps the same way.
    # @param cursor [Integer]
    # @return [Integer]
    # @api public
    def self.clamp_cursor(cursor)
      Stream.replay_start(cursor, Stream.replay_head(cursor))
    end

    # True when the reader of `cursor` may have missed messages that are no
    # longer in the table: rows after it were pruned ({Stream.prune},
    # {Config#stream_retention}), so a replay from it is not complete, or
    # the cursor is above {Stream.max_id} and did not come from this
    # database. The reader should then reload what it shows (an SSE loop
    # can send an `event: gap` before its replay). False for -1 (no
    # replay) and for a cursor whose following rows are all still there.
    #
    # It compares the cursor with the oldest row kept, so an id that was
    # never committed just below that row (on MySQL, a rolled-back
    # broadcast) reads as a gap too: true can be a false alarm, false is
    # not.
    # @param cursor [Integer]
    # @return [Boolean]
    # @api public
    def self.cursor_gap?(cursor)
      return false if cursor < 0

      ensure_installed
      rows = DB.with { |c| c.execute("SELECT MIN(id) AS lo, MAX(id) AS hi FROM cybertrain_messages") }
      lo = rows.empty? ? 0 : Cast.int(rows[0]["lo"])
      hi = rows.empty? ? 0 : Cast.int(rows[0]["hi"])
      return true if cursor > hi

      hi > 0 && cursor < lo - 1
    end

    # Rows one replay query reads: a connection writes each chunk before
    # it asks for the next, so a long backlog never sits in memory whole.
    REPLAY_CHUNK = 200

    # The messages of `names` still in the table with an id above
    # `after_id`, oldest first, at most `limit` (one chunk): what a
    # reconnecting client missed (`Last-Event-ID`, `?after=`). Filtered in
    # SQL on the (stream, id) index. The endpoint pages through the backlog
    # with it, from the last id it sent, until a chunk comes back short or
    # passes the subscriber's cursor; retention is what bounds it.
    # @param names [Array<String>]
    # @param after_id [Integer]
    # @param limit [Integer]
    # @return [Array<Message>]
    # @api public
    def self.replay(names, after_id, limit = REPLAY_CHUNK)
      out = Array.new(0) { Message.new(0, "", "") }
      return out if names.empty?

      ensure_installed
      binds = Cast.binds
      marks = Stream.bind_names(names, binds)
      binds << Cast.to_sql(after_id)
      binds << Cast.to_sql(limit)
      sql = +"SELECT id, stream, payload FROM cybertrain_messages WHERE stream IN ("
      sql << marks
      sql << ") AND id > ? ORDER BY id LIMIT ?"
      rows = DB.with { |c| c.execute(sql, binds) }
      i = 0
      while i < rows.size
        row = rows[i]
        out << Message.new(Cast.int(row["id"]), Cast.str(row["stream"]), Cast.str(row["payload"]))
        i += 1
      end
      out
    end

    # The largest id among the messages of `names` still in the table, 0
    # when there is none (never broadcast to, all pruned, or `names` empty,
    # which runs no query): {Stream.max_id} for the named streams alone,
    # for a loop that resends their newest message, with
    # `replay(names, id - 1)`. Read on the (stream, id) index.
    #
    # Like {Stream.max_id} and {Stream.replay} it answers what is committed
    # when it is asked and does not stop at the poller's bound
    # ({Stream.delivery_bound}): that bound keeps the poller's cursor from
    # passing a broadcast still in flight, and would here hide a newer
    # message that is already there. So on MySQL a lower id of these
    # streams can still become visible afterwards ({Stream.broadcast}).
    # @param names [Array<String>]
    # @return [Integer]
    # @api public
    def self.last_id(names)
      return 0 if names.empty?

      ensure_installed
      binds = Cast.binds
      marks = Stream.bind_names(names, binds)
      sql = +"SELECT MAX(id) AS m FROM cybertrain_messages WHERE stream IN ("
      sql << marks
      sql << ")"
      rows = DB.with { |c| c.execute(sql, binds) }
      return 0 if rows.empty?

      Cast.int(rows[0]["m"])
    end

    # Appends each name to `binds`; the "?, ?" that binds them in an IN list.
    # @api private
    def self.bind_names(names, binds)
      marks = +""
      i = 0
      while i < names.size
        marks << ", " if i > 0
        marks << "?"
        binds << Cast.to_sql(names[i])
        i += 1
      end
      marks
    end

    # A loop of == rather than include? (spikes/NOTES.md rule 29).
    def self.name_in?(names, name)
      i = 0
      while i < names.size
        return true if names[i] == name

        i += 1
      end
      false
    end

    # Where a replay for a new subscriber starts: the client's `after`
    # (Last-Event-ID, ?after=) clamped to the table's head, so an id above
    # the head (another database, a pruned table) still lets the next
    # broadcast through; -1 (no replay) stays -1. The handoff boundary is
    # then max(this, the largest replayed id). The head, not this process's
    # poller cursor (Subscriber#boundary): a client that got its rows from
    # another process whose poller was ahead would otherwise be sent them
    # again when this process's poller catches up.
    #
    # `head` is {replay_head}, read before the subscriber was added: a row
    # broadcast between the subscription and a later MAX(id) would be the
    # clamp itself, so neither replayed nor kept on the queue.
    # @param after [Integer]
    # @param head [Integer] {replay_head} taken before subscribing
    # @return [Integer]
    def self.replay_start(after, head)
      return after if after < 0

      after < head ? after : head
    end

    # The table's head for {replay_start}, read before subscribing; -1
    # without a replay (after -1), which runs no query.
    # @param after [Integer]
    # @return [Integer]
    def self.replay_head(after)
      return -1 if after < 0

      Stream.max_id
    end

    # The process's hub ({Hub}), made on first use.
    # @return [Hub]
    def self.hub
      built = @hub
      if built.nil?
        built = Hub.new(Cybertrain.config.stream_max_backlog)
        @hub = built
      end
      built
    end

    # --- Turbo Stream broadcasts (turbo-rails' broadcast_*_to) ------------

    # Renders the content (`html:` as given, escaped unless a SafeString;
    # or `partial:` with `locals:` through {Views.render_partial}; or
    # `component:` through {Views.render_component}), wraps it in a
    # `<turbo-stream action="replace">` for `target` ({Turbo.replace}) and
    # broadcasts it to `stream` (a name or a record, {Stream.name_for}).
    # @example
    #   Cybertrain::Stream.broadcast_replace_to(article, target: article, partial: "articles/article",
    #                                           locals: { article: article })
    # @return [Integer] the message id
    # @api public
    def self.broadcast_replace_to(stream, target:, html: "", partial: "", locals: {}, component: nil)
      content = Stream.render_content(html, partial, locals, component)
      Stream.broadcast(Stream.name_for(stream), Turbo.replace(target, content).to_s)
    end

    # As {.broadcast_replace_to}, with `action="update"`.
    # @api public
    def self.broadcast_update_to(stream, target:, html: "", partial: "", locals: {}, component: nil)
      content = Stream.render_content(html, partial, locals, component)
      Stream.broadcast(Stream.name_for(stream), Turbo.update(target, content).to_s)
    end

    # As {.broadcast_replace_to}, with `action="append"`.
    # @api public
    def self.broadcast_append_to(stream, target:, html: "", partial: "", locals: {}, component: nil)
      content = Stream.render_content(html, partial, locals, component)
      Stream.broadcast(Stream.name_for(stream), Turbo.append(target, content).to_s)
    end

    # As {.broadcast_replace_to}, with `action="prepend"`.
    # @api public
    def self.broadcast_prepend_to(stream, target:, html: "", partial: "", locals: {}, component: nil)
      content = Stream.render_content(html, partial, locals, component)
      Stream.broadcast(Stream.name_for(stream), Turbo.prepend(target, content).to_s)
    end

    # As {.broadcast_replace_to}, with `action="before"`.
    # @api public
    def self.broadcast_before_to(stream, target:, html: "", partial: "", locals: {}, component: nil)
      content = Stream.render_content(html, partial, locals, component)
      Stream.broadcast(Stream.name_for(stream), Turbo.before(target, content).to_s)
    end

    # As {.broadcast_replace_to}, with `action="after"`.
    # @api public
    def self.broadcast_after_to(stream, target:, html: "", partial: "", locals: {}, component: nil)
      content = Stream.render_content(html, partial, locals, component)
      Stream.broadcast(Stream.name_for(stream), Turbo.after(target, content).to_s)
    end

    # `<turbo-stream action="remove" target="...">` to `stream`.
    # @return [Integer] the message id
    # @api public
    def self.broadcast_remove_to(stream, target:)
      Stream.broadcast(Stream.name_for(stream), Turbo.remove(target).to_s)
    end

    # `<turbo-stream action="refresh">` to `stream`: the pages reload
    # themselves (Turbo 8's morphing refresh).
    # @return [Integer] the message id
    # @api public
    def self.broadcast_refresh_to(stream)
      Stream.broadcast(Stream.name_for(stream), Turbo.refresh.to_s)
    end

    # The HTML a broadcast_*_to sends: a component, else a partial, else
    # `html` (escaped unless it is a SafeString).
    def self.render_content(html, partial, locals, component)
      unless component.nil?
        rendered = Views.render_component(component)
        return SafeString.of(rendered)
      end
      unless partial.empty?
        rendered = Views.render_partial(partial, locals)
        return SafeString.of(rendered)
      end
      text = Html.out(html)
      SafeString.of(text)
    end
  end
end

Cybertrain::DB.framework_table { Cybertrain::Stream.install! }

require "cybertrain/stream/gaps"
require "cybertrain/stream/poller"
