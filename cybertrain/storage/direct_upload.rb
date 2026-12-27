# Cybertrain::Storage direct uploads (docs/design.md D176): the endpoints
# Rails' `@rails/activestorage` JavaScript talks to, so a browser sends a
# file to storage itself and the form carries only the blob's signed id.
#
#   POST /rails/active_storage/direct_uploads   (DirectUploads, after the
#        session and the CSRF check: the page's token in X-CSRF-Token)
#        {"blob": {"filename", "content_type", "byte_size", "checksum"}}
#        -> 200, the blob's JSON with "signed_id" and
#           "direct_upload": {"url", "headers"}
#   PUT  /rails/active_storage/disk/<token>     (Endpoint, before the
#        session: the signed token is the authorisation, as in Rails)
#        the bytes, for the disk service; S3Service hands out a presigned
#        PUT to the bucket instead
#
# Off until config/app.rb turns them on (`Cybertrain::Storage.direct_uploads
# = true`): with them on, anyone who can load a page with a form can
# create blobs and fill storage up to direct_upload_max_bytes each, as in
# Rails, where the route is always there.
require "json"
require "base64"
require "cybertrain/storage"
require "cybertrain/clock"
require "cybertrain/http/json_body"
require "cybertrain/params"

module Cybertrain
  module Storage
    # Where the JavaScript posts a new blob's description.
    DIRECT_UPLOADS_PATH = "/rails/active_storage/direct_uploads"
    # Where the disk service's uploads are PUT: DISK_PREFIX + token.
    DISK_PREFIX = "/rails/active_storage/disk/"
    # The label of the key that signs a disk upload token.
    DISK_SIGN_LABEL = "cybertrain disk upload"
    # How long an upload URL is good for, seconds (Rails' 5 minutes).
    DIRECT_UPLOAD_EXPIRES_IN = 300

    @direct_uploads = false
    @direct_upload_max_bytes = 104_857_600

    # Whether the direct upload endpoints answer (false until set).
    # @return [Boolean]
    # @api public
    def self.direct_uploads
      @direct_uploads
    end

    # Turns the direct upload endpoints on or off (config/app.rb).
    # @param on [Boolean]
    # @return [Boolean]
    # @api public
    def self.direct_uploads=(on)
      @direct_uploads = on
    end

    # The largest byte_size a direct upload may declare (100 MiB unless
    # set). The disk service also takes no body over Config#max_body_bytes
    # (or its path's entry in Config#body_limits).
    # @return [Integer]
    # @api public
    def self.direct_upload_max_bytes
      @direct_upload_max_bytes
    end

    # @param bytes [Integer]
    # @return [Integer]
    # @api public
    def self.direct_upload_max_bytes=(bytes)
      @direct_upload_max_bytes = bytes
    end

    # A string as a JSON string literal.
    # @api private
    def self.json_text(s)
      list = Array.new(0) { "" }
      list << s
      text = JSON.generate(list)
      text[1, text.length - 2]
    end

    # Whether `sum` reads as an MD5 in strict base64 (24 characters, "=="
    # last), the form Rails' JavaScript computes.
    # @api private
    def self.checksum_shape?(sum)
      return false unless sum.bytesize == 24 && sum.end_with?("==")

      i = 0
      while i < 22
        b = sum.getbyte(i)
        ok = (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 43 || b == 47
        return false unless ok

        i += 1
      end
      true
    end

    # Why a direct upload's description is refused, "" when it is not.
    # @api private
    def self.direct_upload_problem(filename, byte_size_text, checksum)
      return "filename is missing" if filename.empty?
      return "byte_size must be a whole number" if byte_size_text.empty? || !Cast.digits?(byte_size_text)
      return "byte_size is too large" if byte_size_text.bytesize > 15 ||
                                          byte_size_text.to_i > Storage.direct_upload_max_bytes
      return "checksum must be the file's MD5 in base64" unless Storage.checksum_shape?(checksum)

      ""
    end

    # A disk upload token for `blob`, good until `expires_at` (Unix
    # seconds): its key, type, size and checksum, signed.
    # @api private
    def self.disk_token(blob, expires_at)
      payload = [blob.key, blob.content_type, blob.byte_size.to_s, blob.checksum, expires_at.to_s].join("\n")
      encoded = Base64.urlsafe_encode64(payload, padding: false)
      "#{encoded}--#{Crypto.hmac_hex(Storage.disk_sign_key, encoded)}"
    end

    # @api private
    def self.disk_sign_key
      Crypto.derive_key(Cybertrain.config.secret_key_base, DISK_SIGN_LABEL)
    end

    # The five fields of a disk token that verifies and has not expired at
    # `now` (Unix seconds): key, content type, byte size, checksum, expiry.
    # An empty Array otherwise.
    # @api private
    def self.disk_token_fields(token, now)
      none = Array.new(0) { "" }
      cut = token.index("--")
      return none if cut.nil? || cut == 0

      encoded = token[0, cut]
      mac = token[cut + 2, token.length - cut - 2]
      return none unless mac.bytesize == SIGN_HEX
      return none unless Crypto.secure_compare(Crypto.hmac_hex(Storage.disk_sign_key, encoded), mac)

      payload = ""
      begin
        payload = Base64.urlsafe_decode64(encoded)
      rescue ArgumentError
        return none
      end
      fields = payload.split("\n", -1)
      return none unless fields.size == 5
      return none if fields[4].to_i < now

      fields
    end

    # The row of a blob created for a direct upload: no bytes yet. The
    # disk's PUT (or the bucket) brings them.
    # @api private
    def self.create_before_direct_upload(filename, content_type, byte_size, checksum)
      key = Storage.new_key
      service = Storage.service
      id = DB.with do |c|
        c.execute("INSERT INTO active_storage_blobs (#{Storage.q("key")}, filename, content_type, metadata, " \
                  "service_name, byte_size, checksum, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                  Cast.binds(key, filename, content_type, "{}", service.service_name, byte_size, checksum,
                             Model.now_string))
        c.last_insert_id
      end
      Blob.new(id, key, filename, content_type, byte_size, checksum)
    end

    # The JSON Rails' DirectUploadsController answers: the blob's columns,
    # its signed id and where to send the bytes.
    # @api private
    def self.direct_upload_json(blob, url, headers)
      pairs = Array.new(0) { "" }
      headers.each { |name, value| pairs << "#{Storage.json_text(name)}:#{Storage.json_text(value)}" }
      "{\"id\":#{blob.id},\"key\":#{Storage.json_text(blob.key)},\"filename\":#{Storage.json_text(blob.filename)}," \
        "\"content_type\":#{Storage.json_text(blob.content_type)},\"metadata\":{}," \
        "\"service_name\":#{Storage.json_text(Storage.service.service_name)},\"byte_size\":#{blob.byte_size}," \
        "\"checksum\":#{Storage.json_text(blob.checksum)},\"signed_id\":#{Storage.json_text(blob.signed_id)}," \
        "\"direct_upload\":{\"url\":#{Storage.json_text(url)},\"headers\":{#{pairs.join(",")}}}}"
    end

    # The disk's PUT of a direct upload's bytes (Endpoint): the token
    # must verify and be unexpired, the Content-Type must be the one it
    # was issued for, and the body must have its size and MD5. 204 when
    # stored, 404 for a token that does not verify (or a blob that is
    # gone), 422 for bytes that do not match. The stored content type
    # becomes the one the bytes show, as an upload through a form's.
    # @api private
    def self.receive_disk_upload(ctx, token)
      request = ctx.request
      response = ctx.response
      response.content_type = "text/plain; charset=utf-8"
      response.body = ""
      fields = Storage.disk_token_fields(token, Cybertrain::Clock.now.to_i)
      if fields.empty? || !Storage.valid_key?(fields[0])
        response.status = 404
        response.body = "Not Found"
        return nil
      end
      key = fields[0]
      declared = Cast.str(request.header("content-type"))
      data = request.body.b
      if declared != fields[1] || data.bytesize != fields[2].to_i || Storage.checksum(data) != fields[3]
        response.status = 422
        response.body = "The uploaded bytes do not match the blob"
        return nil
      end
      rows = DB.with do |c|
        c.execute("SELECT id, filename FROM active_storage_blobs WHERE #{Storage.q("key")} = ?", Cast.binds(key))
      end
      if rows.empty?
        response.status = 404
        response.body = "Not Found"
        return nil
      end
      Storage.write_file(key, data)
      shown = Storage.content_type_of(UploadedFile.new(Cast.str(rows[0]["filename"]), declared, data))
      if shown != declared
        DB.with do |c|
          c.execute("UPDATE active_storage_blobs SET content_type = ? WHERE id = ?",
                    Cast.binds(shown, Cast.int(rows[0]["id"])))
        end
      end
      response.status = 204
      nil
    end

    # POST /rails/active_storage/direct_uploads (see the file comment).
    # @api private
    class DirectUploads < Middleware
      def call(ctx)
        request = ctx.request
        return super unless request.path == DIRECT_UPLOADS_PATH && request.post? && Storage.direct_uploads

        response = ctx.response
        # A failed token that CsrfProtection passed on for a controller to
        # judge (docs/design.md D127): none judges this request.
        return CsrfProtection.reject(response) if ctx.forgery_failed

        response.content_type = "application/json; charset=utf-8"
        params = Params.new
        begin
          JsonBody.fill(params, request)
        rescue QueryInvalid
          return DirectUploads.refuse(response, "the body is not a JSON object")
        end
        described = params.nested(:blob)
        given = Cast.str(described[:filename])
        filename = given.empty? ? "" : UploadedFile.sanitize_filename(given)
        size_text = Cast.str(described[:byte_size])
        checksum = Cast.str(described[:checksum])
        problem = Storage.direct_upload_problem(filename, size_text, checksum)
        return DirectUploads.refuse(response, problem) unless problem.empty?

        type = UploadedFile.sanitize_type(Cast.str(described[:content_type]))
        type = "application/octet-stream" if type.empty?
        service = Storage.service
        blob = Storage.create_before_direct_upload(filename, type, size_text.to_i, checksum)
        url = service.direct_upload_url(blob)
        if url.empty?
          blob.purge
          return DirectUploads.refuse(response, "this storage service takes no direct uploads")
        end
        response.status = 200
        response.body = Storage.direct_upload_json(blob, url, service.direct_upload_headers(blob))
        nil
      end

      # A 422 with `{"error": message}`.
      def self.refuse(response, message)
        response.status = 422
        response.body = "{\"error\":#{Storage.json_text(message)}}"
        nil
      end
    end
  end
end
