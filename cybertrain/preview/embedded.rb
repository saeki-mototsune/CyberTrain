# A CyberTrain application inside a process that has Rails: what lets a Rails
# application's RSpec suite call the code it moved to CyberTrain
# (cybertrain-rails does it with `config.cybertrain.spec_mode = :inprocess`).
# CRuby only, as all of cybertrain/preview: nothing the compiler sees may
# require it, and a pass here is not acceptance of the compiled program.
#
#   require "cybertrain/preview/embedded"
#   Cybertrain::Preview::Embedded.load(root: "app/ctrain", packages: spin_flags_directories)
#   app = Cybertrain::Preview::Embedded.boot(database: :own)
#
# Both sides define `I18n`, `ApplicationController`, `Integer#days` and more.
# CyberTrain's files are compiled from a rewritten source (embedded/source.rb),
# in which those constants have the prefix `Cybertrain` and the methods of
# core classes are a refinement (embedded/core_extensions.rb); Rails' files,
# constants and core classes are as they were. docs/design.md D229.
require "monitor"
require_relative "../feature_catalog"
require_relative "embedded/source"

module Cybertrain
  module Preview
    # Loads and boots a CyberTrain application inside a CRuby process that
    # has Rails, without changing Rails' constants or core classes. It is for
    # the cybertrain-rails gem, whose in-process RSpec mode calls it; an
    # application's own code does not, and it is never compiled
    # (docs/design.md D229).
    # @api public
    module Embedded
      # The constants a Rails application or its gems define too, renamed
      # whatever {load} is given.
      # @api public
      ALWAYS_RENAMED = %i[I18n ActiveSupport ActiveModel ActiveRecord ActiveJob ActionMailer ActionDispatch
                          ActionController AbstractController Arel Rails ViewComponent ApplicationController ApplicationHelpers
                          ApplicationHelper ApplicationRecord ApplicationJob ApplicationMailer
                          DATE_FORMATS].freeze
      PREFIX = "Cybertrain".freeze

      # The framework file that starts everything, and the test database's
      # runner, for each adapter.
      ENTRIES = {
        sqlite: ["cybertrain", "cybertrain/test/bundle"],
        mysql: ["cybertrain/mysql", "cybertrain/test/bundle_mysql"]
      }.freeze

      FRAMEWORK_ENTRIES = %w[cybertrain cybertrain/mysql cybertrain/core cybertrain/core/mysql].freeze

      # The framework's files that define what Rails defines too.
      CLASHING_FILES =
        %r{/cybertrain/(?:active_job|active_model|active_record|active_support|clock|i18n|rails_names)\.rb\z}

      # Parts of the framework that no application loads.
      FRAMEWORK_TOOLS = %w[cli generator preview].freeze
      # The application's directories, and gen's test program, which is not
      # loaded here.
      APPLICATION_CODE = "{app,config,db,gen,lib}/**/*.rb".freeze
      DEFINING_CODE = "{app,gen,lib}/**/*.rb".freeze
      TEST_PROGRAM = %r{\Agen/(?:tests\.rb\z|test/)}

      # Config's settings that name a file or a directory.
      PATH_SETTINGS = %i[views_root public_root upload_root storage_root secret_key_path database_path
                         database_replica_path].freeze

      # The table in which Rails notes the environment a database is for.
      RAILS_METADATA = "ar_internal_metadata".freeze
      PREPARE = "make Rails' test database with `bin/rails db:test:prepare`, which notes environment = test in " \
                "its #{RAILS_METADATA} table".freeze
      # A test database's name, without its extension.
      TEST_NAME = /(?:\A|[_-])test\z/i
      # Tables {clean_database!} leaves alone: Rails' own, which may have the
      # application's table name prefix or suffix, and the framework's.
      KEPT_TABLES = /schema_migrations|#{RAILS_METADATA}/i
      KEPT_PREFIX = "cybertrain_".freeze

      # The application could not be loaded or booted.
      class Error < StandardError
      end

      # RubyVM::InstructionSequence.load_iseq, which Ruby asks for every file
      # it requires: CyberTrain's are compiled from the rewritten source, any
      # other is left to the next one (bootsnap's) or to Ruby.
      module Hook
        def load_iseq(path)
          return Embedded.compile(path) if Embedded.rewritten_file?(path)

          defined?(super) ? super : nil
        end
      end

      # {load} and {boot}, one thread at a time: Capybara's server may ask
      # while the main thread does, and both change the process's directory.
      LOCK = Monitor.new
      private_constant :LOCK

      @root = nil
      @given_root = nil
      @failure = nil
      @loaded = false
      @app = nil
      @database = nil
      @renamed = {}.freeze
      @originals = {}.freeze
      @directories = []
      @packages = []
      @environment = {}

      class << self
        # The application's directory, its real path; nil before {load}.
        # @return [String, nil]
        # @api public
        attr_reader :root

        # The booted application; nil before {boot}.
        # @return [Cybertrain::Application, nil]
        # @api public
        attr_reader :app

        # What the constants of CyberTrain that Rails has too are called here:
        # `{I18n: :CybertrainI18n, ...}`; empty before {load}.
        # @return [Hash{Symbol => Symbol}]
        # @api public
        attr_reader :renamed

        # @return [Boolean]
        # @api public
        def loaded? = @loaded

        # Loads the framework and the application (config/app.rb, gen/app.rb,
        # gen/migrations.rb) beside what the process has. Nothing is opened or
        # booted. A second call for the same root does nothing; after a load
        # that failed half-way it raises an {Error} with the first one as its
        # cause, since the files that were loaded cannot be loaded again.
        # @param root [String] the application's directory
        # @param packages [Array<String>] the directories of the framework and
        #   of the spin packages (`spin flags`' -I); they go first on
        #   $LOAD_PATH and stay there
        # @param env [Hash{String => String, nil}] the environment while the
        #   application loads and boots, over the process's (nil unsets a
        #   variable). CYBERTRAIN_ENV is "test" when neither has it, and
        #   CYBERTRAIN_TEST_DATABASE names the database, as in `cybertrain
        #   test`, when `env` has no CYBERTRAIN_DATABASE
        # @param rename [Array<String, Symbol>] constants of the application to
        #   rename besides {ALWAYS_RENAMED}: Rails keeps the name
        # @param adapter [Symbol] `:sqlite` or `:mysql`
        # @return [nil]
        # @raise [ArgumentError] for another root than the one loaded
        # @raise [Error] when the framework is already loaded as it is, or
        #   another load_iseq answers before this one
        # @api public
        def load(root:, packages:, env: {}, rename: [], adapter: :sqlite)
          real = File.realpath(root)
          unless @root.nil? || @root == real
            raise ArgumentError, "#{@root} is loaded in this process; it cannot have #{real} too"
          end
          raise ArgumentError, "adapter: must be :sqlite or :mysql, not #{adapter.inspect}" unless ENTRIES.key?(adapter)

          LOCK.synchronize { load_once(real, File.expand_path(root), packages, env, rename, adapter) }
        end

        # Boots the application on its test database and answers it. Every path
        # of the configuration is absolute afterwards, so the application
        # finds its files whatever the process's directory is, which stays
        # what it was. A second call answers the same application.
        #
        # `:own` is `cybertrain test`'s boot: the test database is made afresh
        # and migrated, or refused. `:shared` connects to the configured
        # database as it is (a Rails application's own test database):
        # nothing is created, deleted or migrated. Because {clean_database!}
        # empties it, it must say that it is a test database: Rails' own note
        # (`environment` is `test` in `ar_internal_metadata`) or, where Rails
        # notes nothing, the mark `cybertrain test` leaves and a name that is
        # `test` or ends in `_test`.
        # @param database [Symbol] `:own` or `:shared`
        # @return [Cybertrain::Application]
        # @raise [Cybertrain::Test::Bundle::Refused] when the database is not
        #   one a test may use; nothing was changed
        # @raise [Error] when the application does not boot
        # @api public
        def boot(database:)
          raise ArgumentError, "database: must be :own or :shared" unless %i[own shared].include?(database)

          LOCK.synchronize do
            raise Error, "load the application before boot" unless @loaded
            unless @app.nil?
              return @app if @database == database

              raise ArgumentError, "the application is booted with database: #{@database.inspect}"
            end

            @app = within_application { start(database) }
            @database = database
            @app
          end
        end

        # Whether `path` is a file of the application.
        # @param path [String]
        # @return [Boolean]
        # @api public
        def application_file?(path)
          return false if @root.nil?

          full = File.expand_path(path)
          [@root, @given_root].any? { |dir| full.start_with?("#{dir}/") }
        end

        # The classes and modules each file of the application's app/, lib/
        # and gen/ defines or reopens, read without loading anything: what a
        # Rails file could clash with. Names are full
        # (`Admin::ArticlesController`), as the file has them (before
        # {renamed}), in its order; the module around another definition is
        # one too (`Admin`). Ruby's core classes, which the application may
        # extend, are left out, and so are gen's test programs, which are not
        # loaded here.
        # @example
        #   Cybertrain::Preview::Embedded.application_definitions("app/ctrain")
        #   # => {"app/models/article.rb" => ["Article"], ...}
        # @param root [String]
        # @return [Hash{String => Array<String>}] by path under `root`, for
        #   the files that define any
        # @api public
        def application_definitions(root)
          files = Dir.glob(DEFINING_CODE, base: root).grep_v(TEST_PROGRAM)
          defined = files.to_h do |file|
            paths = Source::Definitions.of(File.join(root, file)).classes.uniq
            paths.reject! { |path| CoreExtensions::NAMES.include?(path.first) }
            [file, paths.map { |path| path.join("::") }]
          end
          defined.reject { |_file, names| names.empty? }
        end

        # The top-level ones of {application_definitions}.
        # @param root [String]
        # @return [Array<String>] sorted
        # @api public
        def application_constants(root)
          application_definitions(root).values.flatten.uniq.grep_v(/::/).sort
        end

        # Deletes every row of the application's database, foreign keys off,
        # but those of `schema_migrations`, `ar_internal_metadata`, the
        # framework's own tables (`cybertrain_*`) and `keep`. Ids go on from
        # where they were: starting them again is an ALTER TABLE on MySQL,
        # which would wait for a transaction Rails has open.
        # @param keep [Array<String>] more tables to leave alone
        # @return [nil]
        # @raise [Error] when the connected database does not say that it is a
        #   test database (see {boot}), or in an open transaction; nothing was
        #   deleted
        # @api public
        def clean_database!(keep: [])
          raise Error, "boot the application before clean_database!" if @app.nil?

          kept = keep.map(&:to_s)
          DB.with do |connection|
            raise Error, "clean_database! cannot run inside an open transaction" if connection.in_transaction?

            problem = unproven(connection, "the connected database")
            raise Error, "clean_database! deletes nothing: #{problem}" unless problem.empty?

            tables = DB::Dialect.table_names(connection)
            tables -= kept
            tables.reject! { |table| table.match?(KEPT_TABLES) || table.start_with?(KEPT_PREFIX) }
            delete_rows(connection, tables)
          end
          nil
        end

        # Whether gen/ is what bin/gen.rb would write now (`--check`, in a
        # CRuby of its own; nothing is written).
        # @param root [String]
        # @return [Boolean]
        # @api public
        def gen_current?(root)
          run_gen(root, "--check")[1].success?
        end

        # Runs bin/gen.rb in a CRuby of its own.
        # @param root [String]
        # @return [nil]
        # @raise [Error] with what it printed, when it fails
        # @api public
        def generate!(root)
          output, status = run_gen(root)
          raise Error, "bin/gen.rb failed in #{root}:\n#{output}" unless status.success?

          nil
        end

        # `name`, a constant's path, as the compiled program has it:
        # "Admin::CybertrainApplicationController" is
        # "Admin::ApplicationController".
        # @api private
        def original_name(name)
          return name if name.nil? || !name.include?(PREFIX)

          name.split("::").map { |part| (@originals[part.to_sym] || part).to_s }.join("::")
        end

        # @api private
        def rewritten_file?(path)
          @directories.any? { |dir| path.start_with?(dir) }
        end

        # @api private
        def compile(path)
          RubyVM::InstructionSequence.compile(@source.rewrite(Source.text_of(path), path), path, path)
        end

        private

        def load_once(root, given_root, packages, env, rename, adapter)
          return nil if @loaded
          unless @failure.nil?
            raise Error, "#{root} did not load in this process: #{@failure.message} (#{@failure.class})",
                  cause: @failure
          end

          table = rename_table(rename, application_constants(root))
          if $LOADED_FEATURES.grep(CLASHING_FILES).any?
            raise Error, "the CyberTrain framework is already loaded in this process, under the names Rails uses"
          end

          packages = packages.map { |dir| File.realpath(dir) }
          begin
            prepare(root, given_root, packages, table, env)
            within_application { require_all(adapter) }
            alias_nested_constants
          rescue SystemExit
            @failure = Error.new("the application called exit while it was loaded; what it printed is above")
            raise @failure
          rescue StandardError, ScriptError => e
            @failure = e
            raise
          end
          @loaded = true
          nil
        end

        def rename_table(more, defined)
          names = ALWAYS_RENAMED | more.map(&:to_sym)
          names.each do |name|
            if name == :Cybertrain || CoreExtensions::NAMES.include?(name) || !name.match?(/\A[A-Z]\w*\z/)
              raise ArgumentError, "rename: cannot take #{name}: give the name of a top-level class of the application"
            end
          end
          table = names.to_h { |name| [name, :"#{PREFIX}#{name}"] }
          taken = table.values.map(&:to_s) & defined
          return table.freeze if taken.empty?

          raise ArgumentError, "the application defines #{taken.join(", ")}, the name its " \
                               "#{taken[0].delete_prefix(PREFIX)} would have beside Rails"
        end

        def prepare(root, given_root, packages, table, env)
          # First, so that its own files are Ruby's to load, not the hook's.
          $LOAD_PATH.unshift(*packages)
          require "cybertrain/preview"
          Preview.root = root
          @packages = packages
          @renamed = table
          @originals = table.invert
          @environment = environment(env)
          @nested = nested_definitions(root, packages, table)
          @source = Source.new(table, @nested)
          @directories = packages.flat_map { |dir| rewritten_directories(dir) } + ["#{root}/", "#{given_root}/"]
          @directories.uniq!
          @given_root = given_root
          @root = root
          install_hook
        end

        # The framework's directory is a repository with other things in it.
        def rewritten_directories(package)
          return ["#{package}/"] unless framework?(package)

          ["#{package}/cybertrain.rb", "#{package}/cybertrain/"]
        end

        def framework?(package) = File.file?(File.join(package, "cybertrain.rb"))

        def environment(given)
          env = { "CYBERTRAIN_ENV" => ENV.fetch("CYBERTRAIN_ENV", "test") }.merge(given)
          named = env.fetch("CYBERTRAIN_TEST_DATABASE") { ENV.fetch("CYBERTRAIN_TEST_DATABASE", nil) }.to_s
          env["CYBERTRAIN_DATABASE"] = named unless named.empty? || env.key?("CYBERTRAIN_DATABASE")
          env
        end

        # Where CyberTrain's files define a name of the table inside another
        # module: [namespace, name].
        def nested_definitions(root, packages, table)
          files = Dir.glob(File.join(root, APPLICATION_CODE)) + packages.flat_map { |dir| package_files(dir) }
          # Only a file that has the name can define it.
          pattern = /\b(?:#{table.keys.join("|")})\b/n
          files.uniq.flat_map do |file|
            next [] unless File.binread(file).match?(pattern)

            found = Source::Definitions.of(file)
            paths = (found.classes + found.others).select { |path| path.size > 1 && table.key?(path.last) }
            paths.map { |path| [path[0..-2], path.last] }
          end.uniq
        end

        def package_files(package)
          return Dir.glob(File.join(package, "**/*.rb")) unless framework?(package)

          tools = FRAMEWORK_TOOLS.map { |dir| "#{package}/cybertrain/#{dir}/" }
          Dir.glob(File.join(package, "cybertrain/**/*.rb")).reject { |file| file.start_with?(*tools) }
        end

        def install_hook
          sequence = RubyVM::InstructionSequence
          sequence.singleton_class.prepend(Hook)
          found = sequence.method(:load_iseq)
          return if found.owner.equal?(Hook)

          raise Error, "RubyVM::InstructionSequence.load_iseq of #{found.source_location&.join(":")} answers before " \
                       "CyberTrain's, so its files cannot be loaded beside Rails; load CyberTrain after it"
        end

        # Runs the block in the application's directory, with its environment
        # and without Ruby's warnings (the core class methods that are replaced
        # for a moment), then puts all three back.
        def within_application(&block)
          environment = ENV.to_h
          verbose = $VERBOSE
          $VERBOSE = nil
          ENV.update(@environment)
          Dir.chdir(@root, &block)
        ensure
          $VERBOSE = verbose
          ENV.replace(environment) unless environment.nil?
        end

        # What gen/tests.rb loads before the application's tests.
        def require_all(adapter)
          entry, bundle = ENTRIES.fetch(adapter)
          program_requires(entry).each { |feature| require feature }
          require "cybertrain/test_help"
          require bundle
          require "#{@root}/config/app"
          require "#{@root}/gen/app"
          require "#{@root}/gen/migrations" if File.file?("#{@root}/gen/migrations.rb")
          Cybertrain::Test.bundled!
        end

        # The `require "..."` lines of bin/NAME.rb: an application that lists
        # the subsystems it uses has only those here too. `entry` without them.
        def program_requires(entry)
          name = File.file?("spin.toml") ? File.read("spin.toml")[/^name\s*=\s*"([^"]+)"/, 1] : nil
          return [entry] unless !name.nil? && File.file?("bin/#{name}.rb")

          features = File.read("bin/#{name}.rb").scan(/^require\s+"([^"]+)"/).flatten
          features.any? { |feature| FRAMEWORK_ENTRIES.include?(feature) } ? features : [entry]
        end

        # Code outside CyberTrain's files (a spec) still says
        # Admin::ApplicationController, unless Rails has one there.
        def alias_nested_constants
          @nested.each do |namespace, name|
            scope = namespace.inject(Object) do |outer, part|
              part = @renamed.fetch(part, part)
              break nil unless outer.is_a?(Module) && outer.const_defined?(part, false)

              outer.const_get(part, false)
            end
            next unless scope.is_a?(Module) && scope.const_defined?(@renamed[name], false)

            scope.const_set(name, scope.const_get(@renamed[name], false)) unless scope.const_defined?(name, false)
          end
        end

        def start(database)
          bundle = Cybertrain::Test::Bundle
          problem = database == :own ? bundle.refusal : shared_refusal
          raise bundle::Refused, problem unless problem.empty?

          bundle.test_settings!
          make_paths_absolute
          bundle.fresh_database if database == :own
          bundle.boot_on_database(::Gen::Routes.build(Cybertrain::Router.new), ::Gen::Routes.url_resolver)
        rescue SystemExit
          raise Error, "the application in #{@root} does not boot; it printed the reason above (error: ...)"
        end

        # Why {boot} must not use the configured database as it is, "" when it
        # may: {clean_database!} will empty it. Nothing is written to it.
        def shared_refusal
          config = Cybertrain.config
          return "the shared test database needs CYBERTRAIN_ENV=test, not #{config.env}" unless config.env == "test"
          return shared_mysql_refusal(config.database_url) if mysql?

          path = config.database_path
          return "the shared test database #{path.inspect} must be a file" unless file_path?(path)

          other = Cybertrain::Test::Database.other_environment(path)
          return "#{path} is the #{other} database, not a test database" unless other.empty?
          return "the shared test database #{path} does not exist: #{PREPARE}" unless File.file?(path)

          # Attached read-only: a connection opened on the file itself would
          # change its journal mode.
          uri = File.expand_path(path).b.gsub(%r{[^\w./-]}n) { |byte| format("%%%02X", byte.ord) }
          checking(":memory:") do |connection|
            attach_shared(connection, "file:#{uri}")
            unproven(connection, path, "shared")
          end
        end

        # A write-ahead-logged file no other connection has open lacks its
        # -wal and -shm, and macOS's SQLite does not open such a file
        # read-only: SQLite then may make the two, which go when the connection
        # closes. `mode=rw` makes no database, and nothing here writes to one.
        def attach_shared(connection, uri)
          connection.execute("ATTACH DATABASE ? AS shared", ["#{uri}?mode=ro"])
        rescue DB::Error
          connection.execute("ATTACH DATABASE ? AS shared", ["#{uri}?mode=rw"])
        end

        def shared_mysql_refusal(url)
          database = DB::MySQL::TestDatabase
          return "the shared test database: #{DB::Adapter::MISSING_URL}" if url.empty?

          fault = database.url_fault(url)
          return "the shared test database: #{fault}" unless fault.empty?

          # Without the password.
          checking(url) { |connection| unproven(connection, SpinelMysql::Url.parse(url).to_s) }
        end

        def checking(target)
          connection = DB::Connection.new(target)
          yield connection
        ensure
          connection&.close
        end

        # "" when the database says that it is a test database, else why not.
        # What Rails notes in it decides; CyberTrain's mark counts only where
        # Rails notes nothing, and, since a copy or a dump has it too, only
        # with the name of a test database. (One that {boot} made has any.)
        def unproven(connection, label, schema = "main")
          noted = rails_environments(connection, schema)
          other = noted.find { |environment| environment != "test" }
          return "#{label} is Rails' #{other} database; #{PREPARE}" unless other.nil?
          return "" unless noted.empty?
          return "#{label} does not say that it is a test database; #{PREPARE}" unless marked?(connection, schema)
          return "" if @database == :own || database_name(connection, schema).match?(TEST_NAME)

          "#{label} has the mark of a database cybertrain test created, but not the name of a test database " \
            "(test or ..._test); #{PREPARE}"
        end

        # What `rails db:test:prepare` wrote, in every table of that name, with
        # any prefix, suffix or letter case; empty without a table or a row.
        def rails_environments(connection, schema)
          tables = table_names(connection, schema).grep(/#{RAILS_METADATA}/i)
          tables.flat_map do |table|
            quoted = DB::Dialect.quote_ident(table)
            quoted = "#{schema}.#{quoted}" unless mysql?
            rows = connection.execute("SELECT value AS noted FROM #{quoted} WHERE `key` = 'environment'")
            rows.map { |row| row["noted"].to_s }
          end
        end

        def marked?(connection, schema)
          return DB::Dialect.table_exists?(connection, DB::MySQL::TestDatabase::MARKER_TABLE) if mysql?

          rows = connection.execute("PRAGMA #{schema}.application_id")
          rows[0]["application_id"] == Cybertrain::Test::Database::TEST_MARKER
        end

        # A SQLite file's is its base name, links followed, up to the dot.
        def database_name(connection, schema)
          return connection.execute("SELECT DATABASE() AS name")[0]["name"].to_s if mysql?

          file = connection.execute("PRAGMA database_list").find { |row| row["name"] == schema }["file"].to_s
          File.basename(file)[/\A[^.]*/]
        end

        def table_names(connection, schema)
          return DB::Dialect.table_names(connection) if mysql?

          connection.execute("SELECT name FROM #{schema}.sqlite_master WHERE type = 'table'").map { |row| row["name"] }
        end

        def mysql? = DB.const_defined?(:MySQL)

        def make_paths_absolute
          config = Cybertrain.config
          PATH_SETTINGS.each do |setting|
            path = config.public_send(setting)
            config.public_send(:"#{setting}=", File.expand_path(path)) if file_path?(path)
          end
        end

        # Not "" (not set), nor SQLite's names for what is no plain file.
        def file_path?(path) = !path.empty? && path != ":memory:" && !path.start_with?("file:")

        def delete_rows(connection, tables)
          DB::Dialect.foreign_keys_off(connection)
          begin
            connection.begin!
            tables.each { |table| DB::Dialect.test_database_clear_table(connection, table) }
            connection.commit!
          rescue StandardError
            connection.rollback! if connection.in_transaction?
            raise
          ensure
            DB::Dialect.foreign_keys_on(connection)
          end
        end

        def run_gen(root, *arguments)
          require "open3"
          require "rbconfig"
          packages = @packages.empty? ? found_packages : @packages
          # Not the process's bundle: gen needs CyberTrain's packages alone.
          env = { "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil, "BUNDLER_SETUP" => nil }
          command = [RbConfig.ruby, "-E", "UTF-8", *packages.map { |dir| "-I#{dir}" }, "bin/gen.rb", *arguments]
          Open3.capture2e(env, *command, chdir: root)
        end

        # Before {load}: this framework, and the spin packages on $LOAD_PATH,
        # which are the libraries it requires (spinel-*.rb) and those that hold
        # a subsystem of it (FeatureCatalog::PACKAGES, by the file of its
        # require line).
        def found_packages
          held = FeatureCatalog::ROWS.reject { |row| row[6].empty? }.map { |row| "#{row[1]}.rb" }
          [File.expand_path("../..", __dir__)] + $LOAD_PATH.map(&:to_s).select do |dir|
            Dir.glob("spinel-*.rb", base: dir).any? || held.any? { |file| File.file?(File.join(dir, file)) }
          end
        end
      end
    end
  end
end
