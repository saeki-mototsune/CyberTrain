require "prism"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/scan/model_index"
require "cybertrain/generator/inflector"

module Cybertrain
  module CLI
    module Port
      # Which `inverse_of:` gen refuses: one that names an association of the
      # other model that does not lead back, as Gen::ModelValidation judges it
      # with every model at hand. Says nothing where the other model, its
      # association or a key is not certain.
      class AssociationInverses
        # +tables+: gives the name of the table of an entry of +index+.
        def initialize(index, tables)
          @index = index
          @tables = tables
        end

        # Whether the declaration +call+ of +entry+, a model or a concern of
        # some, names an association that does not lead back.
        def astray?(entry, call)
          name = Ast.literal(options(call)["inverse_of"])
          return false if name.nil? || through?(call) || on?(call, "polymorphic")

          @index.owners(entry).any? { |owner| owner.kind == :model && strays?(owner, call, name) }
        end

        private

        def strays?(owner, call, name)
          other = model(owner, call)
          return false if other.nil?

          found = @index.all_calls(other, *ModelIndex::ASSOCIATIONS).select { |one| @index.first_name(one) == name }
          return false unless found.size == 1

          back = found.first
          return true if through?(back) || parent?(back) == parent?(call) || type(back) != type(call)
          return true if !on?(back, "polymorphic") && model(other, back) && model(other, back) != owner

          keys = [key(owner, call, back), key(other, back, call), primary_key(call), primary_key(back)]
          keys.none?(&:nil?) && (keys[0] != keys[1] || keys[2] != keys[3])
        end

        # The entry of the model that the association leads to, nil when it is
        # not one with a table of its own.
        def model(owner, call)
          found = @index.other_end(owner, call)
          found if found&.kind == :model
        end

        # The column of the foreign key, nil when it is not certain. +back+:
        # the association at the other end, whose key an `inverse_of:` takes.
        def key(owner, call, back)
          options = options(call)
          return Ast.literal(options["foreign_key"]) if options.key?("foreign_key")
          return "#{Ast.literal(options["as"])}_id" if options.key?("as")
          return "#{@index.first_name(call)}_id" if parent?(call)
          return key(owner, back, call) if Ast.literal(options["inverse_of"]) == @index.first_name(back)

          named = Inflector.underscore(owner.name.split("::").last)
          "#{named}_id" if named == Inflector.singularize(@tables.call(owner))
        end

        # The column of the type, "" for none.
        def type(call)
          options = options(call)
          name = Ast.literal(options["as"]) || (@index.first_name(call) if on?(call, "polymorphic"))
          name ? Ast.literal(options["foreign_type"]) || "#{name}_type" : ""
        end

        def primary_key(call)
          node = options(call)["primary_key"]
          node ? Ast.literal(node) : "id"
        end

        def parent?(call) = call.name == :belongs_to

        # A has_and_belongs_to_many goes through its join table.
        def through?(call) = options(call).key?("through") || call.name == :has_and_belongs_to_many

        def on?(call, key) = options(call)[key].is_a?(Prism::TrueNode)

        def options(call) = @index.options(call).reject { |_, value| value.is_a?(Prism::NilNode) }
      end
    end
  end
end
