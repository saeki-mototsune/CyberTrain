# Cybertrain::Storage::Variant -- a resized (or re-encoded) image made from
# an attached image, as Rails' `user.avatar.variant(resize_to_limit: [100,
# 100])` makes one (docs/design.md D177).
#
# A variant is described by a Variation: one resize (resize_to_limit,
# resize_to_fit or resize_to_fill, Rails' image_processing names) and an
# optional format. Its URL is Rails' representation path,
# `/rails/active_storage/representations/redirect/<signed blob id>/<variation
# key>/<filename>` (and `/proxy/`); the variation key carries the
# variation in the clear with an HMAC of it, so a client cannot ask the
# application to make sizes no page asked for. The first request (or
# `variant.processed`) makes the image with libvips (storage/vips.rb),
# stores it as a blob, and records it as Rails does: a row of
# active_storage_variant_records (blob_id, variation_digest) whose
# attachment `image` is the variant's blob. Later requests serve that
# blob. Purging the original purges its variants.
#
# Only an image whose bytes are PNG, JPEG, GIF or WebP is variable: libvips
# reads many more formats (SVG, PDF, TIFF ...), and those stay out of its
# reach. The variant keeps the original's format unless `format:` says
# otherwise.
require "cybertrain/storage/vips"

module Cybertrain
  module Storage
    REPRESENTATION_REDIRECT_PREFIX = "/rails/active_storage/representations/redirect/"
    REPRESENTATION_PROXY_PREFIX = "/rails/active_storage/representations/proxy/"
    # What a variation key is signed under (Crypto.derive_key's label).
    VARIATION_SIGN_LABEL = "cybertrain variation key"
    # The record_type of a variant's `image` attachment, Rails' own.
    VARIANT_RECORD_TYPE = "ActiveStorage::VariantRecord"
    # The largest width or height a variation may ask for.
    VARIANT_MAX_SIDE = 10_000
    # The formats a variant may be written in (`format: "jpeg"` is "jpg").
    VARIANT_FORMATS = ["png", "jpg", "webp", "gif"]
    # A resize option that is not given.
    NO_SIZE = Array.new(0) { 0 }

    @libvips = ""
    @variant_max_pixels = 40_000_000

    # The libvips the variants open: "" (the default) tries libvips.so.42
    # and libvips.42.dylib; a path opens that file only. Read when the
    # first variant is processed.
    # @return [String]
    # @api public
    def self.libvips
      @libvips
    end

    # @param path [String]
    # @return [String]
    # @api public
    def self.libvips=(path)
      @libvips = path
    end

    # The most pixels (width x height) an original may have for a variant
    # to be made from it: 40 million unless set. A larger one raises
    # before it is decoded.
    # @return [Integer]
    # @api public
    def self.variant_max_pixels
      @variant_max_pixels
    end

    # @param pixels [Integer]
    # @return [Integer]
    # @api public
    def self.variant_max_pixels=(pixels)
      @variant_max_pixels = pixels
    end

    # Whether a type is one a variant is made from (and written as).
    # @param type [String]
    # @return [Boolean]
    # @api private
    def self.variable_type?(type)
      UploadedFile.inline_safe?(type)
    end

    # The format a variant of a `type` original is written in.
    # @api private
    def self.format_of_type(type)
      case type
      when "image/jpeg" then "jpg"
      when "image/webp" then "webp"
      when "image/gif" then "gif"
      else "png"
      end
    end

    # The content type of a variant format.
    # @api private
    def self.type_of_format(format)
      case format
      when "jpg" then "image/jpeg"
      when "webp" then "image/webp"
      when "gif" then "image/gif"
      else "image/png"
      end
    end

    # The key variation keys are signed with.
    # @api private
    def self.variation_sign_key
      Crypto.derive_key(Cybertrain.config.secret_key_base, VARIATION_SIGN_LABEL)
    end

    # A size option's text ("100,100", "100,0") as [width, height], from a
    # template's `resize_to_limit: [100, 100]`.
    # @api private
    def self.size_from_text(name, text)
      list = Array.new(0) { 0 }
      return list if text.empty?

      text.split(",").each do |part|
        unless part.empty? || Cast.digits?(part)
          raise ArgumentError, "#{name} takes [width, height] in whole pixels, not #{text}"
        end

        list << (part.empty? ? 0 : part.to_i)
      end
      list
    end

    # One resize and a format: what a variant is.
    # @api public
    class Variation
      MODE_NAMES = ["none", "limit", "fit", "fill"]

      # @return [Integer] 0 none, 1 resize_to_limit, 2 resize_to_fit, 3 resize_to_fill
      attr_reader :mode
      # @return [Integer] 0 for no bound
      attr_reader :width
      # @return [Integer] 0 for no bound
      attr_reader :height
      # @return [String] "png", "jpg", "webp", "gif", or "" (the original's)
      attr_reader :image_format

      def initialize(mode, width, height, format)
        @mode = mode
        @width = width
        @height = height
        @image_format = format
      end

      # The placeholder of a variation that did not verify.
      # @api private
      def self.none = Variation.new(-1, 0, 0, "")

      # @return [Boolean] false for {.none}
      def valid? = @mode >= 0

      # The variation the options describe.
      # @param resize_to_limit [Array<Integer>] [w, h] or []
      # @param resize_to_fit [Array<Integer>]
      # @param resize_to_fill [Array<Integer>]
      # @param format [String]
      # @return [Variation]
      # @raise [ArgumentError] for two resizes, a size that is not [w, h]
      #   within 1..10000 (0 for no bound, not both), or another format
      def self.build(resize_to_limit, resize_to_fit, resize_to_fill, format)
        mode = 0
        size = NO_SIZE
        given = 0
        unless resize_to_limit.empty?
          mode = 1
          size = resize_to_limit
          given += 1
        end
        unless resize_to_fit.empty?
          mode = 2
          size = resize_to_fit
          given += 1
        end
        unless resize_to_fill.empty?
          mode = 3
          size = resize_to_fill
          given += 1
        end
        raise ArgumentError, "a variant takes one of resize_to_limit, resize_to_fit and resize_to_fill" if given > 1

        name = MODE_NAMES[mode]
        width = 0
        height = 0
        if mode > 0
          raise ArgumentError, "resize_to_#{name} takes [width, height]" unless size.size == 2

          width = size[0]
          height = size[1]
          out_of_range = width < 0 || height < 0 || width > VARIANT_MAX_SIDE || height > VARIANT_MAX_SIDE
          if out_of_range || (width == 0 && height == 0)
            raise ArgumentError, "resize_to_#{name} takes sizes from 1 to #{VARIANT_MAX_SIDE} (nil or 0 for no bound on one side)"
          end
          if mode == 3 && (width == 0 || height == 0)
            raise ArgumentError, "resize_to_fill takes both a width and a height"
          end
        end
        fmt = format.downcase
        fmt = "jpg" if fmt == "jpeg"
        unless fmt.empty? || VARIANT_FORMATS.include?(fmt)
          raise ArgumentError, "a variant's format is one of png, jpg, webp and gif, not #{format}"
        end
        raise ArgumentError, "a variant needs a resize or a format" if mode == 0 && fmt.empty?

        Variation.new(mode, width, height, fmt)
      end

      # The variation in words: "limit-100x100", "fill-64x64.webp". What
      # variation_digest holds.
      # @return [String]
      def spec
        base = "#{MODE_NAMES[@mode]}-#{@width}x#{@height}"
        @image_format.empty? ? base : "#{base}.#{@image_format}"
      end

      # The URL segment: the spec and its HMAC.
      # @return [String]
      def key
        s = spec
        "#{s}--#{Crypto.hmac_hex(Storage.variation_sign_key, "variation:#{s}")}"
      end

      # The variation a key carries, or {.none} when it does not verify.
      # @param key [String]
      # @return [Variation]
      def self.from_key(key)
        cut = key.index("--")
        return Variation.none if cut.nil? || cut == 0 || cut > 40

        s = key[0, cut]
        mac = key[cut + 2, key.length - cut - 2]
        return Variation.none unless mac.bytesize == SIGN_HEX
        expected = Crypto.hmac_hex(Storage.variation_sign_key, "variation:#{s}")
        return Variation.none unless Crypto.secure_compare(expected, mac)

        Variation.parse(s)
      end

      # The variation a spec names ({.none} for one that is not a spec).
      # @api private
      def self.parse(s)
        dash = s.index("-")
        return Variation.none if dash.nil?

        mode = MODE_NAMES.index(s[0, dash])
        return Variation.none if mode.nil?

        rest = s[dash + 1, s.length - dash - 1]
        format = ""
        dot = rest.index(".")
        unless dot.nil?
          format = rest[dot + 1, rest.length - dot - 1]
          rest = rest[0, dot]
        end
        x = rest.index("x")
        return Variation.none if x.nil?

        w = rest[0, x]
        h = rest[x + 1, rest.length - x - 1]
        return Variation.none unless Cast.digits?(w) && Cast.digits?(h) && w.bytesize < 6 && h.bytesize < 6
        return Variation.none unless format.empty? || VARIANT_FORMATS.include?(format)

        Variation.new(mode, w.to_i, h.to_i, format)
      end
    end

    # A variant of an attached image. A hand-written Cybertrain::Model, as
    # Attachment is, so that a template reads it (`variant.url`) and
    # `image_tag` / `url_for` take it.
    # @api public
    class Variant < Cybertrain::Model
      def self.table_name = "active_storage_variant_records"
      def self.column_names = ["id", "blob_id", "variation_digest"]
      def model_name = "VariantRecord"

      # @return [Storage::Blob] the original
      attr_reader :blob
      # @return [Storage::Variation]
      attr_reader :variation

      def initialize(attrs = {})
        super()
        @blob = Blob.none
        @variation = Variation.none
        @image = Blob.none
      end

      # The variant of `blob` that `variation` describes.
      # @raise [Storage::Error] when the blob is not a PNG, JPEG, GIF or WebP
      # @api private
      def self.of(blob, variation)
        raise Error, "no file is attached, so there is nothing to make a variant of" if blob.id == 0
        unless blob.variable?
          raise Error, "#{blob.filename} (#{blob.content_type}) is not an image a variant is made from"
        end

        v = Variant.new(Cybertrain::Model::NO_ATTRIBUTES)
        v.place__storage(blob, variation)
        v
      end

      # @api private
      def place__storage(blob, variation)
        @blob = blob
        @variation = variation
        nil
      end

      # @return [String] the variation key of the URL
      def key = @variation.key

      # The variant's file name: the original's, with the format's
      # extension when it has another format.
      # @return [String]
      def filename
        name = @blob.filename
        return name if @variation.image_format.empty?

        dot = name.rindex(".")
        base = dot.nil? || dot == 0 ? name : name[0, dot]
        "#{base}.#{@variation.image_format}"
      end

      # Rails' representation path (what url_for and image_tag answer).
      # @param disposition [String] "" or "attachment"
      # @return [String]
      def url(disposition = "")
        path = "#{REPRESENTATION_REDIRECT_PREFIX}#{@blob.signed_id}/#{key}/#{Storage.escape_segment(filename)}"
        disposition.empty? ? path : "#{path}?disposition=#{disposition}"
      end

      # Makes the image now unless it was made before.
      # @return [Storage::Variant] self
      # @raise [Storage::Error] libvips is missing or refused the image
      def processed
        @image = Storage.variant_image(@blob, @variation) if @image.id == 0
        set_id(Storage.variant_record_id(@blob.id, @variation.spec)) if @id == 0
        self
      end

      # Whether the image was made (by this process or any before it).
      # @return [Boolean]
      def processed?
        Storage.variant_record_id(@blob.id, @variation.spec) > 0
      end

      # The variant's blob (made first when it was not).
      # @return [Storage::Blob]
      def image
        processed
        @image
      end

      # The variant's bytes.
      # @return [String]
      def download = image.download

      def call_view_method(name)
        case name
        when :url then url
        when :key then key
        when :filename then filename
        when :processed? then processed?
        else nil
        end
      end

      def attribute_or_method?(name)
        case name
        when :url, :key, :filename, :processed? then true
        else false
        end
      end

      # url_for(variant) and image_tag(variant) (Helpers#url_for).
      # @api private
      def blob_path__storage(disposition) = url(disposition)
    end

    # The id of the variant record for (blob_id, spec), 0 when none.
    # @api private
    def self.variant_record_id(blob_id, spec)
      rows = DB.with do |c|
        c.execute("SELECT id FROM active_storage_variant_records WHERE blob_id = ? AND variation_digest = ?",
                  Cast.binds(blob_id, spec))
      end
      rows.empty? ? 0 : Cast.int(rows[0]["id"])
    end

    # The stored image of a variant, Blob.none when there is none yet.
    # @api private
    def self.stored_variant(blob_id, spec)
      sql = "SELECT b.id, b.#{q("key")} AS blob_key, b.filename, b.content_type, b.byte_size, b.checksum, b.metadata " \
            "FROM active_storage_variant_records v " \
            "JOIN active_storage_attachments a ON a.record_type = ? AND a.record_id = v.id AND a.name = 'image' " \
            "JOIN active_storage_blobs b ON b.id = a.blob_id " \
            "WHERE v.blob_id = ? AND v.variation_digest = ?"
      rows = DB.with { |c| c.execute(sql, Cast.binds(VARIANT_RECORD_TYPE, blob_id, spec)) }
      return Blob.none if rows.empty?

      row = rows[0]
      Blob.new(Cast.int(row["id"]), Cast.str(row["blob_key"]), Cast.str(row["filename"]),
               Cast.str(row["content_type"]), Cast.int(row["byte_size"]), Cast.str(row["checksum"]),
               Cast.str(row["metadata"]))
    end

    # The variant's image: the stored one, else made now and stored (the
    # record and its attachment in one transaction; when another request
    # stored the same variant first, its image is used and this one's
    # purged).
    # @param blob [Storage::Blob] the original
    # @param variation [Storage::Variation]
    # @return [Storage::Blob]
    # @api private
    def self.variant_image(blob, variation)
      spec = variation.spec
      found = Storage.stored_variant(blob.id, spec)
      return found if found.id != 0

      data = blob.download
      type = UploadedFile.sniff(data)
      raise Error, "#{blob.filename} is not a PNG, JPEG, GIF or WebP image" unless Storage.variable_type?(type)

      format = variation.image_format.empty? ? Storage.format_of_type(type) : variation.image_format
      bytes = Vips.transform(data, variation.mode, variation.width, variation.height, ".#{format}",
                             Storage.variant_max_pixels)
      variant = Variant.of(blob, variation)
      image = Blob.create_and_upload!(UploadedFile.new(variant.filename, Storage.type_of_format(format), bytes))
      begin
        DB.transaction(immediate: true) do |c|
          c.execute("INSERT INTO active_storage_variant_records (blob_id, variation_digest) VALUES (?, ?)",
                    Cast.binds(blob.id, spec))
          record_id = c.last_insert_id
          c.execute("INSERT INTO active_storage_attachments (name, record_type, record_id, blob_id, created_at) " \
                    "VALUES (?, ?, ?, ?, ?)",
                    Cast.binds("image", VARIANT_RECORD_TYPE, record_id.to_s, image.id, Model.now_string))
          nil
        end
      rescue DB::UniqueViolation
        image.purge
        image = Storage.stored_variant(blob.id, spec)
        raise Error, "the variant #{spec} of blob #{blob.id} was stored without its image" if image.id == 0
      end
      image
    end

    # Purges every variant of the blob: records, attachments, blobs, files.
    # @param blob_id [Integer]
    # @return [nil]
    # @api private
    def self.purge_variants(blob_id)
      # A database Rails 5.2 or 6.0 made has no such table (Rails 6.1 added it).
      return nil unless DB.with { |c| DB::Dialect.table_exists?(c, "active_storage_variant_records") }

      sql = "SELECT v.id AS record_id, b.id, b.#{q("key")} AS blob_key FROM active_storage_variant_records v " \
            "LEFT JOIN active_storage_attachments a ON a.record_type = ? AND a.record_id = v.id AND a.name = 'image' " \
            "LEFT JOIN active_storage_blobs b ON b.id = a.blob_id WHERE v.blob_id = ?"
      rows = DB.with { |c| c.execute(sql, Cast.binds(VARIANT_RECORD_TYPE, blob_id)) }
      rows.each do |row|
        record_id = Cast.int(row["record_id"])
        image_id = row["id"].nil? ? 0 : Cast.int(row["id"])
        DB.with do |c|
          c.execute("DELETE FROM active_storage_attachments WHERE record_type = ? AND record_id = ?",
                    Cast.binds(VARIANT_RECORD_TYPE, record_id.to_s))
          c.execute("DELETE FROM active_storage_variant_records WHERE id = ?", Cast.binds(record_id))
          if image_id > 0
            c.execute("DELETE FROM active_storage_blobs WHERE id = ?", Cast.binds(image_id))
          end
        end
        KeysInTransaction.delete_when_done(Cast.str(row["blob_key"])) if image_id > 0
      end
      nil
    end
  end
end
