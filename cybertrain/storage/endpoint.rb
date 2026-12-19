# Cybertrain::Storage::Endpoint -- serves a blob at the paths Rails' url_for
# gives (docs/design.md D166): GET or HEAD
# `/rails/active_storage/blobs/redirect/<signed id>/<filename>` (and the
# same under `/proxy/`). The blob is read from disk and sent, not
# redirected to: the disk service has no other address. A signed id that
# does not verify, or a blob that is gone, is a 404. Anyone holding the URL
# can read the file, as with Rails' default (public) blob URLs; a file
# that only some users may see belongs behind a controller action that
# checks them (D16's generated download).
#
# The headers are Controller#send_blob's: the type the bytes show, inline
# only for a PNG, JPEG, GIF or WebP (and not with `?disposition=attachment`),
# nosniff, a sandboxing Content-Security-Policy, private caching.
require "cybertrain/middleware"

module Cybertrain
  module Storage
    # See the file comment.
    # @api private
    class Endpoint < Middleware
      def call(ctx)
        request = ctx.request
        path = request.path
        prefix = ""
        prefix = REDIRECT_PREFIX if path.start_with?(REDIRECT_PREFIX)
        prefix = PROXY_PREFIX if path.start_with?(PROXY_PREFIX)
        return super if prefix.empty? || !(request.get? || request.head?)

        rest = path[prefix.length, path.length - prefix.length]
        slash = rest.index("/")
        signed = slash.nil? ? rest : rest[0, slash]
        blob = Blob.find_signed(signed)
        data = blob.id == 0 ? "".b : blob.download
        response = ctx.response
        if blob.id == 0 || (data.empty? && blob.byte_size > 0)
          response.status = 404
          response.content_type = "text/plain; charset=utf-8"
          response.body = "Not Found"
          return nil
        end

        sniffed = UploadedFile.sniff(data)
        inline = UploadedFile.inline_safe?(sniffed) && request.query_value("disposition") != "attachment"
        response.status = 200
        response.content_type = inline ? sniffed : "application/octet-stream"
        response.set_header("Content-Disposition",
                            UploadedFile.content_disposition(inline ? "inline" : "attachment",
                                                             UploadedFile.sanitize_filename(blob.filename)))
        response.set_header("X-Content-Type-Options", "nosniff")
        response.set_header("Content-Security-Policy", "default-src 'none'; sandbox")
        response.set_header("Cache-Control", "private, max-age=3600")
        response.body = data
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
    end
  end
end

Cybertrain::Features.register_feature(Cybertrain::Storage::StorageFeature.new)
