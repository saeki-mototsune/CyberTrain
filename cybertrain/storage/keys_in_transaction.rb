require "cybertrain/db/base"

module Cybertrain
  module Storage
    # The stored files a thread's open transaction wrote or dropped. A
    # rollback brings the rows back, not the bytes, so no file is deleted
    # before the outermost transaction ends; then each one no blob row names
    # goes: an old file whose row was deleted, a new one whose row was rolled
    # back (docs/design.md D166).
    # @api private
    module KeysInTransaction
      KEYS = :cybertrain_storage_keys
      # The object id of a file => its key, for a file that was stored before
      # the BEGIN of the save that writes its row.
      UPLOADS = :cybertrain_storage_uploads

      def self.note_key(key)
        list = Thread.current[KEYS]
        if list.nil?
          list = Array.new(0) { "" }
          Thread.current[KEYS] = list
        end
        list << key
        nil
      end

      # Deletes the file, now or when the open transaction has ended.
      def self.delete_when_done(key)
        if DB.outside_app_transaction?
          Storage.service.delete_bytes(key)
        else
          note_key(key)
        end
        nil
      end

      # Stores the files of a record about to be saved, so that the
      # transaction, which holds SQLite's write lock, waits for no upload.
      # Blob.create_and_upload! takes the keys.
      def self.upload_early(files)
        files.each { |file| upload_one(file) unless Storage.blob_reference?(file) }
        nil
      rescue StandardError => e
        settle_keys
        raise e
      end

      def self.upload_one(file)
        data = file.body_bytes
        key = Storage.new_key
        note_key(key)
        Storage.service.upload_bytes(key, data, Storage.checksum(data), Storage.content_type_of(file))
        uploads = Thread.current[UPLOADS]
        if uploads.nil?
          uploads = {}
          Thread.current[UPLOADS] = uploads
        end
        uploads[file.object_id] = key
        nil
      end

      # The key upload_early stored the file under, once; "" for none.
      def self.take_upload(file)
        uploads = Thread.current[UPLOADS]
        return "" if uploads.nil?

        key = uploads.delete(file.object_id)
        key.nil? ? "" : key.to_s
      end

      # The end of the outermost transaction.
      def self.settle_keys
        list = Thread.current[KEYS]
        return nil if list.nil?

        Thread.current[KEYS] = nil
        Thread.current[UPLOADS] = nil
        list.uniq.each { |key| delete_unnamed(key) }
        nil
      end

      # A file that cannot be told or deleted is kept, with a warning: the
      # transaction has ended either way.
      def self.delete_unnamed(key)
        sql = "SELECT id FROM active_storage_blobs WHERE #{Storage.q("key")} = ?"
        return nil unless DB.with { |c| c.execute(sql, Cast.binds(key)) }.empty?

        Storage.service.delete_bytes(key)
        nil
      rescue StandardError => e
        Cybertrain.logger.warn("storage: the file #{key} no blob names was not deleted: #{e.message}")
        nil
      end
    end
  end
end

Cybertrain::DB.after_transaction { |_committed| Cybertrain::Storage::KeysInTransaction.settle_keys }
