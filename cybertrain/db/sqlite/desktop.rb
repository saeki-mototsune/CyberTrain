require "cybertrain/desktop"
require "cybertrain/db/sqlite/cli"
require "cybertrain/clock"

module Cybertrain
  # Cybertrain::Desktop's SQLite part. A desktop build has no other adapter
  # (CLI::Build refuses it), so cybertrain/db/mysql/desktop.rb only says so.
  module Desktop
    # Brings the database to this version of the application: a copy of it
    # first when it holds data and something is pending. "" or why not. A
    # database that a later version of the application has migrated is left
    # alone: this one does not know its tables.
    def self.bring_up_to_date(config)
      ConfigFiles.make_directory(File.dirname(config.database_path), 0o700)
      all = Migration.all
      known = all.map { |entry| entry[0] }
      connection = DB::Connection.new(config.database_path)
      begin
        migrator = DB::Migrator.new(connection)
        applied = migrator.applied_versions
        unknown = newer_version(applied, known)
        unless unknown == ""
          return "this data was used with a newer version of #{app_name} (#{unknown}): start that version"
        end
        if migrator.pending(all).empty?
          File.delete(UNFINISHED_FILE) if File.file?(UNFINISHED_FILE)
          return ""
        end

        unless applied.empty? || unfinished_copy != "" || back_up(config.database_path)
          return "the data could not be copied before the update, so nothing was changed"
        end
        migrator.migrate(all)
        unless applied.empty?
          File.delete(UNFINISHED_FILE)
          DB::CLI.prune_backups(BACKUP_DIRECTORY, backup_prefix, BACKUPS_KEPT)
        end
        ""
      ensure
        connection.close
      end
    rescue StandardError => e
      copy = unfinished_copy
      "the data could not be brought to this version of #{app_name}: #{e.message}" \
        "#{" (a copy from before the update is #{Dir.pwd}/#{copy})" unless copy == ""}"
    end

    # The copy that an update made which has not succeeded yet, "" without
    # one. It stays the only one until then: each further start would copy
    # what the failed update left, and in the end remove the good copy.
    def self.unfinished_copy
      copy = File.file?(UNFINISHED_FILE) ? File.read(UNFINISHED_FILE).strip : ""
      copy != "" && File.file?(copy) ? copy : ""
    end

    def self.backup_prefix
      app_name == "" ? "data" : app_name
    end

    # backups/NAME-<UTC time>.sqlite3, as `db backup backups/` makes them.
    # false after saying why not.
    def self.back_up(source)
      ConfigFiles.make_directory(BACKUP_DIRECTORY, 0o700)
      target = "#{BACKUP_DIRECTORY}/#{backup_prefix}-#{Clock.now.strftime("%Y%m%dT%H%M%SZ")}.sqlite3"
      DB::CLI.backup_to(source, target, true)
      File.write(UNFINISHED_FILE, "#{target}\n")
      puts "the data was copied to #{BACKUP_DIRECTORY}/ before the update"
      true
    rescue StandardError => e
      puts "the copy failed: #{e.message}"
      false
    end
  end
end
