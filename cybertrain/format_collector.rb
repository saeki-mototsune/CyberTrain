require "cybertrain/http/response"
require "cybertrain/mime_type"
require "cybertrain/request_format"

module Cybertrain
  # What {Controller#respond_to} yields: one method per format, each a
  # declaration that this action answers it.
  #
  #     respond_to do |format|
  #       format.html
  #       format.json { render json: @article.as_json }
  #       format.turbo_stream
  #     end
  #
  # The request's format is known before the action runs, so the first
  # declaration that matches it runs its block at once, as it is declared;
  # the declarations after it do nothing. No block is ever stored (spikes/
  # NOTES.md rule 88). A declaration without a block leaves the render to
  # {Controller#respond_to}: the action's template for that format. When
  # nothing matched, respond_to answers `406 Not Acceptable`.
  #
  # A format the application registers itself (`Mime::Type.register`) is not
  # to be had: the list is Rails' own, and gen refuses any other name.
  #
  # `any` matches whatever format the request has, if no declaration before
  # it matched; not a format whose extension is unregistered (`:unknown`,
  # see {Request#format}), which only 406 answers, as in Rails.
  # @api public
  class FormatCollector
    # @param format [Symbol] the request's format ({Request#format})
    # @param response [Response, nil] whose Content-Type a match sets
    def initialize(format, response = nil)
      @format = format
      @response = response
      @matched_format = :none
      @matched_without_block = false
    end

    # The Content-Type a match of the format sets, "" for none.
    # @api private
    def self.type_of__respond(format)
      return "" if format == :none || format == :unknown || format == :html || format == :turbo_stream

      type = Request.mime_type(format)
      return type unless type == "application/octet-stream"

      type = MimeType.string_of(format)
      type.start_with?("text/") || format == :yaml ? "#{type}; charset=utf-8" : type
    end

    # Whether a browser runs a script in the type of the format, so that
    # `render plain: params[:q]` must not be sent with it.
    # @api private
    def self.scripted__respond?(format)
      format == :xml || format == :svg || format == :rss || format == :atom
    end

    # @yield runs when the request asks for HTML
    # @return [FormatVariants]
    # @api public
    def html(&block) = arm(:html, block)

    # @yield runs when the request asks for JSON
    # @return [FormatVariants]
    # @api public
    def json(&block) = arm(:json, block)

    # @yield runs when the request asks for a Turbo Stream
    # @return [FormatVariants]
    # @api public
    def turbo_stream(&block) = arm(:turbo_stream, block)

    # @yield runs when the request asks for CSV
    # @return [FormatVariants]
    # @api public
    def csv(&block) = arm(:csv, block)

    # @yield runs when the request asks for XML
    # @return [FormatVariants]
    # @api public
    def xml(&block) = arm(:xml, block)

    # @yield runs when the request asks for plain text (`.txt`, `.text`)
    # @return [FormatVariants]
    # @api public
    def text(&block) = arm(:text, block)

    # @yield runs when the request asks for JavaScript (`.js`)
    # @return [FormatVariants]
    # @api public
    def js(&block) = arm(:js, block)

    # The other registered formats, asked for by their extension
    # (`/reports/3.pdf`); Request.format_for_extension has the list.
    # @yield runs when the request asks for it
    # @return [FormatVariants]
    # @api public
    def css(&block) = arm(:css, block)
    def ics(&block) = arm(:ics, block)
    def vcf(&block) = arm(:vcf, block)
    def vtt(&block) = arm(:vtt, block)
    def md(&block) = arm(:md, block)
    def png(&block) = arm(:png, block)
    def jpeg(&block) = arm(:jpeg, block)
    def gif(&block) = arm(:gif, block)
    def bmp(&block) = arm(:bmp, block)
    def tiff(&block) = arm(:tiff, block)
    def svg(&block) = arm(:svg, block)
    def webp(&block) = arm(:webp, block)
    def mpeg(&block) = arm(:mpeg, block)
    def mp3(&block) = arm(:mp3, block)
    def ogg(&block) = arm(:ogg, block)
    def m4a(&block) = arm(:m4a, block)
    def webm(&block) = arm(:webm, block)
    def mp4(&block) = arm(:mp4, block)
    def otf(&block) = arm(:otf, block)
    def ttf(&block) = arm(:ttf, block)
    def woff(&block) = arm(:woff, block)
    def woff2(&block) = arm(:woff2, block)
    def rss(&block) = arm(:rss, block)
    def atom(&block) = arm(:atom, block)
    def yaml(&block) = arm(:yaml, block)
    def multipart_form(&block) = arm(:multipart_form, block)
    def url_encoded_form(&block) = arm(:url_encoded_form, block)
    def pdf(&block) = arm(:pdf, block)
    def zip(&block) = arm(:zip, block)
    def gzip(&block) = arm(:gzip, block)

    # With names, each of them as if declared by itself
    # (`format.any(:html, :js) { ... }`); without, any registered format that
    # no declaration before it matched.
    # @param types [Array<Symbol>]
    # @yield runs for a format that matches
    # @return [FormatVariants]
    # @raise [ArgumentError] for a name that is no registered format
    # @api public
    def any(*types, &block)
      types.each do |type|
        unless type.is_a?(Symbol) && !MimeType.string_of(type).empty?
          raise ArgumentError, "respond_to: #{type.inspect} is not a format CyberTrain knows"
        end

        arm(type, block)
      end
      return FormatVariants::REFUSED if !types.empty? || @matched_format != :none || @format == :unknown

      @matched_format = @format
      run__respond(block)
    end

    # {#any}, by Rails' other name for it.
    # @api public
    def all(*types, &block) = any(*types, &block)

    # The format whose declaration matched, `:none` until one did.
    # @return [Symbol]
    # @api public
    def matched_format
      @matched_format
    end

    # Whether the matching declaration came without a block (the action's
    # template for that format is then rendered).
    # @return [Boolean]
    # @api public
    def matched_without_block?
      @matched_without_block
    end

    private

    def arm(format, block)
      return FormatVariants::REFUSED unless @matched_format == :none && format == @format

      @matched_format = format
      type__respond(format)
      run__respond(block)
    end

    def run__respond(block)
      if block.nil?
        @matched_without_block = true
      else
        block.call
      end
      FormatVariants::REFUSED
    end

    # The format's type is the response's, whatever the block renders, as in
    # Rails. Not for the two formats a browser reads as HTML: their templates
    # name the type themselves, and `render plain: params[:q]` in one of them
    # must stay plain text. So it does in XML and SVG ({.scripted__respond?}),
    # whose type is that of everything else: Controller#render takes it off.
    def type__respond(format)
      response = @response
      type = FormatCollector.type_of__respond(format)
      return nil if response.nil? || type.empty? || !response.content_type.nil?

      response.set_header("Content-Type", type)
      nil
    end
  end

  # What a format's declaration answers: `format.html.phone`, a template
  # variant in Rails, is refused.
  # @api private
  class FormatVariants
    def phone(&block) = Request.refuse_variants
    def tablet(&block) = Request.refuse_variants
    def desktop(&block) = Request.refuse_variants
    def none(&block) = Request.refuse_variants
    def any(*names, &block) = Request.refuse_variants
    REFUSED = FormatVariants.new
  end
end
