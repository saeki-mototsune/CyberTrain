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
                :link_type, :link_type_value, :link_autosave, :link_validate, :link_declared

    def initialize(name, kind, key, primary, back, null, dependent, type, type_value, autosave, validate, declared)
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
      @link_declared = declared
    end

    def saves_changed? = @link_autosave == :all

    # The columns of the other record that the save of this one writes.
    def owned_columns
      return "" unless @link_kind == :many || @link_kind == :one

      @link_type == "" ? @link_key : "#{@link_key},#{@link_type}"
    end
  end

  # What a record knows of its associations' save: made by the first use
  # (Model#state__assoc), as most records are only read.
  # @api private
  class AssociationState
    # state_owned are the columns (comma-separated) that the record which is
    # saving or validating this one writes: its key, and its type.
    attr_reader :state_targets, :state_dues, :state_marked, :state_saving, :state_validating, :state_asking,
                :state_owned, :state_noted

    def initialize
      @state_targets = { "" => AssociationTarget.new }
      @state_targets.delete("")
      @state_dues = Array.new(0) { AssociationDue.new(Model.new, "") }
      @state_marked = false
      @state_saving = false
      @state_validating = false
      @state_asking = false
      @state_owned = ""
      @state_noted = nil
    end

    # Forgets what is held; a save that is running goes on.
    def forget_state!
      @state_targets = @state_targets.reject { |_name, _target| true }
      @state_marked = false
      nil
    end

    def mark_state!
      @state_marked = true
      nil
    end

    def saving_state!(saving)
      @state_saving = saving
      nil
    end

    def validating_state!(validating)
      @state_validating = validating
      nil
    end

    def asking_state!(asking)
      @state_asking = asking
      nil
    end

    def owned_state!(columns)
      @state_owned = columns
      nil
    end

    # The lists that the update which is running has written, by the name of
    # the association; nil outside of one.
    def note_state!(noted)
      @state_noted = noted
      nil
    end

    def add_due(record, name)
      @state_dues << AssociationDue.new(record, name)
      nil
    end

    def take_dues
      out = @state_dues
      @state_dues = Array.new(0) { AssociationDue.new(Model.new, "") }
      out
    end
  end

  # What a rollback undoes of one write: `:written` the creation or the
  # destroy, `:changes` an update, `:lock` the optimistic lock that a touch or
  # a counter moved on.
  # @api private
  class RecordUndo
    # `undo_number` is the number of the record's save, or what the lock was;
    # `undo_values` the values before the update, by column.
    attr_reader :undo_record, :undo_savepoint, :undo_kind, :undo_number, :undo_values

    def initialize(record, savepoint, kind, number, values)
      @undo_record = record
      @undo_savepoint = savepoint
      @undo_kind = kind
      @undo_number = number
      @undo_values = values
    end
  end

  # What the open transaction of a thread has written: a record for each
  # write, with the savepoint it was in and what the record had done in the
  # transaction before; and the AssociationTargets it wrote from. Apart from
  # them, for there may be thousands, what a rollback alone undoes: the
  # creation and the destroy of a plain record, which has nothing to do at a
  # commit, and of every record the changes of its updates and its locks.
  # @api private
  class TransactionLog
    attr_reader :log_records, :log_befores, :log_targets

    def initialize
      @log_records = Array.new(0) { Model.new }
      @log_savepoints = Array.new(0) { 0 }
      @log_befores = Array.new(0) { "" }
      @log_targets = Array.new(0) { AssociationTarget.new }
      @log_undos = Array.new(0) { RecordUndo.new(Model.new, 0, :written, 0, Dirty.no_values) }
    end

    def log_undo(undo)
      @log_undos << undo
      nil
    end

    # Puts back what was written since the savepoint `serial`, the last write
    # first.
    def undo_since(serial)
      while !@log_undos.empty? && @log_undos[@log_undos.size - 1].undo_savepoint >= serial
        undo = @log_undos.pop
        undo.undo_record.undo__transaction(undo) unless undo.nil?
      end
      nil
    end

    def log_write(record, savepoint, before)
      @log_records << record
      @log_savepoints << savepoint
      @log_befores << before
      nil
    end

    def log_target(target)
      target.track_target!
      @log_targets << target
      nil
    end

    # Takes the writes since the savepoint `serial` out, into a log of their
    # own.
    def split_log(serial)
      from = @log_savepoints.size
      from -= 1 while from > 0 && @log_savepoints[from - 1] >= serial
      out = TransactionLog.new
      i = from
      while i < @log_savepoints.size
        out.log_write(@log_records[i], @log_savepoints[i], @log_befores[i])
        i += 1
      end
      @log_records = @log_records.take(from)
      @log_savepoints = @log_savepoints.take(from)
      @log_befores = @log_befores.take(from)
      out
    end
  end

  # What waits for the row of a record that is being saved: `due_record`
  # needs its id for its association `due_name`.
  # @api private
  class AssociationDue
    attr_reader :due_record, :due_name

    def initialize(record, name)
      @due_record = record
      @due_name = name
    end
  end

  # The records a record holds for one association.
  # @api private
  class AssociationTarget
    # target_unlinked are those of target_records that the database does not
    # know as this record's yet, though they may have a row.
    attr_reader :target_records, :target_unlinked

    def initialize
      @target_records = Array.new(0) { Model.new }
      @target_unlinked = Array.new(0) { Model.new }
      # What the open transaction has done, for its rollback, each with the
      # savepoint it was in (DB.savepoint_serial): the records it linked and
      # those it wrote that are not held; and the has_one records it removed.
      @target_linked = Array.new(0) { Model.new }
      @target_linked_at = Array.new(0) { 0 }
      @target_passing = Array.new(0) { Model.new }
      @target_passing_at = Array.new(0) { 0 }
      @target_linking = false
      @target_removed = Array.new(0) { Model.new }
      @target_removed_at = Array.new(0) { 0 }
      # The has_one records to remove at the save.
      @target_replaced = Array.new(0) { Model.new }
      @target_assigned = false
      @target_tracked = false
      @target_busy = false
      @target_version = 0
    end

    # A number that changes with the records, for a relation that has read
    # them.
    attr_reader :target_version

    # Whether the records are what is shown of the association: the list of
    # an update that was undone, until the next save or write.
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
      i = @target_passing.size - 1
      while i >= 0
        if @target_passing[i] == record
          @target_passing.delete_at(i)
          @target_passing_at.delete_at(i)
        end
        i -= 1
      end
      @target_version += 1
      nil
    end

    # The records become this list, `unlinked` those of it to link;
    # `assigned` when the rows are others.
    def replace_target(records, unlinked, assigned)
      @target_records = records
      @target_unlinked = unlinked
      @target_assigned = assigned
      @target_version += 1
      nil
    end

    # The rows are shown again, with the records that wait for the save.
    def end_assigned_target
      return nil unless @target_assigned

      @target_assigned = false
      @target_version += 1
      nil
    end

    # Rows that were read, kept with what is held: `autosave: true` saves
    # their changes.
    def keep_rows_target(records)
      @target_records += records
      nil
    end

    # The held records that have a row, by its id as text.
    def target_by_id
      out = { "" => Model.new }
      out.delete("")
      @target_records.each { |record| out[record.id.to_s] = record if record.persisted? }
      out
    end

    def unlinked_target?(record) = AssociationTarget.held_in?(@target_unlinked, record)

    # Whether the save has a row to write for the record, its own or the one
    # that links it.
    def pending_target?(record) = record.unsaved__assoc? || unlinked_target?(record)

    # The rows say it now of these; `at` is the open transaction's
    # savepoint, -1 without one.
    def link_targets(records, at)
      return nil if @target_unlinked.empty?

      @target_unlinked = @target_unlinked.reject { |rec| AssociationTarget.held_in?(records, rec) }
      return nil if at < 0

      records.each do |record|
        @target_linked << record
        @target_linked_at << at
      end
      nil
    end

    # Written at once and not held; a rollback makes it one of the records
    # that wait, as Rails has it in its list. `linking` is whether a row
    # beside its own links it (a through).
    def pass_target(record, at, linking)
      @target_linking = linking
      @target_passing << record
      @target_passing_at << at
      nil
    end

    def replace_one_target(old)
      @target_replaced << old unless AssociationTarget.held_in?(@target_replaced, old)
      nil
    end

    # The has_one records to remove, which this save does.
    def take_replaced(at)
      out = @target_replaced
      unless at < 0
        out.each do |old|
          @target_removed << old
          @target_removed_at << at
        end
      end
      @target_replaced = Array.new(0) { Model.new }
      out
    end

    def target_tracked? = @target_tracked

    def track_target!
      @target_tracked = true
      nil
    end

    # The end of the transaction: what it wrote stays.
    def commit_target
      @target_tracked = false
      @target_linked = Array.new(0) { Model.new }
      @target_linked_at = Array.new(0) { 0 }
      @target_removed = Array.new(0) { Model.new }
      @target_removed_at = Array.new(0) { 0 }
      @target_passing = Array.new(0) { Model.new }
      @target_passing_at = Array.new(0) { 0 }
      nil
    end

    # What was written since the savepoint `at` is undone (0: all of it):
    # the next save has it to do again.
    def undo_target(at)
      while !@target_linked_at.empty? && @target_linked_at[@target_linked_at.size - 1] >= at
        @target_linked_at.pop
        @target_unlinked = [@target_linked.pop] + @target_unlinked
      end
      while !@target_removed_at.empty? && @target_removed_at[@target_removed_at.size - 1] >= at
        @target_removed_at.pop
        @target_replaced = [@target_removed.pop] + @target_replaced
      end
      from = @target_passing_at.size
      from -= 1 while from > 0 && @target_passing_at[from - 1] >= at
      i = from
      while i < @target_passing.size
        add_target(@target_passing[i], @target_linking)
        i += 1
      end
      @target_passing = @target_passing.take(from)
      @target_passing_at = @target_passing_at.take(from)
      @target_version += 1
      nil
    end
  end
end
