# Cybertrain::FileResponse -- a stored file as an HTTP response
# (docs/design.md D193): the headers that keep a browser from running an
# upload, the conditional request (If-None-Match: 304) and the byte range
# (Range and If-Range: 206 or 416, RFC 9110 sections 13 and 14).
# Controller#send_blob and Storage::Endpoint both answer through it.
#
# {.send_path} is Controller#send_file's: a file of the disk that the
# application chose (D270), with the same ranges and conditions, without the
# headers that distrust the bytes, and read while it is sent.
#
# Module functions over a Request and a Response, as HttpCache's, with
# names of this module's own (spikes/NOTES.md rules 10, 34, 41).
require "digest"
require "cybertrain/file_writer"
require "cybertrain/http_cache"
require "cybertrain/http/request"
require "cybertrain/http/response"
require "cybertrain/http/uploaded_file"
require "cybertrain/mime_type"
require "cybertrain/request_format"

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

    # Up to this many bytes are read at once and sent as any other body, on a
    # connection that stays open; more are read while they are sent, which
    # closes it (FileWriter).
    HELD_IN_MEMORY = 262_144

    # Answers with the file at `path`: 200, 206, 304 or 416 for a `status` of
    # 200, else the whole file under that status. The caller has checked
    # that it can be read ({.readable_file?}).
    # @param request [Request]
    # @param response [Response]
    # @param path [String]
    # @param type [String] the Content-Type
    # @param disposition [String] the Content-Disposition, "" for none
    # @param status [Integer]
    # @return [nil]
    def self.send_path(request, response, path, type, disposition, status)
      size = File.size(path)
      first = 0
      length = size
      response.status = status
      response.content_type = type
      response.set_header("Content-Disposition", disposition) unless disposition.empty?
      if status == 200
        time = File.mtime(path)
        etag = response.header("ETag").to_s
        if etag.empty?
          etag = strong_etag("#{path}\0#{size}\0#{time.to_i}.#{time.nsec}\0#{type}\0#{disposition}")
          response.set_header("ETag", etag)
        end
        response.set_header("Last-Modified", Request.http_date(time)) if response.header("Last-Modified").nil?
        response.cache_control.revalidate__cache(false)
        return path_not_modified(response) if HttpCache.validators_fresh?(request, response)

        response.set_header("Accept-Ranges", "bytes")
        if request.get? && range_current?(request, etag)
          range = requested_range(request.header("Range").to_s, size)
          if range[0] == UNSATISFIABLE
            response.drop_header("Last-Modified")
            return unsatisfiable_range(response, size)
          end
          if range[0] != WHOLE_FILE
            first = range[0]
            length = range[1] - first + 1
            response.status = 206
            response.set_header("Content-Range", "bytes #{first}-#{range[1]}/#{size}")
          end
        end
      end
      if length > HELD_IN_MEMORY
        response.body_writer = FileWriter.new(path, first, length)
      else
        response.body = FileWriter.bytes_of__file(path, first, length)
      end
      nil
    end

    def self.path_not_modified(response)
      response.drop_header("Content-Type")
      response.drop_header("Content-Disposition")
      response.status = 304
      response.body = ""
      nil
    end

    # The path as text.
    # @raise [ArgumentError] for what is none: a list or a level of the
    #   request's parameters, nil
    def self.path_text(path)
      case path
      when String then return "#{path}"
      when nil, Array, Hash, Params, Integer, Symbol
        raise ArgumentError, "send_file takes the path of a file, not #{path.class.name}"
      end
      return "#{path.to_path}" if path.respond_to?(:to_path)

      "#{path}"
    end

    # A path with a NUL is none: the system would read it up to there, while
    # the extension was taken from its end.
    def self.readable_file?(path)
      return false if path.empty? || path.include?("\0")

      File.file?(path) && File.readable?(path)
    end

    # The Content-Disposition of {Controller#send_file} and
    # {Controller#send_data}. `text` is `inline` (in any case) or anything
    # else for an attachment, with parameters of its own after a `;` if it
    # likes (`attachment; filename=report.csv`). One filename is sent: the one
    # the action gave, else the text's, else `name`.
    # @param text [String]
    # @param name [String] "" for none
    # @param named [Boolean] whether the action gave the name
    # @return [String] "" for a text that is empty
    # @raise [ArgumentError] for a control character in the parameters
    def self.disposition_of(text, name, named)
      return "" if text.empty?

      parts = disposition_parts(text)
      kind = parts[0].to_s.strip.downcase == "inline" ? "inline" : "attachment"
      kept = +""
      own_name = false
      i = 1
      while i < parts.size
        part = parts[i].to_s.strip
        i += 1
        next if part.empty?

        is_name = part.match?(/\Afilename\*?\s*=/i)
        next if is_name && named

        own_name = true if is_name
        kept << "; "
        kept << part
      end
      return "#{kind}#{kept}" if own_name

      # content_disposition_utf8 starts with the kind.
      whole = UploadedFile.content_disposition_utf8(kind, name)
      "#{kind}#{kept}#{whole.byteslice(kind.bytesize, whole.bytesize)}"
    end

    # The text at its semicolons, but for those between quotes.
    def self.disposition_parts(text)
      parts = Array.new(0) { "" }
      n = text.bytesize
      quoted = false
      from = 0
      i = 0
      while i < n
        b = text.getbyte(i).to_i
        if !parts.empty? && (b < 32 || b == 127)
          raise ArgumentError, "disposition: must not contain a control character"
        end

        if b == 92 && quoted # a backslash: the next one is text
          i += 1
        elsif b == 34 # "
          quoted = !quoted
        elsif b == 59 && !quoted # ;
          parts << text.byteslice(from, i - from).to_s
          from = i + 1
        end
        i += 1
      end
      raise ArgumentError, "disposition: has a quote that is not closed" if quoted

      parts << text.byteslice(from, n - from).to_s
      parts
    end

    # Extensions of a format beside those of a URL, as Rails registers them.
    EXTENSIONS = {
      "htm" => "text/html", "xhtml" => "text/html", "txt" => "text/plain", "jpg" => "image/jpeg",
      "jpe" => "image/jpeg", "pjpeg" => "image/jpeg", "tif" => "image/tiff", "mpg" => "video/mpeg",
      "mpe" => "video/mpeg", "yml" => "application/x-yaml", "gz" => "application/gzip"
    }.freeze
    DOWNLOAD = "application/octet-stream"

    # The Content-Type of a file's name, application/octet-stream when the
    # extension says none.
    # @param name [String]
    # @param inline [Boolean] whether a browser is to show it: then a type it
    #   would run or read as a page is not taken from a name, which a client
    #   may have chosen
    # @return [String]
    def self.type_of_name(name, inline)
      extension = File.extname(name).delete_prefix(".").downcase
      return DOWNLOAD if extension.empty?

      type = EXTENSIONS[extension].to_s
      type = MimeType.string_of(Request.format_for_extension(extension)) if type.empty?
      return DOWNLOAD if type.empty? || (inline && !shown_safely?(type))

      "#{type}"
    end

    # Whether a browser shows the type without running anything in it.
    def self.shown_safely?(type)
      return false if type == "image/svg+xml"
      return true if type.start_with?("image/") || type.start_with?("audio/") || type.start_with?("video/")

      type == "application/pdf" || type == "text/plain" || type == "text/csv" || type == "application/json"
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
