# What form_with, form_for and form_tag (cybertrain/template/form_helpers.rb)
# are given, and the attributes they write from it.
require "cybertrain/cast"
require "cybertrain/html"
require "cybertrain/http/header_name"

module Cybertrain
  module Template
    # The options of a form, read in the order they apply in: what the form
    # reads itself, and its attributes.
    # @api private
    class FormParts
      # What form_with and form_for read on their own.
      OWN = %w[model scope url format html local remote namespace index as skip_enforcing_utf8].freeze

      # form_token: nil for the session's. nowhere: whether the form has no address.
      attr_accessor :form_verb, :form_token, :file_form, :remote_form
      attr_reader :nowhere, :utf8_mark

      def initialize(options)
        @form_verb = nil
        @form_token = nil
        @file_form = nil
        @remote_form = nil
        @nowhere = false
        @utf8_mark = nil
        @attrs = Cast.empty_hash
        options.each { |key, value| read_option("#{key}", value) unless OWN.include?(key) }
        @utf8_mark = !options["skip_enforcing_utf8"] unless options["skip_enforcing_utf8"].nil?
      end

      # `html:`, and the options of form_tag.
      def read_html(options)
        options.each do |key, value|
          if key == "remote" then @remote_form = true if value
          else read_option("#{key}", value)
          end
        end
        nil
      end

      # The id and the class that form_for gives, which only html: replaces.
      def names!(names)
        names.each { |key, value| @attrs[key] = value }
        nil
      end

      # The id given so far.
      def named_id = @attrs["id"]

      # The attributes' HTML. The form writes action, method and
      # accept-charset, in any case of their letters.
      def attributes_html
        buf = +""
        @attrs.each do |key, value|
          name = "#{key}"
          lower = "#{HeaderName.lower(name)}"
          case lower
          when "action", "method", "accept-charset" then nil
          when "enctype" then buf << Html.attribute_html(name, value) unless @file_form
          when "data-remote" then buf << Html.attribute_html(name, value) unless @remote_form
          when "data" then buf << Html.attribute_html(name, @remote_form ? Helpers.without_data_remote(value) : value)
          else buf << Html.attribute_html(name, value)
          end
        end
        buf << " enctype=\"multipart/form-data\"" if @file_form
        buf << " data-remote=\"true\"" if @remote_form
        buf
      end

      private

      def read_option(name, value)
        case name
        when "method" then @form_verb = value
        when "multipart" then @file_form = value
        when "authenticity_token" then @form_token = value
        when "enforce_utf8" then @utf8_mark = value
        when "action" then @nowhere = !value && !value.nil?
        else @attrs[name] = value
        end
      end
    end
  end
end
