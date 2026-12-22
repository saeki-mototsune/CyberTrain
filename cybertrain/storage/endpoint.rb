# Cybertrain::Storage::Endpoint -- serves a blob at the paths Rails' url_for
# gives (docs/design.md D166): GET or HEAD
# `/rails/active_storage/blobs/redirect/<signed id>/<filename>` (and the
# same under `/proxy/`). From the disk the blob is read and sent, unless
# Config#files_origin gives the disk service an address of its own (D195:
# the signed URL is answered by the FilesOrigin middleware). A service with
# its own URLs (S3Service, D167; the disk with a files origin) gets a 302
# to a short-lived signed URL at the redirect path, whose type and
# disposition follow the stored content type (the bytes are then served
# from the bucket's or the files origin, not the application's); the proxy
# path still sends the bytes through the application. A signed id that
# does not verify, or a blob that is gone, is a 404. Anyone holding the URL
# can read the file, as with Rails' default (public) blob URLs; a file
# that only some users may see belongs behind a controller action that
# checks them (D16's generated download).
#
# The headers are Controller#send_blob's: the type the bytes show, inline
# only for a PNG, JPEG, GIF or WebP (and not with `?disposition=attachment`),
# nosniff, a sandboxing Content-Security-Policy, private caching; so are the
# ETag, 304 and byte ranges (cybertrain/file_response.rb, D193). A bucket
# answers those itself after the redirect.
#
# With Storage.direct_uploads on, it also takes the disk service's PUT of a
# direct upload at `/rails/active_storage/disk/<token>`
# (cybertrain/storage/direct_upload.rb, D176), and an image variant at
# `/rails/active_storage/representations/redirect/<signed id>/<variation
# key>/<filename>` (and `/proxy/`): the variant's blob, made on the first
# request (cybertrain/storage/variant.rb, D177), served as a blob is. A
# key that does not verify, or an original that is not a PNG, JPEG, GIF or
# WebP, is a 404.
require "cybertrain/middleware"
require "cybertrain/file_response"

module Cybertrain
  module Storage
    # See the file comment.
    # @api private
    class Endpoint < Middleware
      def call(ctx)
        request = ctx.request
        path = request.path
        if request.put? && path.start_with?(DISK_PREFIX) && Storage.direct_uploads
          return Storage.receive_disk_upload(ctx, path[DISK_PREFIX.length, path.length - DISK_PREFIX.length])
        end

        representation = path.start_with?(REPRESENTATION_REDIRECT_PREFIX) ||
                         path.start_with?(REPRESENTATION_PROXY_PREFIX)
        prefix = ""
        prefix = REDIRECT_PREFIX if path.start_with?(REDIRECT_PREFIX)
        prefix = PROXY_PREFIX if path.start_with?(PROXY_PREFIX)
        prefix = REPRESENTATION_REDIRECT_PREFIX if path.start_with?(REPRESENTATION_REDIRECT_PREFIX)
        prefix = REPRESENTATION_PROXY_PREFIX if path.start_with?(REPRESENTATION_PROXY_PREFIX)
        return super if prefix.empty? || !(request.get? || request.head?)

        rest = path[prefix.length, path.length - prefix.length]
        slash = rest.index("/")
        signed = slash.nil? ? rest : rest[0, slash]
        blob = Blob.find_signed(signed)
        redirect = prefix == REDIRECT_PREFIX || prefix == REPRESENTATION_REDIRECT_PREFIX
        return Endpoint.send_file(ctx, blob, redirect) unless representation

        # <signed blob id>/<variation key>/<filename>: the variant's image,
        # made now when no request made it before (D177).
        after = slash.nil? ? "" : rest[slash + 1, rest.length - slash - 1]
        cut = after.index("/")
        variation = Variation.from_key(cut.nil? ? after : after[0, cut])
        return Endpoint.send_file(ctx, Blob.none, false) unless blob.variable? && variation.valid?

        Endpoint.send_file(ctx, Storage.variant_image(blob, variation), redirect)
      end

      # Sends a blob's bytes, or a 302 to the service's own URL for it
      # (redirect: the /redirect/ paths of a service that has URLs); a 404
      # for Blob.none or a file that is gone.
      # @api private
      def self.send_file(ctx, blob, redirect)
        request = ctx.request
        response = ctx.response
        if blob.id != 0 && redirect
          inline = blob.image? && request.query_value("disposition") != "attachment"
          url = Storage.service.redirect_url(blob, inline ? "inline" : "attachment",
                                             UploadedFile.sanitize_filename(blob.filename))
          unless url.empty?
            response.status = 302
            response.set_header("Location", url)
            response.set_header("Cache-Control", "private, max-age=60")
            response.content_type = "text/plain; charset=utf-8"
            response.body = ""
            return nil
          end
        end
        etag = FileResponse.strong_etag("blob\0#{blob.key}\0#{blob.checksum}\0#{blob.byte_size}")
        if blob.id != 0 && FileResponse.etag_known?(request, etag)
          # A key's bytes never change, so the client's copy is good without
          # reading the file.
          return FileResponse.not_modified_file(response, etag)
        end

        data = blob.id == 0 ? "".b : blob.download
        if blob.id == 0 || (data.empty? && blob.byte_size > 0)
          response.status = 404
          response.content_type = "text/plain; charset=utf-8"
          response.body = "Not Found"
          return nil
        end

        sniffed = UploadedFile.sniff(data)
        inline = UploadedFile.inline_safe?(sniffed) && request.query_value("disposition") != "attachment"
        FileResponse.send_file_bytes(request, response, data, inline_type: inline ? sniffed : "",
                                                              filename: blob.filename, etag: etag)
        nil
      end
    end

    # The subsystem's feature: the endpoint in the stack.
    # @api private
    class StorageFeature < Feature
      def feature_name = "storage"
      def feature_rank = 60

      def feature_middleware(app, config)
        Endpoint.new(app)
      end

      # A disk blob's file (Storage.read_file's rules), whatever service is
      # set now: the token was issued by the DiskService.
      def stored_file_path(key)
        return "" unless Storage.valid_key?(key)

        path = Storage.path_for(key)
        File.file?(path) && !File.symlink?(path) ? path : ""
      end

      def feature_router_middleware(app, config)
        DirectUploads.new(app)
      end
    end
  end
end

Cybertrain::Features.register_feature(Cybertrain::Storage::StorageFeature.new)
