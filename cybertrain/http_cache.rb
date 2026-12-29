# Cybertrain::HttpCache -- what a response tells a cache, and whether the
# client's copy is still good: the validators (ETag, Last-Modified), the
# Cache-Control beside them, the freshness decision of a conditional GET
# (RFC 9110 section 13) and `Vary: Accept`.
#
# Controller is the facade (`fresh_when`, `stale?`, `expires_in`, and the
# Vary it adds when it renders, D159); it hands its request and response here
# and answers the 304 itself. Nothing in this file names a controller, a
# callback or a template (docs/design.md D70). What an ETag stands for is
# EtagKey's (cybertrain/etag_key.rb).
#
# Module functions over a Request and a Response, with names of this
# module's own (spikes/NOTES.md rules 10, 34, 41).
require "digest"
require "cybertrain/cache_control"
require "cybertrain/clock"
require "cybertrain/http/request"
require "cybertrain/key"
require "cybertrain/request_format"

module Cybertrain
  # @api private
  module HttpCache
    # Sets the ETag and Last-Modified headers of fresh_when and stale?.
    # @param request [Request]
    # @param response [Response]
    # @param key [String] the text the ETag stands for, "" for no ETag
    # @param strong [Boolean] an ETag without `W/`
    # @param build [String] the build digest, "" to leave it out
    # @param stamp [Integer] the Last-Modified in epoch seconds, -1 for none
    # @param html_fallback [Boolean] whether the request, of another format,
    #   is also answered in HTML when the action has nothing for its own
    #   (Rendering.accepts_html?, which the caller asks: this file names
    #   no template)
    # @return [nil]
    def self.set_validators(request, response, key, strong, build, stamp, html_fallback)
      unless key.empty?
        # The representation and the build digest too (see
        # Controller#fresh_when): "\0" never occurs in a format or a hex
        # digest, so the parts cannot run together.
        keyed = "#{key}\0#{representation(request.format_symbol__request, html_fallback)}\0#{build}"
        tag = "\"#{Digest::SHA256.hexdigest(keyed).byteslice(0, 32)}\""
        response.set_header("ETag", strong ? tag : "W/#{tag}")
      end
      response.set_header("Last-Modified", Request.http_date(Time.at(stamp).utc)) if stamp >= 0
      nil
    end

    # Whether the request's validators say the client's copy of the
    # response (its ETag and Last-Modified, set by {.set_validators}) is
    # current: RFC 9110 section 13.1.2 and 13.1.3 for GET and HEAD: a
    # non-empty If-None-Match decides alone and If-Modified-Since is
    # ignored; without one, a parseable If-Modified-Since decides. An
    # If-None-Match that lists `*` matches whatever the response is, with
    # or without an ETag (a response validated by date only has none);
    # any other entry needs the response's ETag to match.
    # @param request [Request]
    # @param response [Response]
    # @return [Boolean]
    def self.validators_fresh?(request, response)
      return false unless request.get? || request.head?

      since = Request.parse_http_date(request.header("If-Modified-Since").to_s)
      none_match = request.header("If-None-Match").to_s
      unless none_match.empty?
        return true if any_listed?(none_match)

        return etag_listed?(none_match, response.header("ETag").to_s)
      end
      return false if since < 0

      stamp = Request.parse_http_date(response.header("Last-Modified").to_s)
      stamp >= 0 && stamp <= since
    end

    # What expires_in says: its options are the directives, any other name one
    # more of them, as text (`"s-maxage": 60`). A Date too, which a cache
    # counts the age from.
    # @param response [Response]
    # @param seconds [Integer]
    # @param options [Hash{Symbol, String => Object}]
    # @return [nil]
    def self.lifetime(response, seconds, options)
      said = { "max_age" => [seconds, nil, true][0], "public" => nil, "must_revalidate" => nil,
               "stale_while_revalidate" => nil, "stale_if_error" => nil, "immutable" => nil }
      extras = Array.new(0) { "" }
      options.each do |key, value|
        name = Key.string_of(key)
        if name == "private"
          next
        elsif name != "max_age" && said.key?(name)
          said[name] = value
        else
          extras << "#{name}=#{value}"
        end
      end
      control = response.cache_control
      control.delete(:no_store)
      control.merge!(said)
      control[:extras] = extras
      response.set_header("Date", Request.http_date(Clock.now)) if response.header("Date").nil?
      nil
    end

    # `Vary: Accept` on a response whose format came from the Accept header
    # (the path has no extension, and the request sent one): one URL answers
    # HTML, JSON or a Turbo Stream by Accept, so a cache must key on it, or
    # a browser hands a cached HTML page to a later fetch for JSON (Rails'
    # should_apply_vary_header?, which `render` asks). Added to a Vary the
    # action set, unless that already lists Accept or is `*`; the controller
    # calls it where it renders, so an after_action can still drop it
    # (docs/design.md D159).
    # @param request [Request]
    # @param response [Response]
    # @return [nil]
    def self.add_vary_accept(request, response)
      return nil unless request.format_extension.empty?
      return nil if request.header("Accept").to_s.empty?

      vary = response.header("Vary").to_s
      if vary.strip.empty?
        response.set_header("Vary", "Accept")
      elsif !vary_lists_accept?(vary)
        response.set_header("Vary", "#{vary}, Accept")
      end
      nil
    end

    # Whether a Vary value already covers Accept (lists it, in any case,
    # or is `*`).
    # @param vary [String]
    # @return [Boolean]
    def self.vary_lists_accept?(vary)
      vary.split(",").each do |item|
        name = item.strip.downcase
        return true if name == "accept" || name == "*"
      end
      false
    end

    # What a request's ETag is keyed on beside the key: its format, and
    # "+html" when the answer may be the HTML one instead (the format came
    # from an Accept that also offers HTML). Which of the two the action
    # sends is not known when fresh_when runs, so the two kinds of request
    # get validators of their own: "json+html" may be answered with a
    # page, "json" never is, and an ETag of the first must not turn the
    # second's 406 into a 304. "+" occurs in no format's name.
    # @param format [Symbol]
    # @param html_fallback [Boolean]
    # @return [String]
    def self.representation(format, html_fallback)
      html_fallback ? "#{format}+html" : "#{format}"
    end

    # Whether the If-None-Match list is, or has an entry, `*`: an entry
    # that is the asterisk alone, outside quotes. A comma or an asterisk
    # inside a quoted entity-tag (`"a,*,b"` is one tag: RFC 9110 8.8.3
    # allows both characters there) is part of that tag, so the list is
    # walked byte by byte rather than split on commas. Read through a
    # fresh local (NOTES rule 62).
    def self.any_listed?(list)
      text = list.to_s
      n = text.bytesize
      quoted = false
      star = false
      other = false
      i = 0
      while i < n
        b = text.getbyte(i).to_i
        if b == 34 # "
          quoted = !quoted
          other = true
        elsif quoted
          # inside an entity-tag: nothing here is list syntax
        elsif b == 44 # ,
          return true if star && !other

          star = false
          other = false
        elsif b == 42 # *
          other = true if star
          star = true
        elsif b != 32 && b != 9
          other = true
        end
        i += 1
      end
      star && !other
    end

    # Whether the If-None-Match list names `tag` (weak comparison: a W/
    # prefix is ignored). `*` is {.any_listed?}'s.
    def self.etag_listed?(list, tag)
      return false if tag.empty?

      want = strip_weak(tag)
      list.split(",").each do |item|
        return true if strip_weak(item.strip) == want
      end
      false
    end

    def self.strip_weak(tag)
      tag.start_with?("W/") ? tag.byteslice(2, tag.bytesize - 2).to_s : tag
    end
  end
end
