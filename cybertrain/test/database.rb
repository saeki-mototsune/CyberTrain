# Cybertrain::Test::Database -- steps 1 and 2 of one bundled test
# (docs/design.md D82 and D83): the database is emptied, then
# the fixtures are inserted. `cybertrain test`'s program (gen/tests.rb)
# registers both through Test.before_each_bundled:
#
#   def self.fixtures_hook
#     -> {
#       Cybertrain::Test::Database.clear_and_load_fixtures!(Gen::TestData::TABLES, Gen::TestData::FIXTURE_SQL,
#                                                           Gen::TestData::FIXTURE_TIMESTAMPS,
#                                                           Gen::TestData::FIXTURE_ENCRYPTED_COUNTS,
#                                                           Gen::TestData::FIXTURE_ENCRYPTED,
#                                                           Gen::TestData::FIXTURE_ENCRYPTED_COLUMNS)
#       nil
#     }
#   end
#   Cybertrain::Test.before_each_bundled(Gen::Tests.fixtures_hook)
#
# gen/tests.rb registers both in one call, Database.clear_and_load_fixtures!,
# one transaction for the clear and the inserts together;
# clear! and load_fixtures! are the same steps as a transaction each, and
# clear_and_load! is the one call for fixtures without encrypted columns.
#
# A value of a column the model `encrypts` is written in the fixture as
# text (docs/design.md D110): its INSERT binds a `?` to the payload
# Crypto.encrypt makes of it with the configured key, made afresh at every
# load. Without CYBERTRAIN_ENCRYPTION_KEY the load is refused, before the
# database is touched, naming the columns and the variable.
#
# By default not Rails' transactional tests: every table's rows are deleted
# instead (docs/design.md D82 says why). With
# Test.use_transactional_tests on (D165), the clear and the load run only
# when the database may not hold exactly the fixtures, and each test then
# runs in DB.begin_test_transaction's transaction, rolled back after it.
# Each clear-and-load transaction is on one connection, with
# `PRAGMA foreign_keys = OFF` around it (a no-op inside a transaction, so
# it brackets the BEGIN and the COMMIT).
#
# Both steps refuse a database that is not a test one, before touching
# it: the configured environment must be "test" and the connected
# database `storage/test.sqlite3` itself, a file carrying the mark the
# bundle writes into every database it creates (Database::TEST_MARKER), or
# a private in-memory database. A development or production database is
# never emptied, whatever a program connected to.
#
# On MySQL (DB::Dialect, cybertrain/db/mysql/test_database.rb) the guard is
# the environment "test", a database name that ends in "_test", and the
# table cybertrain_test_marker in the database (created when the database
# is empty; a database with tables and no marker is refused). Its ALTER
# TABLE ... AUTO_INCREMENT = 1 commits, so there the clear runs before the
# inserts' transaction instead of inside it.
#
# Spinel rules followed: 58 (messages built into a local before raise), 33
# (the rescue names JSON's errors with StandardError), 67 (only plain
# methods are called on DB.with's connection).
require "json"
require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/model"
require "cybertrain/config"
require "cybertrain/encryptor"

module Cybertrain
  module Test
    # What a fixture accessor raises for a label its file does not have
    # (`posts(:three)`).
    # @api public
    class FixtureNotFound < StandardError
    end

    # The fixture's id, for the generated accessors: the id at label's
    # position in `labels`.
    # @param set [String] the fixture file's table (`"posts"`)
    # @param label [Symbol, String] the label (`:one`)
    # @param labels [Array<String>] the file's labels (Gen::TestData::LABELS_<set>)
    # @param ids [Array<Integer>] their ids, parallel
    # @return [Integer]
    # @raise [Cybertrain::Test::FixtureNotFound] "No fixture named 'three'
    #   found for fixture set 'posts'"
    # @api private
    def self.fixture_id(set, label, labels, ids) = ids[fixture_place(set, label, labels)]

    # fixture_id for a table whose key is a String.
    # @param keys [Array<String>]
    # @return [String]
    # @api private
    def self.fixture_key(set, label, labels, keys) = keys[fixture_place(set, label, labels)]

    # The position of `label` in `labels`.
    # @api private
    def self.fixture_place(set, label, labels)
      name = label.to_s
      i = labels.index(name)
      if i.nil?
        message = "No fixture named '#{name}' found for fixture set '#{set}'"
        raise FixtureNotFound, message
      end
      i.to_i
    end

    # The bundle's per-test clear and fixture load.
    # @api private
    module Database
      # The framework's own tables (created on first use, not in
      # db/schema.rb), emptied with the application's when they exist.
      FRAMEWORK_TABLES = %w[cybertrain_jobs cybertrain_job_slots cybertrain_cache cybertrain_messages cybertrain_schedules cybertrain_feeds cybertrain_leases].freeze

      # The test database's file under the application.
      TEST_PATH = "storage/test.sqlite3".freeze

      # Deletes every row of `tables` (db/schema.rb's, Gen::TestData::TABLES)
      # and of the framework tables present, and empties sqlite_sequence so
      # ids start again at 1: one transaction, foreign keys off.
      # @param tables [Array<String>]
      # @return [nil]
      # @raise [RuntimeError] when the database is not a test database
      #   (nothing is deleted)
      def self.clear!(tables)
        Database.refuse_unless_test_database
        DB.with { |c| Database.clear_on(c, tables) }
        nil
      end

      # Runs each fixture INSERT, binding its `?`s (counts[i] of them) to
      # the Clock's time (Model.now_string): one transaction, foreign keys
      # off, as Rails' disable_referential_integrity.
      # @param sql [Array<String>] Gen::TestData::FIXTURE_SQL
      # @param counts [Array<Integer>] Gen::TestData::FIXTURE_TIMESTAMPS
      # @return [nil]
      # @raise [RuntimeError] when the database is not a test database
      def self.load_fixtures!(sql, counts)
        Database.refuse_unless_test_database
        now = Cybertrain::Model.now_string
        DB.with { |c| Database.load_on(c, sql, counts, now) }
        nil
      end

      # Steps 1 and 2 in one transaction (what the bundle runs before each
      # test): the clear of {clear!}, then the inserts of {load_fixtures!},
      # committed together, foreign keys off around them.
      # @param tables [Array<String>] Gen::TestData::TABLES
      # @param sql [Array<String>] Gen::TestData::FIXTURE_SQL
      # @param counts [Array<Integer>] Gen::TestData::FIXTURE_TIMESTAMPS
      # @return [nil]
      # @raise [RuntimeError] when the database is not a test database
      #   (nothing is deleted)
      def self.clear_and_load!(tables, sql, counts)
        Database.refuse_unless_test_database
        now = Cybertrain::Model.now_string
        none = Array.new(0) { "" }
        DB.with { |c| Database.reset_on(c, true, tables, sql, counts, now, Array.new(0) { 0 }, none) }
        nil
      end

      # {clear_and_load!} for fixtures that set a column the model
      # `encrypts` (what gen/tests.rb calls): before its timestamps, the
      # statement at i binds encrypted_counts[i] `?`s to the payloads of the
      # next values of `encrypted`, each encrypted with the configured key
      # ({Crypto.encrypt}, a fresh nonce at every load).
      # @param tables [Array<String>] Gen::TestData::TABLES
      # @param sql [Array<String>] Gen::TestData::FIXTURE_SQL
      # @param counts [Array<Integer>] Gen::TestData::FIXTURE_TIMESTAMPS
      # @param encrypted_counts [Array<Integer>] Gen::TestData::FIXTURE_ENCRYPTED_COUNTS
      # @param encrypted [Array<String>] Gen::TestData::FIXTURE_ENCRYPTED, the texts
      # @param columns [Array<String>] Gen::TestData::FIXTURE_ENCRYPTED_COLUMNS,
      #   `"<table>.<column>"` of each text
      # @return [nil]
      # @raise [RuntimeError] when the database is not a test database
      #   (nothing is deleted)
      # @raise [Cybertrain::Encryptor::Error] when a text is to be
      #   encrypted and CYBERTRAIN_ENCRYPTION_KEY is not set (nothing is
      #   deleted)
      def self.clear_and_load_fixtures!(tables, sql, counts, encrypted_counts, encrypted, columns)
        transactional = Cybertrain::Test.transactional_case?
        unless transactional && @fixtures_clean
          Database.refuse_unless_test_database
          payloads = Database.fixture_payloads(encrypted, columns)
          now = Cybertrain::Model.now_string
          DB.with { |c| Database.reset_on(c, true, tables, sql, counts, now, encrypted_counts, payloads) }
          @loads += 1
        end
        # A test that is not transactional changes the rows for good.
        @fixtures_clean = transactional
        return nil unless transactional

        DB.begin_test_transaction
        Cybertrain::Test.after_this_case(-> { Database.end_test_transaction })
        nil
      end

      # Whether the database holds exactly the fixtures: true after a load
      # that a transactional test then rolled back to (D165), so the next
      # transactional test skips the clear and the load.
      @fixtures_clean = false
      @loads = 0

      # How many times {clear_and_load_fixtures!} cleared and loaded.
      # @api private
      def self.loads = @loads

      # The end of a transactional test (D165): its transaction rolled back.
      # When something committed it during the test (a COMMIT by hand, a
      # CREATE TABLE on MySQL), the next test clears and loads again.
      # @return [nil]
      # @api private
      def self.end_test_transaction
        @fixtures_clean = false unless DB.rollback_test_transaction
        nil
      end

      # The payloads of `encrypted`, in order; refused, naming `columns`
      # (each once) and the variable, when there is a text to encrypt and
      # no key.
      def self.fixture_payloads(encrypted, columns)
        payloads = Array.new(0) { "" }
        return payloads if encrypted.empty?

        if Cybertrain.config.encryption_key.empty?
          names = Array.new(0) { "" }
          columns.each { |name| names << name unless names.include?(name) }
          message = "fixtures set #{names.join(", ")}, which the model encrypts (`encrypts`), and CYBERTRAIN_ENCRYPTION_KEY " \
                    "is not set; set it for the tests (64 hex characters: `cybertrain secret --hex`)"
          raise Cybertrain::Encryptor::Error, message
        end
        encrypted.each { |text| payloads << Cybertrain::Crypto.encrypt(text) }
        payloads
      end

      # The `PRAGMA application_id` the bundle writes into every database it
      # creates ("CyTr", 0x43795472): the positive proof that a file is one
      # `cybertrain test` made and may delete or empty again.
      TEST_MARKER = 0x43795472

      # "" when env and path name a database the per-test clear may empty,
      # else the refusal: never the development or production database
      # ({other_environment}); only in the test environment; and only a
      # private in-memory database, the default test file
      # ({default_test_file?}) or a file carrying {TEST_MARKER}.
      # @return [String]
      def self.refusal(env, path)
        return "" if env == "test" && DB::Connection.private_database?(path)

        file = Database.uri_file(path)
        other = file.empty? ? "" : Database.other_environment(file)
        return "Test::Database refuses to empty #{path}: it is the #{other} database" unless other.empty?
        unless env == "test" && !file.empty?
          return "Test::Database refuses to empty #{path}: not a test database (env #{env})"
        end
        return "" if Database.default_test_file?(file) || Database.marked?(file)

        "Test::Database refuses to empty #{path}: #{NOT_CREATED}"
      end

      # Writes {TEST_MARKER} into the database `connection` is open on, and
      # checkpoints, so the mark is in the file's own header (where
      # {marked?} reads it) and not only in its write-ahead log. What the
      # bundle does to every database it creates.
      # @param connection [Cybertrain::DB::Connection]
      # @return [nil]
      # @api private
      def self.mark!(connection)
        DB::Dialect.test_database_mark(connection, TEST_MARKER)
      end

      # The end of the refusal of an existing file without {TEST_MARKER}.
      NOT_CREATED = "not a database cybertrain test created; delete it yourself or name another file".freeze

      # The environment ("development" or "production") whose database the
      # plain file `file` is, "" when it is neither: named
      # development.sqlite3 or production.sqlite3 in any letter case (or a
      # symlink to such a file), or the same file as storage/<env>.sqlite3
      # (File.identical? when both exist, so a case-insensitive file system
      # or a link cannot hide it; else the absolute paths).
      # @param file [String]
      # @return [String]
      # @api private
      def self.other_environment(file)
        real = Database.real_path(file)
        found = ""
        ["development", "production"].each do |env|
          next unless found.empty?

          name = "#{env}.sqlite3"
          if File.basename(file).downcase == name || (!real.empty? && File.basename(real).downcase == name) ||
             Database.same_file?(file, "storage/#{name}")
            found = env
          end
        end
        found
      end

      # Whether `file` and `other` name one file: File.identical? when both
      # exist, else their absolute paths are equal.
      # @api private
      def self.same_file?(file, other)
        return File.identical?(file, other) if File.exist?(file) && File.exist?(other)

        File.expand_path(file) == File.expand_path(other)
      end

      # Whether `file` is this application's own storage/test.sqlite3 (the
      # working directory's), in any spelling (relative, absolute,
      # `storage//test.sqlite3`): the same file ({same_file?}), whose real
      # file is that name in that directory. Another project's
      # storage/test.sqlite3 is not, nor a storage/test.sqlite3 that is a
      # symlink to another file or into another directory.
      # @param file [String]
      # @return [Boolean]
      # @api private
      def self.default_test_file?(file)
        return false unless Database.same_file?(file, TEST_PATH)
        return true unless File.exist?(file) || File.symlink?(file)

        real = Database.real_path(file)
        return false if real.empty?

        File.basename(real) == File.basename(TEST_PATH) &&
          File.dirname(real) == Database.real_path(File.dirname(TEST_PATH))
      end

      # Whether `file` is a SQLite database carrying {TEST_MARKER}: read from
      # its header (the 4 bytes at 68, big-endian) without opening it with
      # SQLite, so nothing is created or changed.
      # @param file [String]
      # @return [Boolean]
      # @api private
      def self.marked?(file)
        return false unless File.file?(file)

        head = File.binread(file, 100).to_s
        return false unless head.bytesize == 100 && head.byteslice(0, 15) == "SQLite format 3" && head.getbyte(15) == 0

        id = (head.getbyte(68) << 24) | (head.getbyte(69) << 16) | (head.getbyte(70) << 8) | head.getbyte(71)
        id == TEST_MARKER
      end

      # Whether the bundle may delete `file` (and its -wal / -shm) before it
      # creates a new test database there: there is nothing (a dangling
      # symlink counts as nothing, and removing it leaves its target alone),
      # it is the default test file, it carries {TEST_MARKER}, or it is
      # empty with no write-ahead log holding data (an empty file is all a
      # new SQLite database is until its first checkpoint, so a non-empty
      # -wal beside it may be a database).
      # @param file [String]
      # @return [Boolean]
      # @api private
      def self.deletable?(file)
        return true unless File.exist?(file)
        return true if Database.default_test_file?(file) || Database.marked?(file)
        return false unless File.file?(file) && File.size(file).zero?

        wal = "#{file}-wal"
        !File.exist?(wal) || File.size(wal).zero?
      end

      # The file a database path names: the path itself, or the path part
      # of a `file:` URI ("" for a URI form this does not read).
      # @return [String]
      def self.uri_file(path)
        return path unless path.start_with?("file:")

        rest = path[5, path.size - 5].to_s
        return "" if rest.include?("?") || rest.include?("#") || rest.include?("%")

        rest = rest[11, rest.size - 11].to_s if rest.start_with?("//localhost/")
        if rest.start_with?("//")
          return "" unless rest.start_with?("///")

          rest = rest[2, rest.size - 2].to_s
        end
        rest
      end

      # The real path of an existing file or directory; "" when there is
      # none (a missing file, a dangling symlink).
      # @return [String]
      def self.real_path(path)
        return "" unless File.exist?(path)

        File.realpath(path)
      rescue StandardError
        ""
      end

      # Raises the refusal of the connected database ({refusal} on SQLite,
      # whose database is a file; MySQL decides from the URL: the
      # environment and a name that ends in "_test"), before anything
      # connects.
      def self.refuse_unless_test_database
        env = Cybertrain.config.env
        path = DB.connected_path
        message = DB::Dialect.test_database_refusal(env, path, Database.refusal(env, path))
        raise message unless message.empty?

        nil
      end

      def self.clear_on(c, tables)
        Database.reset_on(c, true, tables, Array.new(0) { "" }, Array.new(0) { 0 }, "", Array.new(0) { 0 },
                          Array.new(0) { "" })
      end

      def self.load_on(c, sql, counts, now)
        Database.reset_on(c, false, Array.new(0) { "" }, sql, counts, now, Array.new(0) { 0 }, Array.new(0) { "" })
      end

      # One transaction, foreign keys off around it: with `clear`, the
      # deletes of `tables` and of the framework tables present, and their
      # ids reset (DB::Dialect.reset_sequences); then the inserts, and
      # DB::Dialect.foreign_key_violation before the COMMIT (a belongs_to
      # label or id that names no row: a foreign-key failure, which turning
      # foreign keys on again would not report). On a failure it rolls
      # back, turns foreign keys on again and re-raises. Refused inside an
      # open transaction, whose rows the deletes would join, and when the
      # connection's database is not one it may empty
      # (DB::Dialect.test_database_claim: on MySQL, a database without the
      # marker table that holds tables).
      #
      # Where DDL is not transactional (DB::Dialect.transactional_ddl?
      # false: MySQL, whose ALTER TABLE ... AUTO_INCREMENT = 1 commits), the
      # deletes and the id reset run before the transaction, each statement
      # on its own, and only the inserts are in it: a failing insert or a
      # foreign key violation rolls back the inserts, not the clear.
      #
      # The insert at i binds, in order, encrypted_counts[i] of `payloads`
      # (the next ones; none past the end of encrypted_counts), then
      # counts[i] times `now`.
      def self.reset_on(c, clear, tables, sql, counts, now, encrypted_counts, payloads)
        if c.in_transaction?
          message = "Test::Database cannot clear or load fixtures inside an open transaction (DB.transaction or a BEGIN)"
          raise message
        end
        claim = DB::Dialect.test_database_claim(c, DB.connected_path)
        raise claim unless claim.empty?

        cleared = Array.new(0) { "" }
        if clear
          present = DB::Dialect.table_names(c)
          tables.each { |t| cleared << t }
          FRAMEWORK_TABLES.each { |t| cleared << t if present.include?(t) }
        end
        clear_inside = DB::Dialect.transactional_ddl?
        DB::Dialect.foreign_keys_off(c)
        begin
          Database.clear_tables(c, cleared) if clear && !clear_inside
          c.begin!
          Database.clear_tables(c, cleared) if clear && clear_inside
          i = 0
          at = 0
          while i < sql.size
            binds = Array.new(0) { "" }
            stop = at + (i < encrypted_counts.size ? encrypted_counts[i] : 0)
            while at < stop
              binds << payloads[at]
              at += 1
            end
            counts[i].times { binds << now }
            c.execute(sql[i], binds)
            i += 1
          end
          # Fixtures bring ids of their own; the next record's must be free.
          DB::Dialect.sync_sequences(c) unless sql.empty?
          problem = sql.empty? ? "" : Database.foreign_key_problem(c)
          raise problem unless problem.empty?

          c.commit!
        rescue StandardError => e
          Database.restore_after_failure(Database.rollback_step(c), Database.foreign_keys_step(c))
          raise e
        end
        DB::Dialect.foreign_keys_on(c)
        nil
      end

      # Deletes every row of `cleared` and resets their ids.
      # @return [nil]
      def self.clear_tables(c, cleared)
        cleared.each { |t| DB::Dialect.test_database_clear_table(c, t) }
        DB::Dialect.reset_sequences(c, cleared)
        nil
      end

      # The first row that names no row of its parent, as a message ("" when
      # there is none): DB::Dialect.foreign_key_violation's description (its
      # table, its id (the fixture's id), the column and the parent table),
      # and the fixture file of that parent.
      # @return [String]
      def self.foreign_key_problem(c)
        violation = DB::Dialect.foreign_key_violation(c)
        return "" if violation.empty?

        parent = Database.violation_parent(violation)
        "fixtures: #{violation} (a belongs_to label or id with no fixture in test/fixtures/#{parent}.yml)"
      end

      # The parent table a foreign_key_violation description ends with
      # ("..., which names no row of <parent>").
      # @return [String]
      def self.violation_parent(violation)
        marker = "which names no row of "
        at = violation.rindex(marker)
        return "" if at.nil?

        start = at + marker.size
        violation[start, violation.size - start].to_s
      end

      # After a failure: the rollback, then foreign keys on again, each
      # attempted whatever the other did; neither may replace the error
      # being re-raised.
      # @param rollback [Proc]
      # @param foreign_keys_on [Proc]
      # @return [nil]
      def self.restore_after_failure(rollback, foreign_keys_on)
        Database.attempt(rollback)
        Database.attempt(foreign_keys_on)
        nil
      end

      def self.attempt(step)
        step.call
        nil
      rescue StandardError
        nil
      end

      def self.rollback_step(c)
        -> {
          c.rollback!
          nil
        }
      end

      def self.foreign_keys_step(c)
        -> {
          DB::Dialect.foreign_keys_on(c)
          nil
        }
      end
    end
  end
end
