# The MySQL adapter's Cybertrain::DB::Adapter (which adapter the program
# was built with, and what DB.connect is given) and Cybertrain::DB::Dialect
# (the SQL that differs from SQLite's; cybertrain/db/sqlite/dialect.rb is
# the SQLite one, method for method, with the same signatures and return
# types).
require "cybertrain/cast"
require "cybertrain/db/error"

module Cybertrain
  module DB
    # Cybertrain::DB::Adapter (MySQL). Chosen by the entry a program
    # requires (cybertrain/db/mysql); nothing branches on it at run time.
    module Adapter
      # What an application on MySQL is told when DATABASE_URL is empty:
      # the boot stops (Application#acquire_boot_resources, through
      # connect_target) before anything connects.
      MISSING_URL = "DATABASE_URL is not set (mysql://user:password@host:3306/name)"

      # "mysql" (SQLite: "sqlite"). Not `name` (spikes/NOTES.md rule 66).
      # @return [String]
      def self.adapter_name
        "mysql"
      end

      # What DB.connect opens for `config`: the server's URL,
      # config.database_url (from DATABASE_URL). An empty one stops the
      # boot with MISSING_URL; the URL itself is never in a message (its
      # faults are named by Url, without the password).
      # @param config [Cybertrain::Config]
      # @return [String]
      # @raise [Cybertrain::DB::Error] when config.database_url is empty
      def self.connect_target(config)
        url = config.database_url
        raise Error, MISSING_URL if url.empty?

        url
      end

      # What DB.connect_replica opens: config.database_replica_url ("" for
      # no replica).
      # @param config [Cybertrain::Config]
      # @return [String]
      def self.replica_target(config)
        config.database_replica_url
      end
    end

    # Cybertrain::DB::Dialect (MySQL 8.0.19 or later: the upserts use the
    # row alias of INSERT ... AS excluded ON DUPLICATE KEY UPDATE). Each
    # method is the SQLite Dialect's, with its signature and return type;
    # what the SQLite one does in SQLite's SQL this one does in MySQL's.
    #
    # The row alias is named `excluded`, so that the `excluded.c`
    # expressions Model.upsert's `update:` documents (SQLite's name for the
    # row the INSERT tried to write) read the same row here. MySQL's VALUES(c)
    # is deprecated since 8.0.20 and never used.
    #
    # The session counts found rows (CLIENT_FOUND_ROWS, Connection#changes):
    # an ON DUPLICATE KEY UPDATE that matches a row and changes nothing
    # affects 1 row, as an insert does, so no method here reads "was a row
    # written" from the affected-row count of an upsert alone.
    #
    # A `conn` is a Cybertrain::DB::Connection (the MySQL one), typed or
    # the boxed one a DB.with block receives: only its plain methods are
    # called (spikes/NOTES.md rule 67).
    module Dialect
      # The row alias of every upsert (see the module comment).
      ROW_ALIAS = "excluded"

      # "posts" -> "`posts`" (an embedded backtick is doubled).
      # @param name [String]
      # @return [String]
      def self.quote_ident(name)
        return "`#{name}`" unless name.include?("`")

        "`" + name.gsub("`", "``") + "`"
      end

      # The tail of an INSERT that updates `update_cols` from the inserted
      # row when it collides on a unique key: " AS excluded ON DUPLICATE KEY
      # UPDATE c = excluded.c, ..."; with no column, the colliding row is
      # left as it is (bulk_writes_upsert_tail). The text alone, with no
      # conflict target: a collision on any unique key of the table takes
      # the update. Model.upsert and upsert_all write theirs with
      # bulk_writes_upsert_sql, which checks the target and guards the
      # other unique keys.
      # @param conflict_cols [Array<String>]
      # @param update_cols [Array<String>]
      # @return [String]
      def self.upsert_tail(conflict_cols, update_cols)
        sets = Array.new(0) { "" }
        update_cols.each { |col| sets << "#{col} = #{ROW_ALIAS}.#{col}" }
        Dialect.bulk_writes_upsert_tail(conflict_cols, sets)
      end

      # Whether an INSERT can end in RETURNING: not on MySQL. insert_all's
      # `returning:` reads the rows back in the same transaction
      # (Model.bulk_select_returned).
      # @return [Boolean]
      def self.returning?
        false
      end

      # The tables of the connected database, by name (the application's
      # and the framework's; MySQL keeps its own in other schemas).
      # @param conn [Cybertrain::DB::Connection]
      # @return [Array<String>]
      def self.table_names(conn)
        rows = conn.execute("SELECT table_name AS name FROM information_schema.tables " \
                            "WHERE table_schema = DATABASE() AND table_type = 'BASE TABLE' ORDER BY table_name")
        Dialect.names_of(rows)
      end

      # The "name" cell of each row, as Strings.
      # @param rows [Array<Hash{String => Object}>]
      # @return [Array<String>]
      def self.names_of(rows)
        names = Array.new(0) { "" }
        rows.each { |r| names << Cybertrain::Cast.str(r["name"]) }
        names
      end

      # Whether the table exists (read without creating anything): a base
      # table, as table_names lists them, not a view.
      # @param conn [Cybertrain::DB::Connection]
      # @param name [String]
      # @return [Boolean]
      def self.table_exists?(conn, name)
        rows = conn.execute("SELECT 1 AS n FROM information_schema.tables " \
                            "WHERE table_schema = DATABASE() AND table_name = ? AND table_type = 'BASE TABLE'", [name])
        !rows.empty?
      end

      # The table's column names in declaration order ([] for no table).
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @return [Array<String>]
      def self.column_names(conn, table)
        rows = conn.execute("SELECT column_name AS name FROM information_schema.columns " \
                            "WHERE table_schema = DATABASE() AND table_name = ? ORDER BY ordinal_position", [table])
        Dialect.names_of(rows)
      end

      # A cheap SELECT that answers one row while the server is there.
      # @return [String]
      def self.health_query
        "SELECT 1 AS n"
      end

      # Foreign key checks off for this session.
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      def self.foreign_keys_off(conn)
        conn.execute("SET FOREIGN_KEY_CHECKS = 0")
        nil
      end

      # Foreign key checks on again.
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      def self.foreign_keys_on(conn)
        conn.execute("SET FOREIGN_KEY_CHECKS = 1")
        nil
      end

      # Ids start again at 1 in `tables` (rows already deleted): an ALTER
      # TABLE, which MySQL takes as the lowest value above the table's
      # largest id, for each table whose next id is above 1 (Test::Database
      # clears every table between two tests, and most of them have not
      # moved). The next ids are read in one query, live from the engine
      # (information_schema_stats_expiry 0 for it: the server otherwise
      # answers a cached value). DDL: it commits an open transaction.
      # @param conn [Cybertrain::DB::Connection]
      # @param tables [Array<String>]
      # @return [nil]
      def self.reset_sequences(conn, tables)
        return nil if tables.empty?

        marks = Array.new(tables.size) { "?" }.join(", ")
        binds = Cybertrain::Cast.empty_binds
        tables.each { |t| binds << t }
        conn.execute("SET SESSION information_schema_stats_expiry = 0")
        rows = conn.execute("SELECT table_name AS name FROM information_schema.tables WHERE table_schema = DATABASE() " \
                            "AND auto_increment > 1 AND table_name IN (#{marks})", binds)
        conn.execute("SET SESSION information_schema_stats_expiry = DEFAULT")
        Dialect.names_of(rows).each do |table|
          quoted = Dialect.quote_ident(table)
          conn.exec_script("ALTER TABLE #{quoted} AUTO_INCREMENT = 1")
        end
        nil
      end

      # Nothing: an INSERT with an id of its own moves the table's counter
      # past it. For a database whose counter does not notice one.
      # @return [nil]
      def self.sync_sequences(conn)
        nil
      end

      # The foreign keys of the database (or of one table, when `table` is
      # not ""), one row each with "t" (the table), "c" (the column), "p"
      # (the parent table), "r" (the parent's column) and "i" (1 when the
      # table has an integer `id` column to name its rows by, else 0), in
      # table and constraint order: one query, whatever the number of
      # foreign keys.
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @return [Array<Hash{String => Object}>]
      def self.foreign_key_columns(conn, table)
        sql = +"SELECT k.table_name AS t, k.column_name AS c, k.referenced_table_name AS p, " \
               "k.referenced_column_name AS r, " \
               "IF(EXISTS (SELECT 1 FROM information_schema.columns ic WHERE ic.table_schema = k.table_schema " \
               "AND ic.table_name = k.table_name AND ic.column_name = 'id' " \
               "AND ic.data_type IN ('tinyint', 'smallint', 'mediumint', 'int', 'bigint')), 1, 0) AS i " \
               "FROM information_schema.key_column_usage k " \
               "WHERE k.table_schema = DATABASE() AND k.referenced_table_name IS NOT NULL"
        binds = Cybertrain::Cast.empty_binds
        unless table.empty?
          sql << " AND k.table_name = ?"
          binds << table
        end
        sql << " ORDER BY k.table_name, k.constraint_name, k.ordinal_position"
        conn.execute(sql, binds)
      end

      # The rows of `table` whose `column` names no row of `parent` (by
      # `ref`), at most `limit`: each with "v", the value, and, when
      # `with_id`, "id", in id order. A table without an integer id column
      # (create_table ..., id: false, or a uuid id) is read by the foreign
      # key column alone, in its order.
      # @param conn [Cybertrain::DB::Connection]
      # @return [Array<Hash{String => Object}>]
      def self.orphan_rows(conn, table, column, parent, ref, limit, with_id)
        t = Dialect.quote_ident(table)
        c = Dialect.quote_ident(column)
        p = Dialect.quote_ident(parent)
        r = Dialect.quote_ident(ref)
        id = with_id ? "ch.`id` AS id, " : ""
        order = with_id ? "ch.`id`" : "ch.#{c}"
        conn.execute("SELECT #{id}ch.#{c} AS v FROM #{t} ch LEFT JOIN #{p} pa ON pa.#{r} = ch.#{c} " \
                     "WHERE ch.#{c} IS NOT NULL AND pa.#{r} IS NULL ORDER BY #{order} LIMIT #{limit}")
      end

      # The rows that name a missing parent, at most `limit` per foreign
      # key, each described in foreign_key_violation's words (`short`
      # false) or in migrator_foreign_key_check's (`short` true).
      # @param conn [Cybertrain::DB::Connection]
      # @param limit [Integer]
      # @param short [Boolean]
      # @return [Array<String>]
      def self.orphan_descriptions(conn, limit, short)
        found = Array.new(0) { "" }
        Dialect.foreign_key_columns(conn, "").each do |fk|
          table = Cybertrain::Cast.str(fk["t"])
          column = Cybertrain::Cast.str(fk["c"])
          parent = Cybertrain::Cast.str(fk["p"])
          with_id = Cybertrain::Cast.int(fk["i"]) == 1
          rows = Dialect.orphan_rows(conn, table, column, parent, Cybertrain::Cast.str(fk["r"]), limit, with_id)
          rows.each do |r|
            value = Cybertrain::Cast.str(r["v"])
            id = Cybertrain::Cast.str(r["id"])
            text = "#{table} row with #{column} #{value}, which names no row of #{parent}"
            text = "#{table} row with id #{id} has #{column} #{value}, which names no row of #{parent}" if with_id
            text = "#{table} row with #{column} #{value} -> #{parent}" if short
            text = "#{table} row #{id} -> #{parent}" if short && with_id
            found << text
          end
          break if !short && !found.empty?
        end
        found
      end

      # "" when no row names a missing parent, else the first such row as
      # "<table> row with id <id> has <column> <value>, which names no row
      # of <parent>" (the SQLite Dialect's text), or, in a table without an
      # id column, "<table> row with <column> <value>, which names no row of
      # <parent>". Either ends in the parent's name, which
      # Test::Database.violation_parent reads. MySQL has no
      # foreign_key_check: each foreign key is joined to its parent.
      # @param conn [Cybertrain::DB::Connection]
      # @return [String]
      def self.foreign_key_violation(conn)
        found = Dialect.orphan_descriptions(conn, 1, false)
        return "" if found.empty?

        found[0]
      end

      # Whether DDL rolls back with its transaction: no, each DDL statement
      # commits the open transaction.
      # @return [Boolean]
      def self.transactional_ddl?
        false
      end

      # The statements a migration operation that does not read the live
      # schema runs (MySQL::DDL.statements): every kind but the rebuild
      # ones (migrator_rebuild). A partial index raises DB::Error
      # "partial indexes (where:) are not supported on MySQL".
      # @param op [Cybertrain::Migration::Operation]
      # @return [Array<String>]
      def self.ddl_statements(op)
        Cybertrain::DB::MySQL::DDL.statements(op)
      end

      # The CREATE TABLE of the Migrator's schema_migrations, when there
      # is none (a VARCHAR key: MySQL keys no TEXT without a prefix length).
      # @return [String]
      def self.migrator_schema_migrations_sql
        "CREATE TABLE IF NOT EXISTS schema_migrations (version VARCHAR(255) NOT NULL PRIMARY KEY)" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # Whether processes sharing this database may run on other hosts:
      # yes, so SharedClock (D171) reads the server's clock, which every
      # host then compares times with. SQLite: false.
      # @return [Boolean]
      def self.shared_clock?
        true
      end

      # The current time as Integer epoch microseconds (UTC), in SQL: the
      # session's time zone is +00:00, so UNIX_TIMESTAMP reads NOW(6) as UTC.
      # @return [String]
      def self.now_epoch_usec_sql
        "CAST(UNIX_TIMESTAMP(NOW(6)) * 1000000 AS SIGNED)"
      end

      # --- Relation ---------------------------------------------------------

      # The Float sum of `arg` (`expr` or `DISTINCT expr`), 0.0 over no rows
      # or only NULLs (SQLite's TOTAL): the DOUBLE 0e0 makes the COALESCE a
      # DOUBLE, never a DECIMAL.
      # @param arg [String]
      # @return [String]
      def self.relation_float_total(arg)
        "COALESCE(SUM(#{arg}), 0e0)"
      end

      # The alias a derived table (`FROM (SELECT ...)`) takes: MySQL
      # requires one (error 1248). SQLite: "".
      # @return [String]
      def self.relation_subquery_alias
        " AS cybertrain_sub"
      end

      # The ESCAPE clause of where_like's LIKE: the escape character is a
      # backslash, which a MySQL string literal writes doubled. SQLite:
      # " ESCAPE '\'".
      # @return [String]
      def self.relation_like_escape
        " ESCAPE '\\\\'"
      end

      # Whether a backslash escapes the character after it in a string
      # literal: yes, as relation_like_escape relies on. SQLite: no.
      # @return [Boolean]
      def self.relation_backslash_escapes?
        true
      end

      # `text` as a string literal: quoted, each `'` and each backslash
      # doubled. SQLite: the `'` alone.
      # @param text [String]
      # @return [String]
      # @raise [ArgumentError] on a NUL character, which would end the SQL
      def self.sanitize_quote(text)
        raise ArgumentError, "sanitize_sql_array: a String with a NUL character" if text.include?("\0")

        "'" + text.gsub("\\") { "\\\\" }.gsub("'", "''") + "'"
      end

      # Whether a comment to the end of the line starts with the byte `b`,
      # followed by `after` and `third` (a newline at the end of the text):
      # at `#`, and at `--` before a space or a control character
      # (`5--?` subtracts). SQLite: at any `--`.
      # @return [Boolean]
      def self.relation_line_comment?(b, after, third)
        b == 35 || (b == 45 && after == 45 && third <= 32)
      end

      # Whether `?1` is a parameter that names its bind by its place: no.
      # SQLite: yes.
      # @return [Boolean]
      def self.relation_numbered_parameters?
        false
      end

      # The LIMIT that means none, for an OFFSET (MySQL takes OFFSET only
      # after a LIMIT): the largest it accepts. SQLite: "-1".
      # @return [String]
      def self.relation_no_limit
        "18446744073709551615"
      end

      # The locking clause a relation's `lock` adds to its SELECT, as given
      # (" FOR UPDATE" for `lock` / `lock(true)`). SQLite: none (D147).
      # @param clause [String]
      # @return [String]
      def self.relation_lock(clause)
        clause
      end

      # What `id IN (...)` holds to name the ids of the windowed SELECT
      # `window` (update_all / delete_all with a limit or offset): the
      # window as a derived table, since MySQL refuses a LIMIT in an IN
      # subquery (error 1235) and a subquery on the table being changed
      # (error 1093), but not a derived table of it. SQLite: `window`.
      # @param id [String]
      # @param window [String]
      # @return [String]
      def self.relation_window_ids(id, window)
        "SELECT #{id} FROM (#{window}) AS cybertrain_sub"
      end

      # What an ORDER BY term says after its direction so that NULL sorts
      # before every value: nothing, since it does here.
      # @param descending [Boolean]
      # @return [String]
      def self.relation_nulls_first(descending)
        ""
      end

      # An ORDER BY term with its NULLs at one end: `expr` and its direction
      # ("", " ASC" or " DESC") behind whether it is NULL, since MySQL has
      # no NULLS FIRST or NULLS LAST, which SQLite writes.
      # @param expr [String]
      # @param direction [String]
      # @param first [Boolean]
      # @return [String]
      def self.relation_order_nulls(expr, direction, first)
        "#{expr} IS #{first ? "NOT " : ""}NULL, #{expr}#{direction}"
      end

      # Whether a value read from a keyset cursor may be compared with a
      # column of type `type` (Relation#column_type). A cursor is not
      # signed, and MySQL raises for a text that is no date beside a DATE or
      # DATETIME column (error 1525) and the driver for a non-finite Float,
      # which would make a forged one a 500 (D196). Its own cells are
      # "YYYY-MM-DD" and "YYYY-MM-DD HH:MM:SS.ffffff". SQLite: true.
      # @param type [Symbol]
      # @param value [Object] nil, Integer, Float or String
      # @return [Boolean]
      def self.relation_cursor_value?(type, value)
        case value
        when Float then value.finite? && (type == :float || type == :decimal || type == :unknown)
        when Integer then type != :date && type != :datetime && type != :string && type != :text
        when String
          case type
          when :date then !Cybertrain::Cast.parse_date(value).nil?
          when :datetime
            value.bytesize == 26 && value.getbyte(10) == 32 && !Cybertrain::Cast.parse_time(value).nil?
          when :string, :text, :unknown then true
          else false
          end
        else true
        end
      end

      # --- Model bulk writes --------------------------------------------------

      # The tail of an upsert as text alone: " AS excluded ON DUPLICATE KEY
      # UPDATE <assignments>" (each "`c` = <expr>", where excluded.c is the
      # value the INSERT tried to write). With no assignment the colliding
      # row is left as it is: " ON DUPLICATE KEY UPDATE <first conflict col>
      # = <first conflict col>" (a column set to itself; MySQL has no DO
      # NOTHING), without the alias, beside which the bare column would be
      # ambiguous (error 1052). For the same reason an assignment's
      # expression names the table's own column qualified by the table
      # (`calls = stats.calls + excluded.calls`). It has no conflict target
      # (MySQL has none): Model.upsert and upsert_all write theirs with
      # bulk_writes_upsert_sql, which adds what they need.
      # @param conflict_cols [Array<String>] quoted
      # @param assignments [Array<String>]
      # @return [String]
      # @raise [ArgumentError] with no assignment and no conflict column
      def self.bulk_writes_upsert_tail(conflict_cols, assignments)
        if assignments.empty?
          raise ArgumentError, "an upsert needs a conflict column" if conflict_cols.empty?

          first = conflict_cols[0]
          return " ON DUPLICATE KEY UPDATE #{first} = #{first}"
        end

        set_list = assignments.join(", ")
        " AS #{ROW_ALIAS} ON DUPLICATE KEY UPDATE #{set_list}"
      end

      # --- Upserts: the conflict target MySQL does not have -------------------
      #
      # SQLite's `ON CONFLICT (cols)` names the unique index whose collision
      # takes the update; a collision on any other unique key raises, and a
      # target that is no unique index is refused. MySQL's ON DUPLICATE KEY
      # UPDATE takes a collision on any unique key of the table. So that
      # Model.upsert and upsert_all answer what they answer on SQLite:
      #
      # - the target must be exactly the columns of the primary key or of
      #   one unique index (in any order), else DB::Error before anything
      #   runs (upsert_unique_keys reads the table's unique keys once per
      #   table and connect; upsert_target_key compares);
      # - where the table has another unique key a row could collide on
      #   (any unique index, or the primary key unless it is an
      #   AUTO_INCREMENT id the rows do not supply), every assignment is
      #   guarded by the target: it takes its expression only when the row
      #   found has the inserted row's target values, and the first
      #   assignment, for a row found on another key, evaluates UUID_TO_BIN
      #   of UPSERT_GUARD, whose error 1411 fails the statement (InnoDB
      #   rolls the statement back, so nothing of it is written);
      #   bulk_writes_execute raises it as DB::UniqueViolation, as SQLite
      #   raises its UNIQUE constraint failure. The guard's argument names a
      #   column of the row found (LEFT(col, 0): `col IS NULL` on a NOT
      #   NULL column is folded to a constant, and the server then raised
      #   at PREPARE), so it is evaluated only for that row. When a row
      #   collides on the target and on another key at once, MySQL takes
      #   the key it checks first (the primary key, then the unique
      #   indexes in order): a raise where SQLite may update the
      #   target's row, never a write to a row the target does not name;
      # - Model.upsert answers 1 or 0 (bulk_writes_upsert_count). The
      #   affected-row count cannot: under CLIENT_FOUND_ROWS it is 1 for an
      #   insert, 2 for an updated row and 1 for a row found and left as it
      #   is. An empty `update` (DO NOTHING) marks the row it leaves through
      #   LAST_INSERT_ID(UPSERT_SKIP_MARK), the statement's insert id when
      #   no row was inserted; an inserted row's insert id is its own
      #   AUTO_INCREMENT id (or 0), never the mark unless that id is
      #   2**63 - 1.
      #
      # Assignments to target columns go last, so that every guard before
      # them reads the row found as it was (MySQL assigns left to right).

      # What the guard's UUID_TO_BIN is given: its error 1411 quotes it.
      UPSERT_GUARD = "cybertrain: upsert collided on another unique key"

      # The insert id of a DO NOTHING upsert that left a row (see above).
      UPSERT_SKIP_MARK = 9_223_372_036_854_775_807

      # table => its unique keys (upsert_unique_keys), for the connect
      # @upsert_keys_generation names (DB.generation): module-level ivars
      # (spikes/NOTES.md rule 18), read and written under UPSERT_KEYS_LOCK
      # (rule 57: shared mutable state is synchronized).
      @upsert_keys = { "" => [""] }
      @upsert_keys.delete("")
      @upsert_keys_generation = 0
      UPSERT_KEYS_LOCK = Mutex.new

      # Forgets every table's unique keys: the Migrator calls it after a
      # version, whose DDL may have changed them. Keys read before another
      # process changed the schema are kept until this process connects
      # again or migrates.
      # @return [nil]
      def self.forget_schema_cache
        UPSERT_KEYS_LOCK.synchronize { @upsert_keys.clear }
        nil
      end

      # The unique keys of `table`, each "<kind>:<col>\u001f<col>..." in key
      # order, the primary key first: kind "A" for a one-column
      # AUTO_INCREMENT primary key, "P" for another primary key, "U" for a
      # unique index; a key part that is an expression is "(expression)".
      # Read once per table and connect; `fresh` reads again.
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @param fresh [Boolean]
      # @return [Array<String>]
      def self.upsert_unique_keys(conn, table, fresh)
        generation = Cybertrain::DB.generation
        cached = Array.new(0) { "" }
        found = false
        UPSERT_KEYS_LOCK.synchronize do
          if @upsert_keys_generation != generation
            @upsert_keys.clear
            @upsert_keys_generation = generation
          end
          if !fresh && @upsert_keys.key?(table)
            cached = @upsert_keys[table]
            found = true
          end
        end
        return cached if found

        rows = conn.execute("SELECT s.index_name AS name, s.column_name AS col, c.extra AS extra " \
                            "FROM information_schema.statistics s LEFT JOIN information_schema.columns c " \
                            "ON c.table_schema = s.table_schema AND c.table_name = s.table_name " \
                            "AND c.column_name = s.column_name " \
                            "WHERE s.table_schema = DATABASE() AND s.table_name = ? AND s.non_unique = 0 " \
                            "ORDER BY s.index_name <> 'PRIMARY', s.index_name, s.seq_in_index", [table])
        keys = Array.new(0) { "" }
        name = ""
        parts = Array.new(0) { "" }
        auto = false
        rows.each do |r|
          index = Cybertrain::Cast.str(r["name"])
          if !parts.empty? && index != name
            keys << Dialect.upsert_key_text(name, parts, auto)
            parts = Array.new(0) { "" }
            auto = false
          end
          name = index
          col = Cybertrain::Cast.str_or_nil(r["col"])
          parts << (col.nil? ? "(expression)" : col)
          auto = true if Cybertrain::Cast.str(r["extra"]).include?("auto_increment")
        end
        keys << Dialect.upsert_key_text(name, parts, auto) unless parts.empty?
        UPSERT_KEYS_LOCK.synchronize { @upsert_keys[table] = keys } unless keys.empty?
        keys
      end

      # One entry of upsert_unique_keys.
      # @return [String]
      def self.upsert_key_text(index, parts, auto)
        kind = "U"
        kind = parts.size == 1 && auto ? "A" : "P" if index == "PRIMARY"
        joined = parts.join("\u001f")
        "#{kind}:#{joined}"
      end

      # The columns of an upsert_unique_keys entry.
      # @return [Array<String>]
      def self.upsert_key_columns(key)
        key[2, key.size - 2].split("\u001f")
      end

      # The entry of `keys` whose columns are `targets` (in any order), ""
      # for none.
      # @return [String]
      def self.upsert_target_key(keys, targets)
        wanted = targets.sort
        keys.each do |key|
          return key if Dialect.upsert_key_columns(key).sort == wanted
        end
        ""
      end

      # Whether a row of `columns` can collide on a unique key of `keys`
      # other than `target`: any unique index, or a primary key but an
      # AUTO_INCREMENT id the rows do not supply.
      # @return [Boolean]
      def self.upsert_other_key?(keys, target, columns)
        keys.each do |key|
          next if key == target
          next if key.start_with?("A:") && !columns.include?(Dialect.upsert_key_columns(key)[0])

          return true
        end
        false
      end

      # The tail of Model.upsert's statement (`mark` true) or of
      # upsert_all's (`mark` false), after its VALUES: the ON DUPLICATE KEY
      # UPDATE that sets `set_cols` (column names) to `set_exprs` (SQL, at
      # the same positions) on a collision on `targets`, or leaves the row
      # with none, as the section notes above say: the target checked
      # against `table`'s unique keys, the assignments guarded where a row
      # of `columns` (the INSERT's columns) can collide on another key, and,
      # with `mark`, a row an empty update leaves marked. SQLite: ON
      # CONFLICT (targets) DO UPDATE SET ... / DO NOTHING.
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @param columns [Array<String>]
      # @param targets [Array<String>]
      # @param set_cols [Array<String>]
      # @param set_exprs [Array<String>]
      # @param mark [Boolean]
      # @return [String]
      # @raise [Cybertrain::DB::Error] when `targets` is not exactly the
      #   primary key or a unique index of `table`
      def self.bulk_writes_upsert_sql(conn, table, columns, targets, set_cols, set_exprs, mark)
        # A row without an id has a new one, which collides with none: a
        # plain INSERT, which another unique key may still refuse.
        return "" if targets == ["id"] && !columns.include?("id")

        keys = Dialect.upsert_unique_keys(conn, table, false)
        target = Dialect.upsert_target_key(keys, targets)
        if target == ""
          keys = Dialect.upsert_unique_keys(conn, table, true)
          target = Dialect.upsert_target_key(keys, targets)
        end
        # A table that is not there is the INSERT's own error.
        if target == "" && (!keys.empty? || Dialect.table_exists?(conn, table))
          list = targets.join(", ")
          message = "upsert: #{list} is not the primary key or a unique index of #{table} (MySQL has no conflict " \
                    "target: conflict: / unique_by: must name exactly the columns of one)"
          raise Error, message
        end
        guarded = target != "" && Dialect.upsert_other_key?(keys, target, columns)
        Dialect.upsert_tail_sql(table, targets, set_cols, set_exprs, mark, guarded)
      end

      # bulk_writes_upsert_sql's text, once the target is known good.
      # @return [String]
      def self.upsert_tail_sql(table, targets, set_cols, set_exprs, mark, guarded)
        qt = Dialect.quote_ident(table)
        first = Dialect.quote_ident(targets[0])
        terms = Array.new(0) { "" }
        targets.each do |name|
          col = Dialect.quote_ident(name)
          terms << "#{qt}.#{col} <=> #{ROW_ALIAS}.#{col}"
        end
        match = terms.join(" AND ")
        raising = "UUID_TO_BIN(CONCAT('#{UPSERT_GUARD}', COALESCE(LEFT(#{qt}.#{first}, 0), ''))) IS NULL"
        if set_cols.empty?
          kept = guarded ? "#{qt}.#{first}" : first
          kept = "IF(LAST_INSERT_ID(#{UPSERT_SKIP_MARK}) > 0, #{kept}, #{kept})" if mark
          return " ON DUPLICATE KEY UPDATE #{first} = #{kept}" unless guarded

          return " AS #{ROW_ALIAS} ON DUPLICATE KEY UPDATE #{first} = " \
                 "CASE WHEN #{match} THEN #{kept} WHEN #{raising} THEN #{qt}.#{first} ELSE #{qt}.#{first} END"
        end

        sets = Array.new(0) { "" }
        unless guarded
          set_cols.each_with_index { |name, i| sets << "#{Dialect.quote_ident(name)} = #{set_exprs[i]}" }
          return Dialect.bulk_writes_upsert_tail([first], sets)
        end

        order = Array.new(0) { 0 }
        set_cols.each_with_index { |name, i| order << i unless targets.include?(name) }
        set_cols.each_with_index { |name, i| order << i if targets.include?(name) }
        order.each do |i|
          col = Dialect.quote_ident(set_cols[i])
          expr = set_exprs[i]
          set = "#{col} = IF(#{match}, #{expr}, #{qt}.#{col})"
          if sets.empty?
            set = "#{col} = CASE WHEN #{match} THEN #{expr} WHEN #{raising} THEN #{qt}.#{col} ELSE #{qt}.#{col} END"
          end
          sets << set
        end
        Dialect.bulk_writes_upsert_tail([first], sets)
      end

      # Runs one statement of Model.upsert or upsert_all: a collision the
      # guard caught (UPSERT_GUARD's error) raised as DB::UniqueViolation,
      # any other error as it came. SQLite: conn.execute.
      # @param conn [Cybertrain::DB::Connection]
      # @param sql [String]
      # @param binds [Array]
      # @return [Array<Hash{String => Object}>]
      # @raise [Cybertrain::DB::UniqueViolation] on a collision on a unique
      #   key other than the conflict target
      def self.bulk_writes_execute(conn, sql, binds)
        conn.execute(sql, binds)
      rescue Cybertrain::DB::Error => e
        raise e unless e.message.include?(UPSERT_GUARD)

        message = "upsert: a row collides with an existing row on a unique key other than the conflict target, " \
                  "and nothing was written (SQLite: UNIQUE constraint failed): #{e.message}"
        raise UniqueViolation, message
      end

      # Runs Model.upsert's statement and answers the rows it wrote, as
      # SQLite counts them: 1 for a row inserted or updated, 0 for a row an
      # empty update (`skips`) left as it was (see the section notes).
      # @param conn [Cybertrain::DB::Connection]
      # @param sql [String]
      # @param binds [Array]
      # @param skips [Boolean]
      # @return [Integer]
      def self.bulk_writes_upsert_count(conn, sql, binds, skips)
        conn.forget_last_insert_id
        Dialect.bulk_writes_execute(conn, sql, binds)
        return conn.changes > 0 ? 1 : 0 unless skips
        return 1 unless conn.last_insert_id == UPSERT_SKIP_MARK

        conn.forget_last_insert_id
        0
      end

      # The tail of Model.insert_all: a row that collides on any unique key
      # is left as it is (not INSERT IGNORE, which would also turn a NOT
      # NULL or a range error into a warning).
      # @param key [String] the name of the primary key
      # @return [String]
      def self.bulk_writes_ignore_tail(key)
        quoted = Dialect.quote_ident(key)
        " ON DUPLICATE KEY UPDATE #{quoted} = #{quoted}"
      end

      # MySQL has no RETURNING (returning? is false): "".
      # @param columns [Array<String>]
      # @return [String]
      def self.bulk_writes_returning_tail(columns)
        ""
      end

      # Before a bulk INSERT whose rows are read back by their ids: the
      # session's LAST_INSERT_ID() set to 0, so bulk_writes_first_insert_id
      # tells "this INSERT made no id" from an earlier statement's id.
      # SQLite: nothing (its RETURNING answers the rows).
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      def self.bulk_writes_mark_insert_id(conn)
        conn.execute("SELECT LAST_INSERT_ID(0) AS n")
        nil
      end

      # The AUTO_INCREMENT id of the first row the last INSERT made, 0 when
      # it made none since bulk_writes_mark_insert_id. The ids one INSERT
      # makes are consecutive, in the order of its rows (InnoDB allocates a
      # multi-row INSERT's ids at once, innodb_autoinc_lock_mode=2
      # included).
      # @param conn [Cybertrain::DB::Connection]
      # @return [Integer]
      def self.bulk_writes_first_insert_id(conn)
        rows = conn.execute("SELECT LAST_INSERT_ID() AS n")
        return 0 if rows.empty?

        Cybertrain::Cast.int(rows[0]["n"])
      end

      # How far apart the ids one INSERT makes are: the session's
      # auto_increment_increment (1 but where a replicated set-up spreads
      # the ids of its writers: group replication in multi-primary mode,
      # Galera). SQLite: 1.
      # @param conn [Cybertrain::DB::Connection]
      # @return [Integer]
      def self.bulk_writes_id_step(conn)
        rows = conn.execute("SELECT @@auto_increment_increment AS n")
        return 1 if rows.empty?

        step = Cybertrain::Cast.int(rows[0]["n"])
        step < 1 ? 1 : step
      end

      # --- The framework's own tables -------------------------------------------

      # The tables take MySQL::DDL's types for what SQLite's hold (its
      # header has the type table): an id BIGINT AUTO_INCREMENT, epoch
      # seconds BIGINT, flags and counters INT, free text MEDIUMTEXT. A text
      # column that is a key or in an index is a VARCHAR(255) (MySQL keys
      # no TEXT without a prefix length) where the framework writes it
      # (a job's kind and state, a lease, schedule or feed name); where an
      # application's data can make it longer (a cache key, a rate limit's
      # key, a job's concurrency key) it is a MEDIUMTEXT, as long as
      # SQLite's TEXT allows, keyed by its SHA-256 (a stored generated
      # column) and read through an index on its first 255 characters. The
      # indexes are in the CREATE TABLE (MySQL 8.0 has no CREATE INDEX IF
      # NOT EXISTS). A MEDIUMTEXT default is an expression, `DEFAULT ('')`,
      # the only default MySQL takes on one.
      #
      # A table created before the cache key and the concurrency key were
      # MEDIUMTEXT keeps VARCHAR(255) there, and works as it did, refusing
      # a longer key (error 1406): framework_table_install never alters a
      # table that exists. docs/compatibility.md has the ALTER TABLE
      # statements that bring one up to date.

      # Creates the framework's tables that are missing before a test's
      # transaction begins (D165): a CREATE TABLE inside it would commit it,
      # so {framework_table_install} refuses one there, and a feature first
      # used during a transactional test (the cache's rate-limit rows that
      # cybertrain/test_help clears before every test, a broadcast, a job)
      # would fail.
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      # @api private
      def self.prepare_test_transaction(conn)
        framework_table_install(conn, "cybertrain_jobs", job_table_sql)
        framework_table_install(conn, "cybertrain_job_slots", job_slot_table_sql)
        framework_table_install(conn, "cybertrain_cache", cache_table_sql)
        framework_table_install(conn, "cybertrain_leases", lease_table_sql)
        framework_table_install(conn, "cybertrain_messages", stream_table_sql)
        framework_table_install(conn, "cybertrain_schedules", timetable_table_sql)
        framework_table_install(conn, "cybertrain_feeds", feed_table_table_sql)
        nil
      end

      # Creates a framework table from `script` (its `<service>_table_sql`)
      # when `table` is missing. A CREATE TABLE commits the open transaction
      # in MySQL, even IF NOT EXISTS on a table that is there, so nothing is
      # run for a table that exists, and a missing one is refused inside a
      # transaction rather than committing the caller's work half way.
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @param script [String]
      # @return [nil]
      # @raise [Cybertrain::DB::Error] when the table is missing and a
      #   transaction is open
      def self.framework_table_install(conn, table, script)
        return nil if Dialect.table_exists?(conn, table)

        if conn.in_transaction?
          raise Error, "#{table} does not exist, and MySQL cannot create it inside a transaction (its DDL would " \
                       "commit the transaction): use the feature once outside a transaction first, or call its install!"
        end
        conn.exec_script(script)
        nil
      end

      # Job::Store's table.
      # @return [String]
      def self.job_table_sql
        "CREATE TABLE IF NOT EXISTS cybertrain_jobs (" \
          "id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, " \
          "kind VARCHAR(255) NOT NULL, " \
          "payload MEDIUMTEXT NOT NULL DEFAULT (''), " \
          "run_at BIGINT NOT NULL, " \
          "attempts INT NOT NULL DEFAULT 0, " \
          "last_error MEDIUMTEXT NOT NULL DEFAULT (''), " \
          "state VARCHAR(255) NOT NULL DEFAULT 'queued', " \
          "created_at BIGINT NOT NULL, " \
          "updated_at BIGINT NOT NULL, " \
          "claimed_by VARCHAR(255), " \
          "heartbeat_at BIGINT, " \
          "concurrency_key MEDIUMTEXT NOT NULL DEFAULT (''), " \
          "request_id VARCHAR(255) NOT NULL DEFAULT '', " \
          "queue VARCHAR(255) NOT NULL DEFAULT 'default', " \
          "priority BIGINT NOT NULL DEFAULT 0, " \
          "INDEX cybertrain_jobs_due (state, priority, run_at), " \
          "INDEX cybertrain_jobs_key (concurrency_key(255), state))" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # The indexes of job_table_sql for a table an older release made, whose
      # own two go. A CREATE INDEX commits the open transaction, so nothing is
      # run for a table that has them.
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      def self.job_indexes(conn)
        present = job_index_names(conn)
        add_job_index(conn, present, "cybertrain_jobs_due", "state, priority, run_at")
        add_job_index(conn, present, "cybertrain_jobs_key", "concurrency_key(255), state")
        %w[index_cybertrain_jobs_on_state_and_run_at cybertrain_jobs_state_kind_key].each do |name|
          conn.execute("DROP INDEX #{name} ON cybertrain_jobs") if present.include?(name)
        end
        nil
      end

      # The index of a worker that takes only some queues.
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      def self.job_queue_index(conn)
        add_job_index(conn, job_index_names(conn), "cybertrain_jobs_queue_due", "state, queue, priority, run_at")
      end

      def self.job_index_names(conn)
        rows = conn.execute("SELECT DISTINCT index_name AS name FROM information_schema.statistics " \
                            "WHERE table_schema = DATABASE() AND table_name = 'cybertrain_jobs'")
        Dialect.names_of(rows)
      end

      # Two workers may start at once: the second finds the index made.
      def self.add_job_index(conn, present, name, columns)
        return nil if present.include?(name)

        conn.execute("CREATE INDEX #{name} ON cybertrain_jobs (#{columns})")
        nil
      rescue Cybertrain::DB::Error => e
        raise e unless e.message.include?("Duplicate key name")

        nil
      end

      # A locking read that skips the rows other claims hold (D172): the
      # claimed row is read as committed and locked until the claim
      # commits, and a second claimer takes the next due row instead of
      # waiting for it, so claimers on several hosts claim side by side.
      # @return [String]
      def self.job_claim_lock
        " FOR UPDATE SKIP LOCKED"
      end

      # Whether Job::Store claims one candidate at a time (D172): yes. Row
      # locks with SKIP LOCKED let unlimited claims run side by side; a
      # limited kind's claims wait for one another on its slot row only.
      # SQLite: false.
      # @return [Boolean]
      def self.job_claim_by_slot?
        true
      end

      # The slot rows' table: one row per group of limited kinds, locked by
      # every claim in it while it counts a key's running rows, so no two
      # claims, on any host, take the key's last free slot.
      # @return [String]
      def self.job_slot_table_sql
        "CREATE TABLE IF NOT EXISTS cybertrain_job_slots (" \
          "kind VARCHAR(255) NOT NULL PRIMARY KEY)" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # Job::Store.install!: creates cybertrain_job_slots when missing.
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      def self.job_slot_install(conn)
        framework_table_install(conn, "cybertrain_job_slots", job_slot_table_sql)
      end

      # Creates the slot rows of `kinds` that are missing, each INSERT
      # IGNORE its own statement, outside any transaction (Job::Store runs
      # it before a claim's): inside one, two claims' INSERT IGNOREs of an
      # existing row would each hold a shared lock that the FOR UPDATE of
      # job_slot_lock must then upgrade, a deadlock between them.
      # @param conn [Cybertrain::DB::Connection]
      # @param kinds [Array<String>]
      # @return [nil]
      def self.job_slot_rows(conn, kinds)
        # A plain read first: an INSERT IGNORE of a row that exists takes a
        # shared lock on it, so it would wait while a claim holds the slot.
        present = Array.new(0) { "" }
        conn.execute("SELECT kind FROM cybertrain_job_slots").each { |r| present << Cybertrain::Cast.str(r["kind"]) }
        kinds.each do |kind|
          next if present.include?(kind)

          conn.execute("INSERT IGNORE INTO cybertrain_job_slots (kind) VALUES (?)", [kind])
        end
        nil
      end

      # Locks the slot row of `kind` (job_slot_rows created it) until the
      # caller's transaction ends. A second claim of the kind waits here
      # for the first one's COMMIT; its count of the running rows, the
      # transaction's first consistent read, comes after it.
      # @param conn [Cybertrain::DB::Connection]
      # @param kind [String]
      # @return [nil]
      def self.job_slot_lock(conn, kind)
        conn.execute("SELECT kind FROM cybertrain_job_slots WHERE kind = ? FOR UPDATE", [kind])
        nil
      end

      # Cache's table: a key of any length (see above), unique by its
      # SHA-256 (key_digest, which every upsert's ON DUPLICATE KEY finds),
      # read by `key` = ? through its prefix index; and an index on
      # expires_at, so that cache_prune's DELETE reads and locks only the
      # rows that have expired.
      # @return [String]
      def self.cache_table_sql
        "CREATE TABLE IF NOT EXISTS cybertrain_cache (" \
          "`key` MEDIUMTEXT NOT NULL, " \
          "key_digest BINARY(32) AS (UNHEX(SHA2(`key`, 256))) STORED NOT NULL PRIMARY KEY, " \
          "value MEDIUMTEXT NOT NULL, " \
          "expires_at BIGINT, " \
          "updated_at BIGINT NOT NULL, " \
          "INDEX index_cybertrain_cache_on_key (`key`(255)), " \
          "INDEX index_cybertrain_cache_on_expires_at (expires_at))" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # Lease's table.
      # @return [String]
      def self.lease_table_sql
        "CREATE TABLE IF NOT EXISTS cybertrain_leases (" \
          "name VARCHAR(255) NOT NULL PRIMARY KEY, " \
          "holder VARCHAR(255) NOT NULL, " \
          "expires_at BIGINT NOT NULL)" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # Stream's table and its (stream, id) index; a stream name is at most
      # 200 bytes.
      # @return [String]
      def self.stream_table_sql
        "CREATE TABLE IF NOT EXISTS cybertrain_messages (" \
          "id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, " \
          "stream VARCHAR(255) NOT NULL, " \
          "payload MEDIUMTEXT NOT NULL, " \
          "created_at BIGINT NOT NULL, " \
          "INDEX index_cybertrain_messages_on_stream_and_id (stream, id))" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # Whether cybertrain_messages rows become visible in id order: no. An
      # id is taken at the INSERT and the row is seen at the COMMIT, so two
      # broadcasts that commit out of id order are seen out of it (the
      # stream poller must not move its cursor past an id still in flight).
      # SQLite: true (one writer at a time).
      # @return [Boolean]
      def self.stream_ids_in_commit_order?
        false
      end

      # The state of a message id this process inserted inside a
      # transaction: 1 when its row is committed, 0 when it is gone (rolled
      # back, or pruned), -1 while the inserting transaction is open (its
      # row lock is held: a locking read with NOWAIT answers error 3572 at
      # once instead of waiting). For a connection outside a transaction
      # (the poller's), whose locking read keeps no lock. SQLite: 1.
      # @param conn [Cybertrain::DB::Connection]
      # @param id [Integer]
      # @return [Integer]
      def self.stream_message_state(conn, id)
        rows = conn.execute("SELECT id FROM cybertrain_messages WHERE id = ? FOR SHARE NOWAIT", [id])
        rows.empty? ? 0 : 1
      rescue Cybertrain::DB::Error => e
        raise e unless e.message.include?("(MySQL 3572,")

        -1
      end

      # Scheduler::Timetable's table.
      # @return [String]
      def self.timetable_table_sql
        "CREATE TABLE IF NOT EXISTS cybertrain_schedules (" \
          "name VARCHAR(255) NOT NULL PRIMARY KEY, " \
          "last_run_at BIGINT, " \
          "next_run_at BIGINT NOT NULL, " \
          "updated_at BIGINT NOT NULL)" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # WebSocket::FeedTable's table.
      # @return [String]
      def self.feed_table_table_sql
        "CREATE TABLE IF NOT EXISTS cybertrain_feeds (" \
          "name VARCHAR(255) NOT NULL PRIMARY KEY, " \
          "process VARCHAR(255), " \
          "connected INT, " \
          "started_at BIGINT NOT NULL, " \
          "last_activity_at BIGINT, " \
          "restarts INT, " \
          "updated_at BIGINT NOT NULL)" +
          Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
      end

      # --- Cache --------------------------------------------------------------

      # An expires_at of 0 is stored as NULL (never expires). `key` is a
      # reserved word in MySQL, so it is quoted everywhere.
      CACHE_WRITE_SQL = "INSERT INTO cybertrain_cache (`key`, value, expires_at, updated_at) " \
                        "VALUES (?, ?, NULLIF(?, 0), ?) AS excluded " \
                        "ON DUPLICATE KEY UPDATE value = excluded.value, " \
                        "expires_at = excluded.expires_at, updated_at = excluded.updated_at"

      # The test of CACHE_ADD_SQL's assignments: the row found has expired
      # (binds now). Each reads the old expires_at, so expires_at is
      # assigned last.
      CACHE_EXPIRED = "(cybertrain_cache.expires_at IS NOT NULL AND cybertrain_cache.expires_at < ?)"

      # write(unless_exist: true): one INSERT ... ON DUPLICATE KEY UPDATE
      # whose assignments keep a live row as it is and replace an expired
      # one (binds key, value, expires_at, now; then now for each of the
      # four tests). Its answer is a marker passed through LAST_INSERT_ID,
      # since `changes` (CLIENT_FOUND_ROWS) counts 1 both for a new row and
      # for a live row left alone: the new row's updated_at evaluates
      # LAST_INSERT_ID(1), and an existing row's evaluates LAST_INSERT_ID(1)
      # when it is replaced, LAST_INSERT_ID(2) when it is kept, after the
      # VALUES row's (the statement's insert id is the last one). A
      # duplicate key in an upsert is locked exclusively at once, so two
      # adds of one key, even inside transactions, queue on that lock: the
      # second reads the row as the first committed it. (A plain INSERT
      # whose 1062 was then followed by an UPDATE of the expired row took a
      # shared lock first and upgraded it: two such adds deadlocked.)
      CACHE_ADD_SQL = "INSERT INTO cybertrain_cache (`key`, value, expires_at, updated_at) " \
                      "VALUES (?, ?, NULLIF(?, 0), CAST(? AS SIGNED) + 0 * LAST_INSERT_ID(1)) AS excluded " \
                      "ON DUPLICATE KEY UPDATE " \
                      "value = IF(#{CACHE_EXPIRED}, excluded.value, cybertrain_cache.value), " \
                      "updated_at = IF(#{CACHE_EXPIRED}, excluded.updated_at, cybertrain_cache.updated_at) " \
                      "+ 0 * LAST_INSERT_ID(IF(#{CACHE_EXPIRED}, 1, 2)), " \
                      "expires_at = IF(#{CACHE_EXPIRED}, excluded.expires_at, cybertrain_cache.expires_at)"

      # The leading number of a cache value: its digits after spaces, with a
      # sign (NULL when it has none); its sign; its digits without leading
      # zeros (CACHE_INT_VALUE).
      CACHE_INT_TEXT = "REGEXP_SUBSTR(cybertrain_cache.value, '^ *[-+]?[0-9]+')"
      CACHE_INT_NEGATIVE = "(#{CACHE_INT_TEXT} LIKE '%-%')"
      CACHE_INT_DIGITS = "TRIM(LEADING '0' FROM REGEXP_SUBSTR(#{CACHE_INT_TEXT}, '[0-9]+'))"

      # A value read as an Integer as SQLite's CAST(value AS INTEGER) reads
      # it: its leading digits (after spaces, with a sign), 0 when it has
      # none, and past the BIGINT range the end it passed (SQLite
      # saturates). A plain CAST would refuse text that is not a number,
      # and a number past the range (error 1292), under the strict
      # sql_mode; so the digits are compared as text first. The lowest
      # BIGINT is written as -9223372036854775807 - 1, a BIGINT, where the
      # literal would be a DECIMAL.
      CACHE_INT_VALUE = "(CASE WHEN #{CACHE_INT_TEXT} IS NULL THEN 0 " \
                        "WHEN CHAR_LENGTH(#{CACHE_INT_DIGITS}) > 19 OR (CHAR_LENGTH(#{CACHE_INT_DIGITS}) = 19 " \
                        "AND #{CACHE_INT_DIGITS} > IF(#{CACHE_INT_NEGATIVE}, '9223372036854775808', " \
                        "'9223372036854775807')) " \
                        "THEN IF(#{CACHE_INT_NEGATIVE}, -9223372036854775807 - 1, 9223372036854775807) " \
                        "ELSE CAST(#{CACHE_INT_TEXT} AS SIGNED) END)"

      # What Cache.increment adds to the counter before it hands it to
      # LAST_INSERT_ID(expr), and takes off again: LAST_INSERT_ID is
      # BIGINT UNSIGNED, so a negative count would come back as 2**64 - n
      # (and the OK packet's insert id is read only up to 2**63 - 1). With
      # 2**62 added, every counter in -2**62 ... 2**62 - 1 passes as an id
      # in 0 ... 2**63 - 1. The lowest, -2**62, is id 0, which the
      # Connection does not take as an id, so cache_increment has it forget
      # the kept one first. A counter above that range is MySQL's BIGINT
      # out-of-range error; one below it is written, and its id (2**64 - n
      # as UNSIGNED) is past what the client reads, so the call raises
      # ConnectionLost (Cache.increment's doc).
      # (CACHE_INCREMENT_SQL writes it as a literal.)
      CACHE_COUNTER_OFFSET = 4_611_686_018_427_387_904

      # Binds key, by, expires_at (0: none given), now; then now, by, now,
      # now, expires_at for the CASEs and updated_at (positional binds: each
      # use is its own `?`). One statement, atomic under the row lock it
      # takes: a missing row starts at `by`, an expired one too (and loses
      # its old expiry); a live one adds `by`: `value = LAST_INSERT_ID(value
      # + ?)`, with CACHE_COUNTER_OFFSET added inside and taken off outside,
      # and the casts between the value's text and SIGNED. The new row's
      # value passes through LAST_INSERT_ID as well, so the statement's
      # insert id is the counter in both branches (the Connection keeps its
      # previous id when a statement reports 0). A given expiry replaces
      # the row's. expires_at is assigned last, so the value's CASE reads
      # the old expiry.
      CACHE_INCREMENT_SQL = "INSERT INTO cybertrain_cache (`key`, value, expires_at, updated_at) " \
                            "VALUES (?, CAST(CAST(LAST_INSERT_ID(CAST(? AS SIGNED) + 4611686018427387904) AS SIGNED) " \
                            "- 4611686018427387904 AS CHAR), NULLIF(?, 0), ?) AS excluded " \
                            "ON DUPLICATE KEY UPDATE " \
                            "value = CAST(CAST(LAST_INSERT_ID(CASE WHEN cybertrain_cache.expires_at IS NOT NULL " \
                            "AND cybertrain_cache.expires_at < ? THEN 0 ELSE #{CACHE_INT_VALUE} END " \
                            "+ CAST(? AS SIGNED) + 4611686018427387904) AS SIGNED) - 4611686018427387904 AS CHAR), " \
                            "updated_at = ?, " \
                            "expires_at = CASE WHEN cybertrain_cache.expires_at IS NOT NULL AND cybertrain_cache.expires_at < ? " \
                            "THEN excluded.expires_at " \
                            "WHEN cybertrain_cache.expires_at IS NULL AND ? > 0 THEN excluded.expires_at " \
                            "ELSE cybertrain_cache.expires_at END"

      # Cache.write: the row for `key` (expires_at 0: none), or with
      # `unless_exist` only when there is none or it has expired. Whether a
      # row was written: false only when unless_exist found a live row, or
      # lost the race to another add of the same key.
      # @param conn [Cybertrain::DB::Connection]
      # @return [Boolean]
      def self.cache_write(conn, key, value, expires_at, now, unless_exist)
        unless unless_exist
          conn.execute(CACHE_WRITE_SQL, Cybertrain::Cast.binds(key, value, expires_at, now))
          return true
        end

        conn.execute(CACHE_ADD_SQL, Cybertrain::Cast.binds(key, value, expires_at, now, now, now, now, now))
        conn.last_insert_id == 1
      end

      # Cache.increment: the counter for `key` after adding `by`, as the
      # one statement's insert id (CACHE_INCREMENT_SQL); it opens no
      # transaction of its own, and inside the caller's commits or rolls
      # back with it.
      # @param conn [Cybertrain::DB::Connection]
      # @return [Integer]
      def self.cache_increment(conn, key, by, expires_at, now)
        binds = Cybertrain::Cast.binds(key, by, expires_at, now, now, by, now, now, expires_at)
        conn.forget_last_insert_id
        conn.execute(CACHE_INCREMENT_SQL, binds)
        conn.last_insert_id - CACHE_COUNTER_OFFSET
      end

      # Cache.prune: deletes at most `limit` rows expired before `now`, and
      # answers how many.
      # @param conn [Cybertrain::DB::Connection]
      # @return [Integer]
      def self.cache_prune(conn, now, limit)
        sql = "DELETE FROM cybertrain_cache WHERE expires_at IS NOT NULL AND expires_at < ? LIMIT #{limit}"
        conn.execute(sql, [now])
        conn.changes
      end

      # --- Lease --------------------------------------------------------------

      # Binds name, holder, expires_at, now. holder is assigned first, from
      # the old row: it becomes ours when it was ours or has expired; then
      # expires_at follows when holder (now) is ours. A lease another holder
      # still has is left alone.
      LEASE_ACQUIRE_SQL = "INSERT INTO cybertrain_leases (name, holder, expires_at) VALUES (?, ?, ?) AS excluded " \
                          "ON DUPLICATE KEY UPDATE " \
                          "holder = IF(cybertrain_leases.holder = excluded.holder OR cybertrain_leases.expires_at < ?, " \
                          "excluded.holder, cybertrain_leases.holder), " \
                          "expires_at = IF(cybertrain_leases.holder = excluded.holder, excluded.expires_at, " \
                          "cybertrain_leases.expires_at)"

      # Lease.acquire: whether `holder` now has the lease `name` until
      # `expires_at`: the row's holder, read back after the one upsert.
      # `changes` cannot answer it: under CLIENT_FOUND_ROWS the upsert
      # counts 1 for a new row and 1 for a row another holder keeps (found,
      # set to its own values), and 2 for a renewal or a takeover, but 1
      # again for a renewal that changes nothing (test/mysql/lease.rb
      # shows the five counts). The read is a locking one (FOR SHARE), on
      # the row the upsert has just locked: it reads the row as committed
      # or as this upsert wrote it, never an older snapshot of the caller's
      # transaction (in which another holder's takeover would not show).
      # @param conn [Cybertrain::DB::Connection]
      # @return [Boolean]
      def self.lease_acquire(conn, name, holder, expires_at, now)
        conn.execute(LEASE_ACQUIRE_SQL, Cybertrain::Cast.binds(name, holder, expires_at, now))
        rows = conn.execute("SELECT holder FROM cybertrain_leases WHERE name = ? FOR SHARE", [name])
        return false if rows.empty?

        Cybertrain::Cast.str(rows[0]["holder"]) == holder.to_s
      end

      # --- Scheduler::Timetable -------------------------------------------------

      # The test that lets Timetable.write move a row: a later last run, or
      # the same one and a next run no earlier.
      TIMETABLE_FORWARD = "(COALESCE(excluded.last_run_at, 0) > COALESCE(cybertrain_schedules.last_run_at, 0) " \
                          "OR (COALESCE(excluded.last_run_at, 0) = COALESCE(cybertrain_schedules.last_run_at, 0) " \
                          "AND excluded.next_run_at >= cybertrain_schedules.next_run_at))"

      # Timetable.write's statement: binds name, last_run_at (0: stored as
      # NULL), next_run_at, now. A row is never moved backwards. Each column
      # takes IF(<test>, new, old); MySQL assigns left to right, so the
      # columns go updated_at, next_run_at, last_run_at: the test reads
      # next_run_at after it may have moved, and answers the same then
      # (moved, it equals excluded.next_run_at and the test was true).
      # @return [String]
      def self.timetable_write_sql
        "INSERT INTO cybertrain_schedules (name, last_run_at, next_run_at, updated_at) " \
          "VALUES (?, NULLIF(?, 0), ?, ?) AS excluded " \
          "ON DUPLICATE KEY UPDATE " \
          "updated_at = IF(#{TIMETABLE_FORWARD}, excluded.updated_at, cybertrain_schedules.updated_at), " \
          "next_run_at = IF(#{TIMETABLE_FORWARD}, excluded.next_run_at, cybertrain_schedules.next_run_at), " \
          "last_run_at = IF(#{TIMETABLE_FORWARD}, excluded.last_run_at, cybertrain_schedules.last_run_at)"
      end

      # Timetable.write_missing's statement (binds name, next_run_at, now):
      # a new task's row, left alone when one exists.
      # @return [String]
      def self.timetable_insert_missing_sql
        "INSERT INTO cybertrain_schedules (name, last_run_at, next_run_at, updated_at) " \
          "VALUES (?, NULL, ?, ?) ON DUPLICATE KEY UPDATE name = name"
      end

      # --- WebSocket::FeedTable -------------------------------------------------

      # FeedTable.upsert_feed's statement (binds name, process, connected,
      # started_at, last_activity_at (0: NULL), restarts, now).
      # @return [String]
      def self.feed_table_write_sql
        "INSERT INTO cybertrain_feeds " \
          "(name, process, connected, started_at, last_activity_at, restarts, updated_at) " \
          "VALUES (?, ?, ?, ?, NULLIF(?, 0), ?, ?) AS excluded " \
          "ON DUPLICATE KEY UPDATE process = excluded.process, " \
          "connected = excluded.connected, started_at = excluded.started_at, " \
          "last_activity_at = excluded.last_activity_at, restarts = excluded.restarts, " \
          "updated_at = excluded.updated_at"
      end

      # --- Test::Database --------------------------------------------------------

      # How Test::Database's refusals begin (SQLite's say the same).
      TEST_DATABASE_WHO = "Test::Database refuses to empty"

      # Deletes every row of `table`.
      # @param conn [Cybertrain::DB::Connection]
      # @return [nil]
      def self.test_database_clear_table(conn, table)
        quoted = Dialect.quote_ident(table)
        conn.execute("DELETE FROM #{quoted}")
        nil
      end

      # Marks the database as one `cybertrain test` took: the table
      # MySQL::TestDatabase::MARKER_TABLE, created when it is not there
      # (DDL: outside any transaction). `marker` is SQLite's application_id,
      # not used here.
      # @param conn [Cybertrain::DB::Connection]
      # @param marker [Integer]
      # @return [nil]
      def self.test_database_mark(conn, marker)
        Cybertrain::DB::MySQL::TestDatabase.mark(conn)
      end

      # Test::Database's refusal of the connected database, decided before
      # it connects: "" when env is "test" and the URL's database name ends
      # in "_test", else "Test::Database refuses to empty <url without
      # password>: <reason>" (MySQL::TestDatabase.url_refusal).
      # `file_verdict` is the refusal of a database that is a file
      # (Test::Database.refusal), which the SQLite Dialect answers; a MySQL
      # database is on a server, and it is not used here.
      # @param env [String]
      # @param target [String] the URL the pool was connected to
      # @param file_verdict [String]
      # @return [String]
      def self.test_database_refusal(env, target, file_verdict)
        Cybertrain::DB::MySQL::TestDatabase.url_refusal(TEST_DATABASE_WHO, env, target)
      end

      # Test::Database's check on the connection, before it deletes
      # anything: "" when the database holds the marker table, or holds no
      # table and the marker table was created now (DDL, so never inside a
      # transaction); else the refusal (MySQL::TestDatabase.claim_refusal).
      # @param conn [Cybertrain::DB::Connection]
      # @param target [String] the URL the pool was connected to
      # @return [String]
      def self.test_database_claim(conn, target)
        Cybertrain::DB::MySQL::TestDatabase.claim_refusal(TEST_DATABASE_WHO, conn, target)
      end

      # --- Schema reading (SchemaDumper, Migrator) --------------------------------

      # The table's columns, one row each in declaration order, with the
      # keys "name", "type" (as SqliteDDL would declare it: "VARCHAR",
      # "INTEGER", "BOOLEAN", ...; MySQL::SchemaReader), "notnull" (0/1),
      # "dflt_value" (the default's SQL text, as SQLite reports it, or nil)
      # and "pk" (0, or the column's place in the primary key).
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @return [Array<Hash{String => Object}>]
      def self.schema_columns(conn, table)
        Cybertrain::DB::MySQL::SchemaReader.column_rows(conn, table)
      end

      # The table's indexes but the primary key, one row each with "name"
      # and "unique" (0/1).
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @return [Array<Hash{String => Object}>]
      def self.schema_index_rows(conn, table)
        conn.execute("SELECT index_name AS name, IF(MIN(non_unique) = 0, 1, 0) AS `unique` " \
                     "FROM information_schema.statistics WHERE table_schema = DATABASE() AND table_name = ? " \
                     "AND index_name <> 'PRIMARY' GROUP BY index_name ORDER BY index_name", [table])
      end

      # The CREATE INDEX text of `table`'s index `index` when it has an
      # expression among its key parts, "" for an index of columns only
      # (MySQL keeps no CREATE INDEX text:
      # MySQL::SchemaReader.expression_index_sql writes one from
      # information_schema.statistics).
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @param index [String]
      # @return [String]
      def self.schema_index_sql(conn, table, index)
        Cybertrain::DB::MySQL::SchemaReader.expression_index_sql(conn, table, index)
      end

      # The column names of `table`'s index `index`, in key order.
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @param index [String]
      # @return [Array<String>]
      def self.schema_index_columns(conn, table, index)
        rows = conn.execute("SELECT column_name AS name FROM information_schema.statistics " \
                            "WHERE table_schema = DATABASE() AND table_name = ? AND index_name = ? " \
                            "ORDER BY seq_in_index", [table, index])
        Dialect.names_of(rows)
      end

      # The table's foreign keys, one row each with "table" (the parent),
      # "from" (the column) and "on_delete" ("CASCADE", "SET NULL",
      # "RESTRICT", "NO ACTION", ...).
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @return [Array<Hash{String => Object}>]
      def self.schema_foreign_key_rows(conn, table)
        conn.execute("SELECT k.referenced_table_name AS `table`, k.column_name AS `from`, " \
                     "k.referenced_column_name AS `to`, " \
                     "r.delete_rule AS on_delete, k.constraint_name AS name " \
                     "FROM information_schema.key_column_usage k JOIN information_schema.referential_constraints r " \
                     "ON r.constraint_schema = k.constraint_schema AND r.constraint_name = k.constraint_name " \
                     "AND r.table_name = k.table_name " \
                     "WHERE k.table_schema = DATABASE() AND k.table_name = ? AND k.referenced_table_name IS NOT NULL " \
                     "ORDER BY k.constraint_name, k.ordinal_position", [table])
      end

      # The table's CHECK constraints, [name, condition] each, by name: the
      # condition as MySQL prints it, its columns in backticks.
      # @param conn [Cybertrain::DB::Connection]
      # @param table [String]
      # @return [Array<Array<String>>]
      def self.schema_check_rows(conn, table)
        rows = conn.execute("SELECT c.constraint_name AS name, c.check_clause AS clause " \
                            "FROM information_schema.table_constraints t " \
                            "JOIN information_schema.check_constraints c " \
                            "ON c.constraint_schema = t.constraint_schema AND c.constraint_name = t.constraint_name " \
                            "WHERE t.table_schema = DATABASE() AND t.table_name = ? AND t.constraint_type = 'CHECK' " \
                            "ORDER BY c.constraint_name", [table])
        out = Array.new(0) { ["", ""] }
        rows.each do |r|
          clause = Cybertrain::DB::MySQL::SchemaReader.expression_text(Cybertrain::Cast.str(r["clause"]))
          clause = clause[1, clause.size - 2].to_s if clause.start_with?("(") && clause.end_with?(")")
          out << [Cybertrain::Cast.str(r["name"]), clause]
        end
        out
      end

      # --- Migrator ----------------------------------------------------------------

      # Whether foreign keys are checked on this session now.
      # @param conn [Cybertrain::DB::Connection]
      # @return [Boolean]
      def self.migrator_foreign_keys_enforced?(conn)
        rows = conn.execute("SELECT @@foreign_key_checks AS n")
        !rows.empty? && Cybertrain::Cast.int(rows[0]["n"]) != 0
      end

      # Every row that names a missing parent, as "<table> row <id> ->
      # <parent>" (in a table without an id column, "<table> row with
      # <column> <value> -> <parent>") joined with ", "; "" when there is
      # none.
      # @param conn [Cybertrain::DB::Connection]
      # @return [String]
      def self.migrator_foreign_key_check(conn)
        Dialect.orphan_descriptions(conn, 1_000_000, true).join(", ")
      end

      # False: MySQL changes a table in place for the operations SQLite
      # rebuilds one for (migrator_rebuild), so the Migrator neither turns
      # foreign key checks off around them nor checks the foreign keys
      # after them: the server keeps checking (it refuses a type change
      # that would break a foreign key, error 3780, even with the checks
      # off), and a check after DDL that has committed could only leave
      # the version applied and unrecorded.
      # @return [Boolean]
      def self.migrator_rebuild_foreign_keys_off?
        false
      end

      # Refuses an operation before its first statement runs where MySQL
      # would do what SQLite refuses: an add_column NOT NULL without a
      # default, or an add_reference NOT NULL (its column has none), on a
      # table that has a row. MySQL would give every row 0 or '' and, for
      # a reference, fail at the foreign key afterwards with the column
      # and its index applied. On an empty table it runs (no row is
      # filled in). nil when the operation may run.
      # @param conn [Cybertrain::DB::Connection]
      # @param op [Cybertrain::Migration::Operation]
      # @return [nil]
      # @raise [Cybertrain::DB::Error]
      def self.migrator_check_operation(conn, op)
        filled = (op.kind == :add_column && !op.null && op.default.nil?) || (op.kind == :add_reference && !op.null)
        return nil unless filled

        table = op.table_text
        quoted = Dialect.quote_ident(table)
        return nil if conn.execute("SELECT 1 AS n FROM #{quoted} LIMIT 1").empty?

        message = "Cannot add a NOT NULL column with default value NULL: #{table}.#{op.name} on a table with rows " \
                  "(MySQL would write 0 or '' into every row; SQLite refuses it): pass null: true, or a default"
        raise Error, message
      end

      # Whether the migrator runs `op` with migrator_rebuild_extra, which reads
      # the live schema.
      # @param op [Cybertrain::Migration::Operation]
      # @return [Boolean]
      def self.migrator_extra_rebuild?(op)
        op.kind == :drop_columns
      end

      # False: MySQL adds a foreign key to an existing table, so an
      # :add_reference and its :add_foreign_key run as their own statements
      # (the Migrator's steps, without a transaction).
      # @param op [Cybertrain::Migration::Operation]
      # @param next_op [Cybertrain::Migration::Operation]
      # @return [Boolean]
      def self.migrator_folds_reference?(op, next_op)
        false
      end

      # The :add_reference `op`'s statements, then the ALTER TABLE that adds
      # its foreign key to `to_table` (what the two operations run one by
      # one; the Migrator never folds them on MySQL).
      # @param op [Cybertrain::Migration::Operation]
      # @param to_table [String]
      # @return [Array<String>]
      def self.migrator_reference_statements(op, to_table)
        stmts = Cybertrain::DB::MySQL::DDL.statements(op)
        stmts << "ALTER TABLE #{Dialect.quote_ident(op.table_text)} ADD " +
                 Cybertrain::DB::MySQL::DDL.foreign_key_sql(op.name, to_table, op.on_delete)
        stmts
      end

      # A column in the key of an index with an order: quoted, which tells the
      # key from an expression (MySQL::DDL.key_sql).
      # @param name [String]
      # @return [String]
      def self.migrator_index_key(name) = Dialect.quote_ident(name)

      # DROP INDEX `name` ON `table` (a MySQL index belongs to its table).
      # @param table [String]
      # @param name [String]
      # @return [String]
      def self.migrator_drop_index_sql(table, name)
        short = Cybertrain::DB::MySQL::DDL.index_name(name)
        "DROP INDEX #{Dialect.quote_ident(short)} ON #{Dialect.quote_ident(table)}"
      end

      # Runs one operation SQLite rebuilds its table for (op.rebuilds?):
      # MySQL changes the table in place, with the one ALTER TABLE
      # MySQL::DDL.rebuild_sql writes from `definition` (the live schema
      # dumped just now). A change_column_null's backfill is not run here:
      # the Migrator runs it first, as a statement of its own (SQLite's
      # rebuild runs it).
      # @param conn [Cybertrain::DB::Connection]
      # @param op [Cybertrain::Migration::Operation]
      # @param definition [Cybertrain::Schema::Definition]
      # @return [nil]
      def self.migrator_rebuild(conn, op, definition)
        conn.exec_script(Cybertrain::DB::MySQL::DDL.rebuild_sql(conn, op, definition))
        nil
      end

      # Runs a :drop_columns as one ALTER TABLE.
      # @param conn [Cybertrain::DB::Connection]
      # @param op [Cybertrain::Migration::Operation]
      # @param definition [Cybertrain::Schema::Definition]
      # @return [nil]
      def self.migrator_rebuild_extra(conn, op, definition)
        conn.exec_script(Cybertrain::DB::MySQL::DDL.drop_columns_sql(conn, op))
        nil
      end
    end
  end
end
