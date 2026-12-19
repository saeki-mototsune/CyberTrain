# `cybertrain generate action_text` (docs/design.md D168): the migration of
# Rails' Action Text table, which `has_rich_text` (cybertrain/rich_text)
# reads and writes. The table is Rails' own (action_text_rich_texts),
# written in this framework's migration DSL: the index Rails declares
# inside create_table is an add_index line after it. The editor (Trix)
# is the application's: `cybertrain importmap pin trix`.
module Cybertrain
  module CLI
    module ActionText
      SUFFIX = "_create_action_text_tables.rb".freeze

      MIGRATION = <<~RUBY
        class CreateActionTextTables < Cybertrain::Migration::Base
          def change
            create_table :action_text_rich_texts do |t|
              t.string :name, null: false
              t.text :body
              t.references :record, null: false, polymorphic: true, index: false
              t.timestamps
            end
            add_index :action_text_rich_texts, [:record_type, :record_id, :name],
                      unique: true, name: "index_action_text_rich_texts_uniqueness"
          end
        end
      RUBY

      # Writes db/migrate/<version>_create_action_text_tables.rb unless one
      # is there. Answers the paths it created (none when the migration was
      # there).
      # @param root [String]
      # @return [Array<String>]
      def self.generate(root)
        created = Array.new(0) { "" }
        path = Scaffold.migration_file(root, SUFFIX)
        full = File.join(root, path)
        if File.exist?(full)
          puts "identical #{path}"
        else
          File.write(full, MIGRATION)
          puts "create #{path}"
          created << path
        end
        created
      end
    end
  end
end
