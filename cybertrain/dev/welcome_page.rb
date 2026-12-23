require "cybertrain/version"
require "cybertrain/context"
require "cybertrain/html"
require "cybertrain/router"

module Cybertrain
  module Dev
    # What `GET /` answers in development while config/routes.rb draws no
    # root, as in Rails: Application#build_stack draws it after the
    # application's own routes, so a `root` (or a public/index.html, which
    # Static serves first) takes its place. Never drawn in test or
    # production, where the path stays a 404. An application with routes gets
    # them listed, those a browser can open as links; one without any gets
    # the commands for a first scaffold. The page needs no file, view,
    # layout or database of the application.
    # @api private
    module WelcomePage
      # The page's own Content-Security-Policy, in place of one the
      # application declares (ContentSecurityPolicyHeader leaves a response
      # that has the header alone): its styles are inline, and
      # Dev::Indicator's script comes from the same origin.
      POLICY = "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:"

      STYLE = ":root { color-scheme: dark; }\n" \
              "* { box-sizing: border-box; }\n" \
              "body { margin: 0; min-height: 100vh; display: grid; place-items: center; padding: 3rem 1.25rem; " \
              "background: #0a0a0a; color: #e8e8e8; font: 17px/1.6 system-ui, sans-serif; }\n" \
              "main { width: 100%; max-width: 40rem; }\n" \
              "svg { display: block; width: 6rem; height: 6rem; margin-left: -0.6rem; }\n" \
              "h1 { margin: 1.25rem 0 0; font-size: 2.5rem; line-height: 1.15; }\n" \
              "p { margin: 0.75rem 0 0; color: #ababab; }\n" \
              "ol { margin: 2rem 0 0; padding: 0; list-style: none; border-top: 1px solid #363636; }\n" \
              "li { padding: 1rem 0; border-bottom: 1px solid #242424; }\n" \
              "code { font: 0.85em/1.6 ui-monospace, Menlo, Consolas, monospace; color: #e8e8e8; }\n" \
              "pre { margin: 0.35rem 0 0; white-space: pre-wrap; overflow-wrap: anywhere; }\n" \
              "pre code { color: #c8a96a; }\n" \
              "h2 { margin: 2rem 0 0.5rem; font-size: 1rem; }\n" \
              "table { width: 100%; border-collapse: collapse; border-top: 1px solid #363636; }\n" \
              "td { padding: 0.4rem 1rem 0.4rem 0; border-bottom: 1px solid #242424; overflow-wrap: anywhere; }\n" \
              "td:first-child { width: 5.5rem; }\n" \
              "td:first-child code { color: #8c8c8c; }\n" \
              "td a code { color: #c8a96a; }\n" \
              "a { color: #e8e8e8; text-underline-offset: 0.2em; }\n" \
              "a:hover { color: #c8a96a; }\n" \
              "nav { display: flex; flex-wrap: wrap; gap: 0.5rem 1.5rem; margin-top: 1.75rem; }\n" \
              "footer { margin-top: 1.75rem; color: #8c8c8c; font-size: 0.85rem; }\n"

      # The mark of site/assets/brand/mark-dark.svg.
      MARK = "<svg viewBox=\"0 0 104 104\" aria-hidden=\"true\"><path fill=\"#e8e8e8\" fill-rule=\"evenodd\" " \
             "d=\"M94 44.14L94 30L76 12L28 12L10 30L10 44.14ZM84 34.14L20 34.14L32.14 22L71.86 22Z" \
             "M94 56L10 56L24 70L80 70ZM14.93 80L7.93 80L7.93 85L9.93 85L2.93 92L10 92L17 85L87 85L94 92" \
             "L101.07 92L94.07 85L96.07 85L96.07 80L89.07 80L82.07 73L75 73L82 80L22 80L29 73L21.93 73Z\"/>" \
             "<path fill=\"#c8a96a\" d=\"M94 47.07L10 47.07L10 53.07L94 53.07Z\"/></svg>\n"

      SCAFFOLD_STEP = "<li>Generate a scaffold and create its table\n" \
                      "<pre><code>cybertrain generate scaffold article title:string body:text\n" \
                      "cybertrain db migrate</code></pre></li>\n"

      ROOT_STEP = "<li>Replace this page: draw a root in <code>config/routes.rb</code>\n" \
                  "<pre><code>root \"articles#index\"</code></pre></li>\n"

      LINKS = "<nav aria-label=\"Documentation\">\n" \
              "<a href=\"https://www.cybertrain.dev/tutorial.html\">Tutorial</a>\n" \
              "<a href=\"https://www.cybertrain.dev/guide/index.html\">Guides</a>\n" \
              "<a href=\"https://github.com/saeki-mototsune/CyberTrain\">GitHub</a>\n" \
              "</nav>\n"

      # Answers the request with the page.
      # @param ctx [Context]
      # @param page [String] what page_html made
      # @return [nil]
      def self.respond(ctx, page)
        response = ctx.response
        response.status = 200
        response.content_type = "text/html; charset=utf-8"
        response.set_header("Content-Security-Policy", POLICY)
        # The same URL is the application's own page once it draws a root.
        response.set_header("Cache-Control", "no-store")
        response.body = page
        nil
      end

      # @param routes [Array<Route>] the application's, in the order drawn
      # @return [String]
      def self.page_html(routes)
        html = +"<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n"
        html << "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
        html << "<title>Welcome aboard CyberTrain</title>\n<style>\n" << STYLE << "</style>\n</head>\n<body>\n<main>\n"
        html << MARK
        html << "<h1>Welcome aboard</h1>\n<p>Your CyberTrain application is running.</p>\n"
        html << WelcomePage.routes_html(routes) unless routes.empty?
        html << "<ol>\n"
        html << SCAFFOLD_STEP if routes.empty?
        html << ROOT_STEP << "</ol>\n" << LINKS
        html << "<footer>CyberTrain " << Cybertrain::VERSION << " &middot; Spinel " << Cybertrain::SPINEL_TAG << "</footer>\n"
        html << "</main>\n</body>\n</html>\n"
        html
      end

      # A row per route: verb and pattern, a link where the browser can
      # open the pattern as it is (Route#linkable?).
      # @param routes [Array<Route>]
      # @return [String]
      def self.routes_html(routes)
        html = +"<h2>Routes</h2>\n<table>\n"
        routes.each do |route|
          path = Html.escape(route.path_pattern)
          html << "<tr><td><code>" << route.verb << "</code></td><td>"
          if route.linkable?
            html << "<a href=\"" << path << "\"><code>" << path << "</code></a>"
          else
            html << "<code>" << path << "</code>"
          end
          html << "</td></tr>\n"
        end
        html << "</table>\n"
        html
      end
    end
  end
end
