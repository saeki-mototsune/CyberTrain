# Cybertrain::RenderJson -- the text of `render json:` (docs/design.md
# D270): what Rails' `to_json` writes for a record, a relation, a list, the
# errors of a record, and Hashes that hold them.
require "json"
require "date"
require "cybertrain/cast"
require "cybertrain/errors"
require "cybertrain/html"
require "cybertrain/key"
require "cybertrain/model"
require "cybertrain/params"
require "cybertrain/relation"
require "cybertrain/zoned_time"
require "cybertrain/generator/inflector"

module Cybertrain
  # The options `render json:` hands to as_json.
  # @api private
  class JsonOptions
    # @return [Array<String>]
    attr_reader :json_only, :json_except, :json_methods
    # @return [Object] Model#as_json's `include:`
    attr_reader :json_include
    # @return [Object] true, a name, or nil
    attr_reader :json_root

    def initialize(only, except, methods, include, root)
      @json_only = Model.json_only__render(only)
      @json_except = Model.json_names(except)
      @json_methods = Model.json_names(methods)
      @json_include = include
      @json_root = root
    end
  end

  # @api private
  module RenderJson
    # @param value [Object] a String is taken to be JSON already
    # @param options [JsonOptions, nil]
    # @return [String]
    def self.json_text(value, options)
      case value
      when SafeString then return value.to_s
      when String then return value
      end
      return JSON.generate(value) if options.nil? && json_ready?(value)

      JSON.generate(json_plain(value, options))
    end

    # Whether JSON.generate writes the value as it should already, so that
    # the usual Hash of texts and numbers is not copied first.
    def self.json_ready?(value)
      case value
      when nil, true, false, Integer then true
      when SafeString then false
      when String then true
      when Float then value.finite?
      when Hash
        keys = value.keys
        i = 0
        while i < keys.size
          return false unless json_ready?(value[keys[i]])

          i += 1
        end
        true
      when Array
        i = 0
        while i < value.size
          return false unless json_ready?(value[i])

          i += 1
        end
        true
      else false
      end
    end

    # The value as JSON.generate writes it: Hashes, Arrays, Strings,
    # numbers, true, false and nil. The options go down into lists and
    # Hashes, as Rails hands them on.
    def self.json_plain(value, options)
      case value
      when nil, true, false, Integer then value
      when SafeString then value.to_s
      when String then value
      when Symbol then value.name
      when Float then value.finite? ? value : nil
      when Model then json_record(value, options)
      when Relation then json_list(value.to_a, options)
      when Errors then json_errors(value)
      when Time then Cast.iso8601(value)
      when ZonedTime then Cast.iso8601(value.to_time)
      when Date then value.strftime("%Y-%m-%d")
      when Params then json_hash(value.to_h, options)
      when Hash then json_hash(value, options)
      when Array then json_list(value, options)
      # A BigDecimal, as Model#as_json writes it.
      when Numeric then value.to_s
      else json_object(value, options)
      end
    end

    # What is none of JSON's values: an object's own to_json, which is
    # written in a list or a Hash too, where Rails would write the object's
    # instance variables; then its own as_json, then what Rails writes for
    # Ruby's classes.
    def self.json_object(value, options)
      return json_plain(JSON.parse("#{value.to_json}"), options) if Model.own_json__render?(value)
      return json_plain(value.as_json, nil) if value.respond_to?(:as_json)

      case value
      when Exception then return value.message
      when Range then return "#{value}"
      when Struct then return json_hash(value.to_h, options)
      # A Set too, not named here: Spinel compiles its Set into a program that
      # names it, which made that of test/render_json.rb three times as large.
      when Enumerable then return json_each(value, options)
      end
      message = "render json: cannot write a #{value.class.name}: give it as a Hash, a list, " \
                "a record or text, or define as_json"
      raise ArgumentError, message
    end

    def self.json_list(list, options)
      out = []
      i = 0
      while i < list.size
        out << json_plain(list[i], options)
        i += 1
      end
      out
    end

    # By each, not to_a, for which Spinel's C does not compile beside a Set.
    def self.json_each(items, options)
      out = []
      items.each { |item| out << json_plain(item, options) }
      out
    end

    # `only:` and `except:` choose among the keys of a Hash too.
    def self.json_hash(hash, options)
      out = {}
      hash.each do |key, value|
        name = Key.string_of(key)
        unless options.nil?
          next unless options.json_only.empty? || options.json_only.include?(name)
          next if options.json_only.empty? && options.json_except.include?(name)
        end
        out[name] = json_plain(value, options)
      end
      out
    end

    # Through to_json or as_json, which the application may have written
    # itself. Rails asks a record in a list or a Hash for as_json alone; an
    # own to_json counts there too, or the columns that it leaves out would
    # go out (docs/design.md D270).
    def self.json_record(record, options)
      if Model.own_json__render?(record)
        fields = json_own(record, options)
      elsif options.nil?
        fields = json_fields(record.as_json)
      else
        fields = json_fields(record.as_json(only: options.json_only, except: options.json_except,
                                            methods: options.json_methods, include: options.json_include))
      end
      return fields if options.nil?

      root = json_root_name(record, options.json_root)
      root.empty? ? fields : { root => fields }
    end

    def self.json_own(record, options)
      none = Array.new(0) { "" }
      return json_plain(record.json_shown__render(none, none, none, nil), nil) if options.nil?

      json_plain(record.json_shown__render(options.json_only, options.json_except, options.json_methods,
                                           options.json_include), nil)
    end

    def self.json_fields(hash)
      json_ready?(hash) ? hash : json_hash(hash, nil)
    end

    def self.json_root_name(record, root)
      case root
      when nil, false then ""
      when true then Inflector.underscore(record.model_name).split("/").last.to_s
      else Key.string_of(root)
      end
    end

    # { "title" => ["can't be blank"] }
    def self.json_errors(errors)
      out = {}
      errors.keys.each { |name| out[Key.string_of(name)] = errors[name] }
      out
    end
  end
end
