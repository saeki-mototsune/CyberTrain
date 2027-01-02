require "cybertrain/db/error"
require "cybertrain/schema"
require "cybertrain/db/schema_dumper"
require "cybertrain/migration"
require "cybertrain/cast"
# encrypt_column / decrypt_column (docs/design.md D110). The core requires
# it anyway (the session cookie is encrypted).
require "cybertrain/encryptor"

module Cybertrain
  module DB
    # Cybertrain::DB::Migrator -- runs Cybertrain::Migration::Base
    # subclasses against a Connection, tracking applied versions in a
    # `schema_migrations` table.
    #
    # `migrations` throughout is the Array<[version, migration]> shape
    # Cybertrain::Migration.all/register already use (sorted by version).
    class Migrator
      def initialize(connection)
        @connection = connection
        @quiet = false
        # The statement a version without a transaction is at, and how
        # many it has (run_version_in_steps).
        @statement_at = 0
        @statement_total = 0
        # Whether the statement at @statement_at is a script of several
        # statements (an `execute` without binds), which may stop part way.
        @statement_script = false
        # Whether the version runs without a transaction where it could have
        # one (Migration::Base#ddl_transaction__migration?).
        @alone = false
        # What the steps of such a version are called, and why those before a
        # failure stay (run_steps).
        @step_word = "statement"
        @step_reason = "MySQL DDL commits implicitly"
        # The step's kind and table, where the count is of steps.
        @step_named = ""
        # Only when missing: on MySQL a CREATE TABLE, even IF NOT EXISTS on
        # a table that is there, commits an open transaction and needs the
        # CREATE privilege, which `db status` or `db rollback` should not.
        unless Dialect.table_exists?(@connection, "schema_migrations")
          @connection.exec_script(Dialect.migrator_schema_migrations_sql)
        end
      end

      # Stops the progress lines (`== <version> <Class>: migrating`,
      # `done`): `cybertrain test` migrates its fresh database before the
      # tests and prints nothing of it.
      # @return [nil]
      def quiet!
        @quiet = true
        nil
      end

      def applied_versions
        rows = @connection.execute("SELECT version FROM schema_migrations ORDER BY version")
        rows.map { |r| r["version"].to_s }.sort_by { |version| Cybertrain::Migration.sort_key(version) }
      end

      # The subset of `migrations` not yet in `applied_versions`, in the
      # order they were given (Migration.all is already version-sorted). An
      # applied version that no entry carries (a database Rails created, its
      # db/migrate not copied) is not pending and is never run.
      def pending(migrations)
        applied = applied_versions
        result = Cybertrain::Migration.empty_entries
        migrations.each do |entry|
          result << entry unless applied.include?(entry[0])
        end
        result
      end

      # Runs every pending migration's forward operations (recorded by
      # `up`) inside one transaction per migration, then records its
      # version (where DDL does not roll back, MySQL, statement after
      # statement: run_version_in_steps). Returns the number of migrations
      # applied.
      def migrate(migrations)
        run_pending(migrations)
      ensure
        Cybertrain::Schema.schema_extras.print_notes
      end

      # migrate's work.
      def run_pending(migrations)
        count = 0
        pending(migrations).each do |entry|
          version = entry[0]
          migration = entry[1]
          puts "== #{version} #{migration.class.name}: migrating" unless @quiet
          record_version(version, migration, true)
          ops = migration.operations__migration
          @alone = !migration.ddl_transaction__migration?
          apply_version(version, ops, Cybertrain::Migration::Operation.empty_list, "INSERT INTO schema_migrations (version) VALUES (?)")
          count += 1
        end
        count
      end

      # Reverts the last `steps` applied versions (newest first), using
      # `down` (the default `down` replays `change`'s inverse operations; a
      # migration that overrides `down` directly is honored the same way).
      # Returns the number reverted. Raises DB::Error before reverting
      # anything when one of those versions has no entry in `migrations`
      # (its file was deleted or renamed, or Rails applied it before the
      # takeover), as Rails' UnknownMigrationVersionError does, instead of
      # silently skipping it.
      # Raises Migration::IrreversibleMigration ("version N is irreversible:
      # ..."), also before reverting anything, when one of them cannot be
      # rolled back: a `change` that recorded an operation with no automatic
      # inverse (an `execute`, a `drop_table`) and no `down` of its own.
      def rollback(migrations, steps = 1)
        targets = Array.new(0) { "" }
        applied_versions.reverse.each do |version|
          break if targets.size >= steps
          targets << version
        end
        # Each target's [version, migration] entry, looked up once: every
        # one is found, then every one checked, before any is reverted.
        chosen = Cybertrain::Migration.empty_entries
        targets.each do |version|
          at = entry_index(migrations, version)
          if at < 0
            message = "no migration for applied version #{version} (was its file in db/migrate deleted or renamed, " \
                      "or was it applied by Rails before the takeover?)"
            raise Error, message
          end
          chosen << migrations[at]
        end
        chosen.each { |entry| check_reversible(entry[0], entry[1]) }
        count = 0
        chosen.each do |entry|
          version = entry[0]
          migration = entry[1]
          puts "== #{version} #{migration.class.name}: reverting" unless @quiet
          record_version(version, migration, false)
          ops = migration.operations__migration.dup
          @alone = !migration.ddl_transaction__migration?
          forward = Cybertrain::Migration::Operation.empty_list
          # The forward operations name the indexes the inverse drops
          # (Base#inverse turns add_index into a remove_index that keeps only
          # the columns), so they are recorded as well, for such an index.
          if unnamed_index?(ops)
            record_version(version, migration, true)
            forward = migration.operations__migration.dup
          end
          apply_version(version, ops, forward, "DELETE FROM schema_migrations WHERE version = ?")
          count += 1
        end
        count
      end

      # Array<[status "up"/"down", version, class name]> for every entry of
      # `migrations`, in the order given, with each applied version that no
      # entry carries listed as ["up", version, "applied (no file)"] among
      # them in version order.
      def status(migrations)
        applied = applied_versions
        known = migrations.map { |entry| entry[0] }
        orphans = applied.reject { |version| known.include?(version) }
        result = Array.new(0) { ["", "", ""] }
        k = 0
        migrations.each do |entry|
          version = entry[0]
          key = Cybertrain::Migration.sort_key(version)
          while k < orphans.size && Cybertrain::Migration.sort_key(orphans[k]) < key
            result << ["up", orphans[k], "applied (no file)"]
            k += 1
          end
          migration = entry[1]
          state = applied.include?(version) ? "up" : "down"
          result << [state, version, migration.class.name]
        end
        while k < orphans.size
          result << ["up", orphans[k], "applied (no file)"]
          k += 1
        end
        result
      end

      # One step of a version without a transaction (Schema::Extras'
      # run_steps_alone), counted in @statement_at.
      def run_step_alone(op, at, forward)
        @statement_at = at
        @statement_script = false
        # Some follow from another (a renamed index), so the number alone does
        # not say which it is.
        @step_named = " (#{op.kind} on #{op.table_text})"
        if op.kind == :execute || op.kind == :reversible_up
          @statement_script = script_of_several?(op)
          run_data_statement(op)
          return nil
        end
        ops = Cybertrain::Migration::Operation.empty_list
        ops << op
        rebuilt = rebuilt_tables(ops)
        @connection.transaction do
          run_operations(ops, forward)
          check_foreign_keys(rebuilt) if rebuilt != ""
        end
        nil
      end

      private

      # The step migrate and rollback share: runs `ops` and `sql` (the
      # schema_migrations INSERT or DELETE for `version`) in one transaction,
      # then prints "done". The "== <version> <class>: <verb>" line stays in
      # the callers, before record(), so it still prints when up raises (an
      # irreversible down is caught earlier, by check_reversible).
      #
      # A version with an operation that rebuilds a table runs with foreign
      # key enforcement off, as SQLite's procedure requires: dropping the old
      # table would otherwise fire ON DELETE CASCADE on its children.
      # Turning it off (DB::Dialect.foreign_keys_off) does nothing inside a
      # transaction on SQLite, so it is issued before BEGIN, and enforcement
      # is restored after the version, whether it committed or not. Where a
      # rebuild is one ALTER TABLE in place (DB::Dialect.
      # migrator_rebuild_foreign_keys_off? false: MySQL), neither the switch
      # nor the check after the rebuild runs: no table is dropped, the
      # server checks foreign keys itself, and a check after DDL that has
      # committed could only leave the version applied and unrecorded.
      #
      # Afterwards, whether the version ran or failed, what the Dialect read
      # of the schema is forgotten (DB::Dialect.forget_schema_cache: MySQL's
      # unique keys for the upserts).
      def apply_version(version, ops, forward, sql)
        run_version_switched(version, ops, forward, sql)
        puts "done" unless @quiet
        nil
      ensure
        Dialect.forget_schema_cache
      end

      # apply_version's work, foreign keys switched off around a rebuild
      # where the adapter needs it.
      def run_version_switched(version, ops, forward, sql)
        rebuilt = rebuilt_tables(ops)
        if rebuilt == "" || !Dialect.migrator_rebuild_foreign_keys_off?
          run_version(version, ops, forward, sql, "")
        else
          enforced = Dialect.migrator_foreign_keys_enforced?(@connection)
          Dialect.foreign_keys_off(@connection)
          begin
            if Dialect.migrator_foreign_keys_enforced?(@connection)
              message = "cannot rebuild #{rebuilt}: foreign key enforcement stayed on (is a transaction open?)"
              raise Error, message
            end
            run_version(version, ops, forward, sql, rebuilt)
          ensure
            Dialect.foreign_keys_on(@connection) if enforced
          end
        end
        nil
      end

      # The version's transaction. With `rebuilt` (the rebuilt tables'
      # names) non-empty, DB::Dialect.migrator_foreign_key_check runs before
      # the commit and a violation raises, which rolls the version back. Called from a
      # method body so the transaction (a yielding method with rescue) is
      # never inside a nested block (spikes/NOTES.md rule 45). Where DDL
      # does not roll back (DB::Dialect.transactional_ddl? false: MySQL,
      # whose every DDL statement commits), there is no transaction to run
      # it in, and a migration may do without (disable_ddl_transaction!):
      # run_version_in_steps.
      def run_version(version, ops, forward, sql, rebuilt)
        if @alone || !Dialect.transactional_ddl?
          run_version_in_steps(version, ops, forward, sql, rebuilt)
          return nil
        end
        @connection.transaction do
          run_operations(ops, forward)
          check_foreign_keys(rebuilt) if rebuilt != ""
          @connection.execute(sql, [version])
        end
        nil
      end

      # A version where DDL commits as it runs (MySQL): its statements run
      # one by one, counted, and `sql` (the schema_migrations INSERT or
      # DELETE) only after the last. When one fails, those before it stay
      # applied, and the error says so (DB::Error "migration <version>
      # failed at statement <n> of <m>; statements 1..<n-1> were applied
      # and cannot be rolled back (MySQL DDL commits implicitly):
      # <message>", or "...; nothing was applied: <message>" when the first
      # fails); the version is not recorded. Every statement is
      # counted before the first runs, so an operation the DDL refuses (a
      # partial index) raises before anything is applied.
      #
      # Where the database can roll back DDL (SQLite), for a migration that
      # wants no transaction, each operation has one of its own instead
      # (run_step_alone), and the error counts those ("step").
      def run_version_in_steps(version, ops, forward, sql, rebuilt)
        own_transactions = Dialect.transactional_ddl?
        @step_word = own_transactions ? "step" : "statement"
        @step_reason = own_transactions ? "disable_ddl_transaction!" : "MySQL DDL commits implicitly"
        @statement_total = own_transactions ? ops.size : statement_count(ops)
        @statement_at = 0
        run_steps(version, ops, forward)
        check_foreign_keys(rebuilt) if rebuilt != "" && !own_transactions
        @connection.execute(sql, [version])
        nil
      end

      # run_operations_in_steps, with a failure reported as
      # run_version_in_steps says. A non-yielding method holding the rescue
      # (spikes/NOTES.md rules 32/45).
      def run_steps(version, ops, forward)
        if Dialect.transactional_ddl?
          Cybertrain::Schema.schema_extras.run_steps_alone(self, ops, forward)
        else
          run_operations_in_steps(ops, forward)
        end
        nil
      rescue StandardError => e
        at = @statement_at
        total = @statement_total
        # A local first (spikes/NOTES.md rule 58).
        applied = if at <= 1
                    "nothing was applied"
                  else
                    "#{@step_word}s 1..#{at - 1} were applied and cannot be rolled back (#{@step_reason})"
                  end
        if @statement_script
          applied = if at <= 1
                      "#{@step_word} 1 is a script of several statements, which may be partly applied"
                    else
                      "#{applied}; #{@step_word} #{at} is a script of several statements, which may be partly applied"
                    end
        end
        message = "migration #{version} failed at #{@step_word} #{at} of #{total}#{@step_named}; #{applied}: " \
                  "#{e.message}"
        raise Error, message
      end

      # Whether an `execute` runs `sql` as a script of several statements:
      # it has no binds and a `;` before its end (DB::Connection#exec_script
      # runs the statements one by one, and stops at the first that fails).
      def script_of_several?(op)
        return false unless op.exec_binds.empty?

        text = op.exec_sql.to_s.strip
        text = text[0, text.size - 1].to_s while text.end_with?(";")
        text.include?(";")
      end

      # How many statements run_operations_in_steps runs for `ops`.
      def statement_count(ops)
        count = 0
        ops.each do |op|
          if op.kind == :execute || op.kind == :reversible_up || column_encryption?(op)
            count += 1
          elsif op.kind == :reversible_down
            nil
          elsif rebuilds_table?(op)
            count += backfills?(op) ? 2 : 1
          elsif op.kind == :remove_index
            count += 1
          else
            count += Dialect.ddl_statements(op).size
          end
        end
        count
      end

      # Whether a rebuild operation first writes a default into the NULL
      # cells (change_column_null to NOT NULL with a default).
      def backfills?(op)
        op.kind == :change_column_null && !op.null && op.exec_sql != ""
      end

      # run_operations for a version without a transaction: each statement
      # counted in @statement_at before it runs. An :add_reference and its
      # :add_foreign_key run as their own statements (MySQL adds a foreign
      # key to an existing table); a rebuild operation is
      # DB::Dialect.migrator_rebuild's one statement, after its backfill;
      # a :remove_index drops the index run_operations would.
      def run_operations_in_steps(ops, forward)
        ops.each do |op|
          @statement_script = false
          if op.kind == :execute || op.kind == :reversible_up
            @statement_at += 1
            @statement_script = script_of_several?(op)
            run_data_statement(op)
          elsif column_encryption?(op)
            @statement_at += 1
            run_column_encryption(op)
          elsif op.kind == :reversible_down
            nil
          elsif rebuilds_table?(op)
            if backfills?(op)
              @statement_at += 1
              @connection.execute(op.exec_sql, op.exec_binds)
            end
            @statement_at += 1
            run_rebuild(op)
          elsif op.kind == :remove_index
            @statement_at += 1
            name = index_to_remove(op, forward)
            named = Cybertrain::Migration::Operation.new(:remove_index, op.table_text, name, :string, true, nil, 0, "",
                                                         op.columns, false, "")
            Dialect.ddl_statements(named).each { |stmt| @connection.exec_script(stmt) }
          else
            # MySQL: a NOT NULL column without a default on a table with
            # rows is refused here, before its first statement, as SQLite
            # refuses it (DB::Dialect.migrator_check_operation).
            @statement_at += 1
            Dialect.migrator_check_operation(@connection, op)
            Dialect.ddl_statements(op).each_with_index do |stmt, i|
              @statement_at += 1 if i > 0
              @connection.exec_script(stmt)
            end
          end
        end
        nil
      end

      # "posts, comments": the tables `ops` rebuild, each once, "" for none.
      def rebuilt_tables(ops)
        names = Array.new(0) { "" }
        i = 0
        while i < ops.size
          op = ops[i]
          folded = i > 0 && Dialect.migrator_folds_reference?(ops[i - 1], op)
          names << op.table_text if rebuilds_table?(op) && !folded && !names.include?(op.table_text)
          i += 1
        end
        names.join(", ")
      end

      def check_foreign_keys(rebuilt)
        found = Dialect.migrator_foreign_key_check(@connection)
        return nil if found == ""
        message = "foreign key check failed after rebuilding #{rebuilt}: #{found}"
        raise Error, message
      end

      # One rebuild operation, from the live schema dumped now (after the
      # version's earlier operations): DB::Dialect.migrator_rebuild (on
      # SQLite the table rebuilt by its procedure, with its triggers and
      # its sqlite_sequence value as they were).
      def run_rebuild(op)
        definition = Cybertrain::DB::SchemaDumper.dump(@connection, op.table_text)
        if Cybertrain::Schema.schema_extras.extra_rebuild?(op)
          Cybertrain::Schema.schema_extras.rebuild_with_extra(@connection, op, definition)
        else
          Dialect.migrator_rebuild(@connection, op, definition)
        end
        nil
      end

      # Whether run_rebuild runs `op`, which reads the live schema.
      def rebuilds_table?(op) = op.rebuilds? || Cybertrain::Schema.schema_extras.extra_rebuild?(op)

      # Base#up/#down start from an empty operation list, but a migration
      # that overrides up/down itself only appends to it, so running the same
      # instance twice (migrate, rollback, migrate) would replay stale
      # operations. Clearing the list first makes every run record afresh.
      def record(migration, forward)
        migration.operations__migration.clear
        if forward
          migration.forward__migration
        else
          migration.backward__migration
        end
        nil
      end

      # record for the run itself: the migration may ask the database, and an
      # error says which version it is and that nothing of it ran. A
      # non-yielding method holding the rescue (spikes/NOTES.md rules 32/45).
      def record_version(version, migration, forward)
        migration.attach__migration(version, @connection, @quiet)
        record(migration, forward)
        nil
      rescue Cybertrain::Migration::IrreversibleMigration => e
        message = "version #{version} is irreversible: #{e.message}; nothing of it was reverted"
        raise Cybertrain::Migration::IrreversibleMigration, message
      rescue StandardError => e
        message = "migration #{version} stopped before its first step, so this run applied nothing of it: #{e.message}"
        raise Error, message
      end

      # Records `down` once, only to learn whether it can be recorded at all,
      # and names the version in the error when it cannot. Without the
      # database (attach), whose schema may not yet be the one this version is
      # rolled back in. A non-yielding method holding the rescue
      # (spikes/NOTES.md rules 32/45).
      def check_reversible(version, migration)
        migration.attach__migration(version, nil, true)
        record(migration, false)
        nil
      rescue Cybertrain::Migration::IrreversibleMigration => e
        # A local first: a String made inside the argument list can be freed
        # before the exception holds it (spikes/NOTES.md rule 58).
        message = "version #{version} is irreversible: #{e.message}"
        raise Cybertrain::Migration::IrreversibleMigration, message
      rescue Cybertrain::Migration::SchemaUnknown
        # What it asks the database can only be told when its turn comes.
        nil
      end

      # Runs `ops` in order. An :execute (Base#execute) runs its statement on
      # this connection, inside the version's transaction like the rest;
      # without binds it goes through exec_script, so it may hold several
      # statements; a :reversible_up runs the same way and a :reversible_down
      # (the other direction's statement) is skipped. A rebuild operation
      # goes through `run_rebuild`. Two other operations get special handling:
      # - an :add_reference directly followed by its :add_foreign_key
      #   (Base#add_reference's default) runs as one ADD COLUMN ... REFERENCES
      #   where the adapter folds them (DB::Dialect.migrator_folds_reference?:
      #   SQLite, which cannot add a foreign key on its own);
      # - a :remove_index drops the index `forward` (the
      #   migration's forward operations, when rolling back) created on those
      #   columns, else the derived index_<table>_on_<cols> when it exists,
      #   else the one index on exactly those columns.
      def run_operations(ops, forward)
        i = 0
        while i < ops.size
          op = ops[i]
          if i + 1 < ops.size && Dialect.migrator_folds_reference?(op, ops[i + 1])
            run_sql(Dialect.migrator_reference_statements(op, ops[i + 1].to_table))
            i += 2
          else
            if op.kind == :execute || op.kind == :reversible_up
              run_data_statement(op)
            elsif column_encryption?(op)
              run_column_encryption(op)
            elsif op.kind == :reversible_down
              nil
            elsif rebuilds_table?(op)
              run_rebuild(op)
            elsif op.kind == :remove_index
              @connection.exec_script(Dialect.migrator_drop_index_sql(op.table_text, index_to_remove(op, forward)))
            else
              run_sql(Dialect.ddl_statements(op))
            end
            i += 1
          end
        end
        nil
      end

      # An :encrypt_column or :decrypt_column (Migration::Base#encrypt_column,
      # docs/design.md D110).
      def column_encryption?(op)
        op.kind == :encrypt_column || op.kind == :decrypt_column
      end

      # Rewrites the column's values on this connection (so in the version's
      # transaction where there is one): encrypting reads the rows whose
      # value is set, not empty and not already a payload (`"1:"...`),
      # decrypting those whose value is a payload, and each is written back
      # by id. The other rows are not read, which makes either direction
      # safe to run again. Refused before any row is read when
      # CYBERTRAIN_ENCRYPTION_KEY is not set.
      def run_column_encryption(op)
        table = op.table_text
        column = op.name
        encrypting = op.kind == :encrypt_column
        if Cybertrain.config.encryption_key.empty?
          message = "#{op.kind} #{table}.#{column}: CYBERTRAIN_ENCRYPTION_KEY is not set; set it to the key the " \
                    "application encrypts with (a new one: `cybertrain secret --hex`)"
          raise Error, message
        end
        quoted_table = Dialect.quote_ident(table)
        quoted = Dialect.quote_ident(column)
        prefix = Cybertrain::Encryptor::PAYLOAD_PREFIX
        which = if encrypting
                  "#{quoted} IS NOT NULL AND #{quoted} <> '' AND #{quoted} NOT LIKE '#{prefix}%'"
                else
                  "#{quoted} LIKE '#{prefix}%'"
                end
        found = SchemaDumper.primary_key_of(@connection, table)
        key = Dialect.quote_ident(found.nil? ? "id" : found.key_name)
        text_key = !found.nil? && found.text_key?
        rows = @connection.execute("SELECT #{key} AS id, #{quoted} AS value FROM #{quoted_table} WHERE #{which} " \
                                   "ORDER BY #{key}")
        update = "UPDATE #{quoted_table} SET #{quoted} = ? WHERE #{key} = ?"
        rows.each do |row|
          id = row["id"].to_s
          text = Cybertrain::Cast.str(row["value"])
          # LIKE is the database's; the prefix is checked here again, as
          # the payload's own test (Encryptor#decrypt).
          next if text.start_with?(prefix) == encrypting

          value = encrypting ? Cybertrain::Crypto.encrypt(text) : column_plain_text(op, id, text)
          binds = Cybertrain::Cast.empty_binds
          binds << value
          if text_key
            binds << id
          else
            binds << id.to_i
          end
          @connection.execute(update, binds)
        end
        nil
      end

      # The text of one payload, or DB::Error naming the row when it does
      # not decrypt. A non-yielding method holding the rescue
      # (spikes/NOTES.md rules 32/45).
      def column_plain_text(op, id, payload)
        Cybertrain::Crypto.decrypt(payload)
      rescue Cybertrain::Encryptor::Error => e
        # A local first (spikes/NOTES.md rule 58).
        message = "#{op.kind} #{op.table_text}.#{op.name}: the value of id #{id} does not decrypt: #{e.message}"
        raise Error, message
      end

      def run_data_statement(op)
        if op.exec_binds.empty?
          @connection.exec_script(op.exec_sql)
        else
          @connection.execute(op.exec_sql, op.exec_binds)
        end
        nil
      end

      def run_sql(statements)
        statements.each { |sql| @connection.exec_script(sql) }
        nil
      end

      # Whether `ops` drop an index they do not name.
      def unnamed_index?(ops)
        i = 0
        while i < ops.size
          return true if ops[i].kind == :remove_index && ops[i].name == ""

          i += 1
        end
        false
      end

      def index_to_remove(op, forward)
        return op.name if op.name != ""

        table = op.table_text
        forward.each do |f|
          next unless f.kind == :add_index && f.name != ""
          return f.name if f.table_text == table && f.columns == op.columns
        end
        derived = Cybertrain::Schema::Index.derived_name(table, op.columns)
        names = index_names_on(table, op.columns)
        return derived if names.empty? || names.include?(derived)
        names[0]
      end

      # Names of the indexes on `table` whose columns are exactly `columns`.
      def index_names_on(table, columns)
        result = Array.new(0) { "" }
        Dialect.schema_index_rows(@connection, table).each do |row|
          name = row["name"].to_s
          cols = Dialect.schema_index_columns(@connection, table, name)
          result << name if cols == columns
        end
        result
      end

      # The index in `migrations` of the entry for `version`, or -1.
      def entry_index(migrations, version)
        i = 0
        while i < migrations.size
          return i if migrations[i][0] == version
          i += 1
        end
        -1
      end
    end
  end
end
