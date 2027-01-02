# Cybertrain::CacheControl -- the Cache-Control an action builds up, from
# `response.cache_control`, `expires_in`, `no_store` and `fresh_when`
# (docs/design.md D271). The directives are joined and put over a header that
# was there before as Rails does it (ActionDispatch::Http::Cache::Response).
# Rails writes the header when the answer is sent; here each change writes it,
# so that it can be read at once, and a Cache-Control the action writes itself
# afterwards replaces all of it.
require "cybertrain/calendar_span"
require "cybertrain/http/response"
require "cybertrain/key"

module Cybertrain
  # The directives of a response's Cache-Control, from
  # `response.cache_control`: read, written and removed by name, as Rails'
  # Hash of them. The names are `:max_age`, `:public`, `:private`,
  # `:must_revalidate`, `:no_cache`, `:no_store`, `:must_understand`,
  # `:immutable`, `:stale_while_revalidate`, `:stale_if_error` and `:extras`,
  # a list of further directives as text.
  # @example
  #   response.cache_control.replace(private: true, no_store: true)
  #   response.cache_control[:public]   # => nil
  # @api public
  class CacheControl
    # The directives that hold seconds; the others are there or not.
    SECONDS = %w[max_age stale_while_revalidate stale_if_error].freeze
    FLAGS = %w[public private must_revalidate no_cache no_store must_understand immutable].freeze
    # What a directive given as nil or false counts as: it is not sent, and
    # takes the one of the header away.
    OFF = -1

    # @param response [Response] whose header it writes
    def initialize(response)
      @response = response
      # The header the action wrote itself, before the directives, and the
      # one this object wrote last.
      @given = ""
      @written = ""
      # Name => seconds, or 1 for a flag. Seeded: spikes/NOTES.md rule 9.
      @directives = { "" => 0 }
      @directives.delete("")
      @extras = Array.new(0) { "" }
      @revalidates = false
    end

    # @param name [Symbol, String]
    # @return [Integer, Boolean, Array<String>, nil] seconds, true, the
    #   `:extras`, or nil for a directive that is not there
    # @api public
    def [](name)
      key = CacheControl.name_of__cache(name)
      read_header__cache
      return @extras.empty? ? nil : @extras if key == "extras"

      amount = seconds_of__cache(key)
      return nil if amount == OFF

      SECONDS.include?(key) ? amount : true
    end

    # @param name [Symbol, String]
    # @param value [Integer, Boolean, Array<String>, nil]
    # @raise [ArgumentError] for a name that is no directive, or seconds that
    #   are no number
    # @api public
    def []=(name, value)
      read_header__cache
      set_directive__cache(name, value)
      write_header__cache
    end

    # Takes a directive back; one of a header the action wrote stays.
    # @param name [Symbol, String]
    # @return [Integer, Boolean, Array<String>, nil] what it was
    # @api public
    def delete(name)
      key = CacheControl.name_of__cache(name)
      was = self[key]
      if key == "extras"
        @extras = Array.new(0) { "" }
      else
        @directives.delete(key)
      end
      write_header__cache
      was
    end

    # @param others [Hash{Symbol => Object}]
    # @return [CacheControl] self
    # @api public
    def merge!(others)
      read_header__cache
      others.each { |name, value| set_directive__cache(name, value) }
      write_header__cache
      self
    end

    # These directives and no other.
    # @param others [Hash{Symbol => Object}]
    # @return [CacheControl] self
    # @api public
    def replace(others)
      read_header__cache
      drop_directives__cache
      others.each { |name, value| set_directive__cache(name, value) }
      write_header__cache
      self
    end

    # @return [CacheControl] self
    # @api public
    def clear
      read_header__cache
      drop_directives__cache
      write_header__cache
      self
    end

    # @param name [Symbol, String]
    # @return [Boolean]
    # @api public
    def key?(name) = !self[name].nil?

    # @return [Boolean]
    # @api public
    def empty?
      read_header__cache
      nothing_set__cache?
    end

    # @return [Boolean]
    # @api public
    def any? = !empty?

    # What {Controller#fresh_when} says: a copy is asked for again each time
    # unless something said how long it keeps. A public answer too
    # (`max-age=0, must-revalidate`), where Rails sends `public` alone and
    # leaves it to each cache to guess.
    # @api private
    def revalidate__cache(is_public)
      read_header__cache
      @revalidates = true if is_public
      write_header__cache
      return nil unless @written.empty?

      @written = "max-age=0, private, must-revalidate"
      @response.set_header("Cache-Control", @written)
      nil
    end

    # The directives of `header` with these over them.
    # @return [String]
    # @api private
    def merged__cache(header)
      whole = CacheControl.parsed__cache(@response, header)
      # A directive of the controller's says more than these two in a header.
      whole.put__cache("no_cache", OFF)
      whole.put__cache("no_store", OFF)
      @directives.each { |name, amount| whole.put__cache(name, amount) }
      own = @extras.dup
      whole.extras__cache.each { |extra| own << extra unless own.include?(extra) }
      whole.text__cache(own, @revalidates)
    end

    # @api private
    def put__cache(name, amount)
      @directives[name] = amount
      nil
    end

    # @api private
    def extras__cache = @extras

    # @api private
    def add_extra__cache(text)
      @extras << text
      nil
    end

    # As Rails joins them (merge_and_normalize_cache_control!).
    # @api private
    def text__cache(extras, revalidates)
      parts = Array.new(0) { "" }
      if on__cache?("no_store")
        parts << "private" if on__cache?("private")
        parts << "must-understand" if on__cache?("must_understand")
        parts << "no-store"
        return parts.join(", ")
      end
      if on__cache?("no_cache")
        parts << "public" if on__cache?("public")
        parts << "no-cache"
        extras.each { |extra| parts << extra }
        return parts.join(", ")
      end

      if revalidates && on__cache?("public") && !on__cache?("max_age")
        put__cache("max_age", 0)
        put__cache("must_revalidate", 1)
      end
      parts << "max-age=#{seconds_of__cache("max_age")}" if on__cache?("max_age")
      parts << (on__cache?("public") ? "public" : "private")
      parts << "must-revalidate" if on__cache?("must_revalidate")
      parts << "stale-while-revalidate=#{seconds_of__cache("stale_while_revalidate")}" if on__cache?("stale_while_revalidate")
      parts << "stale-if-error=#{seconds_of__cache("stale_if_error")}" if on__cache?("stale_if_error")
      parts << "immutable" if on__cache?("immutable")
      extras.each { |extra| parts << extra }
      parts.join(", ")
    end

    # The directives of a header's text; one that has no name here is an extra.
    # @api private
    def self.parsed__cache(response, header)
      out = CacheControl.new(response)
      header.split(",").each do |part|
        text = part.strip
        next if text.empty?

        cut = text.index("=")
        name = (cut.nil? ? text : text[0, cut].to_s).strip.downcase.tr("-", "_")
        if FLAGS.include?(name) && cut.nil?
          out.put__cache(name, 1)
        elsif SECONDS.include?(name) && !cut.nil? && text[cut + 1, text.size].to_s.strip.match?(/\A\d{1,18}\z/)
          out.put__cache(name, text[cut + 1, text.size].to_s.strip.to_i)
        else
          out.add_extra__cache(text)
        end
      end
      out
    end

    # @raise [ArgumentError] for a name that is no directive: Rails would
    #   send nothing for it
    # @api private
    def self.name_of__cache(name)
      key = Key.string_of(name).tr("-", "_")
      return key if key == "extras" || SECONDS.include?(key) || FLAGS.include?(key)

      message = "cache_control: #{key.inspect} is not a directive it knows (#{(SECONDS + FLAGS).join(", ")}): " \
                "give it as text, extras: [\"s-maxage=60\"]"
      raise ArgumentError, message
    end

    # @api private
    def self.seconds__cache(name, value)
      case value
      when nil, false then return OFF
      when Integer then return value < 0 ? 0 : value.to_i
      when Float then return value < 0 ? 0 : value.to_i
      when CalendarSpan then return value.to_i
      when String then return value.to_i if value.match?(/\A\d{1,18}\z/)
      end
      message = "cache_control #{name}: takes seconds (60, 5.minutes), not #{value.inspect}"
      raise ArgumentError, message
    end

    # @api private
    def self.flag__cache(value)
      case value
      when nil, false then OFF
      else 1
      end
    end

    # @api private
    def self.extras_of__cache(value)
      out = Array.new(0) { "" }
      case value
      when nil, false then return out
      when Array then value.each { |extra| out << CacheControl.extra__cache("#{extra}") }
      else out << CacheControl.extra__cache("#{value}")
      end
      out
    end

    # A directive's text.
    # @raise [ArgumentError] on a CR or LF, at the line that gives it
    # @api private
    def self.extra__cache(text)
      return text unless text.include?("\r") || text.include?("\n")

      raise ArgumentError, "header Cache-Control must not contain CR or LF"
    end

    def inspect = "#<Cybertrain::CacheControl #{@response.header("Cache-Control").to_s.inspect}>"

    private

    # A header that is not the one written here is the action's own, written
    # since: it stands for everything said before.
    def read_header__cache
      now = @response.header("Cache-Control").to_s
      return nil if now == @written

      @given = now
      @written = now
      drop_directives__cache
      nil
    end

    def write_header__cache
      text = nothing_set__cache? ? @given : merged__cache(@given)
      @written = text
      if text.empty?
        @response.drop_header("Cache-Control")
      else
        @response.set_header("Cache-Control", text)
      end
      nil
    end

    def nothing_set__cache? = @directives.empty? && @extras.empty?

    def set_directive__cache(name, value)
      key = CacheControl.name_of__cache(name)
      if key == "extras"
        @extras = CacheControl.extras_of__cache(value)
      else
        in_seconds = SECONDS.include?(key)
        @directives[key] = in_seconds ? CacheControl.seconds__cache(key, value) : CacheControl.flag__cache(value)
      end
      nil
    end

    def drop_directives__cache
      @directives.clear
      @extras = Array.new(0) { "" }
      @revalidates = false
      nil
    end

    def on__cache?(name) = seconds_of__cache(name) != OFF

    def seconds_of__cache(name)
      amount = @directives[name]
      amount.nil? ? OFF : amount
    end
  end

  class Response
    # What the action says of caching, by directive ({CacheControl}). Of this
    # and `headers["Cache-Control"] = "..."` the last one written counts; a
    # directive set after the header is put into it.
    # @example
    #   response.cache_control[:public] = true
    # @return [CacheControl]
    # @api public
    def cache_control
      @cache_control ||= CacheControl.new(self)
    end
  end
end
