# Cybertrain::FileWriter -- a part of a file as the body of a streaming
# response (docs/design.md D271): read from the disk a piece at a time while
# it is sent, so that a large file does not go through the memory. A stream
# has no length (spinel-http sends it chunked); a file's is known, and a
# browser's progress bar and a player need it, so the two classes of
# spinel-http that write the head and the framing are told of it here.
require "cybertrain/http/body_writer"
require "cybertrain/http/response"

module Cybertrain
  class BodyWriter
    # How many bytes the writer sends, -1 when it does not know.
    # @api private
    def length__file = -1

    # All of them, for a test's client.
    # @api private
    def bytes__file = ""
  end

  class Sink
    # Sends what is written as it is: the head has a Content-Length.
    # @api private
    def unframed__file!
      @chunked = false
      nil
    end
  end

  # @api private
  class FileWriter < BodyWriter
    # Bytes read and sent at a time.
    PIECE = 65_536

    # @param path [String]
    # @param first [Integer] the first byte's position
    # @param length [Integer] how many bytes
    def initialize(path, first, length)
      @path = path
      @first = first
      @length = length
    end

    def length__file = @length

    def bytes__file = FileWriter.bytes_of__file(@path, @first, @length)

    # Sends the bytes until they end or the client goes away. A file that
    # has become shorter raises, which the Server logs; the connection (over
    # HTTP/2 the stream) ends early, so the client knows that the answer is
    # not whole.
    def write_body(sink)
      sink.unframed__file!
      file = File.open(@path, "rb")
      begin
        file.seek(@first)
        left = @length
        while left > 0 && !sink.closed?
          piece = file.read(left < PIECE ? left : PIECE)
          raise IOError, "send_file: #{@path} has become shorter while it was sent" if piece.nil?

          sink.write(piece)
          left -= piece.bytesize
        end
      ensure
        file.close
      end
      nil
    end

    # The bytes themselves, for a part small enough to hold.
    # @param path [String]
    # @return [String]
    def self.bytes_of__file(path, first, length)
      return +"" if length == 0

      file = File.open(path, "rb")
      begin
        file.seek(first)
        found = file.read(length)
        found.nil? ? +"" : found
      ensure
        file.close
      end
    end
  end

  class Response
    alias_method :to_http_head__stream, :to_http_head
    alias_method :h2_fields__stream, :h2_fields

    # The head of a streaming response, with the length of one that has it.
    # @api private
    def to_http_head(chunked)
      length = body_length__file
      return to_http_head__stream(chunked) if length < 0

      head = to_http_head__stream(false)
      # Before the blank line.
      "#{head.byteslice(0, head.bytesize - 2)}Content-Length: #{length}\r\n\r\n"
    end

    # The same over HTTP/2.
    # @api private
    def h2_fields(streaming)
      fields = h2_fields__stream(streaming)
      length = streaming ? body_length__file : -1
      if length >= 0
        fields << "content-length"
        fields << length.to_s
      end
      fields
    end

    # @api private
    def body_length__file
      writer = @body_writer
      writer.nil? ? -1 : writer.length__file
    end
  end
end
