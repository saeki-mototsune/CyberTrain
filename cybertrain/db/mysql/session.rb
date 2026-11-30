# Cybertrain::DB::MySQL::Session: one session with a MySQL 8.0 server, over
# the pure-Ruby protocol beside this file (packet, auth, protocol, result)
# on the driver's own socket layer (net.rb, tls.rb), so every wait on the
# server is a green-thread wait on a socket and never an OS worker parked
# in a C call. One exception: opening a session (#initialize, a reopen)
# resolves the host name with getaddrinfo, which has no non-blocking form in
# the runtime (Net.resolve), so a slow resolver parks its OS worker for as
# long as the resolver takes. That time counts against connect_timeout,
# which ends the open once the resolve returns, but it cannot cut the
# resolve short. A host given as an IP address is not looked up.
#
# The session is the MySQL driver, which depends on nothing else in
# cybertrain (docs/design.md D100, script/check-mysql-driver) and raises
# the driver's own errors (error.rb). cybertrain's MySQL adapter,
# Cybertrain::DB::Connection (connection.rb), holds one and gives its
# errors cybertrain's DB::Error classes; its methods are this class's, with
# the same names and return types. What a session does:
#
# - The target is a URL (url.rb).
# - Right after connecting, one exec_script sets the session: time zone
#   UTC, the strict sql_mode, and utf8mb4 with the utf8mb4_0900_bin
#   collation (SESSION_SETTINGS). The isolation level stays REPEATABLE READ.
# - #execute and #execute_models prepare each statement (the binary
#   protocol, binds sent as values, never spliced into the SQL) and keep it
#   in a StatementCache of 256 per session. A statement the server cannot
#   prepare (BEGIN, LOCK TABLES: error 1295) and that has no binds goes
#   through COM_QUERY instead. #exec_script uses COM_QUERY with
#   multi-statements.
# - #execute_models answers a DATETIME or TIMESTAMP column as a UTC Time
#   with its microseconds (made from the value's epoch microseconds);
#   #execute answers it as its text, "YYYY-MM-DD HH:MM:SS.ffffff".
# - Errors carry the server's message, code and SQLSTATE, then the
#   statement: "Duplicate entry '1' for key 'posts.PRIMARY' (MySQL 1062,
#   23000) (sql: INSERT ...)". A server ERR leaves the session usable.
#   Anything else part way through an exchange (a packet that does not
#   decode, a timeout, a TLS failure, the stream ending) leaves the stream
#   out of step: the session closes itself and raises ConnectionLost, and
#   its owner opens a new one.
# - A session the server ended while it sat idle (KILL, wait_timeout, a
#   failover) is found by the first statement after #checked_out!, never by
#   a ping beforehand (it would cost every use a round trip). That
#   statement alone reopens the session and runs once more, under the
#   conditions #run_command lists; anything else lost is ConnectionLost.
# - Whether a transaction is open is the server's word (SERVER_STATUS_IN_TRANS
#   in the status flags of every OK packet). A transaction the server ended
#   on its own is refused, not joined (#refuse_if_transaction_gone): MySQL
#   rolls a whole transaction back on a deadlock, and a DDL statement
#   commits the open transaction implicitly, after which nothing nested in
#   it may run as if it were still open.
#
# No message holds the password: the URL's parts are named by host:port
# only (Url#server_label), and Url#to_s / #inspect leave it out.
require "cybertrain/db/mysql/error"
require "cybertrain/db/mysql/blob"
require "cybertrain/db/mysql/net"
require "cybertrain/db/mysql/tls"
require "cybertrain/db/mysql/wire"
require "cybertrain/db/mysql/packet"
require "cybertrain/db/mysql/url"
require "cybertrain/db/mysql/handshake"
require "cybertrain/db/mysql/auth"
require "cybertrain/db/mysql/result"
require "cybertrain/db/mysql/protocol"
require "cybertrain/db/mysql/statement_cache"

module Cybertrain
  module DB
    module MySQL
      # The TlsUpgrade a Session hands Auth.handshake: wraps the TCP
      # stream in TLS through Net.tls_wrap (tls.rb: the certificate and the
      # host name verified, CA from SSL_CERT_FILE / SSL_CERT_DIR) and keeps
      # the PacketIO over it. Until the switch,
      # #upgraded_io is the plain PacketIO, so the connection takes its
      # PacketIO from here either way.
      # @api private
      class TlsSwitch < TlsUpgrade
        def initialize(tcp, host, seconds, plain)
          @tcp = tcp
          @tls_host = host
          @seconds = seconds
          @switched_io = plain
        end

        def mysql_tls_upgrade(io)
          timer = Cybertrain::DB::MySQL::Net::Timer.new(@tcp.stream_label, @seconds, @seconds)
          stream = Cybertrain::DB::MySQL::Net.tls_wrap(@tcp, @tls_host, timer)
          @switched_io = PacketIO.new(stream, @seconds, @seconds)
          @switched_io
        end

        # The PacketIO the session goes on over: TLS after the switch, the
        # plain one before (and for ssl_mode=disabled).
        def upgraded_io
          @switched_io
        end
      end

      # One MySQL session. Not thread-safe: one thread at a time.
      class Session
        # The most `?` one statement may carry: COM_STMT_PREPARE counts the
        # parameters in two bytes.
        VARIABLE_LIMIT = 65_535

        # The session settings, sent once in one exec_script right after
        # authentication (docs/superpowers/plans/2026-11-27-mysql-adapter.md,
        # Global Constraints): DATETIME and TIMESTAMP values in UTC whatever
        # the server's own zone; strict modes, so a bad value or a zero date
        # is an error and not a silent warning; utf8mb4 with a binary,
        # NO PAD collation (case- and trailing-space-sensitive, as SQLite
        # compares). The isolation level stays the server's REPEATABLE READ.
        SESSION_SETTINGS = "SET NAMES utf8mb4 COLLATE utf8mb4_0900_bin, time_zone = '+00:00', " \
                           "sql_mode = 'STRICT_ALL_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,ERROR_FOR_DIVISION_BY_ZERO,ONLY_FULL_GROUP_BY'"

        # The longest one 16 MB frame may take once connected (seconds): only
        # the per-wait timeouts (read_timeout, write_timeout) bound a session,
        # so a long result whose bytes keep coming is never cut off.
        FRAME_DEADLINE = MySQL::Url::MAX_TIMEOUT

        # MySQL's ER_UNSUPPORTED_PS: the statement cannot be prepared.
        UNSUPPORTED_PS = 1295

        # Connects to the server the URL names, authenticates and sets the
        # session.
        # @param target [String] mysql://USER[:PASSWORD]@HOST[:PORT][/DATABASE][?...]
        # @raise [Cybertrain::DB::MySQL::Error] for a bad URL, a refused login or
        #   session setting; ConnectionLost when the server cannot be
        #   reached (refused, unreachable, timed out, TLS failed)
        def initialize(target)
          @closed = true
          @transaction_depth = 0
          # True once MySQL rolled back a transaction on its own while a
          # statement failed (a deadlock), until the application ends it
          # with COMMIT or ROLLBACK (#note_lost_transaction).
          @transaction_lost = false
          @statements_run = 0
          @changes = 0
          @last_insert_id = 0
          # True from #checked_out! until the next command: only that one
          # may reopen the session and run again (#run_command).
          @first_since_checkout = false
          # Whether the command that just failed lost the session before the
          # server answered anything (Protocol#lost_unanswered?).
          @lost_unanswered = false
          url = Session.parse_target(target)
          # Kept to reopen the session (#reopen_session); its to_s and
          # inspect leave the password out.
          @url = url
          io = open_packet_io(url)
          @stream = io.packet_stream
          @protocol = MySQL::Protocol.new(io)
          @statements = MySQL::StatementCache.new(@protocol)
          @closed = false
          # The session is set before the caller sees the connection; a
          # failure closes it, as nobody else could (a rescue, not an
          # ensure: NOTES rule 50).
          begin
            exec_script(SESSION_SETTINGS)
          rescue StandardError => e
            close
            raise e
          end
        end

        # The URL, its faults as Error (the message names the part at
        # fault, never the password).
        def self.parse_target(target)
          MySQL::Url.parse(target.to_s)
        rescue ArgumentError => e
          raise Error, e.message
        end

        # The PacketIO of a new session to url (Session.open_session):
        # #initialize and #reopen_session open every session here, so a test
        # can run a Session over a scripted stream (test/db_mysql_driver.rb).
        # @api private
        def open_packet_io(url)
          Session.open_session(url)
        end

        # TCP, the handshake and authentication (TLS for ssl_mode=verify):
        # the PacketIO the session runs on, its timeouts set from the URL.
        # Each wait of the connect and the handshake is bounded by
        # connect_timeout, and the resolve and the connect together by it as
        # a deadline (the Timer starts before Net.resolve, which blocks its
        # OS worker: see the header); a Net failure is ConnectionLost.
        def self.open_session(url)
          label = url.server_label
          seconds = url.connect_timeout
          timer = Cybertrain::DB::MySQL::Net::Timer.new(label, seconds, seconds)
          endpoint = Cybertrain::DB::MySQL::Net.resolve(url.url_host, url.port, label)
          tcp = Cybertrain::DB::MySQL::Net::TcpStream.connect_to(endpoint, url.port, label, timer)
          io = Session.authenticate(tcp, url)
          io.use_timeouts(url.read_timeout, url.write_timeout, FRAME_DEADLINE)
          io
        rescue Cybertrain::DB::MySQL::Net::Error => e
          raise ConnectionLost, e.message
        end

        # The handshake and the login over `tcp`, which is closed when they
        # fail (the TLS stream with it, after the switch).
        def self.authenticate(tcp, url)
          seconds = url.connect_timeout
          plain = MySQL::PacketIO.new(tcp, seconds, seconds)
          switch = MySQL::TlsSwitch.new(tcp, url.url_host, seconds, plain)
          begin
            handshake = MySQL::Handshake.parse(plain.read_packet)
            MySQL::Auth.handshake(plain, url, handshake, switch)
          rescue StandardError => e
            Session.close_quietly(switch.upgraded_io.packet_stream)
            raise e
          end
          switch.upgraded_io
        end

        def self.close_quietly(stream)
          stream.stream_close
          nil
        rescue StandardError
          nil
        end

        # Runs one statement with positional `?` binds and returns its rows as
        # Hashes keyed by column name (an empty Array for DDL/DML).
        # @param sql [String]
        # @param binds [Array<Object>] one value per `?` (build them with
        #   nil, true / false (1 / 0), Integer, Float, Time (UTC text), Date,
        #   Blob (its bytes), anything else as its to_s
        # @return [Array<Hash{String => Object}>]
        # @raise [Cybertrain::DB::MySQL::Error] when the statement fails, or the
        #   connection is closed
        # @api public
        def execute(sql, binds = [])
          raise Error, "connection closed (sql: #{sql})" if @closed
          run_statement(sql, Session.wire_binds(binds), false)
        end

        # execute for the ORM: a DATETIME or TIMESTAMP column comes back as a
        # UTC Time (with microseconds) instead of its text, before 1970 too;
        # a value that does not read as one (a zero date) stays text. execute
        # keeps returning the text.
        def execute_models(sql, binds = [])
          raise Error, "connection closed (sql: #{sql})" if @closed
          run_statement(sql, Session.wire_binds(binds), true)
        end

        # execute (epoch false) or execute_models (true) with the binds
        # already as Session.wire_binds answers them: what cybertrain's
        # adapter calls, having made the list itself (connection.rb).
        # @param wire [Array<Integer, Float, String, Blob, nil>]
        # @api private
        def run_statement(sql, wire, epoch)
          raise Error, "connection closed (sql: #{sql})" if @closed
          rows = []
          # A ROLLBACK of a transaction MySQL already rolled back: nothing
          # left to do (see #exec_script).
          return rows if refuse_if_transaction_gone(sql)

          @statements_run += 1
          result = run_command(sql, wire, false)
          names = result.names
          datetimes = result.datetime_columns
          columns = names.size
          result.result_rows.each do |values|
            row = {}
            column = 0
            while column < columns
              value = values[column]
              if epoch && datetimes[column]
                case value
                when String
                  us = Session.epoch_us(value)
                  if us != NOT_DATETIME
                    row[names[column]] = Time.at(us / 1_000_000, us % 1_000_000).utc
                  else
                    row[names[column]] = value
                  end
                else
                  row[names[column]] = value
                end
              else
                row[names[column]] = value
              end
              column += 1
            end
            rows << row
          end
          rows
        end

        # Runs a semicolon-separated script (schema DDL, SET); no binds, no
        # rows. COM_QUERY with multi-statements: the script stops at the
        # first statement that fails, as SQLite's exec does.
        def exec_script(sql)
          raise Error, "connection closed (sql: #{sql})" if @closed
          # A ROLLBACK of a transaction MySQL already rolled back has nothing
          # left to do: it would succeed as a no-op, but the statements the
          # application meant to roll back were never in it.
          return nil if refuse_if_transaction_gone(sql)

          run_command(sql, Session.no_binds, true)
          nil
        end

        # The rows the last INSERT, UPDATE or DELETE changed (matched, for an
        # UPDATE: the session counts found rows, as SQLite does).
        def changes
          raise Error, "connection closed (changes)" if @closed
          @changes
        end

        # The AUTO_INCREMENT id of the last INSERT that made one.
        def last_insert_id
          raise Error, "connection closed (last_insert_id)" if @closed
          @last_insert_id
        end

        # Forgets the kept insert id, so that last_insert_id answers 0 after a
        # statement that reports none, not an earlier statement's id
        # (Dialect.cache_increment: its counter at -2**62 is insert id 0).
        # @return [nil]
        def forget_last_insert_id
          raise Error, "connection closed (forget_last_insert_id)" if @closed
          @last_insert_id = 0
          nil
        end

        # The most `?` binds one statement may carry (65535).
        # @return [Integer]
        # @raise [Cybertrain::DB::MySQL::Error] when the connection is closed
        # @api public
        def variable_limit
          raise Error, "connection closed (variable_limit)" if @closed
          VARIABLE_LIMIT
        end

        # How many statements #execute and #execute_models have run on this
        # connection (exec_script's are not counted).
        # @return [Integer]
        # @api public
        def statements_run
          @statements_run
        end

        # Whether a transaction is open on this connection, however it was
        # opened ({#begin!}, a `transaction` block or a BEGIN run as SQL): the
        # server's status flags of its last answer.
        # @return [Boolean]
        # @raise [Cybertrain::DB::MySQL::Error] when the connection is closed
        # @api public
        def in_transaction?
          raise Error, "connection closed (in_transaction?)" if @closed
          @protocol.server_in_transaction?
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

        # Opens a transaction (BEGIN), or one more nesting level of the open
        # one.
        # @return [nil]
        # @raise [Cybertrain::DB::MySQL::Error] when the connection is closed, when the
        #   enclosing transaction is gone (MySQL rolled it back, or a statement
        #   committed it), or when the BEGIN fails
        # @api public
        def begin!
          raise Error, "connection closed (transaction)" if @closed

          # A depth above 0 while the server has no transaction open means
          # the enclosing one is gone (a deadlock rolled it back, a DDL
          # statement committed it) and the application went on. Nesting into
          # it would run this block without a transaction; raising is the
          # only honest answer. Pool#check_in resets the depth.
          if @transaction_depth > 0 && !@protocol.server_in_transaction?
            raise Error, "transaction: the enclosing transaction is no longer open (MySQL rolled it back " \
                         "after an error, or a statement committed it); nothing nested in it can be committed"
          end
          if @transaction_depth > 0
            @transaction_depth += 1
            return nil
          end
          refuse_if_transaction_gone("BEGIN")

          run_command("BEGIN", Session.no_binds, true)
          @transaction_depth = 1
          nil
        end

        # Ends one level opened by {#begin!}. A nested level only counts down;
        # the outermost one COMMITs. A failed COMMIT is rolled back before its
        # error is re-raised.
        # @return [nil]
        # @raise [Cybertrain::DB::MySQL::Error] when the connection is closed, when no
        #   transaction is open, when the server no longer has it open (rolled
        #   back after an error, or committed by a DDL statement), or when the
        #   COMMIT fails
        # @api public
        def commit!
          raise Error, "connection closed (commit!)" if @closed
          raise Error, "commit!: no transaction is open on this connection" if @transaction_depth == 0
          if @transaction_depth > 1
            @transaction_depth -= 1
            return nil
          end

          @transaction_depth = 0
          # MySQL answers a COMMIT with nothing open with OK: after a
          # deadlock rolled the transaction back (and the block rescued it),
          # or a DDL statement committed it, the caller would be told its
          # writes were committed. SQLite refuses that COMMIT ("cannot commit
          # - no transaction is active"); so is it refused here, an Error
          # with the statement, after the bookkeeping is reset.
          if @transaction_lost || !@protocol.server_in_transaction?
            abandon_transaction!
            raise Error, Session.transaction_gone_message("COMMIT")
          end
          begin
            run_command("COMMIT", Session.no_binds, true)
          rescue Cybertrain::DB::MySQL::Error => e
            abandon_transaction!
            raise e
          end
          nil
        end

        # Ends one level opened by {#begin!} after an error: the outermost
        # level ROLLBACKs, a nested one only counts down. Never raises.
        # @return [nil]
        # @api public
        def rollback!
          if @transaction_depth > 1
            @transaction_depth -= 1
            return nil
          end
          abandon_transaction!
          nil
        end

        # Rolls back whatever was left open and resets the depth; never raises.
        # Returns what happened, for Pool#check_in's log line:
        #   :clean       -- nothing was open (or the connection is closed);
        #   :rolled_back -- a ROLLBACK was sent and the server has no
        #                   transaction open any more;
        #   :failed      -- the ROLLBACK did not end the transaction, or the
        #                   connection was lost sending it: the Pool closes
        #                   it and opens a new one on the next checkout.
        def abandon_transaction!
          @transaction_depth = 0
          @transaction_lost = false
          return :clean if @closed
          # An answer still unread (Protocol#exchange_pending?): the status
          # flags are stale and the stream out of step. Closed, as a lost
          # connection is; the server rolls back what the session left open.
          if @protocol.exchange_pending?
            lose_connection
            return :clean
          end
          return :clean unless @protocol.server_in_transaction?

          send_rollback
          return :failed if @closed

          @protocol.server_in_transaction? ? :failed : :rolled_back
        end

        # Ends the session (COM_QUIT) and closes the stream. The server drops
        # the session's prepared statements and rolls back what it left open.
        def close
          return nil if @closed

          @closed = true
          @statements.forget_statements
          @protocol.quit
          Session.close_quietly(@stream)
          nil
        end

        def closed?
          @closed
        end

        # The Pool hands this connection to a caller (Pool#with,
        # Pool#checkout_transaction): it was idle until now, so the session
        # may have ended under it; the next command is the one allowed to
        # reopen it and run again (#run_command). The SQLite Connection's is
        # a no-op.
        # @return [nil]
        # @api private
        def checked_out!
          return nil if @closed

          @first_since_checkout = true
          @protocol.mark_idle
          nil
        end

        # What #epoch_us answers for text that is not a datetime: below any
        # DATETIME (year 1 is about -6.2e16 microseconds), so every value
        # before 1970, which is negative, is still a value.
        NOT_DATETIME = -(2**62)

        # epoch microseconds of "YYYY-MM-DD HH:MM:SS.ffffff" read as UTC (the
        # text result.rb decodes every DATETIME and TIMESTAMP to), negative
        # before 1970, or NOT_DATETIME for text of another shape or a zero
        # date.
        # @return [Integer]
        def self.epoch_us(text)
          s = text.to_s # NOTES rule 62
          return NOT_DATETIME unless s.bytesize == 26

          year = Session.digits(s, 0, 4)
          month = Session.digits(s, 5, 2)
          day = Session.digits(s, 8, 2)
          hour = Session.digits(s, 11, 2)
          minute = Session.digits(s, 14, 2)
          second = Session.digits(s, 17, 2)
          micro = Session.digits(s, 20, 6)
          return NOT_DATETIME if year < 1 || month < 1 || month > 12 || day < 1 || day > 31
          return NOT_DATETIME if hour < 0 || minute < 0 || second < 0 || micro < 0

          days = Session.days_from_civil(year, month, day)
          ((days * 86_400) + (hour * 3600) + (minute * 60) + second) * 1_000_000 + micro
        end

        # Days from 1970-01-01 to a civil date (proleptic Gregorian, negative
        # before 1970): Howard Hinnant's days_from_civil, as
        # Cybertrain::TimeZone.days_from_civil computes it.
        # @return [Integer]
        def self.days_from_civil(year, month, day)
          y = year + (month - 1).div(12)
          m = (month - 1) % 12 + 1
          y -= 1 if m <= 2
          era = y.div(400)
          yoe = y - era * 400
          mp = (m + 9) % 12
          doy = (153 * mp + 2) / 5 + day - 1
          doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
          era * 146_097 + doe - 719_468
        end

        # A Time as the text a DATETIME(6) column takes, in UTC with six
        # fraction digits ("2026-11-29 09:00:00.000000"), as
        # Cybertrain::Cast.sql_datetime writes it.
        # @return [String]
        def self.sql_datetime(time)
          time.getutc.strftime("%Y-%m-%d %H:%M:%S.%6N")
        end

        # The number `count` decimal digits at `pos` spell, or -1.
        def self.digits(s, pos, count)
          value = 0
          i = 0
          while i < count
            b = s.getbyte(pos + i)
            return -1 if b < 48 || b > 57

            value = value * 10 + (b - 48)
            i += 1
          end
          value
        end

        # An empty bind list of the type #wire_binds answers.
        def self.no_binds
          out = [nil, 0, 0.0, "", Blob.new("")]
          out.clear
          out
        end

        # The binds as the binary protocol sends them (Protocol.bind_block):
        # nil, Integer, Float, String and Blob as they are; true and false
        # as 1 and 0; a Time as its UTC text (Session.sql_datetime); anything
        # else, a Date included, as its to_s.
        def self.wire_binds(binds)
          out = Session.no_binds
          binds.each do |value|
            case value
            when nil then out << nil
            when true then out << 1
            when false then out << 0
            when Integer then out << value
            when Float then out << value
            when String then out << value
            when Blob then out << value
            when Time then out << Session.sql_datetime(value)
            else out << value.to_s
            end
          end
          out
        end

        private

        # Runs one command, reopening the session and running it once more
        # when the session turns out to have ended while the connection was
        # idle in the pool. All of these must hold, or the loss is raised as
        # ConnectionLost and the session stays closed (its owner replaces it;
        # cybertrain's Pool#reopen):
        #
        # * it is the first command since #checked_out! (a connection made
        #   with Session.new and never checked out never retries);
        # * no transaction is open: none begun here (depth 0), none the
        #   server reported in its last status flags, none lost
        #   (#note_lost_transaction). Inside a transaction the server rolled
        #   everything back with the session: running anything again would
        #   commit a part of it, so it is ConnectionLost (DB.transaction
        #   rolls back, and the row the block wrote is gone);
        # * the loss is one the request cannot have run through
        #   (PacketIO#lost_unanswered?): writing the command failed, or the
        #   stream ended or reset, or the server's unprompted ERR (4031) was
        #   read, before any byte of an answer since checkout. Not a timeout
        #   (the server may still be running it), not a frame that does not
        #   decode, not a loss after the first answer byte.
        #
        # The risk taken: a server that read the command, ran it (autocommit)
        # and lost the session before sending its first answer byte (a crash,
        # a KILL landing between its commit and its OK) is indistinguishable
        # here from one that never read it, and a non-idempotent statement
        # (an INSERT without a key, `UPDATE ... SET n = n + 1`) is then
        # applied twice. The window is one statement's run on a session the
        # pool had idle, against the far more common session ended in the
        # pool (KILL, wait_timeout, failover), where nothing ran.
        def run_command(sql, binds, script)
          may_retry = @first_since_checkout && @transaction_depth == 0 && !@transaction_lost &&
                      !@protocol.server_in_transaction?
          @first_since_checkout = false
          @lost_unanswered = false
          begin
            attempt_command(sql, binds, script)
          rescue Cybertrain::DB::MySQL::ConnectionLost => e
            raise e unless may_retry && @lost_unanswered

            reopen_session
            attempt_command(sql, binds, script)
          end
        end

        # A new session to the same URL in place of the lost one, set as
        # #initialize sets it; a failure leaves the connection closed and
        # raises (a server still unreachable is ConnectionLost).
        def reopen_session
          io = open_packet_io(@url)
          @stream = io.packet_stream
          @protocol = MySQL::Protocol.new(io)
          @statements = MySQL::StatementCache.new(@protocol)
          @transaction_depth = 0
          @transaction_lost = false
          @closed = false
          begin
            exec_script(SESSION_SETTINGS)
          rescue StandardError => e
            close
            raise e
          end
          nil
        end

        # One command: a prepared statement (`script` false) or
        # COM_QUERY (true). Keeps changes and last_insert_id from an OK
        # answer. Every error leaves with the statement appended, in its own
        # class; one that leaves the stream out of step closes the connection
        # first and is ConnectionLost (see the header). The rescue clauses
        # name each class in full (NOTES rule 70) and tell the errors apart
        # (rule 47).
        def attempt_command(sql, binds, script)
          in_transaction = @protocol.server_in_transaction?
          begin
            result = script ? @protocol.query(sql) : prepared_result(sql, binds)
          rescue Cybertrain::DB::MySQL::ConnectionLost => e
            @lost_unanswered = @protocol.lost_unanswered?
            lose_connection
            raise ConnectionLost, Session.with_sql(e.message, sql)
          rescue Cybertrain::DB::MySQL::Net::Error => e
            lose_connection
            raise ConnectionLost, Session.with_sql(e.message, sql)
          rescue Cybertrain::DB::MySQL::UniqueViolation => e
            note_lost_transaction(in_transaction, sql)
            raise UniqueViolation, Session.with_sql(e.message, sql)
          rescue Cybertrain::DB::MySQL::ForeignKeyViolation => e
            note_lost_transaction(in_transaction, sql)
            raise ForeignKeyViolation, Session.with_sql(e.message, sql)
          rescue Cybertrain::DB::MySQL::Deadlock => e
            note_lost_transaction(in_transaction, sql)
            raise Deadlock, Session.with_sql(e.message, sql)
          rescue Cybertrain::DB::MySQL::LockTimeout => e
            note_lost_transaction(in_transaction, sql)
            raise LockTimeout, Session.with_sql(e.message, sql)
          rescue Cybertrain::DB::MySQL::Error => e
            if @protocol.exchange_pending?
              lose_connection
              raise ConnectionLost, Session.with_sql(e.message, sql)
            end
            note_lost_transaction(in_transaction, sql)
            raise Error, Session.with_sql(e.message, sql)
          rescue StandardError => e
            # Not the driver's own error (a bug, a runtime fault): the stream
            # is unusable if it struck part way through an answer.
            raise e unless @protocol.exchange_pending?

            lose_connection
            raise ConnectionLost, Session.with_sql("#{e.class.name}: #{e.message}", sql)
          end
          if result.names.empty?
            @changes = result.affected_rows
            @last_insert_id = result.last_insert_id if result.last_insert_id > 0
          end
          result
        end

        # A prepared statement's result, or COM_QUERY's for a statement the
        # server cannot prepare and that has no binds.
        def prepared_result(sql, binds)
          id = prepared_id(sql, binds.empty?)
          return @protocol.query(sql) if id < 0

          @protocol.execute_statement(id, binds)
        end

        # The cached statement id of sql, or -1 when the server refused to
        # prepare it as unsupported (1295) and it may run as a query instead.
        def prepared_id(sql, may_query)
          @statements.cached_statement_id(sql)
        rescue Cybertrain::DB::MySQL::Error => e
          raise e unless may_query && @protocol.last_error_code == UNSUPPORTED_PS && !@protocol.exchange_pending?

          -1
        end

        def self.with_sql(message, sql)
          "#{message} (sql: #{sql})"
        end

        # The stream is out of step or gone: closed, never used again. The
        # server rolls back what the session left open.
        def lose_connection
          @closed = true
          @statements.forget_statements
          Session.close_quietly(@stream)
          nil
        end

        # ROLLBACK for #abandon_transaction!, which must not raise. A lost
        # connection is closed.
        def send_rollback
          @protocol.query("ROLLBACK")
          nil
        rescue Cybertrain::DB::MySQL::ConnectionLost, Cybertrain::DB::MySQL::Net::Error
          lose_connection
        rescue Cybertrain::DB::MySQL::Error
          lose_connection if @protocol.exchange_pending?
          nil
        end

        # Raises instead of running sql when the application's transaction is
        # gone, as the SQLite Connection does (saeki-mototsune/CyberTrain#158):
        #
        # * @transaction_lost: a statement that started inside a transaction
        #   failed and the server rolled the transaction back
        #   (#note_lost_transaction). COMMIT and ROLLBACK end the lost
        #   transaction. A bare ROLLBACK has nothing left to do (true is
        #   returned); a ROLLBACK followed by more statements runs. A COMMIT
        #   is refused, after the flag is cleared: MySQL answers a COMMIT with
        #   nothing open with OK (SQLite refuses it), and the caller would be
        #   told its writes were committed, as #commit! explains.
        # * a depth above 0 while the server has no transaction open: the
        #   transaction #begin! opened is gone, however it went.
        #
        # #abandon_transaction! clears both. Returns false when sql may run.
        def refuse_if_transaction_gone(sql)
          if @transaction_lost
            if Session.ends_transaction?(sql)
              @transaction_lost = false
              return Session.rollback_statement?(sql) unless Session.commit_statement?(sql)
            end
            raise Error, Session.transaction_gone_message(sql)
          end
          return false if @transaction_depth == 0
          return false if @protocol.server_in_transaction?

          raise Error, Session.transaction_gone_message(sql)
        end

        # After sql failed with a server error: a statement that started
        # inside a transaction may have taken the transaction with it (a
        # deadlock rolls the whole of it back; most errors undo only their
        # own statement). The ERR packet carries no status flags, so a
        # COM_PING asks (errors are rare; a ping is one round trip). A failed
        # COMMIT or ROLLBACK is the application ending the transaction itself
        # and marks nothing. A ping that fails marks nothing either, and one
        # that left its answer unread (a timeout: the stream stays open, and
        # the late OK would be read as the next command's answer) closes the
        # connection here; the server rolls the transaction back with it.
        def note_lost_transaction(in_transaction, sql)
          return nil unless in_transaction
          return nil if Session.ends_transaction?(sql)
          unless @protocol.ping
            lose_connection if @protocol.exchange_pending?
            return nil
          end
          return nil if @protocol.server_in_transaction?

          @transaction_lost = true
          nil
        end

        def self.transaction_gone_message(sql)
          "the enclosing transaction is no longer open (MySQL rolled it back after an error, or a statement " \
            "committed it); the statement was not run (sql: #{sql})"
        end

        # The statements around a transaction are recognised by a small lexer
        # that reads SQL the way MySQL tokenizes it: whitespace, `#` and
        # `-- ` comments to the end of the line and `/* ... */` comments
        # separate tokens; a ";" inside a comment or a quoted string or name
        # does not end a statement; keywords are case-insensitive. Only the
        # first statement's leading keywords are read.

        # Whether the first statement of sql is COMMIT or ROLLBACK, each
        # optionally followed by WORK and nothing else: the statements that
        # end a transaction (ROLLBACK [WORK] TO a savepoint does not, nor
        # does anything longer).
        def self.ends_transaction?(sql)
          words = Session.statement_words(sql)
          Session.bare_keyword?(words, "COMMIT") || Session.bare_keyword?(words, "ROLLBACK")
        end

        # Whether the first statement of sql is COMMIT [WORK].
        def self.commit_statement?(sql)
          Session.bare_keyword?(Session.statement_words(sql), "COMMIT")
        end

        # A ROLLBACK and nothing else (comments, empty statements and a
        # trailing ";" allowed). A script that goes on after its ROLLBACK
        # runs, so what follows is never dropped silently.
        def self.rollback_statement?(sql)
          Session.bare_keyword?(Session.statement_words(sql), "ROLLBACK") && !Session.statement_follows?(sql)
        end

        # words is exactly [keyword] or [keyword, "WORK"].
        def self.bare_keyword?(words, keyword)
          return false if words.empty? || words[0] != keyword
          return true if words.size == 1

          words.size == 2 && words[1] == "WORK"
        end

        # Every word of the first statement, upcased, up to its ";" or the end
        # of sql. Empty when the statement holds anything but words.
        def self.statement_words(sql)
          s = sql.to_s
          words = Array.new(0) { "" }
          n = s.bytesize
          i = Session.skip_blank(s, 0)
          while i < n && s.getbyte(i) != 59 # ;
            return Array.new(0) { "" } unless Session.word_byte?(s.getbyte(i))

            start = i
            i += 1 while i < n && Session.word_byte?(s.getbyte(i))
            words << s.byteslice(start, i - start).to_s.upcase
            i = Session.skip_blank(s, i)
          end
          words
        end

        # Whether a statement follows the first one: anything but whitespace,
        # comments and empty statements after the first ";" outside a comment
        # or a quoted string or name.
        def self.statement_follows?(sql)
          s = sql.to_s
          n = s.bytesize
          i = 0
          while i < n
            i = Session.skip_blank(s, i)
            break if i >= n

            c = s.getbyte(i)
            if c == 59 # ;
              i = Session.skip_blank(s, i + 1)
              i = Session.skip_blank(s, i + 1) while i < n && s.getbyte(i) == 59
              return i < n
            elsif c == 39 || c == 34 || c == 96 # ' " `
              i = Session.skip_quoted(s, i, c)
            else
              i += 1
            end
          end
          false
        end

        # The index after whitespace and comments from i (s.bytesize at the
        # end): `#` to the end of the line, `--` followed by a blank (MySQL's
        # rule: `--x` is not a comment) to the end of the line, `/* */`.
        def self.skip_blank(s, i)
          n = s.bytesize
          while i < n
            c = s.getbyte(i)
            if c == 32 || (c >= 9 && c <= 13)
              i += 1
            elsif c == 35 || (c == 45 && i + 1 < n && s.getbyte(i + 1) == 45 && (i + 2 >= n || Session.blank_byte?(s.getbyte(i + 2))))
              i += 1
              i += 1 while i < n && s.getbyte(i) != 10
            elsif c == 47 && i + 1 < n && s.getbyte(i + 1) == 42 # /*
              i += 2
              i += 1 while i + 1 < n && !(s.getbyte(i) == 42 && s.getbyte(i + 1) == 47)
              i = i + 1 < n ? i + 2 : n
            else
              return i
            end
          end
          n
        end

        def self.blank_byte?(c)
          c == 32 || (c >= 0 && c <= 31)
        end

        # The index after the quoted token that opens at i and closes with
        # close: a doubled close quote is part of it, and in a ' or " string a
        # backslash escapes the next byte.
        def self.skip_quoted(s, i, close)
          n = s.bytesize
          i += 1
          while i < n
            c = s.getbyte(i)
            if c == 92 && close != 96 # \
              i += 2
            elsif c == close
              return i + 1 unless i + 1 < n && s.getbyte(i + 1) == close

              i += 2
            else
              i += 1
            end
          end
          n
        end

        def self.word_byte?(c)
          (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95
        end
      end
    end
  end
end
