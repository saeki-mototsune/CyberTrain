require "cybertrain/http/response"
require "cybertrain/http/header_name"

module Cybertrain
  # The headers of the response that replaces a failed action's (docs/design.md
  # D14): what {ErrorPages} answers in production and {Dev::ErrorPage} in
  # development. Everything the action and its callbacks had set goes, cookies
  # and Location included, with two exceptions:
  #
  # - the headers named by {ErrorHeaders.names} keep the value they had. The
  #   list starts as {DEFAULT_NAMES}; Application#boot installs
  #   Config#error_page_headers here, since the middleware cannot read the
  #   Config itself (the ParameterFilter.names shape);
  # - `Cache-Control` is `no-store`, whatever the action had set: the failure
  #   is of the moment, and the address may hold a secret (a password reset's
  #   token).
  # @api private
  module ErrorHeaders
    # The names kept by default (and Config#error_page_headers' default).
    DEFAULT_NAMES = ["Referrer-Policy"]

    # A module-level ivar (spikes/NOTES.md rule 18), a copy so that the
    # constant stays what it says.
    @error_header_names = DEFAULT_NAMES.dup

    # @return [Array<String>] the names kept now
    def self.names
      @error_header_names
    end

    # @param list [Array<String>]
    # @return [nil]
    def self.names=(list)
      names = Array.new(0) { "" }
      i = 0
      while i < list.size
        names << list[i].to_s
        i += 1
      end
      @error_header_names = names
      nil
    end

    # Response#reset_to, with the headers above put back or added.
    # @param response [Response]
    # @param status [Integer]
    # @param body [String] "" for the status text
    # @return [nil]
    def self.start_over(response, status, body = "")
      kept = Array.new(0) { "" }
      values = Array.new(0) { "" }
      names = @error_header_names
      i = 0
      while i < names.size
        value = response.header(names[i])
        unless value.nil?
          kept << names[i]
          values << value
        end
        i += 1
      end
      response.reset_to(status, body)
      i = 0
      while i < kept.size
        response.set_header(kept[i], values[i])
        i += 1
      end
      response.set_header("Cache-Control", "no-store")
      nil
    end
  end
end
