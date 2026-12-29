# Request#cookie_jar, the jar of Controller#cookies, and Request#session
# (docs/design.md D266). Their own file: they need the configuration, which
# cybertrain/context does not.
require "cybertrain/request_context"
require "cybertrain/cookie_jar"
require "cybertrain/session"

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

    # The visitor's session, the one of {Controller#session}: a constraint of
    # config/routes.rb can ask it who is signed in. Without SessionStore in the
    # stack an empty one, which nothing keeps.
    # @return [Session]
    # @api public
    def session
      context = @context__request
      known = context.nil? ? nil : context.session
      known.nil? ? Session.detached : known
    end

    def new_jar__cookies(response)
      CookieJar.new(cookies, response, secure: Cybertrain.config.secure_cookies?, host: host)
    end
  end
end
