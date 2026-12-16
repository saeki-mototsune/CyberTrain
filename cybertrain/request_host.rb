# Request#host, #domain and #subdomain, as Rails' (routing constraints,
# docs/design.md D155). The Host header only: Forwarded / X-Forwarded-Host
# are the client's to write (HostAuthorization trusts neither).
require "cybertrain/http/request"

module Cybertrain
  class Request
    # The Host header without its port, lowercased ("" without one). An
    # IPv6 literal keeps its brackets ("[::1]").
    # @return [String]
    # @api public
    def host
      value = header("host").to_s.downcase
      return value[0, value.index("]").to_i + 1].to_s if value.start_with?("[") && !value.index("]").nil?

      colon = value.index(":")
      colon.nil? ? value : value[0, colon].to_s
    end

    # The last tld_length + 1 labels of the host ("example.com" of
    # "api.example.com"); "" for an IP address or a host without a dot.
    # @return [String]
    # @api public
    def domain(tld_length = 1)
      labels = host_labels
      return "" if labels.size <= tld_length

      labels[labels.size - tld_length - 1, tld_length + 1].join(".")
    end

    # The labels before the domain, joined with "." ("api" of
    # "api.example.com", "a.b" of "a.b.example.com"); "" for none.
    # @return [String]
    # @api public
    def subdomain(tld_length = 1)
      labels = host_labels
      return "" if labels.size <= tld_length + 1

      labels[0, labels.size - tld_length - 1].join(".")
    end

    # The dot-separated labels of the host; none for an IP address.
    def host_labels
      name = host
      return Array.new(0) { "" } if name.empty? || name.start_with?("[") || Request.ipv4_host?(name)

      name.split(".")
    end

    # "10.0.0.1": four groups of digits.
    def self.ipv4_host?(name)
      parts = name.split(".")
      return false unless parts.size == 4

      parts.all? { |p| !p.empty? && p.each_char.all? { |c| c >= "0" && c <= "9" } }
    end
  end
end
