# Cybertrain::Storage::Attachment -- one row of active_storage_attachments
# with its blob, or the empty slot of a has_one_attached (docs/design.md
# D166). A hand-written Cybertrain::Model, as Rails' ActiveStorage::Attachment
# is a record, so that a template reads it through the model path of the
# interpreter (call_view_method): `user.avatar.attached?`,
# `photo.filename`, `url_for(user.avatar)`. Its rows are written by
# Storage's own SQL, never by Model#save.
require "cybertrain/model"

module Cybertrain
  module Storage
    # See the file comment.
    # @api public
    class Attachment < Cybertrain::Model
      def self.table_name = "active_storage_attachments"
      def self.column_names = ["id", "name", "record_type", "record_id", "blob_id", "created_at"]
      def model_name = "Attachment"

      # @return [String] the attachment's name ("avatar")
      attr_reader :name
      # @return [String] the record's base model name
      attr_reader :record_type
      # @return [Integer, String]
      attr_reader :record_id

      def initialize(attrs = {})
        super()
        @name = ""
        @record_type = ""
        @record_id = 0
        @blob = Blob.none
      end

      # The placeholder of a typed empty Array.
      # @return [Storage::Attachment]
      # @api private
      def self.none
        Attachment.new(Cybertrain::Model::NO_ATTRIBUTES)
      end

      # A has_one_attached slot with nothing attached.
      # @api private
      def self.slot(record_type, record_id, name)
        a = Attachment.new(Cybertrain::Model::NO_ATTRIBUTES)
        a.place__storage(record_type, record_id, name, 0, Blob.none)
        a
      end

      # An attachment read from its row.
      # @api private
      def self.loaded(record_type, record_id, name, id, blob)
        a = Attachment.new(Cybertrain::Model::NO_ATTRIBUTES)
        a.place__storage(record_type, record_id, name, id, blob)
        a
      end

      # @api private
      def place__storage(record_type, record_id, name, id, blob)
        @record_type = record_type
        @record_id = record_id
        @name = name
        @blob = blob
        if id > 0
          set_id(id)
          mark_persisted!
        end
        nil
      end

      # Whether a file is attached.
      # @return [Boolean]
      def attached? = @id > 0

      # The attached blob ({Blob.none} when nothing is attached).
      # @return [Storage::Blob]
      def blob = @blob

      # @return [String]
      def filename = @blob.filename
      # @return [String]
      def content_type = @blob.content_type
      # @return [Integer]
      def byte_size = @blob.byte_size
      # @return [String]
      def checksum = @blob.checksum
      # @return [String]
      def key = @blob.key
      # @return [String] the stored bytes
      def download = @blob.download
      # @return [Boolean] whether the stored type is an image shown inline
      def image? = @blob.image?
      # @return [String] the blob's metadata JSON ({Blob#metadata})
      def metadata = @blob.metadata
      # @return [Integer] the image's width, 0 when it is not an image ({Blob#width})
      def width = @blob.width
      # @return [Integer] the image's height ({Blob#height})
      def height = @blob.height
      # @return [Boolean] {Blob#analyzed?}
      def analyzed? = @blob.analyzed?

      # Whether a variant can be made of the file (a PNG, JPEG, GIF or WebP).
      # @return [Boolean]
      def variable? = @blob.variable?

      # A resized (or re-encoded) image of the file, made when first asked
      # for (docs/design.md D177): `user.avatar.variant(resize_to_limit:
      # [100, 100])`, `variant(resize_to_fill: [64, 64], format: "webp")`.
      # A size of 0 leaves that side unbounded (Rails' nil).
      # @param resize_to_limit [Array<Integer>] shrink to fit inside, never enlarge
      # @param resize_to_fit [Array<Integer>] fit inside, enlarging if smaller
      # @param resize_to_fill [Array<Integer>] cover, then crop at the centre
      # @param format [String] "png", "jpg", "webp" or "gif"; "" keeps the original's
      # @return [Storage::Variant]
      # @raise [ArgumentError] for options a variant does not take
      # @raise [Storage::Error] when nothing is attached or the file is not
      #   a PNG, JPEG, GIF or WebP
      def variant(resize_to_limit: NO_SIZE, resize_to_fit: NO_SIZE, resize_to_fill: NO_SIZE, format: "")
        Variant.of(@blob, Variation.build(resize_to_limit, resize_to_fit, resize_to_fill, format.to_s))
      end

      # A template's `attachment.variant(...)`: the options as text
      # (Helpers#model_variant), "100,100" for [100, 100].
      # @api private
      def variant__storage(options)
        limit = NO_SIZE
        fit = NO_SIZE
        fill = NO_SIZE
        format = ""
        options.each do |name, text|
          case name
          when "resize_to_limit" then limit = Storage.size_from_text(name, text)
          when "resize_to_fit" then fit = Storage.size_from_text(name, text)
          when "resize_to_fill" then fill = Storage.size_from_text(name, text)
          when "format" then format = text
          else raise ArgumentError, "variant does not take #{name}: (it takes resize_to_limit, resize_to_fit, resize_to_fill and format)"
          end
        end
        Variant.of(@blob, Variation.build(limit, fit, fill, format))
      end
      # @return [String] "" when nothing is attached
      def signed_id = attached? ? @blob.signed_id : ""

      # The path the file is served at ("" when nothing is attached):
      # what url_for(attachment) answers.
      # @param disposition [String] "" or "attachment"
      # @return [String]
      def url(disposition = "") = Storage.blob_path(@blob, disposition)

      # Attaches a file: an UploadedFile (`params.upload(:avatar)`, or
      # `params.attachable(:avatar)`, which may name a direct upload's blob
      # by its signed id), or the
      # bytes, name and type (`attach(io: File.binread(path), filename:
      # "a.png", content_type: "image/png")`). On a has_one slot the
      # file attached before is purged; the record must be saved.
      # @param file [UploadedFile, nil]
      # @param io [String] the bytes, when no file is given
      # @param filename [String]
      # @param content_type [String]
      # @return [Storage::Attachment] the attachment made
      # @raise [Storage::Error] on a record that is not saved
      def attach(file = nil, io: "", filename: "", content_type: "")
        upload = file.nil? ? UploadedFile.new(UploadedFile.sanitize_filename(filename), content_type, io.b) : file
        # The blob already attached here, named again by its signed id (a
        # direct upload's): nothing to do.
        return self if attached? && Storage.blob_reference?(upload) &&
                       Storage.verified_id(upload.original_filename) == @blob.id

        purge if attached?
        made = Storage.attach_file(@record_type, @record_id, @name, upload)
        set_id(made.id)
        mark_persisted!
        @blob = made.blob
        made
      end

      # Removes the attachment row, keeping the blob (Rails' detach).
      # @return [nil]
      def detach
        return nil unless attached?

        DB.with { |c| c.execute("DELETE FROM active_storage_attachments WHERE id = ?", Cast.binds(@id)) }
        set_id(0)
        @blob = Blob.none
        nil
      end

      # Removes the attachment row, the blob row and the file.
      # @return [nil]
      def purge
        return nil unless attached?

        blob = @blob
        detach
        blob.purge
        nil
      end

      # What a template reads (Interpreter#model_method).
      def call_view_method(name)
        case name
        when :attached? then attached?
        when :filename then filename
        when :content_type then content_type
        when :byte_size then byte_size
        when :checksum then checksum
        when :key then key
        when :signed_id then signed_id
        when :url then url
        when :image? then image?
        when :variable? then variable?
        when :width then width
        when :height then height
        when :analyzed? then analyzed?
        when :name then @name
        else nil
        end
      end

      def attribute_or_method?(name)
        case name
        when :attached?, :filename, :content_type, :byte_size, :checksum, :key, :signed_id, :url, :image?,
             :variable?, :width, :height, :analyzed?, :name then true
        else false
        end
      end

      # url_for(attachment) and image_tag(attachment) (Helpers#url_for).
      # @api private
      def blob_path__storage(disposition) = url(disposition)
    end

    # What `user.photos` answers: the attachments of a has_many_attached.
    # @api public
    class Attachments
      def initialize(record_type, record_id, name)
        @record_type = record_type
        @record_id = record_id
        @name = name
        @list = Array.new(0) { Attachment.none }
        @loaded = false
      end

      # The attachments of a record whose list was preloaded
      # (`with_attached_photos`, D184): read from `list`, which `attach`
      # and `purge` keep current.
      # @api private
      def self.preloaded(record_type, record_id, name, list)
        a = Attachments.new(record_type, record_id, name)
        a.use_list__storage(list)
        a
      end

      # @api private
      def use_list__storage(list)
        @list = list
        @loaded = true
        nil
      end

      # @return [Array<Storage::Attachment>] oldest first
      def to_a
        return Storage.attachments_of(@record_type, @record_id, @name) unless @loaded

        copy = Array.new(0) { Attachment.none }
        @list.each { |a| copy << a }
        copy
      end

      # @return [Array<Storage::Blob>]
      def blobs = to_a.map { |a| a.blob }

      # Yields each attachment.
      def each(&block)
        to_a.each { |a| block.call(a) }
        nil
      end

      # @return [Integer]
      def count = to_a.size
      # @return [Boolean]
      def attached? = !to_a.empty?
      # @return [Boolean]
      def empty? = to_a.empty?

      # Adds a file, keeping the ones attached (Rails' attach on a
      # has_many_attached). The arguments are Attachment#attach's.
      # @return [Storage::Attachment]
      def attach(file = nil, io: "", filename: "", content_type: "")
        slot = Attachment.slot(@record_type, @record_id, @name)
        made = slot.attach(file, io: io, filename: filename, content_type: content_type)
        @list << made if @loaded
        made
      end

      # Purges every attachment.
      # @return [nil]
      def purge
        to_a.each { |a| a.purge }
        @list.clear
        nil
      end
    end
  end
end
