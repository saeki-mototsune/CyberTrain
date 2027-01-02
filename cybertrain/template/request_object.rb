# What a template's `request`, `response` and `controller` answer: a fixed
# list of their readers, each dispatched by name (Spinel has no `send`). The
# rest of the three, and all that writes, is the controller's.
require "cybertrain/http/request"
require "cybertrain/http/response"
require "cybertrain/template/engine"
require "cybertrain/template/helper_object"

module Cybertrain
  module Template
    # The base of the three: a reader takes no arguments.
    # @api private
    class ReaderObject < HelperObject
      def helper_object_call(name_sym, args, kwargs)
        found = reader_value(name_sym)
        return found if args.empty? && kwargs.empty?

        raise ArgumentError, "'#{name_sym}' takes no arguments here"
      end

      # @raise [UnknownCall] for a name that is none of the readers
      def reader_value(name_sym) = undefined_reader!(name_sym)

      def undefined_reader!(name_sym)
        raise UnknownCall, "undefined method '#{name_sym}' for #{self.class.name}"
      end
    end

    # `request` in a template.
    # @api private
    class RequestObject < ReaderObject
      def initialize(request)
        @request = request
      end

      def reader_value(name_sym)
        r = @request
        case name_sym
        when :path then r.path
        when :fullpath then r.fullpath
        when :original_fullpath then r.original_fullpath
        when :url then r.url
        when :original_url then r.original_url
        when :base_url then r.base_url
        when :protocol then r.protocol
        when :scheme then r.scheme
        when :host then r.host
        when :host_with_port then r.host_with_port
        when :port then r.port
        when :domain then r.domain
        when :subdomain then r.subdomain
        when :subdomains then r.subdomains
        when :query_string then r.query_string.to_s
        when :query_parameters then r.query_parameters
        when :path_parameters then r.path_parameters
        when :params, :parameters then r.params
        when :method, :request_method then r.method
        when :method_symbol, :request_method_symbol then r.method_symbol
        when :get? then r.get?
        when :head? then r.head?
        when :post? then r.post?
        when :put? then r.put?
        when :patch? then r.patch?
        when :delete? then r.delete?
        when :xhr?, :xml_http_request? then r.xhr?
        when :ssl? then r.ssl?
        when :local? then r.local?
        when :format then r.format
        when :media_type then r.media_type
        when :headers then RequestHeadersObject.new(r)
        when :env then RequestEnvObject.new(r)
        when :ip, :remote_ip then r.remote_ip
        when :user_agent then r.user_agent
        when :referer, :referrer then r.referer
        when :origin then r.origin
        when :request_id, :uuid then r.request_id
        else undefined_reader!(name_sym)
        end
      end
    end

    # `request.headers["Accept-Language"]`.
    # @api private
    class RequestHeadersObject < HelperObject
      def initialize(request)
        @request = request
      end

      def helper_object_call(name_sym, args, kwargs)
        return super(name_sym, args, kwargs) unless name_sym == :[] && args.size == 1

        @request.headers[Key.string_of(args[0])]
      end
    end

    # `request.env["HTTP_USER_AGENT"]`.
    # @api private
    class RequestEnvObject < HelperObject
      def initialize(request)
        @request = request
      end

      def helper_object_call(name_sym, args, kwargs)
        return super(name_sym, args, kwargs) unless name_sym == :[] && args.size == 1

        @request.env[Key.string_of(args[0])]
      end
    end

    # `response` in a template.
    # @api private
    class ResponseObject < ReaderObject
      def initialize(response)
        @response = response
      end

      def reader_value(name_sym)
        case name_sym
        when :status then @response.status
        when :code then @response.status.to_s
        when :content_type then @response.header("Content-Type")
        when :headers then ResponseHeadersObject.new(@response)
        else undefined_reader!(name_sym)
        end
      end
    end

    # `response.headers["Cache-Control"]`.
    # @api private
    class ResponseHeadersObject < HelperObject
      def initialize(response)
        @response = response
      end

      def helper_object_call(name_sym, args, kwargs)
        return super(name_sym, args, kwargs) unless name_sym == :[] && args.size == 1

        @response.header(Key.string_of(args[0]))
      end
    end

    # `controller` in a template.
    # @api private
    class ControllerObject < ReaderObject
      def initialize(path, name, action, request, response)
        @path = path
        @name = name
        @action = action
        @request = request
        @response = response
      end

      def reader_value(name_sym)
        case name_sym
        when :controller_name then @name
        when :controller_path then @path
        when :action_name then @action
        when :request then @request
        when :response then @response
        else undefined_reader!(name_sym)
        end
      end
    end
  end
end
