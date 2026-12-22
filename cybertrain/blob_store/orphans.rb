# cybertrain/blob_store/orphans: finds and removes the BlobStore files no
# row of the database names (docs/design.md D194). A file of its own, not
# part of cybertrain/blob_store.rb, which loads no database and is in every
# application: an application that sweeps requires this one.
#
#   require "cybertrain/blob_store/orphans"
#   Cybertrain::BlobStore.purge_orphans     # => how many files it removed
#
# A file is left behind when `before_save` wrote it and the row was then
# not written, or when a row was deleted without its callbacks.
#
# Deleting a file in use is the one mistake that cannot be undone, so the
# references are read from the database's own list of tables and columns,
# never from a list the application keeps, and in this order:
#
#   1. the files older than the grace period are listed, a batch at a time;
#   2. each batch is looked up in the key columns (`<field>_key`, as
#      `cybertrain generate attachment` writes them, and `columns:`);
#   3. what no key column names is looked up in every string and text
#      column, so a key kept under a name nobody mentioned keeps its file;
#   4. what is left is checked on disk once more, then removed.
#
# Step 3 reads whole tables but only for the few files step 2 left. The
# files are listed before the rows are read, so a row committed in between
# keeps its file. Every query is a statement of its own on the primary
# (DB.with), so none reads an old snapshot.
require "cybertrain/blob_store"
require "cybertrain/cast"
require "cybertrain/clock"
require "cybertrain/db/base"
require "cybertrain/db/schema_dumper"

module Cybertrain
  module BlobStore
    # Raised by {BlobStore.orphans} and {BlobStore.purge_orphans}, with
    # nothing removed, when what they read could not tell a file in use from
    # an orphan: the database has no column that could hold a key, or the
    # calling thread has a transaction open.
    # @api public
    class PurgeRefused < StandardError
    end

    # Two days, as Storage.purge_unattached.
    ORPHAN_AGE = 172_800

    # The paths {purge_orphans} would remove, with nothing removed.
    # @param older_than [Integer] seconds (two days unless given)
    # @param columns [Array<String>] as {purge_orphans}
    # @return [Array<String>] paths under {root}
    # @raise [ArgumentError] as {purge_orphans}
    # @raise [BlobStore::PurgeRefused] as {purge_orphans}
    # @api public
    def self.orphans(older_than: ORPHAN_AGE, columns: [])
      scan = OrphanScan.new(older_than, columns, false)
      scan.sweep
      scan.orphan_paths
    end

    # Removes the files no row of the database names, last written more than
    # `older_than` seconds ago, and the temporary files of that age an
    # interrupted {write} left. The age keeps a file whose row is not
    # committed yet: `before_save` writes the file first.
    #
    # A file is kept when any string or text column of the application's
    # tables holds its key. A key inside a longer text (JSON, HTML, a
    # list), in a binary column or in an encrypted attribute is not seen.
    # Only regular files named as {write} names them are touched, never a
    # symlink or another file. The
    # directory must belong to this database alone: another application's
    # files there are orphans to this one. Schedule it, or run it from a task:
    #
    #   Cybertrain::Scheduler.cron("30 3 * * *", "purge orphaned uploads") do
    #     Cybertrain::BlobStore.purge_orphans
    #   end
    # @param older_than [Integer] seconds (two days unless given)
    # @param columns [Array<String>] columns that hold keys under a name not
    #   ending in `_key`, as "table.column"
    # @return [Integer] how many files were removed
    # @raise [ArgumentError] for a negative age, or a name in `columns` that
    #   is no string or text column of the database
    # @raise [BlobStore::PurgeRefused] when no column could hold a key, or
    #   inside a transaction
    # @api public
    def self.purge_orphans(older_than: ORPHAN_AGE, columns: [])
      scan = OrphanScan.new(older_than, columns, true)
      scan.sweep
      scan.removed_count
    end

    # A string or text column a key is looked up in.
    # @api private
    class KeyColumn
      attr_reader :key_table, :key_column

      def initialize(key_table, key_column)
        @key_table = key_table
        @key_column = key_column
      end

      # "table.column", as `columns:` spells it.
      def label
        "#{@key_table}.#{@key_column}"
      end
    end

    # One run of {BlobStore.orphans} or {BlobStore.purge_orphans} (the
    # file comment has the order of its steps).
    # @api private
    class OrphanScan
      # Keys per query, under SQLite's old limit of 999 binds. It also
      # bounds the memory: two lists of keys, however many files there are.
      BATCH = 500
      # ".", the key, ".", 8 hex characters, ".tmp" (BlobStore.write).
      TMP_BYTES = 46

      attr_reader :orphan_paths, :removed_count

      def initialize(older_than, columns, deleting)
        raise ArgumentError, "older_than must not be negative: #{older_than}" if older_than < 0

        @cutoff = Cybertrain::Clock.now.to_i - older_than
        @extra = Array.new(0) { "" }
        columns.each { |name| @extra << name.to_s }
        @deleting = deleting
        @text_columns = Array.new(0) { KeyColumn.new("", "") }
        @key_columns = Array.new(0) { KeyColumn.new("", "") }
        # Keys of old files not looked up yet, and those no key column names.
        @listed = Array.new(0) { "" }
        @unnamed = Array.new(0) { "" }
        @orphan_paths = Array.new(0) { "" }
        @removed_count = 0
      end

      def sweep
        # A transaction's rows may still be rolled back, and a removed file
        # does not come back with them; MySQL would also answer from the
        # transaction's snapshot.
        raise PurgeRefused, "orphaned uploads cannot be told inside a transaction" if DB.in_transaction?

        read_columns
        entries(BlobStore.root).each do |shard|
          dir = "#{BlobStore.root}/#{shard}"
          list_shard(shard, dir) if shard.bytesize == 2 && File.directory?(dir) && !File.symlink?(dir)
        end
        check_key_columns
        check_every_column
        nil
      end

      private

      # The names in dir, none when it is not there (no upload yet, or
      # removed meanwhile).
      def entries(dir)
        Dir.children(dir)
      rescue Errno::ENOENT
        Array.new(0) { "" }
      end

      def list_shard(shard, dir)
        entries(dir).each do |entry|
          if BlobStore.valid_key?(entry)
            next unless entry[0, 2] == shard && old_file?("#{dir}/#{entry}")

            @listed << entry
            check_key_columns if @listed.size >= BATCH
          elsif leftover?(entry, shard) && old_file?("#{dir}/#{entry}")
            take("#{dir}/#{entry}")
          end
        end
        nil
      end

      # Whether entry is the temporary file of a {BlobStore.write} into
      # this shard: no row ever names one.
      def leftover?(entry, shard)
        return false unless entry.bytesize == TMP_BYTES && entry.start_with?(".#{shard}") && entry.end_with?(".tmp")

        BlobStore.valid_key?(entry.byteslice(1, 32)) && entry.byteslice(33, 1) == "."
      end

      # A regular file (lstat: never what a symlink names) last written
      # before the cutoff.
      def old_file?(path)
        stat = File.lstat(path)
        stat.file? && stat.mtime.to_i <= @cutoff
      rescue Errno::ENOENT
        false
      end

      def check_key_columns
        keys = @listed
        @listed = Array.new(0) { "" }
        unreferenced(keys, @key_columns).each do |key|
          @unnamed << key
          check_every_column if @unnamed.size >= BATCH
        end
        nil
      end

      # The key columns are among @text_columns and so are read again here,
      # right before the files go.
      def check_every_column
        keys = @unnamed
        @unnamed = Array.new(0) { "" }
        unreferenced(keys, @text_columns).each do |key|
          path = BlobStore.path_for(key)
          take(path) if old_file?(path)
        end
        nil
      end

      def take(path)
        if @deleting
          File.delete(path)
          @removed_count += 1
        else
          @orphan_paths << path
        end
        nil
      rescue Errno::ENOENT
        # Its record was destroyed meanwhile, or another sweep took it.
        nil
      end

      # The keys none of columns holds.
      def unreferenced(keys, columns)
        left = keys
        columns.each do |column|
          break if left.empty?

          used = keys_in(column, left)
          left = left.reject { |key| used.key?(key) } unless used.empty?
        end
        left
      end

      # Those of keys that column holds, as a Hash's keys. A MySQL collation
      # may match a key written in capitals: it keeps the file too.
      def keys_in(column, keys)
        name = DB::Dialect.quote_ident(column.key_column)
        marks = Array.new(keys.size) { "?" }.join(", ")
        sql = "SELECT DISTINCT #{name} AS blob_key FROM #{DB::Dialect.quote_ident(column.key_table)} " \
              "WHERE #{name} IN (#{marks})"
        binds = Cast.empty_binds
        keys.each { |key| binds << key }
        rows = DB.with { |c| c.execute(sql, binds) }
        used = {}
        rows.each { |row| used[Cast.str(row["blob_key"]).downcase] = true }
        used
      end

      # Every string and text column of the application's tables (the
      # framework's own left out, whose `concurrency_key` names no upload),
      # and which of them are key columns.
      def read_columns
        DB.with { |c| read_columns_of(c) }
        @extra.each do |name|
          next if @text_columns.any? { |column| column.label == name }

          raise ArgumentError, "columns: the database has no string or text column #{name.inspect} (write \"table.column\")"
        end
        return nil unless @key_columns.empty?

        raise PurgeRefused, "no column of the database ends in _key, so every upload would look orphaned; " \
                            "check the database, or name the columns holding keys (columns: [\"table.column\"])"
      end

      def read_columns_of(connection)
        DB::SchemaDumper.table_names(connection).each do |table|
          DB::Dialect.schema_columns(connection, table).each do |row|
            type = DB::SchemaDumper.column_type(Cast.str(row["type"]))
            next unless type == :string || type == :text

            column = KeyColumn.new(table, Cast.str(row["name"]))
            @text_columns << column
            @key_columns << column if column.key_column.downcase.end_with?("_key") || @extra.include?(column.label)
          end
        end
        nil
      end
    end
  end
end
