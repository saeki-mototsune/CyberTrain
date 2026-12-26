require "cybertrain/generator/model_callback_scan"
require "cybertrain/generator/model_naming"

module Cybertrain
  module Gen
    # The hooks of a generated model that names methods in its callbacks
    # (Cybertrain::Model#run_callback, run_around, callback_condition?), and
    # those of one with after_find or after_initialize. A model without
    # them gets nothing.
    module ModelCallbackEmitter
      # above: the sources of the class's parents, whose tables leave out the
      # names only their subclasses define.
      def self.methods(table, source, above)
        names = Array.new(0) { "" }
        arounds = Array.new(0) { "" }
        conditions = Array.new(0) { "" }
        collect(source.source_decls, names, arounds, conditions) { |name| !source.source_deferred.include?(name) }
        above.each do |parent|
          collect(parent.source_decls, names, arounds, conditions) do |name|
            parent.source_deferred.include?(name) && source.source_methods.include?(name)
          end
        end
        src = +""
        src << table_of("run_callback(name)", names, table, "", "", true)
        src << table_of("run_around(name, &block)", arounds, table, "", "(&block)", true)
        src << table_of("callback_condition?(name)", conditions, table, "!!", "", false)
        src
      end

      def self.collect(decls, names, arounds, conditions, &wanted)
        decls.each do |d|
          d.decl_conditions.each { |name| conditions << name if wanted.call(name) && !conditions.include?(name) }
          next if d.decl_skip

          list = d.decl_kind == :around ? arounds : names
          d.decl_names.each { |name| list << name if wanted.call(name) && !list.include?(name) }
        end
        nil
      end

      # A `case` over names, each calling the method; a parent's table or
      # Model's refusal answers the others.
      def self.table_of(signature, names, table, before, after, answers_nil)
        return "" if names.empty?

        src = +"\n  def #{signature}\n"
        src << "    case name\n"
        names.each { |name| src << "    when :#{name} then #{before}#{call_of(name, table)}#{after}\n" }
        src << "    else super\n"
        src << "    end\n"
        src << "    nil\n" if answers_nil
        src << "  end\n"
        src
      end

      # How the model calls the method: a column's reader may have another
      # name (ModelNaming.reader_name), and `name` alone is the parameter.
      def self.call_of(name, table)
        return "self.name" if name == "name"

        table.columns.any? { |c| c.name == name } ? ModelNaming.reader_name(name) : name
      end

      # What a read calls: written in the first class of a chain that has
      # after_find or after_initialize.
      def self.loaded_hook = "\n  def loaded__callbacks = run_loaded__callbacks\n"

      # `dup` of a model with after_initialize, as Rails.
      def self.dup_hook
        "\n  def initialize_dup(other)\n    super\n    run_initialized__callbacks\n  end\n"
      end

      # The last line of `initialize`: nothing for a record being read,
      # whose load runs the callbacks.
      def self.initialize_line
        "    run_initialized__callbacks unless attrs.equal?(Cybertrain::Model::NO_ATTRIBUTES)\n"
      end
    end
  end
end
