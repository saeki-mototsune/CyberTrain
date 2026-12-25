require "json"
require "cybertrain/cli/port/compare/values"

module Cybertrain
  module CLI
    module Port
      module Compare
        # A JSON document as one line per value, with its path, in the order of
        # the keys: `$.articles[0].title: "x"`. An array keeps its order.
        module JsonLines
          NAME = /\A[A-Za-z_]\w*\z/

          # nil when +text+ is not JSON.
          def self.of(text, values)
            out = []
            walk(JSON.parse(text), "$", out)
            out.map { |line| values.line(line) }
          rescue JSON::JSONError, EncodingError
            nil
          end

          def self.walk(value, path, out)
            if value.is_a?(Hash) && !value.empty?
              value.keys.sort.each do |key|
                walk(value[key], key.match?(NAME) ? "#{path}.#{key}" : "#{path}[#{JSON.generate(key)}]", out)
              end
            elsif value.is_a?(Array) && !value.empty?
              value.each_with_index { |item, i| walk(item, "#{path}[#{i}]", out) }
            else
              out << "#{path}: #{JSON.generate(value)}"
            end
          end
          private_class_method :walk
        end
      end
    end
  end
end
