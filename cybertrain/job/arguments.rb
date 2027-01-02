# Required by cybertrain/job.rb: the arguments of a job class as the row's
# payload holds them (docs/design.md D290).
require "date"
require "json"
require "cybertrain/cast"
require "cybertrain/i18n"
require "cybertrain/model/record_errors"
require "cybertrain/time_ext"

module Cybertrain
  module Job
    # What `perform` takes could not be made again from the row, which is
    # mostly a record deleted before its job ran: Rails'
    # ActiveJob::DeserializationError.
    # @example
    #   discard_on ActiveJob::DeserializationError
    # @api public
    class DeserializationError < StandardError
    end

    # `perform_later` was given a value no row can hold: Rails'
    # ActiveJob::SerializationError.
    # @api public
    class SerializationError < ArgumentError
    end

    # The arguments of a job class (app/jobs) in the JSON of Active Job: a
    # record as its GlobalID, a Symbol, Time, Date, BigDecimal or Range with
    # the name of its type, a Hash with the names of its Symbol keys. gen
    # writes each class's half (JobsEmitter): from the parameters of `perform`
    # to the list and back.
    # @api private
    module Arguments
      # A parameter with a default that the caller left out: `perform`'s own
      # default is then evaluated as the job runs, as in Rails.
      LEFT_OUT = :__cybertrain_left_out

      CLASS_KEY = "job_class"
      LIST_KEY = "arguments"
      LOCALE_KEY = "locale"
      RECORD_KEY = "_aj_globalid"
      SYMBOLS_KEY = "_aj_symbol_keys"
      TYPE_KEY = "_aj_serialized"
      # The keys of this format, which no Hash given to a job may have.
      RESERVED = [RECORD_KEY, SYMBOLS_KEY, TYPE_KEY, "_aj_ruby2_keywords", "_aj_hash_with_indifferent_access"].freeze
      RECORD_PREFIX = "gid://cybertrain/"
      TYPES = "ActiveJob::Serializers::"

      def self.left_out?(value) = value.is_a?(Symbol) && value == LEFT_OUT

      # An empty list whose elements may be anything.
      def self.list
        out = [nil]
        out.pop
        out
      end

      # An empty Hash of keyword arguments.
      def self.keys
        out = { none: list }
        out.delete(:none)
        out
      end

      # Both are written again in gen/jobs.rb, over the application's models:
      # "Room/3" for a saved record, "" for any other value, and the record of
      # a name and an id.
      def self.record_path(value) = ""

      def self.find_record(name, id)
        message = "#{name} is not a model of this application"
        raise ArgumentError, message
      end

      # Written again in gen/jobs.rb where a model has an exact_decimal
      # column: only such a program has BigDecimal.
      def self.decimal_text(value) = ""

      def self.decimal(text) = text

      # The payload of a job class's row.
      # @return [String]
      def self.payload(kind, arguments)
        fields = { CLASS_KEY => kind, LIST_KEY => arguments.map { |value| dump(value) } }
        add_locale(fields)
        JSON.generate(fields)
      end

      # Keeps this thread's locale with a job, unless it is the default: the
      # job runs in it ({.use_locale}), as in Rails.
      def self.add_locale(fields)
        fields[LOCALE_KEY] = I18n.locale.to_s unless I18n.locale == I18n.default_locale
        nil
      end

      def self.use_locale(fields)
        locale = fields[LOCALE_KEY].to_s
        I18n.locale = locale if I18n.locale_available?(locale)
        nil
      end

      # One argument as JSON values.
      # @raise [SerializationError] for what Rails does not take either
      def self.dump(value)
        case value
        when nil, true, false, Integer, Float, String then value
        when Symbol then typed("SymbolSerializer", value.to_s)
        when Time then typed("TimeSerializer", value.getutc.strftime("%Y-%m-%dT%H:%M:%S.%6NZ"))
        when Date then typed("DateSerializer", value.strftime("%Y-%m-%d"))
        when Range
          { TYPE_KEY => TYPES + "RangeSerializer", "begin" => dump(value.begin), "end" => dump(value.end),
            "exclude_end" => value.exclude_end? }
        when Array then value.map { |each| dump(each) }
        when Hash then dump_hash(value)
        else dump_other(value)
        end
      end

      def self.typed(type, text) = { TYPE_KEY => TYPES + type, "value" => text }

      def self.dump_hash(hash)
        out = Cast.empty_hash
        symbols = Array.new(0) { "" }
        hash.each do |key, value|
          unless key.is_a?(String) || key.is_a?(Symbol)
            message = "Only string and symbol hash keys may be serialized as job arguments, but #{key.inspect} is a #{key.class.name}"
            raise SerializationError, message
          end
          name = key.to_s
          if RESERVED.include?(name)
            message = "Can't serialize a Hash with reserved key #{name.inspect}"
            raise SerializationError, message
          end
          symbols << name if key.is_a?(Symbol)
          out[name] = dump(value)
        end
        out[SYMBOLS_KEY] = symbols
        out
      end

      def self.dump_other(value)
        path = record_path(value)
        return { RECORD_KEY => RECORD_PREFIX + path } unless path.empty?

        text = decimal_text(value)
        return typed("BigDecimalSerializer", text) unless text.empty?

        message = "Unsupported argument type: #{value.class.name}"
        raise SerializationError, message
      end

      # The arguments of a row. A payload that is not of a job class's own
      # making (`Scheduler.cron(job:, args:)`, {Job.enqueue}) is a JSON
      # object: the one argument of a `perform` that takes one (`single`),
      # and otherwise its keywords.
      # @raise [DeserializationError]
      def self.load_payload(payload, single)
        json = Cast.json_hash(payload)
        if own?(json)
          out = list
          Cast.array(json[LIST_KEY]).each { |value| out << load_safely(value) }
          return out
        end
        out = list
        if single
          out << json
        elsif !json.empty?
          named = keys
          json.each { |key, value| named[key.to_s.to_sym] = value }
          out << named
        end
        out
      end

      # Whether a payload is {.payload}'s.
      def self.own?(json) = json.key?(CLASS_KEY) && json[LIST_KEY].is_a?(Array)

      # Whether the row's arguments are those of `list`, as JSON.
      def self.same?(payload, list)
        json = Cast.json_hash(payload)
        own?(json) && JSON.generate(json[LIST_KEY]) == JSON.generate(list.map { |value| dump(value) })
      end

      # What a `key:` of `limits_concurrency` answered as the text rows are
      # counted under: a record as "Room/3", "" for nil.
      # @return [String]
      def self.key_text(value)
        return "" if value.nil?
        return value.map { |each| key_text(each) }.join("/") if value.is_a?(Array)

        path = record_path(value)
        path.empty? ? value.to_s : path
      end

      # The fields a payload names: the JSON object itself, or the last
      # argument of a job class when it is a Hash.
      # @return [Hash{String => Object}]
      def self.fields(payload)
        json = Cast.json_hash(payload)
        return json unless own?(json)

        last = Cast.array(json[LIST_KEY]).last
        out = Cast.empty_hash
        return out unless last.is_a?(Hash)

        last.each { |key, value| out[key.to_s] = value unless RESERVED.include?(key.to_s) }
        out
      end

      # The arguments of a row as the jobs page shows them: the JSON without
      # what this format adds to it.
      # @return [String]
      def self.shown(payload)
        json = Cast.json_hash(payload)
        unless own?(json)
          return payload unless payload.include?("\"_aj_")

          return JSON.generate(plain(json))
        end

        Cast.array(json[LIST_KEY]).map { |value| JSON.generate(plain(value)) }.join(", ")
      end

      def self.plain(value)
        case value
        when Array then value.map { |each| plain(each) }
        when Hash then plain_hash(value)
        else value
        end
      end

      def self.plain_hash(hash)
        return hash[RECORD_KEY] if hash.key?(RECORD_KEY)
        return hash["value"] if hash.key?(TYPE_KEY) && hash.key?("value")

        out = Cast.empty_hash
        hash.each { |key, value| out[key.to_s] = plain(value) unless RESERVED.include?(key.to_s) }
        out
      end

      # A missing record, or text that is not what {.dump} writes, is a
      # DeserializationError. The database's own errors are raised as they
      # are, unlike in Rails: a busy database is no reason to discard a job.
      def self.load_safely(value)
        load(value)
      rescue Cybertrain::RecordNotFound, ArgumentError, TypeError, KeyError => e
        message = "Error while trying to deserialize arguments: #{e.message}"
        raise DeserializationError, message
      end

      def self.load(value)
        case value
        when Array then value.map { |each| load(each) }
        when Hash then load_hash(value)
        else value
        end
      end

      def self.load_hash(hash)
        return load_record(hash[RECORD_KEY].to_s) if hash.key?(RECORD_KEY)
        return load_typed(hash) if hash.key?(TYPE_KEY)

        symbols = Cast.array(hash[SYMBOLS_KEY]).map { |name| name.to_s }
        out = {}
        hash.each do |key, value|
          name = key.to_s
          next if name == SYMBOLS_KEY

          if symbols.include?(name)
            out[name.to_sym] = load(value)
          else
            out[name] = load(value)
          end
        end
        out
      end

      def self.load_record(gid)
        # A key that is a String may have a "/" of its own.
        parts = gid.delete_prefix(RECORD_PREFIX).split("/", 2)
        unless gid.start_with?(RECORD_PREFIX) && parts.size == 2
          message = "#{gid.inspect} is not a record of this application"
          raise ArgumentError, message
        end
        find_record(parts[0].to_s, parts[1].to_s)
      end

      def self.load_typed(hash)
        text = hash["value"].to_s
        type = hash[TYPE_KEY].to_s
        case type.delete_prefix(TYPES)
        when "SymbolSerializer" then text.to_sym
        when "TimeSerializer" then Time.iso8601(text)
        when "DateSerializer" then Date.iso8601(text)
        when "BigDecimalSerializer" then decimal(text)
        when "RangeSerializer" then Range.new(load(hash["begin"]), load(hash["end"]), hash["exclude_end"] == true)
        else
          message = "Serializer name #{type} is not known"
          raise ArgumentError, message
        end
      end

      # Takes the keywords off the end of `list`: the last argument when it is
      # a Hash of Symbol keys past the `required` positional ones and each key
      # is one of `names`, or any with `open` (`**options`).
      def self.take_keywords(list, required, names, open)
        last = list.last
        return keys unless list.size > required && last.is_a?(Hash) && !last.empty?

        last.each { |key, _| return keys unless key.is_a?(Symbol) && (open || names.include?(key.to_s)) }
        list.pop
        last
      end

      # Raises Ruby's ArgumentError unless `perform` takes `given` positional
      # arguments; `most` is -1 with a `*rest`.
      def self.check_count(given, least, most)
        return nil if given >= least && (most < 0 || given <= most)

        expected = least.to_s
        expected = "#{least}+" if most < 0
        expected = "#{least}..#{most}" if most > least
        message = "wrong number of arguments (given #{given}, expected #{expected})"
        raise ArgumentError, message
      end

      # A required keyword's value.
      def self.keyword(keywords, name)
        unless keywords.key?(name)
          message = "missing keyword: #{name.inspect}"
          raise ArgumentError, message
        end
        keywords[name]
      end
    end
  end
end
