require "json"
require "cybertrain/http/query"
require "cybertrain/cast"

module Cybertrain
  # Takes an `application/json` request body into the request's {Params},
  # as Rails' JSON parameter parser does: `{"message": {"body": "Hi"}}`
  # reads as `params.expect(message: [:body])`, beside the query string and
  # the route's segments (docs/design.md D14, D120).
  #
  # Params hold Strings, lists of Strings and nested Params, so the JSON
  # values are taken in that shape:
  #
  # - a string as it is; a number as its text (`12`, `2.5`); `true` and
  #   `false` as `"true"` and `"false"`;
  # - an object as nested Params, to {MAX_DEPTH} levels;
  # - an array of scalars as a list (`params.list(:tags)`, `tags: []` in
  #   `permit`); an object or an array inside an array is left out, as a
  #   form cannot send one either;
  # - `null` leaves its key out, so `params[:x]` is nil for it as for an
  #   absent key;
  # - a root that is an array goes under `_json`, as in Rails.
  #
  # A body that is not JSON, not UTF-8, deeper than {MAX_DEPTH} or with
  # more than {MAX_PAIRS} values is a {QueryInvalid} (answered 400), as a
  # malformed form body is. The body is {Request#decoded_body}: gzip is
  # inflated under its limit. An action that wants the document itself
  # still reads `request.body`.
  # @api public
  module JsonBody
    # The levels of objects a body may nest, as Query allows for a form.
    MAX_DEPTH = Query::MAX_DEPTH
    # The values (strings, numbers, booleans, list items) a body may hold.
    MAX_PAIRS = Query::MAX_PAIRS

    # Adds the request's JSON body to params, when the request has one.
    # @param params [Params]
    # @param request [Request]
    # @return [nil]
    # @raise [QueryInvalid] for a body that does not parse or is too large
    # @api public
    def self.fill(params, request)
      return nil unless request.json?

      text = request.decoded_body
      return nil if text.strip.empty?

      JsonBody.fill_text(params, Query.utf8!(text))
    end

    # Adds the members of the JSON document `text` to params.
    # @param params [Params]
    # @param text [String] UTF-8 JSON text
    # @return [nil]
    # @raise [QueryInvalid]
    # @api public
    def self.fill_text(params, text)
      doc = JsonBody.parse(text)
      count = [0]
      case doc
      when Hash
        JsonBody.fill_object(params, Cast.hash(doc), 1, count)
      when Array
        JsonBody.fill_list(params, "_json", Cast.array(doc), count)
      end
      nil
    end

    # JSON.parse, with its errors as QueryMalformed. The rescue sits in this
    # method of its own, which does not yield (spikes/NOTES.md rule 32);
    # JSON::ParserError is named first, as it is not a StandardError under
    # Spinel.
    def self.parse(text)
      JSON.parse(text)
    rescue JSON::ParserError, StandardError
      raise QueryMalformed, "request body is not valid JSON"
    end

    # One object's members into node. A while loop over the typed keys, and
    # recursion bounded by MAX_DEPTH.
    def self.fill_object(node, members, depth, count)
      raise QueryTooDeep, "JSON body nests deeper than #{MAX_DEPTH} levels" if depth > MAX_DEPTH

      keys = members.keys
      i = 0
      while i < keys.size
        key = keys[i]
        value = members[key]
        case value
        when Hash
          JsonBody.fill_object(node.child!(key), Cast.hash(value), depth + 1, count)
        when Array
          JsonBody.fill_list(node, key, Cast.array(value), count)
        else
          text = JsonBody.scalar_text(value)
          unless text.nil?
            JsonBody.count!(count)
            node.set_value(key, text)
          end
        end
        i += 1
      end
      nil
    end

    # An array's scalars as the list `key` (an empty array is an empty
    # list); objects, arrays and nulls in it are left out.
    def self.fill_list(node, key, items, count)
      node.add_list_value(key, "")
      node.list(key).clear
      i = 0
      while i < items.size
        item = items[i]
        case item
        when Hash, Array
          nil
        else
          text = JsonBody.scalar_text(item)
          unless text.nil?
            JsonBody.count!(count)
            node.add_list_value(key, text)
          end
        end
        i += 1
      end
      nil
    end

    # A scalar's text, nil for null.
    def self.scalar_text(value)
      case value
      when nil then nil
      when String then value
      when true then "true"
      when false then "false"
      else value.to_s
      end
    end

    def self.count!(count)
      count[0] += 1
      raise QueryTooMany, "JSON body holds more than #{MAX_PAIRS} values" if count[0] > MAX_PAIRS

      nil
    end
  end
end
