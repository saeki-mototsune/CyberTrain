# Cybertrain::FileUrl -- signed, expiring URLs of uploaded files on
# Config#files_origin, a second hostname of the same application
# (docs/design.md D195).
#
#   <files_origin>/rails/active_storage/disk/<token>/<filename>
#
# is the path Rails' disk service uses. The token carries where the bytes
# are (BlobStore, or a subsystem's store: cybertrain/storage), the key, the
# disposition, the file name and when it expires, and is signed under a key
# of its own: the token of a direct upload's PUT
# (cybertrain/storage/direct_upload.rb), whose path starts the same, is
# signed under another, so neither is ever taken for the other. The name
# after the token is for the reader of the URL; the signed one is sent.
#
# In the core, not in cybertrain/storage, because Controller#redirect_to_blob
# uses it for BlobStore in applications that never load Storage. The FilesOrigin
# middleware is what answers these URLs.
require "base64"
require "cybertrain/blob_store"
require "cybertrain/clock"
require "cybertrain/config"
require "cybertrain/crypto"
require "cybertrain/feature"
require "cybertrain/file_response"
require "cybertrain/text_helper"
require "cybertrain/http/uploaded_file"

module Cybertrain
  # @api private
  module FileUrl
    PATH_PREFIX = "/rails/active_storage/disk/"
    # The label of the key that signs a file token (Crypto.derive_key).
    SIGN_LABEL = "cybertrain file url"
    # How long a URL is good for, seconds (Rails' service_urls_expire_in).
    EXPIRES_IN = 300
    # How long a browser may reuse the redirect to one: well under
    # EXPIRES_IN, so a reused redirect never leads to an expired URL.
    REDIRECT_CACHE_CONTROL = "private, max-age=60"
    # The store name of BlobStore in a token; any other is a feature's name
    # (Feature#stored_file_path).
    BLOB_STORE = "blob_store"
    # Hex digits of the signature.
    MAC_HEX = 64

    # The URL of a stored file, "" when no files origin is set.
    # @param store [String] BLOB_STORE or a feature's name
    # @param key [String]
    # @param disposition [String] "inline" or "attachment"
    # @param filename [String] as stored; sanitised here
    # @return [String]
    def self.signed_url(store, key, disposition, filename)
      origin = Cybertrain.config.files_origin
      return "" if origin.empty?

      name = UploadedFile.sanitize_filename(filename)
      token = FileUrl.file_token(store, key, disposition, name, Clock.now.to_i + EXPIRES_IN)
      "#{origin}#{PATH_PREFIX}#{token}/#{TextHelper.url_encode(name)}"
    end

    # A token good until `expires_at` (Unix seconds). None of the fields
    # can hold a newline: `filename` is a sanitised one.
    # @return [String]
    def self.file_token(store, key, disposition, filename, expires_at)
      payload = [store, key, disposition, expires_at.to_s, filename].join("\n")
      encoded = Base64.urlsafe_encode64(payload, padding: false)
      "#{encoded}--#{Crypto.hmac_hex(FileUrl.file_sign_key, encoded)}"
    end

    # @return [String]
    def self.file_sign_key
      Crypto.derive_key(Cybertrain.config.secret_key_base, SIGN_LABEL)
    end

    # The fields of a token that verifies and has not expired at `now`
    # (Unix seconds): store, key, disposition, expiry, file name. An empty
    # Array otherwise.
    # @return [Array<String>]
    def self.file_token_fields(token, now)
      none = Array.new(0) { "" }
      # From the end: URL-safe Base64 may itself hold "--".
      cut = token.bytesize - MAC_HEX - 2
      return none if cut <= 0 || token.byteslice(cut, 2).to_s != "--"

      encoded = token.byteslice(0, cut).to_s
      mac = token.byteslice(cut + 2, MAC_HEX).to_s
      return none unless Crypto.secure_compare(Crypto.hmac_hex(FileUrl.file_sign_key, encoded), mac)

      payload = ""
      begin
        payload = Base64.urlsafe_decode64(encoded)
      rescue ArgumentError
        return none
      end
      fields = payload.split("\n", -1)
      return none unless fields.size == 5
      return none if fields[3].to_i < now

      fields
    end

    # Answers a GET or HEAD of PATH_PREFIX + `rest` ("<token>/<filename>"):
    # the file (a 304 or one byte range of it, as the request asks), or a
    # 404 for a token that does not verify or has expired and for a file
    # that is gone.
    # @param ctx [Context]
    # @param rest [String]
    # @return [nil]
    def self.answer_file(ctx, rest)
      slash = rest.index("/")
      token = slash.nil? ? rest : rest[0, slash].to_s
      fields = FileUrl.file_token_fields(token, Clock.now.to_i)
      path = fields.empty? ? "" : FileUrl.file_path_of(fields[0], fields[1])
      etag = path.empty? ? "" : FileResponse.strong_etag("file\0#{fields[0]}\0#{fields[1]}")
      # A key's bytes never change, so the client's copy is good without
      # reading the file.
      known = !path.empty? && FileResponse.etag_known?(ctx.request, etag)
      return FileResponse.not_modified_file(ctx.response, etag) if known

      data = "".b
      begin
        data = File.binread(path) unless path.empty?
      rescue Errno::ENOENT
        path = ""
      end
      if path.empty?
        ctx.response.reset_to(404, "Not Found")
        return nil
      end
      FileUrl.send_bytes(ctx, data, fields[4], fields[2] == "inline", etag)
    end

    # Where `store` keeps `key`'s bytes, "" when there is no such file.
    # @return [String]
    def self.file_path_of(store, key)
      return Features.stored_file_path(store, key) unless store == BLOB_STORE

      BlobStore.exist?(key) ? BlobStore.path_for(key) : ""
    end

    # The bytes as Storage::Endpoint.send_file answers them (FileResponse:
    # validators and ranges, D193): the type the bytes show, inline only
    # for a PNG, JPEG, GIF or WebP.
    # @param ctx [Context]
    # @param data [String]
    # @param filename [String]
    # @param inline [Boolean] whether it may be shown inline
    # @param etag [String]
    # @return [nil]
    def self.send_bytes(ctx, data, filename, inline, etag)
      sniffed = UploadedFile.sniff(data)
      shown = inline && UploadedFile.inline_safe?(sniffed)
      FileResponse.send_file_bytes(ctx.request, ctx.response, data, inline_type: shown ? sniffed : "",
                                                                    filename: filename, etag: etag)
    end
  end
end
