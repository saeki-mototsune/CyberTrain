# Cybertrain::Params -- typed, nested request parameters, with the
# Rails-flavoured strong parameters (#require, #permit, #expect) on top.
#
# The structure (four typed Hashes: scalars, lists, nested Params, uploaded
# files; the readers; what Query and Multipart fill) is the HTTP layer's,
# spinel-http's SpinelHttp::Params (cybertrain/http/params.rb aliases it
# as Cybertrain::Params). This file reopens the class to add the
# strong parameters, ParameterMissing, #page_number for a parameter other
# than `page`, and #filtered_inspect, the formatter
# that redacts the values ParameterFilter names; the layer's #inspect does
# not redact.
# ParameterMissing is registered here with ClientError.extra_faults, so the
# HTTP layer answers it with 400 in any program that can raise it. Through
# cybertrain/http/extra_faults.rb, which loads nothing else: Config-only
# programs (the db CLI, the mailer, the scheduler) load this file, and
# loading Query beside Config there miscompiles ENV reads
# (docs/spinel-feedback.md AS), so this file must not load client_error.rb.
require "cybertrain/http/params"
require "cybertrain/http/parameter_filter"
require "cybertrain/http/extra_faults"

module Cybertrain
  # The declared content type of the file Params#attachable makes for a
  # signed blob id: Storage reads such a file as a reference to the blob,
  # not as bytes (docs/design.md D176). A module constant: one in the
  # reopened Params class is not found under Spinel.
  SIGNED_BLOB_ID_TYPE = "application/x-cybertrain-signed-blob-id"

  # The request parameters, {Controller#params} in an action and `params`
  # in a template. They come from the query string, a urlencoded form body
  # and the route's segments (`:id`, `:article_id`), later sources winning.
  # A `multipart/form-data` body fills them too: its text fields as Strings
  # and its files as {UploadedFile}s ({#upload}). An `application/json`
  # body fills them as well ({JsonBody}): its strings, numbers and booleans
  # as Strings, its objects as nested Params, its arrays of scalars as lists.
  #
  # Values are Strings (never Integers or booleans) or uploaded files.
  # Rails-style keys nest: `article[title]=Hi` is
  # `params.require(:article)[:title]`, and `tags[]=a&tags[]=b` is
  # `params.list(:tags)`. A key is one kind at a time, a String, a list, a
  # nested Params or an uploaded file; the last one sent wins.
  #
  # Malformed input (a bad `%` escape, invalid UTF-8, more than 32 levels of
  # nesting or 4096 pairs) is answered with 400 before the action runs.
  # @example Strong parameters, as the scaffold writes them
  #   def article_params
  #     params.require(:article).permit(:title, :body)
  #   end
  # @api public
  class Params
    # Raised by {Params#require} and {Params#expect}. Unless a
    # `rescue_from` handles it, the request is answered with 400 and the
    # message as plain text.
    # @api public
    class ParameterMissing < StandardError
      # @return [String] the key that is missing
      # @api public
      attr_reader :param

      # @api private
      def initialize(message, param = "")
        @param = param
        super(message)
      end
    end

    # The file a form sent under `key` for an attachment: the uploaded file,
    # or, from a direct upload (`f.file_field :avatar, direct_upload: true`,
    # where the browser sends the file to storage itself and the form only
    # the blob's signed id), a file that names that blob. nil when neither
    # came. `user.avatar = params.nested(:user).attachable(:avatar)` attaches
    # either at the save. A signed id is checked when it is attached
    # (Storage::Error for one that does not verify).
    # @param key [String, Symbol]
    # @return [UploadedFile, nil]
    # @api public
    def attachable(key)
      file = upload(key)
      return file unless file.nil?

      value = self[key]
      return nil if value.nil? || value.empty?

      UploadedFile.new(value, Cybertrain::SIGNED_BLOB_ID_TYPE, "".b)
    end

    # The files a `multiple: true` file field sent under `key` for a
    # has_many_attached, in the order sent: the uploaded files
    # (`photos[]`, {#uploads}), or, from a direct upload, one file naming
    # each blob whose signed id the form sent instead. `[]` when none came;
    # the empty value of the field's hidden input is skipped.
    # `user.photos = params.nested(:user).attachables(:photos)` replaces the
    # attached files at the save, as Rails' assignment does (an empty list
    # detaches them all).
    # @param key [String, Symbol]
    # @return [Array<UploadedFile>]
    # @api public
    def attachables(key)
      files = uploads(key)
      return files unless files.empty?

      refs = Array.new(0) { UploadedFile.blank }
      list(key).each { |id| refs << UploadedFile.new(id, Cybertrain::SIGNED_BLOB_ID_TYPE, "".b) unless id.empty? }
      refs
    end

    # The 1-based page number from `?page=N`, or from the parameter `name`,
    # for a paginated query: 1 when it is absent or not a number, else
    # clamped to `1..Params.max_page`. Another name is for a page where
    # `page` means something else, or that holds two paginated lists; the
    # `paginate` helper's `param:` writes the same one.
    # @example
    #   @page = @articles.page(params.page_number, per: 20)
    #   @comments_page = @comments.page(params.page_number(:comments_page), per: 20)
    # @param name [String, Symbol] a top-level parameter; a nested name
    #   (`list[page]`) is not looked up and gives 1
    # @return [Integer]
    # @api public
    def page_number(name = "page")
      # Replaces the HTTP layer's method, which reads `page` only.
      Params.clamp_int(@values[Key.string_of(name)], 1, 1, Params.max_page)
    end

    # The nested parameters under `key` (`article[...]`), which must be
    # present and non-empty. Only nested keys qualify: `require(:id)`
    # raises even when `id` was sent, since it is a String.
    # @param key [String, Symbol]
    # @return [Params]
    # @raise [ParameterMissing] `"param is missing or the value is empty:
    #   article"` (a 400 unless rescued)
    # @api public
    def require(key)
      k = Key.string_of(key)
      child = @children[k]
      if child.nil? || child.empty?
        raise ParameterMissing.new("param is missing or the value is empty: #{k}", k)
      end
      child
    end

    # The listed keys, as a Hash ready for `Model.new` or {Model#update}.
    # A Symbol or String key permits a String value; `key: []` permits a
    # list of Strings (`key[]=a&key[]=b`); `key: [:a, b: []]` permits a
    # nested level by the same rules, as a nested Hash. A value of another
    # kind than the one permitted (a list sent where a String is permitted,
    # a String where a nested level is) is dropped, not coerced, and so are
    # unlisted keys. A listed key permits the file uploaded under it, and
    # `key: []` the files of a `multiple: true` field (D185), as Rails
    # permits an uploaded file: what a has_one_attached or
    # has_many_attached assigned through the attributes takes.
    #
    # A filter is a key or a Hash of key => Array: `permit(meta: :source)`
    # (the nested level's filters not in an Array) and an Array among the
    # filters (`permit([:title])`, `[[:title]]`, Rails 8's list of records)
    # are ArgumentErrors, a mistake in the code rather than in the request.
    # @example
    #   params.require(:article).permit(:title, :body)  # => {"title" => "Hi", "body" => "..."}
    #   params.require(:article).permit(:title, tags: [], meta: [:source])
    #   # => {"title" => "Hi", "tags" => ["a", "b"], "meta" => {"source" => "rss"}}
    # @param keys [Array<String, Symbol, Hash{Symbol => Array}>]
    # @return [Hash{String => Object}] values are Strings, Arrays of
    #   Strings, nested Hashes of the same, uploaded files or Arrays of them
    # @raise [ArgumentError] for a filter of another shape (see above)
    # @api public
    def permit(*keys)
      permitted_by(keys)
    end

    # Rails 8's strong parameters in one call: the nested level under the
    # spec's one key, permitted by the spec's filters as {#permit} does,
    # which must be present and permit something. A spec of a bare key
    # (`expect(:id)`) reads one String instead, and answers it as a
    # one-entry Hash (`{"id" => "3"}`); `expect(tags: [])` answers a
    # non-empty list the same way (`{"tags" => ["a"]}`).
    # @example
    #   def article_params
    #     params.expect(article: [:title, :body, tags: []])
    #   end
    # @param spec [Hash{Symbol => Array}, Symbol, String] one key
    # @return [Hash{String => Object}] as {#permit}'s
    # @raise [ParameterMissing] `"param is missing or the value is empty or
    #   invalid: article"` (a 400 unless rescued) when the key is absent,
    #   of the wrong kind (a String where a nested level is expected, a
    #   nested level where a list is), or permits nothing
    # @raise [ArgumentError] when spec is a Hash of more or fewer than one
    #   key, its value is not an Array (`expect(article: :title)`), or a
    #   filter has another shape than {#permit} takes: a mistake in the
    #   code, never answered as a 400
    # @api public
    def expect(spec)
      case spec
      when Hash
        names = spec.keys
        if names.length != 1
          msg = "expect takes a spec of one key, got #{names.length}"
          raise ArgumentError, msg
        end
        name = names[0]
        k = Key.string_of(name)
        filters = spec[name]
        case filters
        when Array
          if filters.empty?
            list = @lists[k]
            Params.expect_missing!(k) if list.nil? || list.empty?
            out = Params.permitted_hash
            out[k] = Params.copy_strings(list)
            return out
          end
          child = @children[k]
          Params.expect_missing!(k) if child.nil?
          permitted = child.permitted_by(filters)
          Params.expect_missing!(k) if permitted.empty?
          return permitted
        end
        Params.filter_not_array!("expect", k, filters.class.name.to_s)
        Params.permitted_hash
      else
        k = Key.string_of(spec)
        v = @values[k]
        Params.expect_missing!(k) if v.nil? || v.empty?
        out = Params.permitted_hash
        out[k] = v
        out
      end
    end

    # Raises the ArgumentError of a spec whose filters for key k are not an
    # Array (`expect(article: :title)`, `permit(meta: :source)`); kind is
    # the value's class name.
    def self.filter_not_array!(method, k, kind)
      msg = "#{method}'s filters for :#{k} must be an Array (#{k}: [:name] or #{k}: []), got #{kind}"
      raise ArgumentError, msg
    end

    # Raises the ArgumentError of an Array among a level's filters.
    def self.nested_array_filter!
      msg = "permit and expect take keys and key: [...] Hashes, not an Array among the filters ([[:title]] lists of records are not supported)"
      raise ArgumentError, msg
    end

    # Raises #expect's ParameterMissing for key k (the message built into a
    # local first, NOTES rule 58).
    def self.expect_missing!(k)
      msg = "param is missing or the value is empty or invalid: #{k}"
      raise ParameterMissing.new(msg, k.to_s)
    end

    # Whether this level is a form's list of records
    # (`post[comments_attributes][0][body]`): nested levels only, each
    # under an index, as Rails' fields_for_style? reads it.
    def fields_for_style?
      return false if @children.empty? || !@values.empty? || !@lists.empty?

      @children.each_key do |k|
        s = k.start_with?("-") ? k[1, k.size - 1].to_s : k
        return false if s.empty?

        s.each_byte { |b| return false if b < 48 || b > 57 }
      end
      true
    end

    # Each index's level permitted by the same filters, under its index:
    # `permit(comments_attributes: [:id, :body])` on
    # `{"0" => {...}, "1" => {...}}` (D151).
    def permitted_each(filters)
      out = Params.permitted_hash
      @children.each { |k, child| out[k] = child.permitted_by(filters) }
      out
    end

    # The value date_select / datetime_select / time_select send as
    # `k(1i)` (year) to `k(6i)` (second), put back together as the text a
    # date or datetime column casts: "2026-12-15", or "2026-12-15 10:30:00"
    # when an hour is sent. Rails does this when the model assigns the
    # parts; CyberTrain does it here (D150). nil when the year, month or
    # day is blank or not a number.
    def self.multiparameter(values, k)
      parts = Array.new(0) { 0 }
      i = 1
      while i <= 6
        text = values["#{k}(#{i}i)"]
        if text.nil? || text.empty?
          return nil if i <= 3

          parts << 0
        else
          return nil unless Params.digits?(text)

          parts << text.to_i
        end
        i += 1
      end
      date = "#{Params.padded(parts[0], 4)}-#{Params.padded(parts[1], 2)}-#{Params.padded(parts[2], 2)}"
      hour = values["#{k}(4i)"]
      return date if hour.nil? || hour.empty?

      "#{date} #{Params.padded(parts[3], 2)}:#{Params.padded(parts[4], 2)}:#{Params.padded(parts[5], 2)}"
    end

    # Whether text is one or more ASCII digits.
    def self.digits?(text)
      n = text.bytesize
      i = 0
      while i < n
        b = text.getbyte(i)
        return false if b < 48 || b > 57

        i += 1
      end
      n > 0
    end

    # n with leading zeros to `width` digits.
    def self.padded(n, width)
      t = n.to_s
      t = "0#{t}" while t.size < width
      t
    end

    # A fresh empty Hash typed String => any value, seeded with a value of
    # every scalar type (NOTES rules 9 and 46) so a String, an Array and a
    # nested Hash can all be stored in it. Cast.empty_hash's shape; Params
    # belongs to the HTTP layer and does not require Cast.
    def self.permitted_hash
      h = { "" => [nil, 0, 0.0, "", true][0] }
      h.delete("")
      h
    end

    # #inspect with the value of every key ParameterFilter.filter? names
    # (Config#filter_parameters) replaced by "[FILTERED]", whatever its
    # kind (a String, a list, a nested level or a file), and nested levels
    # filtered the same way: what Dev::ErrorPage shows. A distinctive name
    # (NOTES rule 10).
    def filtered_inspect
      parts = []
      @values.keys.each { |k| parts << "#{k.inspect}=>#{Params.filtered_or(k, @values[k].inspect)}" }
      @lists.keys.each { |k| parts << "#{k.inspect}=>#{Params.filtered_or(k, @lists[k].inspect)}" }
      @children.keys.each do |k|
        piece = ParameterFilter.filter?(k) ? ParameterFilter::FILTERED.inspect : @children[k].filtered_inspect
        parts << "#{k.inspect}=>#{piece}"
      end
      @uploads.keys.each { |k| parts << "#{k.inspect}=>#{Params.filtered_or(k, @uploads[k].inspect)}" }
      "{#{parts.join(", ")}}"
    end

    # `"[FILTERED]"` (inspected) when key is filtered, else text.
    def self.filtered_or(key, text)
      ParameterFilter.filter?(key) ? ParameterFilter::FILTERED.inspect : text
    end

    # A new Array holding a copy of each String of arr (Array#dup alone
    # shares the elements). A while loop, no block.
    def self.copy_strings(arr)
      copy = []
      i = 0
      while i < arr.length
        copy << arr[i].dup
        i += 1
      end
      copy
    end

    # A new Array holding the files of arr (a permitted `photos: []` list
    # of a `multiple: true` file field, D185).
    def self.copy_files(arr)
      copy = Array.new(0) { UploadedFile.blank }
      i = 0
      while i < arr.length
        copy << arr[i]
        i += 1
      end
      copy
    end

    protected

    # #permit's work, on the filters as one Array (Symbols, Strings and
    # Hashes of key => Array). Recurses into a nested level once per
    # nesting of the filters, which the application writes, so the depth is
    # the spec's, never the request's. While loops, no blocks, so the
    # mixed-type filters stay out of block parameters.
    def permitted_by(filters)
      out = Params.permitted_hash
      i = 0
      while i < filters.length
        f = filters[i]
        case f
        when Hash
          names = f.keys
          j = 0
          while j < names.length
            name = names[j]
            k = Key.string_of(name)
            inner = f[name]
            case inner
            when Array
              if inner.empty?
                list = @lists[k]
                files = @upload_lists[k]
                if !files.nil? && !files.empty?
                  out[k] = Params.copy_files(files)
                elsif !list.nil?
                  out[k] = Params.copy_strings(list)
                end
              else
                child = @children[k]
                unless child.nil?
                  out[k] = child.fields_for_style? ? child.permitted_each(inner) : child.permitted_by(inner)
                end
              end
            else
              Params.filter_not_array!("permit", k, inner.class.name.to_s)
            end
            j += 1
          end
        when Array
          Params.nested_array_filter!
        else
          k = Key.string_of(f)
          if @values.key?(k)
            out[k] = @values[k]
          elsif @uploads.key?(k)
            out[k] = @uploads[k]
          elsif @values.key?("#{k}(1i)")
            out[k] = Params.multiparameter(@values, k)
          end
        end
        i += 1
      end
      out
    end
  end

  # A missing required parameter is the client's fault (a 400), wherever
  # ClientError classifies it (Server's bare-app path, ErrorPages,
  # Dev::ErrorPage, Controller). See the header for why through
  # cybertrain/http/extra_faults.rb alone.
  # The name is what Class#name answers: Params is spinel-http's class
  # (Cybertrain::Params is an alias of SpinelHttp::Params), so its nested
  # ParameterMissing is SpinelHttp::Params::ParameterMissing.
  ClientError.extra_faults = ClientError.extra_faults + ["SpinelHttp::Params::ParameterMissing"]
end
