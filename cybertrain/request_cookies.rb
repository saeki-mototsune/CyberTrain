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
      return CookieJar.new(cookies, Response.new, secure: Cybertrain.config.secure_cookies?) if context.nil?

      jar = context.cookie_jar
      return jar unless jar.nil?

      built = CookieJar.new(cookies, context.response, secure: Cybertrain.config.secure_cookies?)
      context.cookie_jar = built
      built
    end
  end
end
