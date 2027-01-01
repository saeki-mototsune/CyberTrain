# Cybertrain::Params -- typed, nested request parameters, read as Rails
# reads them (`params[:user][:name]`, #fetch, #dig, #slice, #merge), with the
# strong parameters (#require, #permit, #expect) on top.
#
# The structure (four typed Hashes: scalars, lists, nested Params, uploaded
# files; the readers; what Query and Multipart fill) is the HTTP layer's,
# spinel-http's SpinelHttp::Params (cybertrain/http/params.rb aliases it
# as Cybertrain::Params). This file reopens the class to add the
# strong parameters, ParameterMissing, #page_number for a parameter other
# than `page`, #filtered_inspect, the formatter
# that redacts the values ParameterFilter names (#inspect does not), and
# Rails' readers. The layer's `[]` answers a String or nil; the one here
# answers whatever kind the key has.
#
# Lists of records (`items[][name]=a&items[][name]=b`) have no Hash of their
# own in the layer, which would keep the last record only. #set_path here
# keeps each, as Rack does: under the key's nested level, in one level named
# "" (what `[]` leaves as a name), numbered from "0". #record_level tells that
# shape and `[]` answers it as an Array of Params.
# ParameterMissing is registered here with ClientError.extra_faults, so the
# HTTP layer answers it with 400 in any program that can raise it. Through
# cybertrain/http/extra_faults.rb, which loads nothing else: Config-only
# programs (the db CLI, the mailer, the scheduler) load this file, and
# loading Query beside Config there miscompiles ENV reads
# (docs/spinel-feedback.md AS), so this file must not load client_error.rb.
require "json"
require "cybertrain/blank"
require "cybertrain/http/params"
require "cybertrain/http/parameter_filter"
require "cybertrain/http/extra_faults"
require "cybertrain/permitted_params"
require "cybertrain/request_list"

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
  # Rails-style keys nest: `article[title]=Hi` is `params[:article][:title]`,
  # `tags[]=a&tags[]=b` is `params[:tags]`, an Array of Strings, and
  # `items[][name]=a&items[][name]=b` an Array of nested Params. A key is one
  # kind at a time, a String, a list, a nested Params or an uploaded file; the
  # last one sent wins, so any of them may come where another was meant:
  # `params.expect` answers a wrong kind with 400, and `params.list(:tags)`,
  # `params.nested(:article)` and `params.upload(:file)` read one kind only.
  # In a controller `params[:controller]` and `params[:action]` name the
  # action, as in Rails.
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

    # Raised by {Params#to_h} (and by a merge of such parameters) for
    # parameters that nothing permitted.
    # @api public
    class UnfilteredParameters < ArgumentError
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

      value = @values[Key.string_of(key)]
      return nil if value.nil? || value.empty?

      UploadedFile.new(value, Cybertrain::SIGNED_BLOB_ID_TYPE, "".b)
    end

    # The values sent as `key[]=a&key[]=b`.
    # @param key [String, Symbol]
    # @return [Array<String>] `[]` when absent
    # @api public
    def list(key)
      # Replaces the HTTP layer's method, whose empty Array is a plain one.
      list = @lists[Key.string_of(key)]
      list.nil? ? RequestList.new : list
    end

    # Replaces the HTTP layer's method: every list of the request is made
    # here, as a {RequestList}.
    # @api private
    def add_list_value(key, value)
      k = Key.string_of(key)
      unless @lists.key?(k)
        drop_entry(k)
        @lists[k] = RequestList.new
      end
      @lists[k] << value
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

    # What was sent under `key`: a String, a nested Params (`user[name]=a`), an
    # Array of Strings (`tags[]=a`), an Array of Params (`items[][name]=a`), an
    # {UploadedFile}, an Array of them (a `multiple: true` field), or nil. A
    # key sent with no `=` gives `""`. The client chooses the kind, so
    # `params[:user][:name]` raises when it sent `user=x`, as in Rails.
    # @example
    #   Article.find(params[:id])
    #   params[:user][:name]
    # @param key [String, Symbol]
    # @return [String, Params, UploadedFile, Array, nil]
    # @api public
    def [](key)
      # Replaces the HTTP layer's method, which reads the Strings only.
      k = Key.string_of(key)
      value = @values[k]
      return value unless value.nil?

      child = @children[k]
      unless child.nil?
        return child.record_level? ? child.records : child
      end
      list = @lists[k]
      return list unless list.nil?

      file = @uploads[k]
      return file unless file.nil?

      @upload_lists[k]
    end

    # Puts a value under `key`, of any kind {#[]} answers; a Hash becomes a
    # nested Params. Values from a request are Strings, so an Integer, a Float,
    # a Symbol, true and false are stored as their text; nil is kept (the key
    # is present, its value nil).
    # @param key [String, Symbol]
    # @raise [ArgumentError] for a value of another class
    # @api public
    def []=(key, value)
      store_any(Key.string_of(key), value)
    end

    # The value under `key`, else the default or the block's value. A Hash
    # given as the default is answered as Params, so
    # `params.fetch(:user, {}).permit(:name)` works.
    # @param key [String, Symbol]
    # @raise [ParameterMissing] when the key is absent and neither was given
    #   (a 400 unless rescued)
    # @api public
    def fetch(key, *default)
      k = Key.string_of(key)
      return self[k] if key?(k)
      return Params.of_default(yield(k)) if block_given?
      return Params.of_default(default[0]) unless default.empty?

      Params.expect_missing!(k)
    end

    # The value at the end of the keys: a nested level by name, a list's item
    # by its number. nil when a step is absent, or is of another kind than the
    # next key reads (Rails raises TypeError for `dig(:user, :name)` when
    # `user` is a String).
    # @example
    #   params.dig(:user, :address, :city)
    #   params.dig(:items, 0, :name)
    # @api public
    def dig(key, *rest) = Params.dig_into(self[key], rest)

    # {#dig}'s steps after the first, over Params, Hashes and Arrays.
    def self.dig_into(first, rest)
      value = first
      i = 0
      while i < rest.length
        k = rest[i]
        case value
        when Params then value = value[k]
        when Hash then value = value[k]
        when Array then value = k.is_a?(Integer) ? value[k] : nil
        else return nil
        end
        i += 1
      end
      value
    end

    # What {#fetch} answers for its default: a Hash as Params, the rest as
    # it is.
    def self.of_default(value)
      case value
      when Hash then Params.of_hash(value)
      else value
      end
    end

    # A new Params holding a Hash's pairs, its nested Hashes as Params.
    def self.of_hash(hash)
      out = Params.new
      hash.each { |k, v| out[k] = v }
      out
    end

    # @param key [String, Symbol]
    # @return [Boolean] {#key?}, by its other names
    # @api public
    def has_key?(key) = key?(key)

    # {#key?}, by its other name.
    # @api public
    def include?(key) = key?(key)

    # {#key?}, by its other name.
    # @api public
    def member?(key) = key?(key)

    # The names at this level: the Strings' first, then the lists', the
    # nested levels' and the files', each in the order sent. (Rails keeps one
    # order over all kinds.) The client chose them, so a query refuses this
    # list as SQL text, as it does {#[]}'s.
    # @return [Array<String>]
    # @api public
    def keys
      names = RequestList.new
      level_names.each { |k| names << k }
      names
    end

    # The names as this class goes through them, all Strings for the compiler.
    def level_names
      names = Array.new(0) { "" }
      @values.each_key { |k| names << k }
      @lists.each_key { |k| names << k }
      @children.each_key { |k| names << k }
      @uploads.each_key { |k| names << k }
      @upload_lists.each_key { |k| names << k }
      names
    end

    # Yields each name and its value ({#[]}), in the order of {#keys}.
    # @yieldparam key [String]
    # @yieldparam value [Object]
    # @return [Params] self
    # @api public
    def each
      names = level_names
      i = 0
      while i < names.size
        k = names[i]
        yield k, self[k]
        i += 1
      end
      self
    end

    # {#each}, by its other name.
    # @api public
    def each_pair
      names = level_names
      i = 0
      while i < names.size
        k = names[i]
        yield k, self[k]
        i += 1
      end
      self
    end

    # @return [Boolean] true when nothing is at this level
    # @api public
    def blank? = empty?

    # @return [Boolean] true when anything is
    # @api public
    def present? = !empty?

    # A new Params with those of the listed keys that are present; permitted
    # when this one is, as every copy below.
    # @param names [Array<String, Symbol>]
    # @return [Params]
    # @api public
    def slice(*names)
      out = same_kind
      names.each do |name|
        k = Key.string_of(name)
        out.copy_entry(k, self) if key?(k)
      end
      out
    end

    # A new Params without the listed keys.
    # @param names [Array<String, Symbol>]
    # @return [Params]
    # @api public
    def except(*names)
      out = dup
      names.each { |name| out.drop_entry(Key.string_of(name)) }
      out
    end

    # A new Params with `other`'s pairs over these. The result is no more
    # permitted than this one: name what a model may take with {#permit}.
    # @param other [Hash, PermittedParams, Params] an unpermitted Params
    #   raises {UnfilteredParameters}
    # @return [Params]
    # @api public
    def merge(other)
      out = dup
      PermittedParams.pairs_of(other).each { |k, v| out[k] = v }
      out
    end

    # {#merge} into this one.
    # @return [Params] self
    # @api public
    def merge!(other)
      PermittedParams.pairs_of(other).each { |k, v| self[k] = v }
      self
    end

    # A new Params with those pairs of `other` whose keys are not here.
    # @param other [Hash, PermittedParams, Params] as {#merge}'s
    # @return [Params]
    # @api public
    def reverse_merge(other)
      out = dup
      PermittedParams.pairs_of(other).each { |k, v| out[k] = v unless out.key?(k) }
      out
    end

    # {#reverse_merge}, by Rails' other name.
    # @api public
    def with_defaults(other) = reverse_merge(other)

    # Takes `key` out and answers its value, nil when it is absent.
    # @param key [String, Symbol]
    # @api public
    def delete(key)
      k = Key.string_of(key)
      value = self[k]
      drop_entry(k)
      value
    end

    # A copy without the keys whose value is blank: a String of whitespace, an
    # empty list or level.
    # @return [Params]
    # @api public
    def compact_blank = dup.compact_blank!

    # {#compact_blank} in place.
    # @return [Params] self
    # @api public
    def compact_blank!
      level_names.each { |k| drop_entry(k) if Params.blank_or_false?(self[k]) }
      self
    end

    # A copy of this level and the nested ones, so that {#permit!} on the copy
    # permits nothing of the original.
    # @return [Params]
    # @api public
    def dup
      out = same_kind
      level_names.each { |k| out.copy_entry(k, self) }
      out
    end

    # Everything sent, unpermitted, as a Hash read by Symbol or String, its
    # nested levels too: for reading or logging. A model takes such a Hash as
    # it takes any, so never hand it to one.
    # @return [PermittedParams]
    # @api public
    def to_unsafe_h
      out = PermittedParams.fresh
      level_names.each { |k| out[k] = Params.unsafe_value(self[k]) }
      out
    end

    # {#to_unsafe_h} of permitted parameters ({#permit!}). With a block, the
    # pairs it answers.
    # @yield [key, value] answers `[key, value]`
    # @return [PermittedParams]
    # @raise [UnfilteredParameters] unless {#permitted?}, as in Rails:
    #   {#permit} answers what a model may take, {#to_unsafe_h} all of it
    # @api public
    def to_h
      raise UnfilteredParameters, "unable to convert unpermitted parameters to hash" unless all_permitted?
      return to_unsafe_h unless block_given?

      out = PermittedParams.fresh
      to_unsafe_h.each do |k, v|
        pair = yield(k, v)
        out[pair[0]] = pair[1]
      end
      out
    end

    # Permitted parameters as a JSON object, as `render json:` and
    # `JSON.generate` write them.
    # @return [String]
    # @raise [UnfilteredParameters] unless {#permitted?}, as in Rails:
    #   `params.to_unsafe_h.to_json` writes whatever was sent
    # @api public
    def to_json(*_state) = JSON.generate(to_h)

    # A value as {#to_unsafe_h} holds it.
    def self.unsafe_value(value)
      case value
      when Params then value.to_unsafe_h
      when Array
        out = Params.mixed_list
        value.each { |v| out << Params.unsafe_value(v) }
        out
      else value
      end
    end

    # Marks this level and the nested ones as permitted, whatever was sent:
    # every attribute the client names then reaches the model.
    # @return [Params] self
    # @api public
    def permit!
      @children.each_value { |child| child.permit! }
      @permitted = true
      self
    end

    # @return [Boolean] whether {#permit!} was called
    # @api public
    def permitted? = @permitted == true

    # Whether the nested levels are permitted too: one put into a permitted
    # level may not be.
    # @api private
    def all_permitted?
      return false unless permitted?

      @children.each_value { |child| return false unless child.all_permitted? }
      true
    end

    # @api private
    def to_s = inspect

    # What was sent under `key`, which must be present: a String that is not
    # blank, a nested Params or a list that is not empty, or a file. An Array
    # of keys answers the Array of their values.
    #
    # The client chooses the kind, so `require(:article).permit(:title)` raises
    # NoMethodError (a 500) for `article=x`, as in Rails; {#expect} answers
    # that with 400.
    # @example
    #   params.require(:article).permit(:title)
    #   token = params.require(:token)
    #   email, password = params.require([:email, :password])
    # @param key [String, Symbol, Array<String, Symbol>]
    # @return [Params, String, UploadedFile, Array]
    # @raise [ParameterMissing] `"param is missing or the value is empty:
    #   article"` (a 400 unless rescued)
    # @api public
    def require(key)
      case key
      when Array
        values = Params.mixed_list
        key.each { |k| values << required_value(Key.string_of(k)) }
        values
      else required_value(Key.string_of(key))
      end
    end

    # {#require}, by Rails' other name. The receiver is written out: Spinel
    # reads a bare `require(key)` as Kernel's, and then refuses the class
    # methods of a file that loads later.
    # @api public
    def required(key) = self.require(key)

    # The listed keys, as {PermittedParams}: a Hash read by Symbol or String,
    # ready for `Model.new` or {Model#update}.
    # A Symbol or String key permits a String value; `key: []` permits a
    # list of Strings (`key[]=a&key[]=b`); `key: [:a, b: []]` permits a
    # nested level by the same rules, as a nested Hash, and each record of a
    # list or of a form's indexed records; `key: [[:a]]` permits records only,
    # and `key: {}` a nested level with whatever is in it. A value of another
    # kind than the one permitted (a list sent where a String is permitted,
    # a String where a nested level is) is dropped, not coerced, and so are
    # unlisted keys. A listed key permits the file uploaded under it, and
    # `key: []` the files of a `multiple: true` field (D185), as Rails
    # permits an uploaded file: what a has_one_attached or
    # has_many_attached assigned through the attributes takes.
    #
    # One key may stand without its Array (`permit(meta: :source)`), and an
    # Array of keys among the filters counts as the keys in it.
    # @example
    #   params.require(:article).permit(:title, :body)  # => {"title" => "Hi", "body" => "..."}
    #   params.require(:article).permit(:title, tags: [], meta: [:source])
    #   # => {"title" => "Hi", "tags" => ["a", "b"], "meta" => {"source" => "rss"}}
    # @param keys [Array<String, Symbol, Array, Hash{Symbol => Array, Hash, Symbol}>]
    # @return [PermittedParams] values are Strings, Arrays of
    #   Strings, nested PermittedParams, uploaded files or Arrays of them
    # @api public
    def permit(*keys)
      permitted_by(Params.flat_filters(keys), false)
    end

    # Rails 8's strong parameters in one call: permits by the filters as
    # {#permit} does, then requires every key they name, and answers the
    # values themselves: the String of a bare key, the permitted Hash of a
    # nested level, the Array of a list; of several keys, the Array of their
    # values. A list of records, a form's indexed ones too, is written with
    # two pairs of brackets, as in Rails (`items: [[:name]]`): one pair is one
    # level. Below a level, `*_attributes: [:name]` takes a form's indexed
    # records too (Rails wants `[[:name]]` there as well).
    # @example
    #   def article_params
    #     params.expect(article: [:title, :body, tags: []])
    #   end
    #   Article.find(params.expect(:id))
    #   email, password = params.expect(:email, :password)
    # @param filters [Array<Symbol, String, Hash>] as {#permit}'s
    # @return [PermittedParams, String, UploadedFile, Array]
    # @raise [ParameterMissing] `"param is missing or the value is empty or
    #   invalid: article"` (a 400 unless rescued) when a key is absent,
    #   of the wrong kind (a String where a nested level is expected, a
    #   nested level where a list is), blank, or permits nothing
    # @api public
    def expect(*filters)
      flat = Params.flat_filters(filters)
      permitted = permitted_by(flat, true)
      values = Params.mixed_list
      flat.each do |filter|
        case filter
        when Hash
          filter.each_key { |name| values << Params.expected!(permitted, Key.string_of(name)) }
        else values << Params.expected!(permitted, Key.string_of(filter))
        end
      end
      values.size == 1 ? values[0] : values
    end

    # The value of key k in what #expect permitted, which must be present.
    def self.expected!(permitted, k)
      value = permitted[k]
      Params.expect_missing!(k) if Params.blank_value?(value)
      value
    end

    # Rails' blank?, for a value of any kind but false: `require` and `expect`
    # take a false that was sent.
    def self.blank_value?(value)
      case value
      when nil then true
      when String then Blank.text?(value)
      when Params then value.empty?
      when Hash then value.empty?
      when Array then value.empty?
      else false
      end
    end

    # Rails' blank?, which `compact_blank` goes by.
    def self.blank_or_false?(value)
      case value
      when false then true
      else blank_value?(value)
      end
    end

    # An empty list for values of every kind of a request, seeded for the
    # compiler (NOTES rule 9).
    def self.mixed_list
      list = RequestList.new
      [nil, 0, "", PermittedParams.fresh, UploadedFile.blank, Params.new].each { |item| list << item }
      list.clear
      list
    end

    # A level's filters as one flat Array of keys and Hashes: an Array among
    # them counts as the filters in it.
    def self.flat_filters(filters)
      flat = [:"", "", { "" => [""] }]
      flat.clear
      filters.each do |filter|
        case filter
        when Array then Params.flat_filters(filter).each { |f| flat << f }
        else flat << filter
        end
      end
      flat
    end

    # Raises #expect's ParameterMissing for key k (the message built into a
    # local first, NOTES rule 58).
    def self.expect_missing!(k)
      msg = "param is missing or the value is empty or invalid: #{k}"
      raise ParameterMissing.new(msg, k.to_s)
    end

    # Whether this level is a form's list of records
    # (`post[comments_attributes][0][body]`): a nested level under an index,
    # whatever is beside it, as Rails' nested_attributes? reads it.
    def fields_for_style?
      @children.each_key { |k| return true if Params.index_name?(k) }
      false
    end

    # Whether nothing but numbered levels is here.
    def numbered_only?
      return false if @children.empty? || !@values.empty? || !@lists.empty?

      @children.each_key { |k| return false unless Params.index_name?(k) }
      true
    end

    # Whether k is a record's index: digits, maybe after a `-`.
    def self.index_name?(k) = Params.digits?(k.start_with?("-") ? k[1, k.size - 1].to_s : k)

    # Whether this level stands for a list of records (`items[][name]`): one
    # nested level named "" and nothing else, its records under their numbers.
    def record_level?
      return false if @children.size != 1 || !@values.empty? || !@lists.empty?
      return false if !@uploads.empty? || !@upload_lists.empty?

      holder = @children[""]
      !holder.nil? && holder.numbered_only?
    end

    # The records of a #record_level?, in the order sent.
    def records
      out = Array.new(0) { Params.new }
      holder = @children[""]
      holder.each_child { |child| out << child } unless holder.nil?
      out
    end

    # Yields each nested level.
    def each_child
      @children.each_value { |child| yield child }
      nil
    end

    # The record of this level that a value at path[from..] goes into: the
    # last one, or a new one when that has the value's place taken already
    # (Rack's rule: `items[][a]=1&items[][b]=2&items[][a]=3` is two records).
    def record_for(path, from)
      holder = child!("")
      last = holder.child_count - 1
      return holder.child!("0") if last < 0

      # The last number only, not #fields_for_style?: that reads every record,
      # for every pair of the request.
      record = holder.child!(last.to_s)
      record.path_taken?(path, from) ? holder.child!((last + 1).to_s) : record
    end

    # How many nested levels this one has.
    def child_count = @children.size

    # Whether something is at path[from..]; never for a path that adds to a
    # list, which has room for more.
    def path_taken?(path, from)
      node = self
      i = from
      while i < path.length
        name = path[i]
        return false if name == "" || !node.key?(name)
        return true if i == path.length - 1

        node = node.nested(name)
        i += 1
      end
      false
    end

    # A Query.split_key path as the HTTP layer takes it (["post", "title"],
    # ["tags", ""]), and `items[][name]` (["items", "", "name"]) as a new
    # record's or the last one's. A loop, not recursion: the path is the
    # request's.
    def set_path(path, value)
      node = Params.parent_of(self, path)
      last = path.length - 1
      return nil if last < 0

      if last > 0 && path[last] == ""
        node.add_list_value(path[last - 1], value)
      else
        node.set_value(path[last], value)
      end
      nil
    end

    # #set_path for an uploaded file.
    def set_upload_path(path, up)
      node = Params.parent_of(self, path)
      last = path.length - 1
      return nil if last < 0

      if last > 0 && path[last] == ""
        node.add_upload(path[last - 1], up)
      else
        node.set_upload(path[last], up)
      end
      nil
    end

    # The level that holds the last name of `path`, made on the way; a "" at
    # the end belongs to the name before it.
    def self.parent_of(root, path)
      node = root
      last = path.length - 1
      last -= 1 if last > 0 && path[last] == ""
      i = 0
      while i < last
        node = node.child!(path[i])
        i += 1
        if i < last && path[i] == ""
          i += 1
          node = node.record_for(path, i)
        end
      end
      node
    end

    # Each index's level permitted by the same filters, under its index:
    # `permit(comments_attributes: [:id, :body])` on
    # `{"0" => {...}, "1" => {...}}` (D151).
    def permitted_each(filters, explicit)
      out = PermittedParams.fresh
      @children.each { |k, child| out[k] = child.permitted_by(filters, explicit) if Params.index_name?(k) }
      out
    end

    # Each record of a #record_level? permitted by the same filters.
    def permitted_records(filters, explicit)
      out = Array.new(0) { PermittedParams.fresh }
      records.each { |record| out << record.permitted_by(filters, explicit) }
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

    # #inspect with the value of every key ParameterFilter.filter? names
    # (Config#filter_parameters) replaced by "[FILTERED]", whatever its
    # kind (a String, a list, a nested level or a file), and nested levels
    # filtered the same way: what Dev::ErrorPage shows. A distinctive name
    # (NOTES rule 10).
    def filtered_inspect = level_text(true)

    # The level as Ruby writes a Hash, its values not redacted.
    # @return [String]
    def inspect = level_text(false)

    # The text of both; `filtered` redacts.
    def level_text(filtered)
      parts = Array.new(0) { "" }
      level_names.each do |k|
        hidden = filtered && ParameterFilter.filter?(k)
        parts << "#{k.inspect}=>#{hidden ? ParameterFilter::FILTERED.inspect : entry_text(k, filtered)}"
      end
      "{#{parts.join(", ")}}"
    end

    # The text of the value under k.
    def entry_text(k, filtered)
      return @values[k].inspect if @values.key?(k)
      return @lists[k].inspect if @lists.key?(k)
      return @uploads[k].inspect if @uploads.key?(k)
      return @upload_lists[k].inspect if @upload_lists.key?(k)

      child = @children[k]
      return "nil" if child.nil?
      return child.level_text(filtered) unless child.record_level?

      texts = Array.new(0) { "" }
      child.records.each { |record| texts << record.level_text(filtered) }
      "[#{texts.join(", ")}]"
    end

    # A new list holding a copy of each String of arr (Array#dup alone
    # shares the elements). A while loop, no block.
    def self.copy_strings(arr)
      copy = RequestList.new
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

    # Drops k, of whatever kind.
    def drop_entry(k)
      @values.delete(k)
      @lists.delete(k)
      @children.delete(k)
      @uploads.delete(k)
      @upload_lists.delete(k)
      nil
    end

    # Copies k from another level: a list as a new Array, a nested level as a
    # copy.
    def copy_entry(k, from)
      drop_entry(k)
      from.copy_entry_to(k, @values, @lists, @children, @uploads, @upload_lists)
    end

    def copy_entry_to(k, values, lists, children, uploads, upload_lists)
      values[k] = @values[k] if @values.key?(k)
      lists[k] = Params.copy_strings(@lists[k]) if @lists.key?(k)
      children[k] = @children[k].dup if @children.key?(k)
      uploads[k] = @uploads[k] if @uploads.key?(k)
      upload_lists[k] = Params.copy_files(@upload_lists[k]) if @upload_lists.key?(k)
      nil
    end

    # A new empty Params, permitted when this one is.
    def same_kind
      out = Params.new
      out.permit! if permitted?
      out
    end

    # #[]='s work.
    def store_any(k, value)
      case value
      when nil
        set_value(k, "")
        @values[k] = nil
      when String then set_value(k, value)
      when Symbol then set_value(k, value.name)
      when Integer, Float, true, false then set_value(k, value.to_s)
      when Params then store_child(k, value)
      when Hash
        child = Params.of_hash(value)
        # A Hash is the application's own, so it is as permitted as this level.
        child.permit! if permitted?
        store_child(k, child)
      when UploadedFile then set_upload(k, value)
      when Array then store_list(k, value)
      else
        msg = "params[:#{k}] takes a String, a number, true, false, nil, a Hash, an Array or an uploaded file, " \
              "got #{value.class.name}"
        raise ArgumentError, msg
      end
      nil
    end

    def store_child(k, child)
      drop_entry(k)
      @children[k] = child
      nil
    end

    # An Array under k: of uploaded files, of records, else of texts.
    def store_list(k, items)
      drop_entry(k)
      first = items[0]
      case first
      when UploadedFile
        items.each { |item| add_upload(k, item) if item.is_a?(UploadedFile) }
      when Hash, Params
        holder = child!(k).child!("")
        i = -1
        items.each do |item|
          i += 1
          holder[i.to_s] = item
        end
      else
        @lists[k] = RequestList.new
        items.each { |item| add_list_value(k, item.is_a?(Symbol) ? item.name : item.to_s) }
      end
      nil
    end

    # #require's work for one key.
    def required_value(k)
      value = self[k]
      raise ParameterMissing.new("param is missing or the value is empty: #{k}", k) if Params.blank_value?(value)

      value
    end

    protected

    # #permit's work, on the filters #flat_filters made. `explicit` is
    # #expect's: a list of records then needs `[[...]]`. Recurses into a nested
    # level once per nesting of the filters, which the application writes, so
    # the depth is the spec's, never the request's. While loops, no blocks, so
    # the mixed-type filters stay out of block parameters.
    def permitted_by(filters, explicit)
      out = PermittedParams.fresh
      i = 0
      while i < filters.length
        f = filters[i]
        case f
        when Hash
          names = f.keys
          j = 0
          while j < names.length
            permit_entry(out, Key.string_of(names[j]), f[names[j]], explicit)
            j += 1
          end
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

    # Puts what `inner`, the filters of `k: inner`, permits under k into out.
    def permit_entry(out, k, inner, explicit)
      case inner
      when Array
        if inner.empty?
          permit_list(out, k)
        elsif inner.size == 1 && inner[0].is_a?(Array)
          permit_level(out, k, Params.flat_filters(inner), explicit, true, false)
        else
          permit_level(out, k, Params.flat_filters(inner), explicit, false, false)
        end
      when Hash
        if inner.empty?
          child = @children[k]
          out[k] = child.permitted_whole unless child.nil? || child.record_level?
        else
          # Filters under numbers (`"0" => [:name]`) name the records themselves.
          numbered = inner.keys.any? { |name| Params.index_name?(Key.string_of(name)) }
          permit_level(out, k, Params.flat_filters([inner]), explicit, false, numbered)
        end
      else permit_level(out, k, Params.flat_filters([inner]), explicit, false, false)
      end
      nil
    end

    def permit_list(out, k)
      files = @upload_lists[k]
      list = @lists[k]
      if !files.nil? && !files.empty?
        out[k] = Params.copy_files(files)
      elsif !list.nil?
        out[k] = Params.copy_strings(list)
      end
      nil
    end

    # The nested level or the records under k, permitted by filters.
    def permit_level(out, k, filters, explicit, records_only, numbered)
      child = @children[k]
      return nil if child.nil?

      if child.record_level?
        out[k] = child.permitted_records(filters, explicit) if records_only || !explicit
      elsif !numbered && (records_only || !explicit || k.end_with?("_attributes")) && child.fields_for_style?
        out[k] = child.permitted_each(filters, explicit)
      elsif !records_only
        out[k] = child.permitted_by(filters, explicit)
      end
      nil
    end

    # Everything under this level (`permit(settings: {})`).
    def permitted_whole = to_unsafe_h
  end

  # A missing required parameter is the client's fault (a 400), wherever
  # ClientError classifies it (Server's bare-app path, ErrorPages,
  # Dev::ErrorPage, Controller). See the header for why through
  # cybertrain/http/extra_faults.rb alone.
  # UnfilteredParameters is not: it is a mistake in the application (a 500).
  # The name is what Class#name answers: Params is spinel-http's class
  # (Cybertrain::Params is an alias of SpinelHttp::Params), so its nested
  # ParameterMissing is SpinelHttp::Params::ParameterMissing.
  ClientError.extra_faults = ClientError.extra_faults + ["SpinelHttp::Params::ParameterMissing"]
end
