# Cybertrain::Storage::S3Service -- has_one_attached / has_many_attached
# blobs in an S3-compatible bucket (docs/design.md D167): AWS S3,
# Cloudflare R2, MinIO, or any store that speaks S3's REST API with
# Signature Version 4. Optional: an application that requires this file
# links the HTTP client and TLS (cybertrain/http_client, cybertrain/net/tls);
# one that stores on disk compiles none of it.
#
#   # config/app.rb
#   require "cybertrain/storage/s3"
#
#   Cybertrain::Storage.service = Cybertrain::Storage::S3Service.new(
#     bucket: ENV.fetch("S3_BUCKET", ""), region: "us-east-1")
#   # R2: region: "auto", endpoint: "https://<account id>.r2.cloudflarestorage.com"
#   # MinIO: endpoint: "http://127.0.0.1:9000" (and Config#http_allow_private)
#
# The keys are the credentials' `access_key_id:` / `secret_access_key:`,
# AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (and AWS_SESSION_TOKEN) when not
# given. An object is named by the blob's key alone, as Rails' S3 service
# names it, so a bucket Rails wrote is read as it is. Without `endpoint:`
# the URL is AWS's virtual-hosted one (`https://<bucket>.s3.<region>.amazonaws.com/<key>`);
# with one, path style (`<endpoint>/<bucket>/<key>`), which R2 and MinIO
# take.
#
# Every request goes through Cybertrain::HttpClient, so each wait is bounded
# and a private address (MinIO on this machine) is refused unless
# Config#http_allow_private is on. An upload sends Content-MD5, so the
# store refuses bytes that changed on the way. The blob endpoint redirects
# to a presigned GET (`url_expires_in:` seconds, 300 by default) whose
# response-content-type and response-content-disposition the store answers
# with.
#
# Errors: a status the request does not expect raises Storage::Error with
# the operation, the status and S3's error code (never the URL's query or a
# credential); a network failure raises HttpClient::Error.
require "cybertrain/storage"
require "cybertrain/clock"
require "cybertrain/crypto"
require "cybertrain/http_client"
require "cybertrain/net/tls"

module Cybertrain
  module Storage
    # AWS Signature Version 4 for S3, as functions of their inputs (so the
    # published examples can be checked).
    # @api private
    module SigV4
      ALGORITHM = "AWS4-HMAC-SHA256"
      # The SHA-256 of no bytes.
      EMPTY_SHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
      UNSIGNED_PAYLOAD = "UNSIGNED-PAYLOAD"
      HEX_UPPER = "0123456789ABCDEF"

      # RFC 3986 escaping as SigV4 wants it: unreserved characters stay,
      # every other byte is %XX; `/` stays when `keep_slash`.
      # @param s [String]
      # @param keep_slash [Boolean]
      # @return [String]
      def self.escape(s, keep_slash)
        out = String.new
        i = 0
        while i < s.bytesize
          b = s.getbyte(i)
          if (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) ||
             b == 45 || b == 46 || b == 95 || b == 126 || (keep_slash && b == 47)
            out << b.chr
          else
            out << "%"
            out << HEX_UPPER[b >> 4]
            out << HEX_UPPER[b & 15]
          end
          i += 1
        end
        out
      end

      # The canonical query string: each name and value escaped, sorted by
      # name then value, joined with `&`.
      # @param pairs [Array<Array<String>>] [[name, value], ...]
      # @return [String]
      def self.canonical_query(pairs)
        escaped = Array.new(0) { "" }
        pairs.each { |pair| escaped << "#{SigV4.escape(pair[0], false)}=#{SigV4.escape(pair[1], false)}" }
        escaped.sort.join("&")
      end

      # `YYYYMMDD/<region>/s3/aws4_request`.
      # @param amz_date [String] `YYYYMMDDTHHMMSSZ`
      # @param region [String]
      # @return [String]
      def self.credential_scope(amz_date, region)
        "#{amz_date[0, 8]}/#{region}/s3/aws4_request"
      end

      # The signature (hex) of a canonical request.
      # @param secret [String]
      # @param amz_date [String]
      # @param region [String]
      # @param canonical_request [String]
      # @return [String]
      def self.signature(secret, amz_date, region, canonical_request)
        key = Crypto.hmac_digest("AWS4#{secret}", amz_date[0, 8])
        key = Crypto.hmac_digest(key, region)
        key = Crypto.hmac_digest(key, "s3")
        key = Crypto.hmac_digest(key, "aws4_request")
        to_sign = "#{ALGORITHM}\n#{amz_date}\n#{SigV4.credential_scope(amz_date, region)}\n" \
                  "#{Digest::SHA256.hexdigest(canonical_request)}"
        Crypto.hex(Crypto.hmac_digest(key, to_sign))
      end

      # The canonical request. `headers` are the signed headers, names in
      # lower case, already sorted by name.
      # @param verb [String]
      # @param path [String] the escaped path
      # @param query [String] SigV4.canonical_query
      # @param headers [Array<Array<String>>] [[name, value], ...]
      # @param payload_hash [String]
      # @return [String]
      def self.canonical_request(verb, path, query, headers, payload_hash)
        out = String.new
        out << verb << "\n" << path << "\n" << query << "\n"
        names = Array.new(0) { "" }
        headers.each do |pair|
          out << pair[0] << ":" << pair[1].strip << "\n"
          names << pair[0]
        end
        out << "\n" << names.join(";") << "\n" << payload_hash
        out
      end

      # The Authorization header of a request whose signed headers are
      # `headers` (lower-case names; `host` among them). They are sorted
      # here.
      # @return [String]
      def self.authorization(access_key, secret, region, verb, path, query_pairs, headers, payload_hash, amz_date)
        sorted = headers.sort_by { |pair| pair[0] }
        canonical = SigV4.canonical_request(verb, path, SigV4.canonical_query(query_pairs), sorted, payload_hash)
        names = Array.new(0) { "" }
        sorted.each { |pair| names << pair[0] }
        "#{ALGORITHM} Credential=#{access_key}/#{SigV4.credential_scope(amz_date, region)}," \
          "SignedHeaders=#{names.join(";")},Signature=#{SigV4.signature(secret, amz_date, region, canonical)}"
      end

      # The query string of a presigned GET (host the only signed header):
      # `extra` (response-content-type and the like) plus the X-Amz-*
      # parameters, the signature last.
      # @return [String]
      def self.presigned_query(access_key, secret, region, host, path, extra, amz_date, expires, token)
        pairs = Array.new(0) { Array.new(0) { "" } }
        extra.each { |pair| pairs << pair }
        pairs << [+"X-Amz-Algorithm", +ALGORITHM]
        pairs << [+"X-Amz-Credential", "#{access_key}/#{SigV4.credential_scope(amz_date, region)}"]
        pairs << [+"X-Amz-Date", amz_date]
        pairs << [+"X-Amz-Expires", expires.to_s]
        pairs << [+"X-Amz-Security-Token", token] unless token.empty?
        pairs << [+"X-Amz-SignedHeaders", +"host"]
        query = SigV4.canonical_query(pairs)
        canonical = SigV4.canonical_request("GET", path, query, [[+"host", host]], UNSIGNED_PAYLOAD)
        "#{query}&X-Amz-Signature=#{SigV4.signature(secret, amz_date, region, canonical)}"
      end

      # The query string of a presigned PUT for a direct upload: the
      # browser's Content-Length, Content-MD5 and Content-Type are signed
      # with the host, so the bucket takes only those bytes (D176).
      # @return [String]
      def self.presigned_put_query(access_key, secret, region, host, path, amz_date, expires, token,
                                   content_type, byte_size, checksum)
        pairs = Array.new(0) { Array.new(0) { "" } }
        pairs << [+"X-Amz-Algorithm", +ALGORITHM]
        pairs << [+"X-Amz-Credential", "#{access_key}/#{SigV4.credential_scope(amz_date, region)}"]
        pairs << [+"X-Amz-Date", amz_date]
        pairs << [+"X-Amz-Expires", expires.to_s]
        pairs << [+"X-Amz-Security-Token", token] unless token.empty?
        pairs << [+"X-Amz-SignedHeaders", +"content-length;content-md5;content-type;host"]
        query = SigV4.canonical_query(pairs)
        headers = [[+"content-length", byte_size.to_s], [+"content-md5", checksum], [+"content-type", content_type],
                   [+"host", host]]
        canonical = SigV4.canonical_request("PUT", path, query, headers, UNSIGNED_PAYLOAD)
        "#{query}&X-Amz-Signature=#{SigV4.signature(secret, amz_date, region, canonical)}"
      end

      # Now ({Clock.now}, so travel_to moves it), as SigV4 writes it.
      # @return [String]
      def self.amz_now
        Cybertrain::Clock.now.strftime("%Y%m%dT%H%M%SZ")
      end
    end

    # The S3-compatible service (see the file comment).
    # @api public
    class S3Service < Service
      # @return [String]
      attr_reader :bucket, :region, :endpoint, :host
      # @return [Integer]
      attr_reader :url_expires_in

      # @param bucket [String]
      # @param region [String] "us-east-1"; R2 takes "auto"
      # @param endpoint [String] "" for AWS, else the store's origin
      #   (`https://...` or `http://...`, no path), addressed path style
      # @param access_key_id [String] AWS_ACCESS_KEY_ID when ""
      # @param secret_access_key [String] AWS_SECRET_ACCESS_KEY when ""
      # @param session_token [String] AWS_SESSION_TOKEN when ""
      # @param service_name [String] written to new blobs' service_name
      #   (Rails' storage.yml name; "amazon" by default)
      # @param url_expires_in [Integer] seconds a redirect URL is good for
      # @param timeout [Integer] HttpClient's per-wait bound, seconds
      # @param deadline [Integer] HttpClient's per-request bound, seconds
      # @param max_body [Integer] the largest download, bytes
      # @param allow_private [Boolean] HttpClient's private-address switch
      # @raise [ArgumentError] for an empty bucket or region, or an endpoint
      #   that is not an http(s) origin
      def initialize(bucket: "", region: "us-east-1", endpoint: "", access_key_id: "", secret_access_key: "",
                     session_token: "", service_name: "amazon", url_expires_in: 300, timeout: 10, deadline: 120,
                     max_body: 104_857_600, allow_private: Cybertrain.config.http_allow_private)
        raise ArgumentError, "S3Service needs bucket:" if bucket.empty?
        raise ArgumentError, "S3Service needs region:" if region.empty?

        @bucket = bucket
        @region = region
        @access_key_id = access_key_id.empty? ? ENV.fetch("AWS_ACCESS_KEY_ID", "") : access_key_id
        @secret_access_key = secret_access_key.empty? ? ENV.fetch("AWS_SECRET_ACCESS_KEY", "") : secret_access_key
        @session_token = session_token.empty? ? ENV.fetch("AWS_SESSION_TOKEN", "") : session_token
        @service_name = service_name
        @url_expires_in = url_expires_in
        @client = HttpClient.new(timeout: timeout, deadline: deadline, max_body: max_body,
                                 allow_private: allow_private)
        if endpoint.empty?
          @host = "#{bucket}.s3.#{region}.amazonaws.com"
          @endpoint = "https://#{@host}"
          @prefix = ""
        else
          @endpoint = S3Service.origin_of(endpoint)
          @host = S3Service.host_of(@endpoint)
          @prefix = "/#{SigV4.escape(bucket, false)}"
        end
      end

      # `endpoint` without a trailing slash, checked to be an origin.
      # @api private
      def self.origin_of(endpoint)
        e = endpoint.end_with?("/") ? endpoint[0, endpoint.length - 1] : endpoint
        scheme = e.start_with?("https://") ? 8 : (e.start_with?("http://") ? 7 : 0)
        raise ArgumentError, "S3Service endpoint: must start with https:// or http://" if scheme == 0

        rest = e[scheme, e.length - scheme]
        raise ArgumentError, "S3Service endpoint: is an origin, without a path" if rest.empty? || rest.include?("/")

        e
      end

      # The Host header HttpClient sends for an origin (the port only when
      # it is not the scheme's).
      # @api private
      def self.host_of(origin)
        https = origin.start_with?("https://")
        rest = origin[https ? 8 : 7, origin.length - (https ? 8 : 7)]
        return rest[0, rest.length - 4] if https && rest.end_with?(":443")
        return rest[0, rest.length - 3] if !https && rest.end_with?(":80")

        rest
      end

      def service_name = @service_name

      def upload_bytes(key, data, checksum, content_type)
        payload = Digest::SHA256.hexdigest(data)
        headers = signed_headers("PUT", key, payload, [[+"content-md5", checksum]])
        res = @client.request("PUT", object_url(key), body: data, content_type: content_type, headers: headers)
        S3Service.check(res, "PUT", false)
        nil
      end

      def download_bytes(key)
        headers = signed_headers("GET", key, SigV4::EMPTY_SHA256, Array.new(0) { Array.new(0) { "" } })
        res = @client.request("GET", object_url(key), headers: headers)
        return "".b if res.status == 404

        S3Service.check(res, "GET", false)
        res.body.b
      end

      def delete_bytes(key)
        headers = signed_headers("DELETE", key, SigV4::EMPTY_SHA256, Array.new(0) { Array.new(0) { "" } })
        res = @client.request("DELETE", object_url(key), headers: headers)
        S3Service.check(res, "DELETE", true)
        res.status != 404
      end

      def redirect_url(blob, disposition, filename)
        type = disposition == "inline" ? blob.content_type : "application/octet-stream"
        extra = [[+"response-content-disposition", UploadedFile.content_disposition(disposition, filename)],
                 [+"response-content-type", type]]
        presigned_url(blob.key, extra, SigV4.amz_now)
      end

      # A presigned PUT of the blob's bytes, good for url_expires_in.
      def direct_upload_url(blob)
        path = object_path(blob.key)
        query = SigV4.presigned_put_query(@access_key_id, @secret_access_key, @region, @host, path, SigV4.amz_now,
                                          @url_expires_in, @session_token, blob.content_type, blob.byte_size,
                                          blob.checksum)
        "#{@endpoint}#{path}?#{query}"
      end

      def direct_upload_headers(blob)
        { "Content-Type" => blob.content_type, "Content-MD5" => blob.checksum }
      end

      # A presigned GET URL of `key` signed at `amz_date`.
      # @param key [String]
      # @param extra [Array<Array<String>>] response-* query parameters
      # @param amz_date [String]
      # @return [String]
      # @api private
      def presigned_url(key, extra, amz_date)
        path = object_path(key)
        query = SigV4.presigned_query(@access_key_id, @secret_access_key, @region, @host, path, extra, amz_date,
                                      @url_expires_in, @session_token)
        "#{@endpoint}#{path}?#{query}"
      end

      # @api private
      def object_path(key) = "#{@prefix}/#{SigV4.escape(key, true)}"

      # @api private
      def object_url(key) = "#{@endpoint}#{object_path(key)}"

      # The headers of a signed request: x-amz-date, x-amz-content-sha256,
      # the token, `extra`, and Authorization over all of them and host.
      # @api private
      def signed_headers(verb, key, payload, extra)
        date = SigV4.amz_now
        signed = Array.new(0) { Array.new(0) { "" } }
        signed << [+"host", @host]
        signed << [+"x-amz-content-sha256", payload]
        signed << [+"x-amz-date", date]
        signed << [+"x-amz-security-token", @session_token] unless @session_token.empty?
        extra.each { |pair| signed << pair }
        out = { "x-amz-date" => date }
        out["x-amz-content-sha256"] = payload
        out["x-amz-security-token"] = @session_token unless @session_token.empty?
        extra.each { |pair| out[pair[0]] = pair[1] }
        out["authorization"] = SigV4.authorization(@access_key_id, @secret_access_key, @region, verb,
                                                   object_path(key), Array.new(0) { Array.new(0) { "" } }, signed,
                                                   payload, date)
        out
      end

      # Raises unless `res` is a 2xx (or a 404, where `missing_ok`).
      # @api private
      def self.check(res, verb, missing_ok)
        return nil if res.status >= 200 && res.status < 300
        return nil if missing_ok && res.status == 404

        raise Error, "S3 #{verb} answered #{res.status}#{S3Service.error_code(res.body)}"
      end

      # " (<Code>)" from an S3 error body, "" without one.
      # @api private
      def self.error_code(body)
        open = body.index("<Code>")
        return "" if open.nil?

        close = body.index("</Code>", open)
        return "" if close.nil? || close - open > 70

        code = body[open + 6, close - open - 6]
        " (#{code})"
      end
    end
  end
end
