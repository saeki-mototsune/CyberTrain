# Cybertrain::FileResponse -- a stored file as an HTTP response
# (docs/design.md D193): the headers that keep a browser from running an
# upload, the conditional request (If-None-Match: 304) and the byte range
# (Range and If-Range: 206 or 416, RFC 9110 sections 13 and 14).
# Controller#send_blob and Storage::Endpoint both answer through it.
#
# Module functions over a Request and a Response, as HttpCache's, with
# names of this module's own (spikes/NOTES.md rules 10, 34, 41).
require "digest"
require "cybertrain/http_cache"
require "cybertrain/http/request"
require "cybertrain/http/response"
require "cybertrain/http/uploaded_file"

module Cybertrain
  # @api private
  module FileResponse
    # {.requested_range}'s first element when there is no range to honour,
    # and when the range holds no byte of the file.
    WHOLE_FILE = -1
    UNSATISFIABLE = -2
    # What a position of more than 18 digits counts as: String#to_i raises
    # past 2**63-1 (NOTES rule 25), and no file is this long.
    PAST_ANY_FILE = 999_999_999_999_999_999

    # A strong entity-tag made from `key`, which must change whenever the
    # bytes do. The key itself is not readable in it.
    # @param key [String]
    # @return [String] quoted, as the ETag header has it
    def self.strong_etag(key)
      "\"#{Digest::SHA256.hexdigest(key).byteslice(0, 32)}\""
    end

    # Answers with the file `data`: 200 with all of it, 206 with the one
    # range a GET asked for, 416 when that range lies past the end, or 304
    # when If-None-Match lists `etag`. If-None-Match is evaluated before
    # Range (RFC 9110 13.2.2). Several ranges, another unit and a malformed
    # Range are ignored, as 14.2 allows: the answer is the whole file.
    #
    # Any other header of the response is left as it is, so a caller may
    # add its own (CORS headers, say) before or after.
    # @param request [Request]
    # @param response [Response]
    # @param data [String] the whole file, binary: a range is cut from it
    # @param inline_type [String] the Content-Type to show the file with, ""
    #   to send it as an application/octet-stream attachment. The caller
    #   decides it from the whole file, never from a slice, and passes only
    #   what {UploadedFile.inline_safe?} accepts
    # @param filename [String] the display name; sanitized here
    # @param etag [String] an entity-tag of the bytes ({.strong_etag}); a
    #   weak one is allowed, but never satisfies an If-Range
    # @return [nil]
    def self.send_file_bytes(request, response, data, inline_type:, filename:, etag:)
      response.set_header("ETag", etag)
      return not_modified_file(response, etag) if HttpCache.validators_fresh?(request, response)

      lock_down(response)
      size = data.bytesize
      range = [WHOLE_FILE, WHOLE_FILE]
      range = requested_range(request.header("Range").to_s, size) if request.get? && range_current?(request, etag)
      first = range[0]
      return unsatisfiable_range(response, size) if first == UNSATISFIABLE

      response.content_type = inline_type.empty? ? "application/octet-stream" : inline_type
      response.set_header("Content-Disposition", file_disposition(inline_type, filename))
      if first == WHOLE_FILE
        response.status = 200
        response.body = data
        return nil
      end
      last = range[1]
      response.status = 206
      response.set_header("Content-Range", "bytes #{first}-#{last}/#{size}")
      response.body = data.byteslice(first, last - first + 1)
      nil
    end

    # Whether If-None-Match lists `etag`, for a caller that knows the tag
    # before it has read the file and can answer {.not_modified_file}
    # without reading it. `*` is not a listed tag: it matches any file
    # that exists, which only reading tells ({.send_file_bytes} answers it).
    # @param request [Request]
    # @param etag [String]
    # @return [Boolean]
    def self.etag_known?(request, etag)
      return false unless request.get? || request.head?

      HttpCache.etag_listed?(request.header("If-None-Match").to_s, etag)
    end

    # Answers 304, with the headers a cache updates its copy with.
    # @param response [Response]
    # @param etag [String]
    # @return [nil]
    def self.not_modified_file(response, etag)
      response.set_header("ETag", etag)
      lock_down(response)
      response.status = 304
      response.body = ""
      nil
    end

    # The Content-Disposition of a file: inline when it has a type to be
    # shown with, else an attachment.
    # @param inline_type [String]
    # @param filename [String]
    # @return [String]
    def self.file_disposition(inline_type, filename)
      UploadedFile.content_disposition(inline_type.empty? ? "attachment" : "inline",
                                       UploadedFile.sanitize_filename(filename))
    end

    # The byte range a Range header asks of a file of `size` bytes, as
    # [first, last], both within the file; [WHOLE_FILE, ...] for a header to
    # ignore (none, not `bytes`, malformed, more than one range) and
    # [UNSATISFIABLE, ...] for a range that holds none of the file's bytes.
    # @param header [String]
    # @param size [Integer]
    # @return [Array<Integer>]
    def self.requested_range(header, size)
      text = header.to_s # NOTES rule 62
      whole = [WHOLE_FILE, WHOLE_FILE]
      return whole unless text.bytesize > 6 && text.byteslice(0, 6).to_s.downcase == "bytes="

      spec = text.byteslice(6, text.bytesize - 6).to_s
      dash = spec.index("-")
      return whole if dash.nil?

      from = spec.byteslice(0, dash).to_s
      to = spec.byteslice(dash + 1, spec.bytesize - dash - 1).to_s
      last = to.empty? ? PAST_ANY_FILE : range_position(to)
      return whole if last < 0

      if from.empty? # the last n bytes
        return whole if to.empty?
        return [UNSATISFIABLE, UNSATISFIABLE] if last == 0 || size == 0

        return [last >= size ? 0 : size - last, size - 1]
      end
      first = range_position(from)
      return whole if first < 0 || last < first
      return [UNSATISFIABLE, UNSATISFIABLE] if first >= size

      [first, last >= size ? size - 1 : last]
    end

    # The number a range's digits write, -1 when they are not all digits (a
    # second dash or a comma among them: more than one range). More than 18
    # digits are {PAST_ANY_FILE}.
    # @param digits [String] not empty
    # @return [Integer]
    def self.range_position(digits)
      n = digits.bytesize
      zeros = 0
      i = 0
      while i < n
        b = digits.getbyte(i).to_i
        return -1 unless b >= 48 && b <= 57

        zeros += 1 if b == 48 && zeros == i
        i += 1
      end
      return PAST_ANY_FILE if n - zeros > 18

      digits.byteslice(zeros, n - zeros).to_s.to_i
    end

    # Whether the request's Range may be honoured: it has no If-Range, or
    # one that names this very file. The comparison is strong (RFC 9110
    # 13.1.5), so a weak tag on either side never matches, nor does a date:
    # no Last-Modified is sent for a file.
    def self.range_current?(request, etag)
      condition = request.header("If-Range").to_s.strip
      condition.empty? || (condition.start_with?("\"") && condition == etag)
    end

    # The headers every answer about a file carries, 304 and 416 included.
    def self.lock_down(response)
      response.set_header("X-Content-Type-Options", "nosniff")
      response.set_header("Content-Security-Policy", "default-src 'none'; sandbox")
      response.set_header("Cache-Control", "private, max-age=3600")
      response.set_header("Accept-Ranges", "bytes")
      nil
    end

    # 416, with the file's size and none of its bytes. Not to be stored: a
    # cache keys on the URL and not on Range, so with the file's max-age it
    # could answer a request for the whole file with this.
    def self.unsatisfiable_range(response, size)
      response.drop_header("ETag")
      response.drop_header("Content-Disposition")
      response.set_header("Cache-Control", "private, no-store")
      response.set_header("Content-Range", "bytes */#{size}")
      response.status = 416
      response.content_type = "text/plain; charset=utf-8"
      response.body = ""
      nil
    end
  end
end
