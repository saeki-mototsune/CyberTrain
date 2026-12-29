# Cybertrain::RenderOptions -- the arguments of `render`, read once: which
# one of the things to render was given, and its options (docs/design.md
# D271). Controller#render fills it and answers by it.
require "cybertrain/cast"
require "cybertrain/html"
require "cybertrain/key"
require "cybertrain/mime_type"
require "cybertrain/model"
require "cybertrain/relation"

module Cybertrain
  # @api private
  class RenderOptions
    # The default of an option for which nil means something (`json: nil` is
    # `null`, `layout: nil` no layout). A Symbol that nothing writes, boxed as
    # Controller::DEFAULT_STATUS is, so that the parameter takes any value.
    NONE = [:"not given", nil, "", 0, true][0]
    # nil, boxed the same way: the default of the other options.
    UNSET = [nil, "", :a, [:a], { a: 1 }][0]

    # @param value [Object]
    # @return [Boolean] whether the caller wrote the option
    def self.given?(value)
      case value
      when Symbol then value != :"not given"
      else true
      end
    end

    # The kind of thing to render, :template for none, and its value.
    # @return [Symbol]
    attr_reader :render_kind
    # @return [Object, nil]
    attr_reader :render_value
    # @return [Array<Symbol>] the formats asked for, the first wanted most
    attr_reader :render_formats
    # @return [String] `as:` and `spacer_template:`, "" for none
    attr_reader :render_as, :render_spacer

    def initialize
      @render_kind = :template
      @render_value = [nil, "", 0][0]
      @render_formats = Array.new(0) { :html }
      @given_names = Array.new(0) { "" }
      @render_list = false
      @render_items = []
      @render_with_object = false
      @render_object = [nil, "", 0][0]
      @render_as = ""
      @render_spacer = ""
    end

    # The positional argument: a template's name, or a record or a list of
    # them, whose partials are rendered. nil is no argument, as in Rails.
    def first_argument(value)
      case value
      when nil then nil
      when Model, Relation, Array then choose(:partial, value, "a record")
      when String, Symbol, SafeString then choose(:template, value, "a template")
      else
        message = "render takes a template's name, a record or a list of records, not #{value.class.name}"
        raise ArgumentError, message
      end
      nil
    end

    # Notes that `name:` was given, unless it was not.
    def option(kind, value, name)
      choose(kind, value, "#{name}:") if RenderOptions.given?(value)
      nil
    end

    def choose(kind, value, shown)
      @render_kind = kind
      @render_value = value
      @given_names << shown
      nil
    end

    # @raise [ArgumentError] when more than one thing to render was given
    def one_only!
      return nil if @given_names.size < 2

      message = "render takes one of a template, action:, template:, partial:, plain:, html:, json:, xml:, js:, " \
                "body: and turbo_stream:, got #{@given_names.join(" and ")}"
      raise ArgumentError, message
    end

    # @param value [Symbol, Array<Symbol>, nil]
    # @raise [ArgumentError] for a name that is no format
    def formats=(value)
      case value
      when nil then nil
      when Array then value.each { |name| add_format(name) }
      else add_format(value)
      end
    end

    def add_format(name)
      case name
      when Symbol
        unless MimeType.string_of(name).empty?
          @render_formats << name
          return nil
        end
      end
      raise ArgumentError, "render formats: #{name.inspect} is not a format CyberTrain knows"
    end

    # The template's name, `action` when none was given: `template: "show"`
    # names a file of app/views itself.
    # @return [String]
    def template_name(action)
      value = @render_value
      return action if value.nil?

      name = Key.string_of(value)
      @render_kind == :path && !name.include?("/") ? "/#{name}" : name
    end

    # @param layout [Object] {Controller#render}'s
    # @raise [ArgumentError] when it names one, which only a template and
    #   `html:` go into
    def no_layout!(layout)
      case layout
      when Symbol then return nil unless RenderOptions.given?(layout)
      when String then nil
      else return nil
      end
      raise ArgumentError, "render #{@given_names.join} takes no layout: render a template, or html: with layout:"
    end

    # @param value [Array, Relation, nil] `collection:`
    def collection=(value)
      @render_list = RenderOptions.given?(value)
      @render_items = RenderOptions.records_of(value) if @render_list
    end

    # @param value [Object] `object:`
    def object=(value)
      @render_with_object = RenderOptions.given?(value)
      @render_object = value if @render_with_object
    end

    # @param value [Symbol, String, nil] `as:`
    def local_name=(value)
      @render_as = value.nil? ? "" : Key.string_of(value)
    end

    # @param value [String, nil] `spacer_template:`
    def spacer=(value)
      @render_spacer = value.nil? ? "" : Key.string_of(value)
    end

    # Whether the partial is for each of `collection:`.
    def list? = @render_list

    # Whether the thing to render is a record or a list of them.
    # @return [Boolean]
    def records?
      case @render_value
      when String, Symbol, SafeString then false
      else true
      end
    end

    # `partial: nil` is a record that was not found: no empty page for it.
    # @raise [ArgumentError] for nil
    def partial_given!
      return nil unless @render_value.nil?

      raise ArgumentError, "render partial: is nil: give a partial's name, a record or a list of records"
    end

    # The keywords of a template's `render partial:, collection:`.
    # @param extension [String] ".json.erb" for another format than HTML
    # @return [Hash{String => Object}]
    def collection_call(name, locals, extension)
      call = Cast.empty_hash
      call["partial"] = "#{name}#{extension}"
      call["collection"] = @render_items
      call["locals"] = locals
      call["as"] = @render_as.empty? ? name.split("/").last.to_s : @render_as
      call["spacer_template"] = "#{@render_spacer}#{extension}" unless @render_spacer.empty?
      call
    end

    # The locals with `object:` among them, under the partial's name or `as:`.
    def object_locals(name, locals)
      return locals unless @render_with_object

      out = Cast.empty_hash
      locals.each { |key, value| out[Key.string_of(key)] = value }
      out[@render_as.empty? ? name.split("/").last.to_s : @render_as] = @render_object
      out
    end

    # The options of Rails' render that have no counterpart here, each with
    # what to write instead.
    REFUSED = {
      "inline" => "put the template in a file under app/views and name it, or give the text to html: or plain:",
      "file" => "give the text of the file to html:, plain: or body: (File.read), or send it with send_data",
      "variants" => "name the template to render: render :show_phone",
      "callback" => "answer JSON, and let the other site read it with a CORS header instead of JSONP",
      "nothing" => "write head :ok"
    }

    # @raise [ArgumentError] when the option was given
    def self.refuse(name, value)
      return nil unless RenderOptions.given?(value)

      raise ArgumentError, "render #{name}: is not supported: #{REFUSED[name]}"
    end

    # A list to render a partial for: a relation is loaded, nil is an empty
    # list.
    # @return [Array<Object>]
    def self.records_of(value)
      case value
      when nil then return []
      when Relation then return value.to_a
      when Array then return value
      end
      raise ArgumentError, "render collection: takes a list or a relation, not #{value.class.name}"
    end

    # The text of `xml:` or `js:`, or what an object's own to_xml or to_js
    # answers.
    # @return [String]
    def self.text_only(name, value)
      case value
      when nil then return ""
      when SafeString then return value.to_s
      when String then return value
      end
      if name == "xml"
        return "#{value.to_xml}" if value.respond_to?(:to_xml)
      elsif value.respond_to?(:to_js)
        return "#{value.to_js}"
      end
      raise ArgumentError, "render #{name}: takes the text as a String, not #{value.class.name} (it has no to_#{name})"
    end
  end
end
