# Where a request came to and from, under Rails' names (docs/design.md D266):
# url, fullpath, protocol, port, remote_ip and the like, and the headers that
# have a reader of their own. Nothing here reads a forwarded header itself: the
# client's address is #client_ip's and the scheme #base_url's, which take a
# proxy's word only where Config#trusted_proxy or trusted_proxies says so.
require "cybertrain/http/request"
require "cybertrain/request_host"

module Cybertrain
  class Request
    # The whole address asked for, with the query string.
    # @example
    #   request.url   # => "https://example.com/articles?page=2"
    # @return [String]
    # @api public
    def url = "#{protocol}#{host_with_port}#{fullpath}"

    # {#url}: no middleware changes the path here.
    # @return [String]
    # @api public
    def original_url = url

    # The path with the query string, `"/articles?page=2"`.
    # @return [String]
    # @api public
    def fullpath = @query_string.empty? ? @path : "#{@path}?#{@query_string}"

    # @return [String] {#fullpath}
    # @api public
    def original_fullpath = fullpath

    # @return [String] {#path}
    # @api public
    def path_info = @path

    # The path the application is mounted at: always `""`.
    # @return [String]
    # @api public
    def script_name = ""

    # Whether the client asked over HTTPS, as {#base_url} says it: the
    # application ends no TLS itself, so a trusted proxy's word.
    # @return [Boolean]
    # @api public
    def ssl? = base_url.start_with?("https://")

    # @return [String] `"https"` or `"http"`
    # @api public
    def scheme = ssl? ? "https" : "http"

    # @return [String] `"https://"` or `"http://"`
    # @api public
    def protocol = "#{scheme}://"

    # The port of the Host header, else the scheme's own (443, 80).
    # @return [Integer]
    # @api public
    def port
      value = header("host").to_s
      name = host
      digits = value.bytesize > name.bytesize + 1 ? value[name.size + 1, value.size].to_s : ""
      return digits.to_i if digits.bytesize < 6 && HttpParser.digits?(digits)

      ssl? ? 443 : 80
    end

    # The host, with its port unless that is the scheme's own.
    # @example
    #   request.host_with_port   # => "example.com", "localhost:3000"
    # @return [String]
    # @api public
    def host_with_port
      number = port
      number == (ssl? ? 443 : 80) ? host : "#{host}:#{number}"
    end

    # The labels before the domain (`["a", "b"]` of "a.b.example.com").
    # @param tld_length [Integer] 2 where the domain ends in two labels
    #   (`co.uk`)
    # @return [Array<String>]
    # @api public
    def subdomains(tld_length = 1)
      name = subdomain(tld_length)
      name.empty? ? Array.new(0) { "" } : name.split(".")
    end

    # The client's address: {#client_ip}, under Rails' names.
    # @return [String]
    # @api public
    def remote_ip = client_ip

    # {#client_ip}, by Rails' name.
    # @api public
    def ip = client_ip

    # Whether the client is this machine: the peer and {#remote_ip} are both
    # loopback addresses.
    # @return [Boolean]
    # @api public
    def local? = Request.loopback_address?(@remote_addr) && Request.loopback_address?(client_ip)

    # @return [String, nil] the Authorization header
    # @api public
    def authorization = header("authorization")

    # @return [String, nil] the User-Agent header
    # @api public
    def user_agent = header("user-agent")

    # @return [String, nil] the Referer header
    # @api public
    def referer = header("referer")

    # {#referer}, by its other spelling.
    # @api public
    def referrer = header("referer")

    # @return [String, nil] the Origin header
    # @api public
    def origin = header("origin")

    # Whether JavaScript says it sent the request (`X-Requested-With:
    # XMLHttpRequest`, which Turbo and `fetch` do not set).
    # @return [Boolean]
    # @api public
    def xhr? = header("x-requested-with").to_s.downcase.include?("xmlhttprequest")

    # {#xhr?}, by its long name.
    # @api public
    def xml_http_request? = xhr?

    # {#method} under Rails' name: `"PATCH"` for a form's `_method`.
    # @return [String]
    # @api public
    def request_method = @method

    # {#method} as a Symbol (`:patch`), nil for a method HTTP does not define.
    # @return [Symbol, nil]
    # @api public
    def method_symbol
      case @method
      when "GET" then :get
      when "HEAD" then :head
      when "POST" then :post
      when "PATCH" then :patch
      when "PUT" then :put
      when "DELETE" then :delete
      when "OPTIONS" then :options
      when "TRACE" then :trace
      when "CONNECT" then :connect
      end
    end

    # {#method_symbol}, by its other name.
    # @api public
    def request_method_symbol = method_symbol

    # {#request_id} under Rails' other name.
    # @return [String]
    # @api public
    def uuid = @request_id

    # The body as sent: {#body}.
    # @return [String]
    # @api public
    def raw_post = @body
  end
end
