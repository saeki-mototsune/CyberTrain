# Cybertrain::Storage.analyze -- the metadata a blob is stored with, as
# Rails' analyzers write it into active_storage_blobs.metadata (docs/design.md
# D183): `{"identified":true,"width":640,"height":480,"analyzed":true}` for a
# PNG, JPEG, GIF or WebP image, `{"identified":true,"analyzed":true}` for any
# other file.
#
# The width and height come from the image's header alone, read here in
# Ruby: no libvips (which only variants need) and no pixel is decoded. A
# JPEG whose EXIF orientation turns it a quarter (orientations 5 to 8) has
# its width and height swapped, as Rails' image analyzers report the image
# the way it is shown. A header that cannot be read leaves the size out,
# as Rails leaves it out for an image its analyzer cannot open.
module Cybertrain
  module Storage
    # The metadata JSON of an analyzed file holding `data`.
    # @param data [String] the bytes
    # @return [String]
    # @api private
    def self.analyze(data)
      size = Storage.image_size(data)
      return "{\"identified\":true,\"analyzed\":true}" if size.empty?

      "{\"identified\":true,\"width\":#{size[0]},\"height\":#{size[1]},\"analyzed\":true}"
    end

    # [width, height] read from a PNG, GIF, JPEG or WebP header, [] when the
    # bytes are none of them or the header is cut short. Bytes are compared
    # one by one (UploadedFile.bytes_at?): `==` on binary data is not
    # reliable under Spinel.
    # @param data [String]
    # @return [Array<Integer>]
    # @api private
    def self.image_size(data)
      none = Array.new(0) { 0 }
      n = data.bytesize
      type = UploadedFile.sniff(data)
      return Storage.positive_size(Storage.be32(data, 16), Storage.be32(data, 20)) if type == "image/png" && n >= 24
      return Storage.positive_size(Storage.le16(data, 6), Storage.le16(data, 8)) if type == "image/gif" && n >= 10
      return Storage.jpeg_size(data) if type == "image/jpeg"
      return Storage.webp_size(data) if type == "image/webp" && n >= 30

      none
    end

    # @api private
    def self.positive_size(width, height)
      size = Array.new(0) { 0 }
      return size if width <= 0 || height <= 0

      size << width
      size << height
      size
    end

    # A JPEG's size from its first start-of-frame marker, turned by its
    # EXIF orientation.
    # @api private
    def self.jpeg_size(data)
      n = data.bytesize
      i = 2
      quarter = false
      while i + 4 <= n
        return Array.new(0) { 0 } if data.getbyte(i) != 0xFF

        marker = data.getbyte(i + 1)
        if marker == 0xFF
          i += 1
          next
        end
        if marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)
          i += 2
          next
        end
        length = Storage.be16(data, i + 2)
        return Array.new(0) { 0 } if length < 2

        quarter = Storage.exif_quarter_turn?(data, i + 4, length - 2) if marker == 0xE1 && !quarter
        frame = marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC
        if frame
          return Array.new(0) { 0 } if i + 9 > n

          height = Storage.be16(data, i + 5)
          width = Storage.be16(data, i + 7)
          return quarter ? Storage.positive_size(height, width) : Storage.positive_size(width, height)
        end
        return Array.new(0) { 0 } if marker == 0xD9 || marker == 0xDA

        i += 2 + length
      end
      Array.new(0) { 0 }
    end

    # Whether an APP1 segment (`start`, `length` bytes) is EXIF whose IFD0
    # orientation (tag 0x0112) is 5, 6, 7 or 8: the image is shown turned
    # a quarter.
    # @api private
    def self.exif_quarter_turn?(data, start, length)
      return false if length < 14 || start + length > data.bytesize
      return false unless UploadedFile.bytes_at?(data, start, "Exif") && data.getbyte(start + 4) == 0 &&
                          data.getbyte(start + 5) == 0

      tiff = start + 6
      little = UploadedFile.bytes_at?(data, tiff, "II")
      return false unless little || UploadedFile.bytes_at?(data, tiff, "MM")

      stop = start + length
      ifd = tiff + Storage.tiff32(data, tiff + 4, little)
      return false if ifd + 2 > stop

      count = Storage.tiff16(data, ifd, little)
      entry = ifd + 2
      count.times do
        return false if entry + 12 > stop

        if Storage.tiff16(data, entry, little) == 0x0112
          orientation = Storage.tiff16(data, entry + 8, little)
          return orientation >= 5 && orientation <= 8
        end
        entry += 12
      end
      false
    end

    # A WebP's canvas size: lossy (VP8), lossless (VP8L) or extended (VP8X).
    # @api private
    def self.webp_size(data)
      if UploadedFile.bytes_at?(data, 12, "VP8 ")
        return Storage.positive_size(Storage.le16(data, 26) & 0x3FFF, Storage.le16(data, 28) & 0x3FFF)
      end
      if UploadedFile.bytes_at?(data, 12, "VP8L")
        return Array.new(0) { 0 } if data.getbyte(20) != 0x2F

        b1 = data.getbyte(22)
        b2 = data.getbyte(23)
        b3 = data.getbyte(24)
        width = 1 + (data.getbyte(21) | ((b1 & 0x3F) << 8))
        height = 1 + ((b1 >> 6) | (b2 << 2) | ((b3 & 0x0F) << 10))
        return Storage.positive_size(width, height)
      end
      if UploadedFile.bytes_at?(data, 12, "VP8X")
        width = 1 + (data.getbyte(24) | (data.getbyte(25) << 8) | (data.getbyte(26) << 16))
        height = 1 + (data.getbyte(27) | (data.getbyte(28) << 8) | (data.getbyte(29) << 16))
        return Storage.positive_size(width, height)
      end
      Array.new(0) { 0 }
    end

    # @api private
    def self.be16(data, i) = (data.getbyte(i) << 8) | data.getbyte(i + 1)

    # @api private
    def self.le16(data, i) = data.getbyte(i) | (data.getbyte(i + 1) << 8)

    # @api private
    def self.be32(data, i) = (Storage.be16(data, i) << 16) | Storage.be16(data, i + 2)

    # @api private
    def self.tiff16(data, i, little) = little ? Storage.le16(data, i) : Storage.be16(data, i)

    # @api private
    def self.tiff32(data, i, little)
      little ? Storage.le16(data, i) | (Storage.le16(data, i + 2) << 16) : Storage.be32(data, i)
    end

    # An Integer entry of a blob's metadata JSON ("width", "height"), 0
    # when it holds none.
    # @param metadata [String]
    # @param name [String]
    # @return [Integer]
    # @api private
    def self.metadata_int(metadata, name)
      at = metadata.index("\"#{name}\":")
      return 0 if at.nil?

      i = at + name.bytesize + 3
      value = 0
      while i < metadata.bytesize
        b = metadata.getbyte(i)
        break if b < 48 || b > 57

        value = value * 10 + (b - 48)
        i += 1
      end
      value
    end

    # Whether a blob's metadata JSON holds `"name":true`.
    # @api private
    def self.metadata_flag?(metadata, name) = metadata.include?("\"#{name}\":true")

    # Analyzes a blob stored without its metadata (a direct upload's, whose
    # bytes came after its row) and stores the result. Answers the
    # metadata, which is the blob's own when it is analyzed already.
    # @param blob [Storage::Blob]
    # @return [String]
    # @api private
    def self.analyze_blob(blob)
      return blob.metadata if blob.analyzed? || blob.id == 0

      data = blob.download
      metadata = Storage.analyze(data)
      DB.with do |c|
        c.execute("UPDATE active_storage_blobs SET metadata = ? WHERE id = ?", Cast.binds(metadata, blob.id))
      end
      metadata
    end
  end
end
