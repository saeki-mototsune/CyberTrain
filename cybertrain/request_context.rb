# What a request answers of its parameters, under Rails' names
# (docs/design.md D266): query_parameters, request_parameters,
# path_parameters and filtered_parameters, and `request.format =`, which sets
# params[:format]. The route's segments and params are the Context's, so a
# Context gives its request a link back to itself; without one there are none.
#
# Each answers Params and not a Hash as in Rails, so that a model takes none of
# them: nothing here was permitted.
require "cybertrain/http/request"
require "cybertrain/http/query"
require "cybertrain/http/multipart"
require "cybertrain/http/json_body"
require "cybertrain/http/cookies"
require "cybertrain/http/parameter_filter"
require "cybertrain/params"
require "cybertrain/request_format"

module Cybertrain
  class Request
    # Set by the request's Context.
    # @api private
    def context__request=(context)
      @context__request = context
    end

    # The query string's parameters alone, a new Params at each call.
    # @example
    #   request.query_parameters[:page]
    # @return [Params]
    # @raise [QueryInvalid] when it cannot be read (a 400 unless rescued)
    # @api public
    def query_parameters
      out = Params.new
      Query.parse_valid(out, utf8_query_string)
      out
    end

    # {#query_parameters}, by its other name.
    # @api public
    def GET = query_parameters

    # The body's parameters alone (a form's, a form's with files, or a JSON
    # object's), a new Params at each call; empty for another body.
    # @return [Params]
    # @raise [QueryInvalid] when it cannot be read (a 400 unless rescued)
    # @api public
    def request_parameters
      out = Params.new
      Query.parse_valid(out, utf8_body) if form?
      Multipart.fill(out, multipart_form) if multipart?
      JsonBody.fill(out, self) if json?
      out
    end

    # {#request_parameters}, by its other name.
    # @api public
    def POST = request_parameters

    # The segments of the path that the route names (`id` of
    # `/articles/:id`). Without `controller` and `action`: use
    # {Controller#controller_path} and {Controller#action_name}.
    # @return [Params]
    # @api public
    def path_parameters
      out = Params.new
      context = @context__request
      return out if context.nil?

      captured = context.route_params
      captured.each_key { |name| out.set_value(name, captured[name].to_s.dup) }
      out
    end

    # All the parameters, as `params` of the controller has them: the query
    # string's, the body's and the path's. A constraint of config/routes.rb is
    # asked before the Router has put them together, and gets them put
    # together for itself.
    # @return [Params]
    # @raise [QueryInvalid] when they cannot be read (a 400 unless rescued):
    #   on each read, as `params` of the controller
    # @api public
    def params
      context = @context__request
      return sent_params__request.dup if context.nil?

      context.check_params__request
      return context.params unless context.params.empty?

      out = sent_params__request.dup
      context.fill_path_params__routes(out)
      out
    end

    # The query string's parameters and the body's over them, put together
    # once however many constraints ask; who hands them on copies them.
    # @api private
    def sent_params__request
      sent = @sent_params__request
      return sent unless sent.nil?

      out = query_parameters
      Query.parse_valid(out, utf8_body) if form?
      Multipart.fill(out, multipart_form) if multipart?
      JsonBody.fill(out, self) if json?
      @sent_params__request = out
      out
    end

    # {#params}, by its other name.
    # @api public
    def parameters = params

    # The parameters with "[FILTERED]" in place of every value, at any level,
    # whose name contains one of Config#filter_parameters
    # ({ParameterFilter}: `password` hides `new_password` too), for a log
    # line.
    # @example
    #   Cybertrain::Logger.info(request.filtered_parameters.inspect)
    # @return [Params] a copy
    # @api public
    def filtered_parameters
      context = @context__request
      context.nil? ? Params.new : Request.filtered_copy(context.params)
    end

    # The copy at every level: a filtered name hides whatever is under it.
    def self.filtered_copy(params)
      out = Params.new
      params.keys.each do |name|
        if ParameterFilter.filter?(name)
          out.set_value(name, ParameterFilter::FILTERED)
          next
        end
        out[name] = Request.filtered_value(params[name])
      end
      out
    end

    # The value, its levels filtered. A list the request sent holds records
    # alone or none, so its first item says which.
    def self.filtered_value(value)
      case value
      when Params then Request.filtered_copy(value)
      when Array
        return value unless value[0].is_a?(Params)

        value.map { |item| Request.filtered_value(item) }
      else value
      end
    end

    # The cookies as the request sent them, decoded: the raw text of a signed
    # or an encrypted one ({Controller#cookies} reads those).
    # @return [Hash{String => String}]
    # @api public
    def cookies = Cookies.parse(cookie_header)

    # Decides the format whatever the client asked for, and `params[:format]`
    # with it, as if the path had ended in the extension:
    # `request.format = :json` in a before_action.
    # @param value [Symbol, String, MimeType] a registered format's name
    # @raise [ArgumentError] for any other
    # @api public
    def format=(value)
      name = Request.format_name(value)
      if Request.format_for_extension(name) == :unknown
        message = "request.format = #{value.inspect}: not a format CyberTrain knows"
        raise ArgumentError, message
      end
      self.format_extension = name
      context = @context__request
      context.params.set_value("format", name) unless context.nil?
    end
  end
end
