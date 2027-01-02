require "cybertrain/generator/model_naming"

module Cybertrain
  module Gen
    # What gen writes for a primary key that is not an Integer `id`
    # (docs/design.md D277): a String one, whose methods are
    # Cybertrain::TextKey's and Cybertrain::TextKeyRelation's, and one whose
    # column has another name, which reads and is asked for under both. In
    # what gen says of an association the key is "id" whatever its column is
    # called; only SQL has the column's name. For a table with an Integer
    # `id` each of these is what gen wrote before.
    module KeyEmitter
      def self.ivar(text) = text ? "@key__id" : "@id"

      def self.key_ivar(table) = ivar(table.text_key?)

      def self.renamed?(table) = table.key_name != "id"

      # The Symbols the key is read and written by.
      def self.keys(table)
        return ":id" unless renamed?(table)

        name = table.key_name
        reader = ModelNaming.reader_name(name)
        reader == name ? ":id, :#{name}" : ":id, :#{name}, :#{reader}"
      end

      # The Symbol that names it where a list of columns has one.
      def self.column_type(table) = table.text_key? ? :string : :integer

      def self.relation_include(table) = table.text_key? ? "  include Cybertrain::TextKeyRelation\n" : ""

      def self.relation_hooks(table)
        src = +""
        src << "  def key_name__id = \"#{table.key_name}\"\n" if renamed?(table)
        src << "  def uuid_key__id? = true\n" if table.uuid_key?
        src << "  def implicit_order__id = \"#{table.implicit_order}\"\n" unless table.implicit_order == ""
        src == "" ? "" : "\n#{src}"
      end

      def self.model_include(table)
        return "" unless table.text_key?

        "  include Cybertrain::TextKey\n  extend Cybertrain::TextKey::ClassMethods\n"
      end

      # The methods of the model, after its names.
      def self.model_methods(table)
        src = +""
        if renamed?(table)
          name = table.key_name
          reader = ModelNaming.reader_name(name)
          src << "  def self.primary_key = \"#{name}\"\n"
          src << "  def key_name__id = \"#{name}\"\n"
          src << "  def #{reader} = id\n"
          src << "  def #{reader}=(value)\n    write_attribute(:id, value)\n  end\n"
        end
        src << "  def uuid_key__id? = true\n" if table.uuid_key?
        src << "  def self.implicit_order_column = \"#{table.implicit_order}\"\n" unless table.implicit_order == ""
        src == "" ? "" : "#{src}\n"
      end

      # What initialize gives a String key.
      def self.ivars(table) = table.text_key? ? "    @key__id = \"\"\n    @kept_key__id = \"\"\n" : ""

      # `value`, code, made the key.
      def self.assign(table, value)
        table.text_key? ? "self.id = #{value}" : "set_id(Cybertrain::Cast.int(#{value}))"
      end
    end
  end
end
