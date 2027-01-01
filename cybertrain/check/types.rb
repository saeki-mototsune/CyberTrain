module Cybertrain
  module Check
    # What a rule knows of a value without running anything: a Type is every
    # class it may have, or unknown.
    #
    # A rule reports a name only where no class of the type has it, so a type
    # may hold too much and never too little: whatever is not read makes it
    # unknown, and nothing is said about it.
    module Types
      # One class a value may have. kind: :class (a model's class), :record,
      # :relation, each of the model named `of`; :array of the Type `of`; or
      # one of PLAIN.
      Atom = Struct.new(:kind, :of) do
        def model? = %i[class record relation].include?(kind)
      end

      # The kinds that say all by themselves. A form is the builder of
      # form_with, a tag that of `tag`.
      PLAIN = %i[nil bool integer float decimal string symbol time date hash errors error params page keyset_page form tag
                 turbo_stream component].freeze

      # A value that types which differ give (`join`) is left unknown when it
      # may be of more classes than this.
      MOST = 6

      # atoms: nil when it is unknown.
      class Type
        attr_reader :atoms

        def initialize(atoms)
          @atoms = atoms
          freeze
        end

        def unknown? = @atoms.nil?

        # Whether nothing gives it a value.
        def nothing? = @atoms == []

        # The same but for nil: the type of what a method is called on.
        def present
          return self if unknown?

          kept = @atoms.reject { |atom| atom.kind == :nil }
          kept.size == @atoms.size ? self : Type.new(kept)
        end

        # The one class it has besides nil, nil when there are several.
        def only
          kept = present.atoms
          kept[0] if kept&.size == 1
        end

        # The Type of an Array's items, whatever else the value may be.
        def items
          return UNKNOWN if unknown?

          Types.join(@atoms.map { |atom| atom.kind == :array ? atom.of : UNKNOWN })
        end

        def ==(other) = other.is_a?(Type) && other.atoms == @atoms
        alias eql? ==
        def hash = @atoms.hash
      end

      UNKNOWN = Type.new(nil)
      # No value at all: of a variable nothing sets.
      NOTHING = Type.new([].freeze)

      @plain = PLAIN.to_h { |kind| [kind, Type.new([Atom.new(kind, nil).freeze].freeze)] }

      def self.plain(kind) = @plain.fetch(kind)
      def self.of(kind, name) = Type.new([Atom.new(kind, name).freeze].freeze)
      def self.array(items) = of(:array, items)

      # One of these models, however many there are: what an abstract class
      # stands for in an application of more than MOST models.
      # @param names [Array<String>]
      def self.of_any(kind, names) = Type.new(names.sort.map { |name| Atom.new(kind, name).freeze }.freeze)

      # Every class of all of them.
      # @param types [Array<Type>]
      def self.join(types)
        return UNKNOWN if types.any?(&:unknown?)

        # One type alone stays as it is, those of_any gives too.
        types = types.uniq
        return types[0] if types.size == 1

        atoms = types.flat_map(&:atoms).uniq
        arrays, others = atoms.partition { |atom| atom.kind == :array }
        others += array(join(arrays.map(&:of))).atoms if arrays.any?
        others = others.sort_by { |atom| [atom.kind.to_s, atom.of.to_s] } if others.size > 1
        others.size > MOST ? UNKNOWN : Type.new(others.freeze)
      end

      def self.maybe(type) = join([type, plain(:nil)])
    end
  end
end
