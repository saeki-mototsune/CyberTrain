# cybertrain/storage: has_one_attached / has_many_attached on Rails' own
# tables (docs/design.md D166), an optional subsystem. gen requires it at
# the top of a model file that declares an attachment, so an application
# without one compiles none of it.
#
#   active_storage_blobs        one stored file: key, filename, content
#                               type, metadata, service name, size, checksum
#   active_storage_attachments  which record (record_type, record_id) holds
#                               which blob under which name
#
# The tables are Rails' (`cybertrain generate active_storage` writes Rails'
# migration), and so is the disk layout: a blob's bytes are at
# `<root>/<key[0,2]>/<key[2,2]>/<key>` with a 28-character base36 key and
# an MD5 checksum in base64, as Rails' Disk service writes them, so a Rails
# application's database and `storage/` directory can be taken over.
# That is DiskService; Storage.service may be an S3Service instead
# (cybertrain/storage/s3.rb, D167).
#
#   Storage::Blob        a blob row (a plain class: the framework's SQL)
#   Storage::Attachment  one attachment of a record, or the empty slot of a
#                        has_one_attached: a hand-written Model, so a
#                        template reads `user.avatar.attached?` and
#                        `url_for(user.avatar)` as it reads a record
#   Storage::Endpoint    serves `/rails/active_storage/blobs/...` (the
#                        paths Rails' url_for gives)
#
# What gen writes for `has_one_attached :avatar` calls Storage.one /
# Storage.save_pending / Storage.purge_record; see
# cybertrain/generator/attachment_emitter.rb.
#
# Spinel rules followed: module-level ivars (18), "" and 0 sentinels for
# "none" rather than nil (5), typed empty Arrays (Array.new(0) { ... }),
# one return type per method name (34), rescue of named errors (33).
require "openssl"
require "base64"
require "securerandom"
require "json"
require "cybertrain/model"
require "cybertrain/db/base"
require "cybertrain/cast"
require "cybertrain/crypto"
require "cybertrain/config"
require "cybertrain/feature"
require "cybertrain/middleware"
require "cybertrain/http/uploaded_file"
require "cybertrain/params"
require "cybertrain/blob_store"

module Cybertrain
  # The has_one_attached / has_many_attached subsystem (see the file comment).
  # @api public
  module Storage
    # A blob's key, as Rails' has_secure_token makes it: 28 characters of
    # base36 (0-9 and a-z).
    KEY_LENGTH = 28
    # The base36 alphabet of a key.
    KEY_ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyz"
    # The paths a blob is served at, as Rails' routes name them.
    REDIRECT_PREFIX = "/rails/active_storage/blobs/redirect/"
    PROXY_PREFIX = "/rails/active_storage/blobs/proxy/"
    # The label of the key that signs a blob id (Crypto.derive_key).
    SIGN_LABEL = "cybertrain blob id"
    # Hex digits of the signature.
    SIGN_HEX = 64
    # The digits of a percent-escape.
    HEX_DIGITS = "0123456789ABCDEF"

    # Raised by Storage::Blob.find and the endpoint's lookups for a blob
    # that is not there, and by attach for something that cannot be stored.
    # @api public
    class Error < StandardError
    end

    # The directory blobs are stored under: Config#storage_root, read at
    # each use so that a test or config/app.rb may change it at any time.
    # @return [String]
    # @api public
    def self.root
      Cybertrain.config.storage_root
    end

    # A new key: 28 base36 characters from SecureRandom.
    # @return [String]
    # @api private
    def self.new_key
      bytes = SecureRandom.random_bytes(KEY_LENGTH)
      out = +""
      i = 0
      while i < KEY_LENGTH
        out << KEY_ALPHABET[bytes.getbyte(i) % 36]
        i += 1
      end
      out
    end

    # Whether `key` can name a blob on disk: 1 to 64 characters of
    # lowercase letters and digits (Rails' own keys are 28; nothing that
    # could leave the root or be hidden gets through).
    # @param key [String]
    # @return [Boolean]
    # @api private
    def self.valid_key?(key)
      return false if key.empty? || key.bytesize > 64

      i = 0
      while i < key.bytesize
        b = key.getbyte(i)
        return false unless (b >= 48 && b <= 57) || (b >= 97 && b <= 122)

        i += 1
      end
      true
    end

    # Where a key's bytes are: `<root>/ab/cd/abcd...`, Rails' Disk layout.
    # @param key [String]
    # @return [String]
    # @raise [Storage::Error] for a key {valid_key?} refuses
    # @api private
    def self.path_for(key)
      raise Error, "invalid blob key" unless valid_key?(key)

      "#{Storage.root}/#{Storage.folder_for(key)}/#{key}"
    end

    # `ab/cd` for a key `abcd...` (a key of under four characters is padded
    # with what it has, as Rails' slices are).
    # @param key [String]
    # @return [String]
    # @api private
    def self.folder_for(key)
      "#{key[0, 2]}/#{key.length > 2 ? key[2, 2] : ""}"
    end

    # Writes `data` under `key`, through a temporary file renamed into
    # place, the file 0600 and the directories 0700 (as BlobStore).
    # @param key [String]
    # @param data [String]
    # @return [nil]
    # @api private
    def self.write_file(key, data)
      final = path_for(key)
      dir = File.dirname(final)
      BlobStore.make_directory(dir)
      tmp = "#{dir}/.#{key}.#{SecureRandom.hex(4)}.tmp"
      f = File.open(tmp, File::WRONLY | File::CREAT | File::EXCL | File::BINARY, 0o600)
      f.write(data)
      f.close
      File.rename(tmp, final)
      nil
    end

    # A key's bytes, "" when the file is gone.
    # @param key [String]
    # @return [String]
    # @api private
    def self.read_file(key)
      path = path_for(key)
      return "".b unless File.file?(path) && !File.symlink?(path)

      File.binread(path)
    rescue Errno::ENOENT
      "".b
    end

    # Deletes a key's file; false when it was not there.
    # @param key [String]
    # @return [Boolean]
    # @api private
    def self.delete_file(key)
      return false unless valid_key?(key)

      File.delete(path_for(key))
      true
    rescue Errno::ENOENT
      false
    end

    # Rails' checksum: the MD5 of the bytes in strict base64.
    # @param data [String]
    # @return [String]
    # @api private
    def self.checksum(data)
      Base64.strict_encode64(OpenSSL::Digest::MD5.digest(data))
    end

    # The content type a blob is stored with: the type the bytes show
    # (UploadedFile#detected_content_type) when they show one, else the
    # client's declared type when it is well formed, else
    # application/octet-stream. What the blob is served as is decided again
    # from the bytes (Endpoint).
    # @param file [UploadedFile]
    # @return [String]
    # @api private
    def self.content_type_of(file)
      detected = file.detected_content_type
      return detected unless detected.empty? || detected == "application/octet-stream"

      declared = UploadedFile.sanitize_type(file.declared_content_type)
      declared.empty? ? "application/octet-stream" : declared
    end

    # The key a blob id is signed with.
    # @return [String]
    # @api private
    def self.sign_key
      Crypto.derive_key(Cybertrain.config.secret_key_base, SIGN_LABEL)
    end

    # A blob id signed for a URL: `"<id>--<hmac hex>"`. It does not expire,
    # as Rails' blob URLs do not; rotating secret_key_base ends them all.
    # @param id [Integer]
    # @return [String]
    # @api public
    def self.signed_id(id)
      "#{id}--#{Crypto.hmac_hex(Storage.sign_key, "blob:#{id}")}"
    end

    # The id a signed id carries, or 0 when the signature does not match.
    # @param signed [String]
    # @return [Integer]
    # @api public
    def self.verified_id(signed)
      cut = signed.index("--")
      return 0 if cut.nil? || cut == 0 || cut > 18

      digits = signed[0, cut]
      i = 0
      while i < digits.bytesize
        b = digits.getbyte(i)
        return 0 unless b >= 48 && b <= 57

        i += 1
      end
      mac = signed[cut + 2, signed.length - cut - 2]
      return 0 unless mac.bytesize == SIGN_HEX

      id = digits.to_i
      return 0 unless Crypto.secure_compare(Crypto.hmac_hex(Storage.sign_key, "blob:#{id}"), mac)

      id
    end

    # The path a blob is served at: Rails' redirect path, its filename
    # escaped; `disposition: "attachment"` adds the query that makes it a
    # download.
    # @param blob [Storage::Blob]
    # @param disposition [String] "" or "attachment" (or "inline")
    # @return [String]
    # @api public
    def self.blob_path(blob, disposition = "")
      return "" if blob.id == 0

      path = "#{REDIRECT_PREFIX}#{Storage.signed_id(blob.id)}/#{Storage.escape_segment(blob.filename)}"
      disposition.empty? ? path : "#{path}?disposition=#{disposition}"
    end

    # Percent-encodes a path segment (unreserved characters stay).
    # @param s [String]
    # @return [String]
    # @api private
    def self.escape_segment(s)
      out = +""
      s.each_byte do |b|
        if (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) ||
           b == 45 || b == 46 || b == 95 || b == 126
          out << b.chr
        else
          out << "%"
          out << HEX_DIGITS[b >> 4]
          out << HEX_DIGITS[b & 15]
        end
      end
      out
    end

    # --- what gen's model code calls -----------------------------------------

    # The attachment `name` of the record (record_type, id) holds, or an
    # empty one ({Attachment#attached?} false) to attach to.
    # @param record_type [String] the record's base model name
    # @param record_id [Integer, String] the record's id, a String for a
    #   table with a UUID or string key
    # @param name [String]
    # @return [Storage::Attachment]
    # @api private
    def self.one(record_type, record_id, name)
      found = Storage.attachments_of(record_type, record_id, name)
      return found[0] unless found.empty?

      Attachment.slot(record_type, record_id, name)
    end

    # Whether `record_id` is the id of a record never saved.
    # @api private
    def self.no_record?(record_id) = record_id.to_s == "0" || record_id.to_s == ""

    # Every attachment `name` of the record holds, oldest first. The id is
    # bound as text, which both databases compare with an integer
    # record_id column as its number and with a string one as it is.
    # @return [Array<Storage::Attachment>]
    # @api private
    def self.attachments_of(record_type, record_id, name)
      list = Array.new(0) { Attachment.none }
      return list if no_record?(record_id)

      sql = "SELECT a.id AS attachment_id, b.id AS blob_id, b.#{q("key")} AS blob_key, b.filename, b.content_type, " \
            "b.byte_size, b.checksum, b.metadata, b.created_at FROM active_storage_attachments a " \
            "JOIN active_storage_blobs b ON b.id = a.blob_id " \
            "WHERE a.record_type = ? AND a.record_id = ? AND a.name = ? ORDER BY a.id"
      rows = DB.with { |c| c.execute(sql, Cast.binds(record_type, record_id.to_s, name)) }
      rows.each do |row|
        blob = Blob.new(Cast.int(row["blob_id"]), Cast.str(row["blob_key"]), Cast.str(row["filename"]),
                        Cast.str(row["content_type"]), Cast.int(row["byte_size"]), Cast.str(row["checksum"]),
                        Cast.str(row["metadata"]))
        list << Attachment.loaded(record_type, record_id, name, Cast.int(row["attachment_id"]), blob)
      end
      list
    end

    # The attachments `name` of every record in `ids` holds, by record id
    # as text, oldest first: what `with_attached_avatar` (or `includes(:avatar_attachment)`)
    # preloads (docs/design.md D184), one query per chunk of ids. Every id
    # is a key, an empty Array for a record with none.
    # @param record_type [String]
    # @param ids [Array<Integer>, Array<String>]
    # @param name [String]
    # @return [Hash{String => Array<Storage::Attachment>}]
    # @api private
    def self.attachments_by_record(record_type, ids, name)
      out = { "" => Array.new(0) { Attachment.none } }
      out.delete("")
      places = { "" => 0 }
      ids.each_with_index do |id, i|
        next if out.key?(id.to_s)

        out[id.to_s] = Array.new(0) { Attachment.none }
        places[id.to_s] = i
      end
      step = DB.with { |c| c.variable_limit } - 2
      step = 1 if step < 1
      at = 0
      while at < ids.size
        chunk = ids[at, step]
        at += step
        marks = Array.new(chunk.size) { "?" }.join(", ")
        sql = "SELECT a.id AS attachment_id, a.record_id, b.id AS blob_id, b.#{q("key")} AS blob_key, b.filename, " \
              "b.content_type, b.byte_size, b.checksum, b.metadata FROM active_storage_attachments a " \
              "JOIN active_storage_blobs b ON b.id = a.blob_id " \
              "WHERE a.record_type = ? AND a.name = ? AND a.record_id IN (#{marks}) ORDER BY a.id"
        binds = Cast.binds(record_type, name)
        chunk.each { |id| binds << id.to_s }
        rows = DB.with { |c| c.execute(sql, binds) }
        rows.each do |row|
          key = Cast.str(row["record_id"])
          list = out[key]
          next if list.nil?

          blob = Blob.new(Cast.int(row["blob_id"]), Cast.str(row["blob_key"]), Cast.str(row["filename"]),
                          Cast.str(row["content_type"]), Cast.int(row["byte_size"]), Cast.str(row["checksum"]),
                          Cast.str(row["metadata"]))
          list << Attachment.loaded(record_type, ids[places[key]], name, Cast.int(row["attachment_id"]), blob)
        end
      end
      out
    end

    # The has_one_attached reader of a record whose attachment was
    # preloaded: the one attachment, or an empty slot kept in the list, so
    # that `attach` on it is seen by the next read.
    # @param list [Array<Storage::Attachment>] the record's preloaded list
    # @return [Storage::Attachment]
    # @api private
    def self.preloaded_one(record_type, record_id, name, list)
      list << Attachment.slot(record_type, record_id, name) if list.empty?
      list[0]
    end

    # What an attribute Hash's value assigns to a has_one_attached
    # (`User.new(avatar: file)`, D185): an uploaded file, a direct
    # upload's signed id (a String, as a permitted form sends it), or nil
    # for nil and "" (the attachment is removed at the save, as Rails'
    # assignment of nil or "" does).
    # @param value [UploadedFile, String, nil]
    # @return [UploadedFile, nil]
    # @raise [ArgumentError] for anything else
    # @api private
    def self.attachable_of(value)
      case value
      when UploadedFile then value
      when String
        value.empty? ? nil : UploadedFile.new(value, Cybertrain::SIGNED_BLOB_ID_TYPE, "".b)
      when nil then nil
      else raise ArgumentError, "an attachment is assigned an uploaded file or a signed blob id, not #{value.class}"
      end
    end

    # The same for a has_many_attached: a list of them (an empty one, or
    # one holding only "", removes every file at the save), or one.
    # @param value [Array, UploadedFile, String, nil]
    # @return [Array<UploadedFile>]
    # @api private
    def self.attachables_of(value)
      list = Array.new(0) { UploadedFile.blank }
      case value
      when Array
        value.each do |v|
          file = Storage.attachable_of(v)
          list << file unless file.nil?
        end
      else
        file = Storage.attachable_of(value)
        list << file unless file.nil?
      end
      list
    end

    # What `avatar = file` keeps until the save: the file, or nothing
    # (`avatar = nil` removes the attachment at the save). Takes what
    # {.attachable_of} does: `user.avatar = params[:user][:avatar]` is a
    # signed id from a direct upload, or whatever else a client sent.
    # @param file [UploadedFile, String, nil]
    # @return [Array<UploadedFile>]
    # @api private
    def self.pending_of(file)
      list = Array.new(0) { UploadedFile.blank }
      made = Storage.attachable_of(file)
      list << made unless made.nil?
      list
    end

    # The same for a has_many_attached's `photos = files`.
    # @param files [Array<UploadedFile, String>, nil]
    # @return [Array<UploadedFile>]
    # @api private
    def self.pending_list(files) = Storage.attachables_of(files)

    # The save of a record with an assigned attachment: a has_one's old
    # attachment is purged and the new file attached (none for `= nil`); a
    # has_many's files replace the ones it had, as Rails' assignment does.
    # @param record_type [String]
    # @param record_id [Integer, String]
    # @param name [String]
    # @param files [Array<UploadedFile>]
    # @return [nil]
    # @api private
    def self.save_pending(record_type, record_id, name, files)
      # A blob a direct upload's signed id names again (an edit form that
      # sends the attached blob's id back) is kept, not purged and attached.
      kept = Array.new(0) { 0 }
      files.each do |f|
        kept << Storage.verified_id(f.original_filename) if Storage.blob_reference?(f)
      end
      Storage.attachments_of(record_type, record_id, name).each { |a| a.purge unless kept.include?(a.blob.id) }
      held = Array.new(0) { 0 }
      Storage.attachments_of(record_type, record_id, name).each { |a| held << a.blob.id }
      files.each do |f|
        next if Storage.blob_reference?(f) && held.include?(Storage.verified_id(f.original_filename))

        Storage.attach_file(record_type, record_id, name, f)
      end
      nil
    end

    # Whether `file` names a blob by its signed id (Params#attachable from
    # a direct upload) instead of carrying bytes.
    # @param file [UploadedFile]
    # @return [Boolean]
    # @api private
    def self.blob_reference?(file)
      file.declared_content_type == Cybertrain::SIGNED_BLOB_ID_TYPE && file.body_bytes.empty?
    end

    # The blob a reference names.
    # @param file [UploadedFile]
    # @return [Storage::Blob]
    # @raise [Storage::Error] for a signed id that does not verify, or a
    #   blob that is gone
    # @api private
    def self.referenced_blob(file)
      blob = Blob.find_signed(file.original_filename)
      raise Error, "the signed blob id does not verify or names no blob" if blob.id == 0

      blob
    end

    # Stores `file` as a new blob and attaches it to the record.
    # @return [Storage::Attachment]
    # @api private
    def self.attach_file(record_type, record_id, name, file)
      raise Error, "cannot attach #{name} to a record that is not saved" if no_record?(record_id)

      blob = Storage.blob_reference?(file) ? Storage.referenced_blob(file) : Blob.create_and_upload!(file)
      blob.analyze
      now = Model.now_string
      DB.with do |c|
        c.execute("INSERT INTO active_storage_attachments (name, record_type, record_id, blob_id, created_at) VALUES (?, ?, ?, ?, ?)",
                  Cast.binds(name, record_type, record_id.to_s, blob.id, now))
        Attachment.loaded(record_type, record_id, name, c.last_insert_id, blob)
      end
    end

    # The destroy of a record: every attachment under `names` is purged.
    # @param record_type [String]
    # @param record_id [Integer, String]
    # @param names [Array<String>]
    # @return [nil]
    # @api private
    def self.purge_record(record_type, record_id, names)
      names.each do |name|
        Storage.attachments_of(record_type, record_id, name).each { |a| a.purge }
      end
      nil
    end

    # Purges every blob no record holds that was created more than
    # `older_than` seconds ago (D186): a direct upload whose form was never
    # sent, a blob detached rather than purged. The age keeps a direct
    # upload whose form is still being filled. Rails leaves this to the
    # application (`ActiveStorage::Blob.unattached.where(created_at:
    # ..2.days.ago).find_each(&:purge_later)`); schedule it:
    #
    #   Cybertrain::Scheduler.cron("0 3 * * *", "purge unattached blobs") do
    #     Cybertrain::Storage.purge_unattached
    #   end
    # @param older_than [Integer] seconds (two days unless given)
    # @return [Integer] how many were purged
    # @api public
    def self.purge_unattached(older_than: 172_800)
      purged = 0
      Blob.unattached(older_than: older_than).each do |blob|
        blob.purge
        purged += 1
      end
      purged
    end

    # The dialect's quoted identifier (`key` is reserved on MySQL).
    # @api private
    def self.q(name)
      DB::Dialect.quote_ident(name)
    end

    # One row of active_storage_blobs.
    # @api public
    class Blob
      # @return [Integer]
      attr_reader :id
      # @return [String] where the bytes are, under Storage.root
      attr_reader :key
      # @return [String] the file's name, for display (never a path)
      attr_reader :filename
      # @return [String]
      attr_reader :content_type
      # @return [Integer]
      attr_reader :byte_size
      # @return [String] the MD5 of the bytes in base64
      attr_reader :checksum
      # @return [String] the metadata column's JSON, as Rails' analyzers
      #   write it (Storage.analyze): `{"identified":true,"width":640,
      #   "height":480,"analyzed":true}` for an image
      attr_reader :metadata

      def initialize(id, key, filename, content_type, byte_size, checksum, metadata = "{}")
        @id = id
        @key = key
        @filename = filename
        @content_type = content_type
        @byte_size = byte_size
        @checksum = checksum
        @metadata = metadata
      end

      # The image's width in pixels as it is shown (its EXIF orientation
      # applied), 0 when it is not an analyzed image (Rails'
      # `metadata[:width]`).
      # @return [Integer]
      def width = Storage.metadata_int(@metadata, "width")

      # The image's height, as {#width}.
      # @return [Integer]
      def height = Storage.metadata_int(@metadata, "height")

      # Whether the blob was analyzed (Rails' `analyzed?`): every blob
      # stored through a form or `attach` is; a direct upload's is once it
      # is attached.
      # @return [Boolean]
      def analyzed? = Storage.metadata_flag?(@metadata, "analyzed")

      # Analyzes the blob now if it is not analyzed yet (Rails' `analyze`).
      # @return [nil]
      def analyze
        @metadata = Storage.analyze_blob(self)
        nil
      end

      # The empty blob of an attachment slot with nothing attached.
      # @return [Storage::Blob]
      def self.none
        Blob.new(0, "", "", "", 0, "")
      end

      # The blob of `id`.
      # @param id [Integer]
      # @return [Storage::Blob]
      # @raise [Storage::Error] when there is no such blob
      def self.find(id)
        sql = "SELECT id, #{Storage.q("key")} AS blob_key, filename, content_type, byte_size, checksum, metadata " \
              "FROM active_storage_blobs WHERE id = ?"
        rows = DB.with { |c| c.execute(sql, Cast.binds(id)) }
        raise Error, "no blob with id #{id}" if rows.empty?

        row = rows[0]
        Blob.new(Cast.int(row["id"]), Cast.str(row["blob_key"]), Cast.str(row["filename"]),
                 Cast.str(row["content_type"]), Cast.int(row["byte_size"]), Cast.str(row["checksum"]),
                 Cast.str(row["metadata"]))
      end

      # The blobs no attachment row names (Rails' `unattached` scope),
      # oldest first, created more than `older_than` seconds ago (0: any).
      # A variant's image is held by its variant record, so it is never
      # among them.
      # @param older_than [Integer] seconds
      # @return [Array<Storage::Blob>]
      def self.unattached(older_than: 0)
        before = Cast.sql_datetime(Cybertrain::Clock.now - older_than)
        sql = "SELECT b.id, b.#{Storage.q("key")} AS blob_key, b.filename, b.content_type, b.byte_size, b.checksum, " \
              "b.metadata FROM active_storage_blobs b " \
              "LEFT OUTER JOIN active_storage_attachments a ON a.blob_id = b.id " \
              "WHERE a.id IS NULL AND b.created_at <= ? ORDER BY b.id"
        rows = DB.with { |c| c.execute(sql, Cast.binds(before)) }
        list = Array.new(0) { Blob.none }
        rows.each do |row|
          list << Blob.new(Cast.int(row["id"]), Cast.str(row["blob_key"]), Cast.str(row["filename"]),
                           Cast.str(row["content_type"]), Cast.int(row["byte_size"]), Cast.str(row["checksum"]),
                           Cast.str(row["metadata"]))
        end
        list
      end

      # The blob a signed id names, or {Blob.none}.
      # @param signed [String]
      # @return [Storage::Blob]
      def self.find_signed(signed)
        id = Storage.verified_id(signed)
        return Blob.none if id == 0

        Blob.find(id)
      rescue Error
        Blob.none
      end

      # Writes the file's bytes under a new key, then its row, with the
      # metadata Storage.analyze reads from them.
      # @param file [UploadedFile]
      # @return [Storage::Blob]
      def self.create_and_upload!(file)
        data = file.body_bytes
        type = Storage.content_type_of(file)
        sum = Storage.checksum(data)
        service = Storage.service
        key = KeysInTransaction.take_upload(file)
        if key == ""
          key = Storage.new_key
          service.upload_bytes(key, data, sum, type)
          KeysInTransaction.note_key(key) unless DB.outside_app_transaction?
        end
        filename = file.original_filename.empty? ? "file" : file.original_filename
        metadata = Storage.analyze(data)
        id = 0
        begin
          id = DB.with do |c|
            c.execute("INSERT INTO active_storage_blobs (#{Storage.q("key")}, filename, content_type, metadata, " \
                      "service_name, byte_size, checksum, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                      Cast.binds(key, filename, type, metadata, service.service_name, data.bytesize, sum,
                                 Model.now_string))
            c.last_insert_id
          end
        rescue StandardError => e
          service.delete_bytes(key)
          raise e
        end
        Blob.new(id, key, filename, type, data.bytesize, sum, metadata)
      end

      # The stored bytes ("" when the file is gone).
      # @return [String]
      def download
        return "".b if @id == 0

        Storage.service.download_bytes(@key)
      end

      # Deletes the row and the file; inside a transaction, the file once it
      # has committed.
      # @return [nil]
      def purge
        return nil if @id == 0

        Storage.purge_variants(@id)
        DB.with { |c| c.execute("DELETE FROM active_storage_blobs WHERE id = ?", Cast.binds(@id)) }
        KeysInTransaction.delete_when_done(@key)
        nil
      end

      # @return [String] {Storage.signed_id}
      def signed_id = Storage.signed_id(@id)

      # Whether the blob's stored type is an image a browser shows inline.
      # @return [Boolean]
      def image? = UploadedFile.inline_safe?(@content_type)

      # Whether a variant can be made of it: its stored type is PNG, JPEG,
      # GIF or WebP (Rails' variable?).
      # @return [Boolean]
      def variable? = @id != 0 && Storage.variable_type?(@content_type)
    end
  end
end

require "cybertrain/storage/keys_in_transaction"
require "cybertrain/storage/service"
require "cybertrain/storage/analyzer"
require "cybertrain/storage/attachment"
require "cybertrain/storage/variant"
require "cybertrain/storage/endpoint"
require "cybertrain/storage/direct_upload"
