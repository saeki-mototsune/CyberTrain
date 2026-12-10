require "cybertrain/db/base"
require "cybertrain/cast"
require "cybertrain/relation"

module Cybertrain
  module DB
    # Cybertrain::DB::Normalizer -- rewrites the DATETIME cells that are
    # not in the stored format (Cast.sql_datetime: "YYYY-MM-DD HH:MM:SS"
    # in UTC, with ".ffffff" only when the fraction is not zero), so they
    # compare and sort correctly against new rows: what CyberTrain 0.4
    # stored as "2026-10-05T09:00:00Z", what 0.5 stored as
    # "2026-10-05 09:00:00.000000" (a whole second with a zero fraction),
    # and any other form Cast.parse_time reads.
    # Behind `db normalize`.
    #
    # Needs SQLite 3.37.0 or newer: WITHOUT ROWID tables are found through
    # PRAGMA table_list, which an older SQLite ignores without an error
    # (CyberTrain links the system SQLite), so run refuses an older one
    # before touching anything.
    module Normalizer
      # The oldest SQLite with PRAGMA table_list, as [major, minor, patch].
      MIN_SQLITE = [3, 37, 0]

      # SQL GLOB pattern of a whole second in the stored format (a [0-9]
      # class at every digit: LIKE's "_" would take any character).
      SECONDS = "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] " \
                "[0-9][0-9]:[0-9][0-9]:[0-9][0-9]"

      # ... and of a cell with six fraction digits, which is in the stored
      # format unless they are all zero ({Normalizer.stale_sql}).
      MICROS = "#{SECONDS}.[0-9][0-9][0-9][0-9][0-9][0-9]"

      # The skipped slot of a rewritten -1 entry says why: WITHOUT ROWID.
      WITHOUT_ROWID = 1
      # ... or a column named _rowid_ that shadows SQLite's alias.
      DECLARES_ROWID = 2

      # Normalizes every DATETIME column of every user table, in one
      # transaction. A cell Cast.parse_time cannot read is left alone and
      # counted. Rows are located by SQLite's _rowid_, so a table needs no `id`
      # column; one that has no rowid (WITHOUT ROWID) or declares a column
      # named _rowid_ is reported with rewritten -1 and skipped, the reason
      # (WITHOUT_ROWID, as PRAGMA table_list's wr column says, or
      # DECLARES_ROWID) in the skipped slot and the count
      # of its cells that still need normalization in the pending slot.
      # @param connection [Cybertrain::DB::Connection]
      # @return [Array<Array>] one [table, column, rewritten, skipped,
      #   pending] per DATETIME column; pending is 0 for a normalized column
      # @raise [Cybertrain::DB::Error] when the linked SQLite is older than
      #   3.37.0 (MIN_SQLITE)
      def self.run(connection)
        version = connection.execute("SELECT sqlite_version() AS v")[0]["v"].to_s
        raise Cybertrain::DB::Error, version_message(version) unless sqlite_supported?(version)

        report = Array.new(0) { ["", "", 0, 0, 0] }
        connection.transaction do
          # SQLite's own tables are sqlite_*; LIKE's "_" would match any
          # character (skipping a user table named sqliteData), so it is
          # escaped.
          tables = connection.execute(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite!_%' ESCAPE '!' ORDER BY name"
          )
          tables.each do |t|
            table = t["name"].to_s
            normalize_table(connection, table, report)
          end
        end
        report
      end

      # @param connection [Cybertrain::DB::Connection]
      # @param table [String]
      # @param report [Array<Array>] receives one entry per DATETIME column
      # @return [nil]
      def self.normalize_table(connection, table, report)
        # table_xinfo, not table_info: it also lists generated columns
        # (hidden 2 or 3), whose names can shadow _rowid_ too.
        columns = connection.execute("PRAGMA table_xinfo(#{pragma_quote(table)})")
        reason = 0
        reason = WITHOUT_ROWID if without_rowid?(connection, table)
        datetimes = Array.new(0) { "" }
        columns.each do |c|
          name = c["name"].to_s
          # Identifiers are case-insensitive: _ROWID_ shadows the alias too.
          reason = DECLARES_ROWID if name.downcase == "_rowid_" && reason == 0
          # hidden 2/3 is a generated column: it shadows _rowid_ like any
          # other, but cannot be written, so it is not normalized.
          writable = c["hidden"].to_i == 0
          datetimes << name if writable && Connection.datetime_decl?(c["type"].to_s)
        end
        datetimes.each do |column|
          if reason == 0
            report << normalize_column(connection, table, column)
          else
            report << [table, column, -1, reason, pending(connection, table, column)]
          end
        end
        nil
      end

      # True when the table is WITHOUT ROWID, as SQLite itself says (PRAGMA
      # table_list's wr column, SQLite 3.37+): parsing the CREATE text is
      # defeated by comments such as `WITHOUT /* x */ ROWID`.
      # @param connection [Cybertrain::DB::Connection]
      # @param table [String]
      # @return [Boolean]
      def self.without_rowid?(connection, table)
        found = false
        connection.execute("PRAGMA table_list(#{pragma_quote(table)})").each do |r|
          found = true if r["wr"].to_i == 1
        end
        found
      end

      # Whether a dotted sqlite_version() ("3.45.1") is at least MIN_SQLITE,
      # compared part by part as Integers ("3.100.0" is newer than "3.37.0").
      # @param version [String]
      # @return [Boolean]
      def self.sqlite_supported?(version)
        parts = version.split(".")
        i = 0
        while i < MIN_SQLITE.size
          have = i < parts.size ? parts[i].to_i : 0
          return have > MIN_SQLITE[i] if have != MIN_SQLITE[i]

          i += 1
        end
        true
      end

      # The refusal run raises for an older SQLite.
      # @param version [String] the linked SQLite's sqlite_version()
      # @return [String]
      def self.version_message(version)
        "db normalize needs SQLite 3.37.0 or newer (PRAGMA table_list); this build links #{version}"
      end

      # "a\"b" -> "\"a\"\"b\"": PRAGMA takes a double-quoted identifier.
      # @param name [String]
      # @return [String]
      def self.pragma_quote(name)
        "\"" + name.gsub("\"", "\"\"") + "\""
      end

      # The SQL condition of a cell that is not in the stored format: not
      # NULL, not a whole second without a fraction, and either not six
      # fraction digits or six zeros (0.5's whole seconds, which Rails and
      # Cast.sql_datetime write without the fraction).
      # @param quoted [String] the column, quoted
      # @return [String]
      def self.stale_sql(quoted)
        "#{quoted} IS NOT NULL AND #{quoted} NOT GLOB '#{SECONDS}' " \
          "AND (#{quoted} NOT GLOB '#{MICROS}' OR #{quoted} LIKE '%.000000')"
      end

      # @param connection [Cybertrain::DB::Connection]
      # @param table [String]
      # @param column [String]
      # @return [Array] [table, column, rewritten, skipped, 0]
      def self.normalize_column(connection, table, column)
        t = Cybertrain::Relation.quote_ident(table)
        c = Cybertrain::Relation.quote_ident(column)
        rows = connection.execute(
          "SELECT _rowid_ AS rid, #{c} AS v FROM #{t} WHERE #{stale_sql(c)}"
        )
        rewritten = 0
        skipped = 0
        rows.each do |r|
          time = Cybertrain::Cast.parse_time(r["v"].to_s)
          if time.nil?
            skipped += 1
          else
            connection.execute(
              "UPDATE #{t} SET #{c} = ? WHERE _rowid_ = ?",
              [Cybertrain::Cast.sql_datetime(time), r["rid"]]
            )
            rewritten += 1
          end
        end
        [table, column, rewritten, skipped, 0]
      end

      # The number of cells of a skipped column that are not in the stored
      # format (read-only, so it works on a WITHOUT ROWID table too).
      # @param connection [Cybertrain::DB::Connection]
      # @param table [String]
      # @param column [String]
      # @return [Integer]
      def self.pending(connection, table, column)
        t = Cybertrain::Relation.quote_ident(table)
        c = Cybertrain::Relation.quote_ident(column)
        rows = connection.execute(
          "SELECT COUNT(*) AS n FROM #{t} WHERE #{stale_sql(c)}"
        )
        rows[0]["n"].to_i
      end
    end
  end
end
