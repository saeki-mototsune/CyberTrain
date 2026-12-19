# `cybertrain generate active_storage` (docs/design.md D166): the migration
# of Rails' Active Storage tables, which `has_one_attached` and
# `has_many_attached` (cybertrain/storage) read and write. The tables are
# Rails' own (active_storage_blobs, active_storage_attachments,
# active_storage_variant_records), written in this framework's migration
# DSL: the indexes Rails declares inside create_table are add_index lines
# after it, and blob_id has no foreign key (SQLite cannot add one after
# create_table, and references names its table after the column):
# cybertrain/storage deletes an attachment row before its blob. A table
# Rails created keeps its foreign keys.
module Cybertrain
  module CLI
    module ActiveStorage
      SUFFIX = "_create_active_storage_tables.rb".freeze

      MIGRATION = <<~RUBY
        class CreateActiveStorageTables < Cybertrain::Migration::Base
          def change
            create_table :active_storage_blobs do |t|
              t.string :key, null: false
              t.string :filename, null: false
              t.string :content_type
              t.text :metadata
              t.string :service_name, null: false
              t.bigint :byte_size, null: false
              t.string :checksum
              t.datetime :created_at, null: false
            end
            add_index :active_storage_blobs, [:key], unique: true

            create_table :active_storage_attachments do |t|
              t.string :name, null: false
              t.references :record, null: false, polymorphic: true, index: false
              t.references :blob, null: false, foreign_key: false
              t.datetime :created_at, null: false
            end
            add_index :active_storage_attachments, [:record_type, :record_id, :name, :blob_id],
                      unique: true, name: "index_active_storage_attachments_uniqueness"

            create_table :active_storage_variant_records do |t|
              t.references :blob, null: false, index: false, foreign_key: false
              t.string :variation_digest, null: false
            end
            add_index :active_storage_variant_records, [:blob_id, :variation_digest],
                      unique: true, name: "index_active_storage_variant_records_uniqueness"
          end
        end
      RUBY

      # Writes db/migrate/<version>_create_active_storage_tables.rb unless
      # one is there. Answers the paths it created, as every generator's
      # `generate` does (none when the migration was there).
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
