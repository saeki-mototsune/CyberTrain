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
        Dir.glob("db/migrate/*.rb").sort.find do |file|
          File.basename(file)[/\A\d+/].to_i > version.to_i && File.read(file, encoding: "BINARY").match?(word)
        end
      end

      # The Fix for it, as a list: none when no migration names a word.
      def self.fixes(app, *words)
        file = naming(app.schema&.version.to_s, *words)
        file ? [Fix.run("run #{File.basename(file)}, which db/schema.rb does not have yet", COMMAND)] : []
      end
    end
  end
end
