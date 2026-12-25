module Cybertrain
  module Check
    # The migrations of db/migrate that db/schema.rb does not have yet: what a
    # rule finds missing in the schema may be in one of them.
    module PendingMigrations
      COMMAND = "cybertrain db migrate".freeze

      # The first of them that names one of the words, nil for none.
      # @param version [String] db/schema.rb's
      def self.naming(version, *words)
        word = /(?<!\w)(?:#{Regexp.union(words).source})(?!\w)/
        waiting(version).find { |file| File.read(file, encoding: "BINARY").match?(word) }
      end

      # Whether one of them adds an index to the table, by a line of its own.
      def self.index_on(version, table)
        line = /add_index[\s(]+:?["']?#{Regexp.escape(table)}\b|CREATE\s+(?:UNIQUE\s+)?INDEX.*\b#{Regexp.escape(table)}\b/i
        waiting(version).find { |file| File.read(file, encoding: "BINARY").match?(line) }
      end

      def self.waiting(version)
        Dir.glob("db/migrate/*.rb").sort.select { |file| File.basename(file)[/\A\d+/].to_i > version.to_i }
      end

      # The Fix for it, as a list: none when no migration names a word.
      def self.fixes(app, *words)
        run(naming(app.schema&.version.to_s, *words))
      end

      # The Fix for an index of the table that one of them adds.
      def self.index_fixes(app, table) = run(index_on(app.schema&.version.to_s, table))

      def self.run(file)
        file ? [Fix.run("run #{File.basename(file)}, which db/schema.rb does not have yet", COMMAND)] : []
      end
    end
  end
end
