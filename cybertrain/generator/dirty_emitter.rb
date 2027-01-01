require "cybertrain/generator/model_naming"
require "cybertrain/generator/enum_emitter"
require "cybertrain/generator/key_emitter"

module Cybertrain
  module Gen
    # The dirty tracking a generated model carries (Rails' ActiveModel::Dirty,
    # docs/design.md D138), for ModelsEmitter. Spinel has no
    # define_method, so every attribute method is spelled out per column.
    #
    # Each column keeps two snapshots beside its ivar: `@<col>__was`, the
    # value as the database holds it (set by initialize, load_row and every
    # successful save), and `@<col>__saved_was`, the value before the last
    # save. A change is the ivar differing from `__was`; a saved change is
    # `__was` differing from `__saved_was`. The snapshots hold the typed
    # value (plaintext for an encrypted column, the stored value for an
    # enum), so comparing them needs no cast. A json column snapshots its
    # JSON text instead (`@<col>__was_json`), since its ivar may be
    # Cast::JSON_PENDING and a Hash changed in place is the same object:
    # a change there is the JSON of the ivar differing from the snapshot's,
    # compared after both are parsed and generated again.
    #
    # The per-column methods (`title_changed?`, `title_was`, ...) are
    # emitted unless a column reader or an association of the model already
    # has the name. So are the record-wide ones without `?` (`changed`,
    # `changes`, ...), which a column may be named like; the `?` ones are
    # Cybertrain::Model's. Both go through the hooks emitted here
    # (`changed_names__dirty`, `change_pair__dirty`, `changes_applied__dirty`,
    # ...), which Model stubs and calls on implicit self only
    # (spikes/NOTES.md rule 88).
    module DirtyEmitter
      def self.ivar(column)
        # A String key is no variable of Model's (KeyEmitter).
        return KeyEmitter.ivar(true) if column.name == "id" && column.type == :string

        ModelNaming.ivar_name(column.name)
      end

      def self.was_ivar(column) = ivar(column) + (json?(column) ? "__was_json" : "__was")
      def self.saved_ivar(column) = ivar(column) + (json?(column) ? "__saved_was_json" : "__saved_was")
      def self.json?(column) = column.type == :json
      def self.json_text_ivar(column) = ivar(column) + "__json"

      # The columns tracked: the primary key first, as Rails' `saved_changes`
      # has it after a create (`"id" => [0, 5]`: a new record's id is 0,
      # where Rails' is nil), then the table's.
      def self.dirty_columns(table)
        list = [Cybertrain::Schema::Column.new("id", KeyEmitter.column_type(table), false, nil, nil)]
        table.columns.each { |c| list << c }
        list
      end

      # What initialize assigns the snapshots, after the column ivars.
      def self.initialize_source(table)
        src = +""
        dirty_columns(table).each do |c|
          now = json?(c) ? "Cybertrain::Cast.json_text(#{ivar(c)})" : ivar(c)
          src << "    #{was_ivar(c)} = #{now}\n"
          src << "    #{saved_ivar(c)} = #{was_ivar(c)}\n"
        end
        src
      end

      # What a copy (`dup`) assigns them: what `initialize` does, so that
      # its changes are those from the columns' defaults.
      def self.copy_source(table, enums)
        src = +""
        dirty_columns(table).each do |c|
          first = c.name == "id" ? ivar(c) : ModelsEmitter.first_value(c, enums)
          first = "Cybertrain::Cast.json_text(#{first})" if json?(c)
          src << "    #{was_ivar(c)} = #{first}\n"
          src << "    #{saved_ivar(c)} = #{was_ivar(c)}\n"
        end
        src
      end

      # What load_row assigns them, after the column ivars: a json
      # column's stored text as it was read.
      def self.load_source(table)
        src = +""
        dirty_columns(table).each do |c|
          now = json?(c) ? json_text_ivar(c) : ivar(c)
          src << "    #{was_ivar(c)} = #{now}\n"
          src << "    #{saved_ivar(c)} = #{was_ivar(c)}\n"
        end
        src
      end

      # The ivar's value as its snapshot holds it: the JSON text of a json
      # column (the cell's own text while it is unread).
      def self.current_snapshot(c)
        if c.type == :decimal && c.scale >= 0
          # What to_row stored: the value rounded to the column's scale.
          helper = c.null ? "round_scale_or_nil" : "round_scale"
          return "Cybertrain::Cast.#{helper}(#{ivar(c)}, #{c.scale})"
        end
        return "Cybertrain::ExactDecimal.cast(#{ivar(c)}, #{c.scale})" if c.type == :exact_decimal
        return ivar(c) unless json?(c)

        "Cybertrain::Cast.pending_json_text(#{ivar(c)}, #{json_text_ivar(c)})"
      end

      # The typed value a snapshot ivar holds, as the reader answers it.
      def self.typed(c, snapshot_ivar, model, enums)
        e = ModelsEmitter.enum_named(enums, c.name)
        return "#{model}.#{e.enum_attr}__enum_name(#{snapshot_ivar})" unless e.nil?
        return "Cybertrain::Cast.#{ModelsEmitter.cast_for(c)}(#{snapshot_ivar})" if json?(c)

        snapshot_ivar
      end

      # Whether the ivar differs from its `__was` snapshot. A json column
      # unread since its load has not changed; otherwise both sides are
      # compared as the JSON Cast.json_text generates, so the database's
      # spelling of the same object (MySQL's `{"k": 1}`) is no change.
      # `numbers`: the attributes with a numericality rule, whose values that
      # are no number are a change too (Model#number_unread__cast?).
      def self.changed_expression(c, numbers = Array.new(0) { "" })
        if AttributesEmitter.number_kept?(c, numbers)
          given = c.null ? "!#{was_ivar(c)}.nil? && " : ""
          return "(#{ivar(c)} != #{was_ivar(c)} || (#{given}number_unread__cast?(:#{c.name}, #{ivar(c)})))"
        end
        return "#{ivar(c)} != #{was_ivar(c)}" unless json?(c)

        "Cybertrain::Dirty.json_changed?(#{ivar(c)}, #{was_ivar(c)})"
      end

      def self.saved_changed_expression(c)
        return "#{was_ivar(c)} != #{saved_ivar(c)}" unless json?(c)

        "Cybertrain::Dirty.json_text_changed?(#{was_ivar(c)}, #{saved_ivar(c)})"
      end

      # Every per-column method and the record-wide hooks, as source.
      # `taken` lists the names the model already answers (column readers,
      # associations): a dirty method of the same name is left out.
      def self.methods_source(model, table, enums, taken, numbers)
        src = +""
        dirty_columns(table).each do |c|
          src << column_methods(model, c, enums, taken, numbers)
        end
        hooks = hooks_source(model, table, enums, numbers)
        if KeyEmitter.renamed?(table)
          name = ModelNaming.reader_name(table.key_name)
          src << column_methods(model, dirty_columns(table)[0], enums, taken, numbers, name)
          # The changes name it as its column.
          hooks = hooks.gsub("names << \"id\" ", "names << \"#{table.key_name}\" ")
                       .gsub("when \"id\"", "when \"id\", \"#{table.key_name}\"")
        end
        src << hooks
        src << record_methods(taken)
        src
      end

      # The column's methods, under `r` (the reader's name, or an alias).
      def self.column_methods(model, c, enums, taken, numbers, r = ModelNaming.reader_name(c.name))
        was = typed(c, was_ivar(c), model, enums)
        before = typed(c, saved_ivar(c), model, enums)
        defs = {
          "#{r}_changed?" => changed_expression(c, numbers),
          "#{r}_was" => was,
          "#{r}_in_database" => was,
          "#{r}_change" => "#{r}_changed? ? [#{was}, #{r}] : nil",
          "#{r}_change_to_be_saved" => "#{r}_changed? ? [#{was}, #{r}] : nil",
          "will_save_change_to_#{r}?" => changed_expression(c, numbers),
          "saved_change_to_#{r}?" => saved_changed_expression(c),
          "saved_change_to_#{r}" => "saved_change_to_#{r}? ? [#{before}, #{was}] : nil",
          "#{r}_before_last_save" => before,
          "#{r}_previously_changed?" => saved_changed_expression(c),
          "#{r}_previously_was" => before
        }
        src = +""
        defs.each do |name, body|
          next if taken.include?(name)

          src << "  def #{name} = #{body}\n"
        end
        restore = "restore_#{r}!"
        # The id is the row's, never assigned back.
        unless taken.include?(restore) || c.name == "id"
          src << "  def #{restore}\n"
          src << "    restore_attribute__dirty(\"#{c.name}\")\n"
          src << "    nil\n"
          src << "  end\n"
        end
        src << "\n"
        src
      end

      # The hooks Cybertrain::Model's record-wide methods call.
      def self.hooks_source(model, table, enums, numbers)
        src = +""
        src << "  def changed_names__dirty(saved)\n"
        src << "    names = Cybertrain::Dirty.no_names\n"
        dirty_columns(table).each do |c|
          src << "    names << \"#{c.name}\" if saved ? #{saved_changed_expression(c)} : #{changed_expression(c, numbers)}\n"
        end
        src << "    names\n"
        src << "  end\n"
        src << "\n"
        # [before, after], typed as the readers answer, of the pending change
        # (saved false) or the last save's.
        src << "  def change_pair__dirty(name, saved)\n"
        src << "    case name\n"
        dirty_columns(table).each do |c|
          r = ModelNaming.reader_name(c.name)
          was = typed(c, was_ivar(c), model, enums)
          before = typed(c, saved_ivar(c), model, enums)
          old_value = "saved ? #{before} : #{was}"
          new_value = "saved ? #{was} : self.#{r}"
          src << "    when \"#{c.name}\" then [#{old_value}, #{new_value}]\n"
        end
        src << "    else Cybertrain::Dirty.pair_of(nil, nil)\n"
        src << "    end\n"
        src << "  end\n"
        src << "\n"
        src << "  def changes_applied__dirty\n"
        dirty_columns(table).each do |c|
          src << "    #{saved_ivar(c)} = #{was_ivar(c)}\n"
          src << "    #{was_ivar(c)} = #{current_snapshot(c)}\n"
        end
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        # A create rolled back after changes_applied__dirty: its changes are
        # pending again.
        src << "  def changes_rolled_back__dirty\n"
        dirty_columns(table).each { |c| src << "    #{was_ivar(c)} = #{saved_ivar(c)}\n" }
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << "  def clear_changes__dirty\n"
        dirty_columns(table).each do |c|
          src << "    #{was_ivar(c)} = #{current_snapshot(c)}\n"
          src << "    #{saved_ivar(c)} = #{was_ivar(c)}\n"
        end
        kept = table.columns.any? { |c| AttributesEmitter.number_kept?(c, numbers) }
        src << (kept ? "    number_inputs_cleared__cast\n" : "    nil\n")
        src << "  end\n"
        src << "\n"
        # update_columns: the columns it wrote are what the database holds.
        src << "  def clear_attribute_change__dirty(name)\n"
        src << "    case Cybertrain::Key.string_of(name)\n"
        dirty_columns(table).each do |c|
          src << "    when \"#{c.name}\"\n"
          src << "      #{was_ivar(c)} = #{current_snapshot(c)}\n"
          src << "      #{saved_ivar(c)} = #{was_ivar(c)}\n"
        end
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << "  def restore_attribute__dirty(name)\n"
        src << "    malformed_input__cast(name, false)\n"
        src << "    case name\n"
        table.columns.each do |c|
          src << "    when \"#{c.name}\"\n"
          if json?(c)
            src << "      #{ivar(c)} = Cybertrain::Cast::JSON_PENDING\n"
            src << "      #{json_text_ivar(c)} = #{was_ivar(c)}\n"
          else
            src << "      #{ivar(c)} = #{was_ivar(c)}\n"
            e = ModelsEmitter.enum_named(enums, c.name)
            src << "      #{EnumEmitter.enum_invalid_ivar(e)} = nil\n" unless e.nil?
          end
        end
        src << "    end\n"
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src
      end

      # The record-wide methods whose names a column could take (`changed`,
      # `changes`, ...): emitted here, not on Cybertrain::Model, so a column
      # of that name keeps its reader as before (it is then left out) and a
      # callback block's record reaches them (spikes/NOTES.md rule 88).
      # The `?` ones are Model's.
      def self.record_methods(taken)
        defs = {
          "changed" => "changed_names__dirty(false)",
          "changed_attribute_names_to_save" => "changed_names__dirty(false)",
          "changes" => "changes_of__dirty(false)",
          "changes_to_save" => "changes_of__dirty(false)",
          "saved_changes" => "changes_of__dirty(true)",
          "previous_changes" => "changes_of__dirty(true)",
          "changes_applied" => "changes_applied__dirty",
          "clear_changes_information" => "clear_changes__dirty"
        }
        src = +""
        defs.each do |name, body|
          next if taken.include?(name)

          src << "  def #{name} = #{body}\n"
        end
        unless taken.include?("restore_attributes")
          src << "  def restore_attributes\n"
          src << "    changed_names__dirty(false).each { |n| restore_attribute__dirty(n) }\n"
          src << "    nil\n"
          src << "  end\n"
        end
        src << "\n"
        src << "  def changes_of__dirty(saved)\n"
        src << "    out = Cybertrain::Dirty.no_changes\n"
        src << "    changed_names__dirty(saved).each { |n| out[n] = change_pair__dirty(n, saved) }\n"
        src << "    out\n"
        src << "  end\n"
        src << "\n"
        src
      end

    end
  end
end
