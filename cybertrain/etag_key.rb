# Cybertrain::EtagKey -- the text that `fresh_when`'s and `stale?`'s ETag is
# made from, and the Last-Modified of what they are given (docs/design.md
# D271): a String, a record, a relation, a list of any of them. HttpCache
# makes the header of it.
#
# Module functions with names of this module's own (spikes/NOTES.md rules 10,
# 34, 41).
require "date"
require "cybertrain/cast"
require "cybertrain/html"
require "cybertrain/model"
require "cybertrain/params"
require "cybertrain/relation"
require "cybertrain/zoned_time"

module Cybertrain
  # @api private
  module EtagKey
    # Whether an option was given a value: nil and false are none, as in
    # Rails' `etag || object`.
    def self.given?(value)
      case value
      when nil, false then false
      else true
      end
    end

    # The text an ETag is made from: a String as given; a record's
    # cache_key_with_version; a relation's statement, count and newest
    # updated_at, without loading its rows; a list's or a Hash's parts, each
    # with its length, so that `["a/b"]` and `["a", "b"]` differ; an object's
    # own cache_key_with_version or cache_key; "" for nil.
    # @raise [ArgumentError] for an object that has none of these: its text
    #   would be another one in each process
    def self.etag_key(value)
      case value
      when nil then ""
      when String then "#{value}"
      when SafeString then value.to_s
      when Model then value.cache_key_with_version
      when Relation then relation_key(value, relation_version(value))
      when Array then list_key(value)
      when Params then hash_key(value.to_unsafe_h)
      when Hash then hash_key(value)
      when Symbol then value.name
      when true, false, Integer, Float then "#{value}"
      when Time then time_key(value)
      when ZonedTime then time_key(value.to_time)
      # Before Date, which it is one of.
      when DateTime then time_key(value.to_time)
      when Date then value.strftime("%Y-%m-%d")
      when Range, Numeric then "#{value}"
      # A binary value a relation is conditioned on.
      when DB::Blob then value.blob_bytes
      else object_key(value)
      end
    end

    # An {Controller.etag} method's value: nil is a value of its own there.
    def self.etag_part(value) = value.nil? ? "\0-" : etag_key(value)

    def self.object_key(value)
      return "#{value.cache_key_with_version}" if value.respond_to?(:cache_key_with_version)
      return "#{value.cache_key}" if value.respond_to?(:cache_key)

      message = "etag: must be a String, a record, a relation, a list of them or an object with a cache_key, " \
                "got #{value.class.name}"
      raise ArgumentError, message
    end

    def self.time_key(time)
      utc = time.getutc
      "#{utc.to_i}.#{utc.usec}"
    end

    # The list's parts in one text. It starts with a NUL, which no other key
    # does. nil has a mark of its own. Binary, for its parts may be of
    # several encodings.
    def self.list_key(list)
      out = "\0[".b
      i = 0
      while i < list.size
        part = list[i]
        if part.nil?
          out << "-,"
        else
          text = etag_key(part)
          out << "#{text.bytesize}:"
          out << text.b
          out << ","
        end
        i += 1
      end
      out << "]"
      out
    end

    def self.hash_key(hash)
      parts = Array.new(0) { "" }
      hash.each do |key, value|
        parts << etag_key(key)
        parts << etag_part(value)
      end
      list_key(parts)
    end

    # `value` with the relation whose key is known already taken out, itself
    # or as a part of the list: it is not asked of the database again.
    def self.with_known(value, relation, key)
      return key if value.equal?(relation)

      case value
      when Array then value.map { |part| part.equal?(relation) ? key : part }
      else value
      end
    end

    def self.relation_key(relation, version)
      parts = Array.new(0) { "" }
      parts << relation.bound_sql__sql
      parts << list_key(relation.binds)
      parts << version
      list_key(parts)
    end

    # The relation's count and newest updated_at, "12-1767225600000000": from
    # the records when it holds them, else from the database.
    def self.relation_version(relation)
      return list_version(relation.to_a) if relation.records_preloaded?

      # The records: count is that of a selected column, without its NULLs.
      count = relation.count_rows__sql
      newest = -1
      if count > 0 && relation.column_type("updated_at") != :unknown
        at = relation.maximum_time(:updated_at)
        newest = micros(at) unless at.nil?
      end
      "#{count}-#{newest}"
    end

    def self.list_version(list)
      newest = -1
      i = 0
      while i < list.size
        at = updated_micros(list[i])
        newest = at if at > newest
        i += 1
      end
      "#{list.size}-#{newest}"
    end

    # A record's updated_at in microseconds, -1 for none.
    def self.updated_micros(value)
      case value
      when Model
        return -1 unless value.attribute_or_method?(:updated_at)

        at = Cast.time_or_nil(value.read_attribute(:updated_at))
        at.nil? ? -1 : micros(at)
      else -1
      end
    end

    def self.micros(time) = (time.to_i * 1_000_000) + time.usec

    # The Last-Modified, in epoch seconds, that a relation's version names.
    def self.version_stamp(version)
      cut = version.index("-")
      newest = cut.nil? ? -1 : version[cut + 1, version.size].to_s.to_i
      newest < 0 ? -1 : newest / 1_000_000
    end

    # The Last-Modified of what fresh_when was given alone: a record's
    # updated_at, the newest one of a list; -1 for none.
    def self.object_stamp(object)
      newest = case object
               when Model then updated_micros(object)
               when Array then version_stamp(list_version(object)) * 1_000_000
               else -1
               end
      newest < 0 ? -1 : newest / 1_000_000
    end

    # A Last-Modified value as epoch seconds, -1 for none.
    def self.modified_stamp(value)
      case value
      when nil, false then -1
      when Time then value.to_i
      when ZonedTime then value.to_time.to_i
      when DateTime then value.to_time.to_i
      when Date then Time.utc(value.year, value.month, value.day).to_i
      else
        message = "last_modified: must be a Time, got #{value.class.name}"
        raise ArgumentError, message
      end
    end
  end
end
