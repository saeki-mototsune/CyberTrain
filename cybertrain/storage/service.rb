# Cybertrain::Storage::Service -- where a blob's bytes live (docs/design.md
# D167). Storage.service is the one the application uses: the disk
# (DiskService, the default, Rails' Disk layout under Config#storage_root)
# or, after `require "cybertrain/storage/s3"`, an S3-compatible bucket
# (S3Service: AWS S3, Cloudflare R2, MinIO, ...), set in config/app.rb:
#
#   require "cybertrain/storage/s3"
#   Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
#     bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
#
# A service answers upload_bytes / download_bytes / delete_bytes for a key, the service_name written
# to a new blob's service_name, and the URL the blob endpoint redirects to
# ("" when the application serves the bytes itself, as from the disk without
# a Config#files_origin).
require "cybertrain/file_url"

module Cybertrain
  module Storage
    # The base every service derives from; each method is overridden.
    # @api public
    class Service
      # The name new blobs are written with (Rails' config/storage.yml
      # names: "local" for the disk, "amazon" for S3 by default).
      # @return [String]
      def service_name = ""

      # Stores `data` under `key`.
      # @param key [String]
      # @param data [String]
      # @param checksum [String] the MD5 of the bytes in base64 (Storage.checksum)
      # @param content_type [String]
      # @return [nil]
      def upload_bytes(key, data, checksum, content_type)
        nil
      end

      # The bytes stored under `key`, "" when there are none.
      # @param key [String]
      # @return [String]
      def download_bytes(key) = "".b

      # Deletes `key`'s bytes; whether they were there (as far as the
      # service can tell).
      # @param key [String]
      # @return [Boolean]
      def delete_bytes(key) = false

      # Where the blob endpoint sends the browser for a blob ("" to serve
      # the bytes from the application).
      # @param blob [Storage::Blob]
      # @param disposition [String] "inline" or "attachment"
      # @param filename [String] the sanitised name for Content-Disposition
      # @return [String]
      def redirect_url(blob, disposition, filename) = ""

      # Where a browser sends a direct upload's bytes for `blob` (D176):
      # "" when the service takes none.
      # @param blob [Storage::Blob]
      # @return [String]
      def direct_upload_url(blob) = ""

      # The headers the browser sends with those bytes.
      # @param blob [Storage::Blob]
      # @return [Hash{String => String}]
      def direct_upload_headers(blob)
        { "Content-Type" => blob.content_type }
      end
    end

    # The disk: Rails' Disk service layout under Config#storage_root.
    # @api public
    class DiskService < Service
      def service_name = "local"

      def upload_bytes(key, data, checksum, content_type)
        Storage.write_file(key, data)
      end

      def download_bytes(key) = Storage.read_file(key)

      def delete_bytes(key) = Storage.delete_file(key)

      # A signed URL on Config#files_origin (FileUrl, D195), good for five
      # minutes; "" without one, and the application sends the bytes.
      def redirect_url(blob, disposition, filename)
        FileUrl.signed_url("storage", blob.key, disposition, filename)
      end

      # The application's own PUT path with a signed token
      # (Storage.receive_disk_upload), good for DIRECT_UPLOAD_EXPIRES_IN.
      def direct_upload_url(blob)
        expires = Cybertrain::Clock.now.to_i + DIRECT_UPLOAD_EXPIRES_IN
        "#{DISK_PREFIX}#{Storage.disk_token(blob, expires)}"
      end
    end

    @service = DiskService.new

    # The service blobs are stored with (DiskService unless set).
    # @return [Storage::Service]
    # @api public
    def self.service
      @service
    end

    # Sets the service (in config/app.rb, before any request or job).
    # @param service [Storage::Service]
    # @return [Storage::Service]
    # @api public
    def self.service=(service)
      @service = service
    end
  end
end
