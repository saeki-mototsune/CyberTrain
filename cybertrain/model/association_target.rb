# What a record knows of an association it writes: the generated class's line
# on it, and the records given to it that a save has to look at
# (cybertrain/model/association_writes.rb). Its own file so that these
# readers are not taken for a record's (script/check-reserved-names).
module Cybertrain
  # One association of a model, as gen says it (Model.association_link__assoc).
  # @api private
  class AssociationLink
    # link_kind is :many, :one, :parent or :through (a has_many whose rows
    # between are written, a has_and_belongs_to_many too). link_key is the
    # column of the key, in the children or for a :parent in this table;
    # link_primary the column whose value it has; link_null whether it takes
    # NULL. link_back is the children's belongs_to that leads back, "" for
    # none. link_autosave is :new (new records), :all (`autosave: true`:
    # changed ones too) or :none (`autosave: false`).
    attr_reader :link_name, :link_kind, :link_key, :link_primary, :link_back, :link_null, :link_dependent,
                :link_type, :link_type_value, :link_autosave, :link_validate, :link_counter, :link_declared

    def initialize(name, kind, key, primary, back, null, dependent, type, type_value, autosave, validate, counter,
                   declared)
      @link_name = name
      @link_kind = kind
      @link_key = key
      @link_primary = primary
      @link_back = back
      @link_null = null
      @link_dependent = dependent
      @link_type = type
      @link_type_value = type_value
      @link_autosave = autosave
      @link_validate = validate
      @link_counter = counter
      @link_declared = declared
    end

    def saves_changed? = @link_autosave == :all
  end

  # The records a record holds for one association.
  # @api private
  class AssociationTarget
    # target_unlinked are those of target_records that the database does not
    # know as this record's yet, though they may have a row; target_linked
    # those this transaction linked; target_replaced the has_one records to
    # remove at the save, target_removed those it has removed.
    attr_reader :target_records, :target_unlinked, :target_linked, :target_replaced, :target_removed

    def initialize
      @target_records = Array.new(0) { Model.new }
      @target_unlinked = Array.new(0) { Model.new }
      @target_linked = Array.new(0) { Model.new }
      @target_replaced = Array.new(0) { Model.new }
      @target_removed = Array.new(0) { Model.new }
      @target_assigned = false
      @target_written = false
      @target_busy = false
      @target_version = 0
    end

    # A number that changes with the records, for a relation that has read
    # them.
    attr_reader :target_version

    # Whether the records are all there are: given by an update that was
    # rolled back, which the next save writes.
    def target_assigned? = @target_assigned
    def target_busy? = @target_busy

    def busy_target!(busy)
      @target_busy = busy
      nil
    end

    def include_target?(record) = AssociationTarget.held_in?(@target_records, record)

    # Whether one of the list is this very object.
    def self.held_in?(list, record)
      i = list.size - 1
      while i >= 0
        return true if list[i].equal?(record)

        i -= 1
      end
      false
    end

    def add_target(record, unlinked)
      @target_records << record
      @target_unlinked << record if unlinked
      @target_version += 1
      nil
    end

    def remove_target(record)
      @target_records = @target_records.reject { |rec| rec == record }
      @target_unlinked = @target_unlinked.reject { |rec| rec == record }
      @target_version += 1
      nil
    end

    # The records become this list; `assigned` when the rows are still others.
    def replace_target(records, unlinked, assigned)
      @target_records = records
      @target_unlinked = unlinked ? records.dup : Array.new(0) { Model.new }
      @target_assigned = assigned
      @target_version += 1
      nil
    end

    # Rows that were read, kept with what is held: `autosave: true` saves
    # their changes.
    def keep_rows_target(records)
      @target_records += records
      nil
    end

    # The held records that have a row, by its id.
    def target_by_id
      out = { 0 => Model.new }
      out.delete(0)
      @target_records.each { |record| out[record.id] = record if record.persisted? }
      out
    end

    def unlinked_target?(record) = AssociationTarget.held_in?(@target_unlinked, record)

    # The rows say it now of these; `tracked` when a rollback may take that
    # back.
    def link_targets(records, tracked)
      return nil if @target_unlinked.empty?

      @target_unlinked = @target_unlinked.reject { |rec| AssociationTarget.held_in?(records, rec) }
      @target_linked += records if tracked
      nil
    end

    def replace_one_target(old)
      @target_replaced << old unless AssociationTarget.held_in?(@target_replaced, old)
      nil
    end

    # The has_one records to remove, which this save does.
    def take_replaced(tracked)
      out = @target_replaced
      @target_removed += out if tracked
      @target_replaced = Array.new(0) { Model.new }
      out
    end

    # The rows are these records now, which an undone update gave.
    def written_target(records, tracked)
      replace_target(records, false, false)
      @target_written = tracked
      nil
    end

    # The end of the transaction: after a rollback the save has it all to do
    # again.
    def settle_target(committed)
      unless committed
        @target_unlinked = @target_linked + @target_unlinked
        @target_replaced = @target_removed + @target_replaced
        @target_assigned = true if @target_written
      end
      @target_written = false
      @target_linked = Array.new(0) { Model.new }
      @target_removed = Array.new(0) { Model.new }
      nil
    end
  end
end
