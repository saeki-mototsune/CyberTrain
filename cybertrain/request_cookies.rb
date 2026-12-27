# Request#cookie_jar, the jar of Controller#cookies (docs/design.md D266). Its
# own file: the jar needs the configuration, which cybertrain/context does not.
require "cybertrain/request_context"
require "cybertrain/cookie_jar"

module Cybertrain
  class Request
    # The request's {CookieJar}: SessionStore's, else one over the Cookie
    # header, built on first use, whose `signed` and `encrypted` raise (there
    # is no key).
    # @return [CookieJar]
    # @api public
    def cookie_jar
      context = @context__request
      # A request without a Context has no response to write to.
      return new_jar__cookies(Response.new) if context.nil?

      jar = context.cookie_jar
      return jar unless jar.nil?

      built = new_jar__cookies(context.response)
      context.cookie_jar = built
      built
    end

    def new_jar__cookies(response)
      CookieJar.new(cookies, response, secure: Cybertrain.config.secure_cookies?, host: host)
    end
  end
end
