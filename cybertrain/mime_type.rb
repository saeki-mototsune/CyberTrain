# Cybertrain::MimeType -- what Request#format, #formats and
# #content_mime_type answer: Rails' Mime::Type with its fixed table
# (actionpack/lib/action_dispatch/http/mime_types.rb), turbo-rails' type
# included (docs/design.md D266).
module Cybertrain
  # A format: `json?` and the like, compared with a Symbol or a MIME type,
  # and its MIME type as text.
  # @example
  #   request.format.json?          # => true for GET /articles/3.json
  #   request.format == :json       # the same
  #   request.format.to_s           # => "application/json"
  # @api public
  class MimeType
    # @param symbol [Symbol] a name of the table, `:unknown` for any other
    # @param string [String] the MIME type, `""` for none
    # @api private
    def initialize(symbol, string)
      @symbol = symbol
      @string = string
    end

    # The format as a Symbol, nil for one that is not registered.
    # @return [Symbol, nil]
    # @api public
    def to_sym = symbol

    # @return [Symbol, nil] {#to_sym}
    # @api public
    def symbol = @symbol == :unknown ? nil : @symbol

    # The name in the table, `:unknown` included.
    # @api private
    def table_name = @symbol

    # Whether it is no format at all: that of an extension nothing registered
    # (Rails' Mime::NullType, which answers so too).
    # @return [Boolean]
    # @api public
    def nil? = @symbol == :unknown && @string.empty?

    # @return [Symbol, nil] {#symbol}
    # @api public
    def ref = symbol

    # The MIME type, without a charset; `""` for the format of an extension
    # that is not registered.
    # @return [String]
    # @api public
    def to_s = @string

    # {#to_s}, so that it goes where a String is taken (`"x-" + format`).
    # @return [String]
    # @api public
    def to_str = @string

    # @param other [Symbol, String, MimeType] a format's name, or a MIME type
    #   (a synonym too: `text/xml` is `:xml`)
    # @return [Boolean]
    # @api public
    def ==(other)
      case other
      when Symbol then @symbol == other
      when String
        return false if other.empty?

        text = other.downcase
        text == @string || text == @symbol.name || (@symbol != :unknown && MimeType.symbol_of(text) == @symbol)
      when MimeType then other.table_name == @symbol && other.to_s == @string
      else false
      end
    end

    def !=(other) = !(self == other)

    # As a Hash key and for uniq: another object of the same type.
    # @return [Boolean]
    # @api public
    def eql?(other)
      other.is_a?(MimeType) && other.table_name == @symbol && other.to_s == @string
    end

    # @return [Integer]
    # @api public
    def hash = @string.hash

    def inspect = "#<Cybertrain::MimeType #{@symbol.inspect} #{@string.inspect}>"

    # Whether the format is HTML; true for a Turbo Stream too, whose MIME
    # type says html (as in Rails).
    # @return [Boolean]
    # @api public
    def html? = @symbol == :html || @string.include?("html")

    # One predicate a format of the table.
    # @return [Boolean]
    # @api public
    def text? = @symbol == :text
    def js? = @symbol == :js
    def css? = @symbol == :css
    def ics? = @symbol == :ics
    def csv? = @symbol == :csv
    def vcf? = @symbol == :vcf
    def vtt? = @symbol == :vtt
    def md? = @symbol == :md
    def png? = @symbol == :png
    def jpeg? = @symbol == :jpeg
    def gif? = @symbol == :gif
    def bmp? = @symbol == :bmp
    def tiff? = @symbol == :tiff
    def svg? = @symbol == :svg
    def webp? = @symbol == :webp
    def mpeg? = @symbol == :mpeg
    def mp3? = @symbol == :mp3
    def ogg? = @symbol == :ogg
    def m4a? = @symbol == :m4a
    def webm? = @symbol == :webm
    def mp4? = @symbol == :mp4
    def otf? = @symbol == :otf
    def ttf? = @symbol == :ttf
    def woff? = @symbol == :woff
    def woff2? = @symbol == :woff2
    def xml? = @symbol == :xml
    def rss? = @symbol == :rss
    def atom? = @symbol == :atom
    def yaml? = @symbol == :yaml
    def multipart_form? = @symbol == :multipart_form
    def url_encoded_form? = @symbol == :url_encoded_form
    def json? = @symbol == :json
    def pdf? = @symbol == :pdf
    def zip? = @symbol == :zip
    def gzip? = @symbol == :gzip
    def turbo_stream? = @symbol == :turbo_stream

    # The type of a format's name, `:unknown`'s for one not in the table.
    # @api private
    def self.of_symbol(symbol) = MimeType.new(symbol, MimeType.string_of(symbol))

    # The type of a MIME type's text, `application/x-own` one that is not in
    # the table.
    # @api private
    def self.of_string(string)
      symbol = MimeType.symbol_of(string)
      MimeType.new(symbol, symbol == :unknown ? string : MimeType.string_of(symbol))
    end

    # The MIME type of a format's name, `""` for one not in the table.
    def self.string_of(symbol)
      case symbol
      when :html then "text/html"
      when :text then "text/plain"
      when :js then "text/javascript"
      when :css then "text/css"
      when :ics then "text/calendar"
      when :csv then "text/csv"
      when :vcf then "text/vcard"
      when :vtt then "text/vtt"
      when :md then "text/markdown"
      when :png then "image/png"
      when :jpeg then "image/jpeg"
      when :gif then "image/gif"
      when :bmp then "image/bmp"
      when :tiff then "image/tiff"
      when :svg then "image/svg+xml"
      when :webp then "image/webp"
      when :mpeg then "video/mpeg"
      when :mp3 then "audio/mpeg"
      when :ogg then "audio/ogg"
      when :m4a then "audio/aac"
      when :webm then "video/webm"
      when :mp4 then "video/mp4"
      when :otf then "font/otf"
      when :ttf then "font/ttf"
      when :woff then "font/woff"
      when :woff2 then "font/woff2"
      when :xml then "application/xml"
      when :rss then "application/rss+xml"
      when :atom then "application/atom+xml"
      when :yaml then "application/x-yaml"
      when :multipart_form then "multipart/form-data"
      when :url_encoded_form then "application/x-www-form-urlencoded"
      when :json then "application/json"
      when :pdf then "application/pdf"
      when :zip then "application/zip"
      when :gzip then "application/gzip"
      when :turbo_stream then "text/vnd.turbo-stream.html"
      else ""
      end
    end

    # The format's name of a MIME type or a synonym of one, `:unknown` for
    # any other: a fixed table, so request text never becomes a Symbol.
    def self.symbol_of(string)
      case string
      when "text/html", "application/xhtml+xml" then :html
      when "text/plain" then :text
      when "text/javascript", "application/javascript", "application/x-javascript" then :js
      when "text/css" then :css
      when "text/calendar" then :ics
      when "text/csv" then :csv
      when "text/vcard" then :vcf
      when "text/vtt" then :vtt
      when "text/markdown" then :md
      when "image/png" then :png
      when "image/jpeg" then :jpeg
      when "image/gif" then :gif
      when "image/bmp" then :bmp
      when "image/tiff" then :tiff
      when "image/svg+xml" then :svg
      when "image/webp" then :webp
      when "video/mpeg" then :mpeg
      when "audio/mpeg" then :mp3
      when "audio/ogg" then :ogg
      when "audio/aac", "audio/mp4" then :m4a
      when "video/webm" then :webm
      when "video/mp4" then :mp4
      when "font/otf" then :otf
      when "font/ttf" then :ttf
      when "font/woff" then :woff
      when "font/woff2" then :woff2
      when "application/xml", "text/xml", "application/x-xml" then :xml
      when "application/rss+xml" then :rss
      when "application/atom+xml" then :atom
      when "application/x-yaml", "text/yaml" then :yaml
      when "multipart/form-data" then :multipart_form
      when "application/x-www-form-urlencoded" then :url_encoded_form
      when "application/json", "text/x-json", "application/jsonrequest", "application/problem+json" then :json
      when "application/pdf" then :pdf
      when "application/zip" then :zip
      when "application/gzip", "application/x-gzip" then :gzip
      when "text/vnd.turbo-stream.html" then :turbo_stream
      else :unknown
      end
    end
  end
end
