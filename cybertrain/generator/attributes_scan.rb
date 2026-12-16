module Cybertrain
  module Gen
    # The attributes API lines of a model file (docs/design.md D154), read
    # as text: `normalizes`, `attribute` and `store_accessor`. A line it
    # does not take raises ModelScan::Error with the file and line.
    module AttributesScan
      # `normalizes :email, :login, with: -> email { email.strip.downcase }`:
      # the attributes, the lambda's parameter and body, apply_to_nil:.
      class NormalizeInfo
        attr_reader :names, :param, :body, :apply_to_nil, :line

        def initialize(names, param, body, apply_to_nil, line)
          @names = names
          @param = param
          @body = body
          @apply_to_nil = apply_to_nil
          @line = line
        end
      end

      # `attribute :remember, :boolean, default: false`: a typed attribute
      # that is no column. `default` is the literal's text ("" for none).
      class AttributeDecl
        attr_reader :name, :type, :default, :line

        def initialize(name, type, default, line)
          @name = name
          @type = type
          @default = default
          @line = line
        end
      end

      # `store_accessor :settings, :theme, :locale`: keys of a json column.
      class StoreAccessorInfo
        attr_reader :store, :keys, :line

        def initialize(store, keys, line)
          @store = store
          @keys = keys
          @line = line
        end
      end

      TYPES = %w[string integer float decimal boolean date datetime].freeze

      def self.line?(line)
        %w[normalizes attribute store_accessor].any? do |w|
          line.start_with?("#{w} ") || line.start_with?("#{w}(")
        end
      end

      def self.no_normalizes = Array.new(0) { NormalizeInfo.new(Array.new(0) { "" }, "", "", false, 0) }
      def self.no_attributes = Array.new(0) { AttributeDecl.new("", "", "", 0) }
      def self.no_stores = Array.new(0) { StoreAccessorInfo.new("", Array.new(0) { "" }, 0) }

      # Reads one line into the right list; raises Error with the file and
      # line for a shape it does not take.
      def self.collect(file, line, lineno, normalizes, attributes, stores)
        where = "#{file}:#{lineno}"
        if line.start_with?("normalizes")
          normalizes << normalize_on(where, line, lineno)
        elsif line.start_with?("store_accessor")
          stores << store_on(where, line, lineno)
        else
          attributes << attribute_on(where, line, lineno)
        end
        nil
      end

      def self.args_of(line, word)
        rest = line[word.size, line.size - word.size].to_s.strip
        rest = rest[1, rest.size - 1].to_s if rest.start_with?("(")
        rest = rest[0, rest.size - 1].to_s if rest.end_with?(")") && line[word.size] == "("
        rest.strip
      end

      def self.symbol(piece)
        piece.match?(/\A:[a-z_][a-z0-9_]*\z/) ? piece[1, piece.size - 1].to_s : ""
      end

      def self.normalize_on(where, line, lineno)
        rest = args_of(line, "normalizes")
        m = rest.match(/\A(.*?)\bwith:\s*->\s*\(?\s*([a-z_][a-z0-9_]*)\s*\)?\s*\{(.*)\}\s*(,\s*apply_to_nil:\s*(true|false))?\s*\z/)
        if m.nil?
          raise ModelScan::Error, "#{where}: normalizes takes attribute Symbols and with: -> value { ... } on one line " \
                       "(and apply_to_nil: true or false)"
        end

        names = Array.new(0) { "" }
        m[1].to_s.split(",").each do |part|
          piece = part.strip
          next if piece == ""

          name = symbol(piece)
          raise ModelScan::Error, "#{where}: normalizes takes attribute Symbols (got #{piece})" if name == ""

          names << name
        end
        raise ModelScan::Error, "#{where}: normalizes names no attribute" if names.empty?

        body = m[3].to_s.strip
        raise ModelScan::Error, "#{where}: normalizes: the lambda's body is empty" if body == ""

        NormalizeInfo.new(names, m[2].to_s, body, m[5].to_s == "true", lineno)
      end

      # A literal default: a number, a String in double or single quotes
      # (no interpolation), true, false or nil.
      def self.literal?(text)
        text.match?(/\A-?\d+(\.\d+)?\z/) || text.match?(/\A"[^"\\#]*"\z/) || text.match?(/\A'[^'\\]*'\z/) ||
          %w[true false nil].include?(text)
      end

      def self.attribute_on(where, line, lineno)
        rest = args_of(line, "attribute")
        m = rest.match(/\A(:[a-z_][a-z0-9_]*)\s*,\s*(:[a-z_]+)\s*(,\s*default:\s*(.+))?\z/)
        if m.nil?
          raise ModelScan::Error, "#{where}: attribute takes a name, a type and default: (attribute :name, :integer, default: 0)"
        end

        type = symbol(m[2].to_s)
        unless TYPES.include?(type)
          raise ModelScan::Error, "#{where}: attribute :#{symbol(m[1].to_s)}: the type is one of #{TYPES.map { |t| ":#{t}" }.join(", ")}"
        end

        default = m[4].to_s.strip
        if default != "" && !literal?(default)
          raise ModelScan::Error, "#{where}: attribute :#{symbol(m[1].to_s)}: default: takes a literal (a number, a String, " \
                       "true, false or nil)"
        end
        AttributeDecl.new(symbol(m[1].to_s), type, default, lineno)
      end

      def self.store_on(where, line, lineno)
        rest = args_of(line, "store_accessor")
        names = Array.new(0) { "" }
        rest.split(",").each do |part|
          piece = part.strip
          name = symbol(piece)
          raise ModelScan::Error, "#{where}: store_accessor takes Symbols: the json column, then its keys (got #{piece})" if name == ""

          names << name
        end
        raise ModelScan::Error, "#{where}: store_accessor takes the json column and at least one key" if names.size < 2

        keys = Array.new(0) { "" }
        names.each_with_index { |n, i| keys << n if i > 0 }
        StoreAccessorInfo.new(names[0], keys, lineno)
      end
    end
  end
end
