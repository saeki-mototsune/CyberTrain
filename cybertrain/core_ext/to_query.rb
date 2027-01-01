require "cybertrain/text_helper"

module Cybertrain
  # The text of a URL's query, as Active Support's `to_query` writes it.
  module QueryText
    # "a b&c" -> "a+b%26c"
    # @api private
    def self.escape(value)
      encoded = TextHelper.url_encode(value.to_s)
      encoded.gsub("%20", "+")
    end

    # `value` under `key`: "page=2", "ids%5B%5D=1&ids%5B%5D=2".
    # @api private
    def self.pair(key, value)
      case value
      when Hash then of_hash(value, key)
      when Array then of_list(value, "#{key}[]")
      when nil then escape("#{key}")
      else "#{escape("#{key}")}=#{escape(value.to_param)}"
      end
    end

    # @api private
    def self.of_list(list, key)
      return escape(key) if list.empty?

      parts = list.map { |item| pair(key, item) }
      parts.join("&")
    end

    # @api private
    def self.of_hash(hash, namespace)
      parts = Array.new(0) { "" }
      hash.each do |key, value|
        next if (value.is_a?(Hash) || value.is_a?(Array)) && value.empty?

        parts << pair(namespace.empty? ? "#{key}" : "#{namespace}[#{key}]", value)
      end
      parts = parts.sort unless namespace.include?("[]")
      parts.join("&")
    end
  end
end

class Object
  # What stands for the value in a URL; a model has its own.
  # @return [String]
  # @api public
  def to_param = to_s

  # `page.to_query("page")` → "page=2".
  # @param key [String, Symbol]
  # @return [String]
  # @api public
  def to_query(key) = Cybertrain::QueryText.pair("#{key}", self)
end

class Hash
  # The Hash as the query of a URL, its keys in order:
  # `{ q: "a b", ids: [1, 2] }.to_query` → "ids%5B%5D=1&ids%5B%5D=2&q=a+b".
  # @param namespace [String, Symbol, nil] the key the Hash is under
  # @return [String]
  # @api public
  def to_query(namespace = nil) = Cybertrain::QueryText.of_hash(self, "#{namespace}")
end
