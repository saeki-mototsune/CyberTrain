# Cybertrain::Model, continued: the records given to an association and saved
# with this one (docs/design.md D152). As Rails keeps them in the
# association's target, a has_many's are here, in @targets__assoc; the one of
# a has_one or a belongs_to is the record its reader keeps, which gen's
# held_one__assoc answers. Nested attributes and `tag_ids=` give theirs the
# same way. Nothing is taken from them by a save: a record that has its row
# and its key is passed over, so one that a rollback made new again is saved
# by the next save. Required at the end of cybertrain/model.rb.
module Cybertrain
  class Model
    # model name => association name => what gen says of it.
    ASSOCIATION_LINKS = { "" => { "" => AssociationLink.new("", :many, "", "", "", true, :none, "", "", :new, true,
                                                            true) } }
    # "Post:comments" => true, of the lines whose macro has run: those save
    # and validate at their place among the callbacks and rules, the others
    # (an association of a foreign key alone) after all of them.
    ASSOCIATION_LINES = { "" => true }

    # Written by gen for each association of the model that can be written.
    # @api private
    def self.association_link__assoc(name, kind, key, primary: "id", back: "", null: true, dependent: :none, type: "",
                                     type_value: "", autosave: :new, validate: true, declared: true)
      links = (ASSOCIATION_LINKS[self.name] ||= Model.no_links__assoc)
      links[name] = AssociationLink.new(name, kind, key, primary, back, null, dependent, type, type_value, autosave,
                                        validate, declared)
      nil
    end

    # @api private
    def self.no_links__assoc
      links = ASSOCIATION_LINKS[""].dup
      links.delete("")
      links
    end

    # The callbacks and the rule of an association's line, at its place as in
    # Rails: the parent is saved before the record, children after its row.
    # None needs a transaction of its own: a record without anything to save
    # is passed over (@linked__assoc).
    # @api private
    def self.association_line__assoc(name, kind)
      assoc = Key.string_of(name)
      line = "#{self.name}:#{assoc}"
      return nil if ASSOCIATION_LINES.key?(line)

      ASSOCIATION_LINES[line] = true
      if kind == :parent
        framework_line__callbacks(:save, :before, proc { |record| record.save_parent__assoc(assoc) }, true)
      else
        framework_line__callbacks(:create, :after, proc { |record| record.save_children__assoc(assoc) }, true)
        framework_line__callbacks(:update, :after, proc { |record| record.save_children__assoc(assoc) }, true)
      end
      rule = Validator.new(assoc.to_sym, :association)
      if MODEL_CONCERN_AT.key?(self.name)
        add_validators__rule([rule])
      else
        list = (VALIDATORS[self.name] ||= Array.new(0) { Validator.new(:base, :presence) })
        list << rule
      end
      nil
    end

    # Marks a record that a save, its own or that of the one it was given to,
    # has to look at together with others.
    # @api private
    def linked__assoc!
      @linked__assoc = true
      nil
    end

    # Whether a save of this record is running.
    # @api private
    def saving__assoc? = @saving__assoc

    # Whether it has no row and is to get one: a destroyed one is not.
    # @api private
    def unsaved__assoc? = !@persisted && !@destroyed__record

    # What gen writes for a model with a belongs_to or a has_one: the record
    # that the reader of `name` keeps, nil when it keeps none or its key is
    # another by now; and what puts one there.
    # @api private
    def held_one__assoc(name) = nil
    # @api private
    def give_one__assoc(name, record) = nil

    # @api private
    def link__assoc(name)
      link = found_link__assoc(name)
      raise ArgumentError, "#{model_name} has no association #{name} to write (run `spin run gen`)" if link.nil?

      link
    end

    # nil for a through that is only read, which has none.
    def found_link__assoc(name)
      model_names__sti.each do |model|
        links = ASSOCIATION_LINKS[model]
        next if links.nil?

        return links[name] if links.key?(name)
      end
      nil
    end

    # The names of the associations of these kinds, or of those whose lines
    # have not run.
    def link_names__assoc(kinds, unlined)
      out = Array.new(0) { "" }
      model_names__sti.each do |model|
        links = ASSOCIATION_LINKS[model]
        next if links.nil?

        links.each do |name, link|
          next unless kinds.include?(link.link_kind)

          out << name unless unlined && ASSOCIATION_LINES.key?("#{model}:#{name}")
        end
      end
      out
    end

    # The records held for a has_many, nil for none.
    # @api private
    def target__assoc(name) = @targets__assoc.nil? ? nil : @targets__assoc[name]

    # @api private
    def target_made__assoc(name)
      targets = @targets__assoc
      if targets.nil?
        targets = { name => AssociationTarget.new }
        @targets__assoc = targets
      elsif !targets.key?(name)
        targets[name] = AssociationTarget.new
      end
      linked__assoc!
      targets[name]
    end

    # Keeps `record` until the save of this one: a new one, or one that this
    # record has no key for yet.
    # @api private
    def hold__assoc(name, record)
      target = target_made__assoc(name)
      return nil if target.include_target?(record)

      link = found_link__assoc(name)
      return target.add_target(record, true) if link.nil?

      # A new child of a saved owner has the key already.
      target.add_target(record, unsaved__assoc? || link.link_kind == :through || record.persisted?)
      wait__assoc(link, record)
      nil
    end

    # The held record of the row, nil for none.
    # @api private
    def held_row__assoc(name, id)
      target_made__assoc(name).target_records.find { |record| record.persisted? && record.id == id }
    end

    # Holds a record that has its row and this one's key.
    # @api private
    def put_row__assoc(name, record)
      target_made__assoc(name).add_target(record, false)
      wait__assoc(link__assoc(name), record)
      nil
    end

    # Nested attributes of a has_one: the save has `record` take the place of
    # `old`.
    # @api private
    def hold_one__assoc(name, old, record)
      target = target_made__assoc(name)
      target.replace_one_target(old) unless old.nil? || !old.persisted?
      wait__assoc(link__assoc(name), record)
      nil
    end

    # Forgets them all: reload, dup.
    # @api private
    def forget_targets__assoc
      @targets__assoc = nil
      @linked__assoc = false
      @marked__assoc = false
      nil
    end

    # Marks the record to be destroyed by the save of the one it belongs to,
    # through an association with `autosave: true` or nested attributes;
    # until then it is as it was, and {#reload} takes the mark off.
    # @example
    #   post.comments.each { |comment| comment.mark_for_destruction if comment.spam? }
    #   post.save
    # @return [nil]
    # @api public
    def mark_for_destruction
      @marked__assoc = true
      nil
    end

    # @return [Boolean] whether {#mark_for_destruction} was called
    # @api public
    def marked_for_destruction? = @marked__assoc

    # Whether the save of a record that this one belongs to by an association
    # with `autosave: true` has something to write: this record is new,
    # changed or marked for destruction, or one is that it saves itself.
    # @return [Boolean]
    # @api public
    def changed_for_autosave?
      return true if unsaved__assoc? || @marked__assoc || has_changes_to_save?
      return false if !@linked__assoc || @asking__assoc

      @asking__assoc = true
      found = false
      link_names__assoc([:many, :through, :one, :parent], false).each do |name|
        next unless link__assoc(name).saves_changed?

        held_records__assoc(name).each { |record| found = true if !found && record.changed_for_autosave? }
      end
      @asking__assoc = false
      found
    end

    # What is held for an association of any kind.
    # @api private
    def held_records__assoc(name)
      one = held_one__assoc(name)
      target = target__assoc(name)
      return target.target_records if one.nil? && !target.nil?

      out = Array.new(0) { Model.new }
      out << one unless one.nil?
      out
    end

    # --- validation ---------------------------------------------------------

    # The rule of an association: the records that the save will write are
    # valid, else `comments` is invalid, or with `autosave: true` each error
    # is this record's too, as `comments.body`.
    # @api private
    def validate_association__assoc(name, context)
      return nil if !@linked__assoc || @validating__assoc

      link = found_link__assoc(name)
      return nil if link.nil? || !link.link_validate

      @validating__assoc = true
      begin
        validate_held__assoc(link, context)
      ensure
        @validating__assoc = false
      end
      nil
    end

    def validate_held__assoc(link, context)
      given = associated_context__rule(context)
      held_records__assoc(link.link_name).each do |record|
        next if record.destroyed__record?
        next if link.saves_changed? && record.marked_for_destruction?

        asked = record.unsaved__assoc? || !given.nil?
        asked = true if unsaved__assoc? && link.link_kind != :parent
        asked = record.changed_for_autosave? if !asked && link.saves_changed?
        next if !asked || record.valid_held__assoc?(given)

        if link.saves_changed?
          Model.nested_errors(self, link.link_name, record)
        else
          malformed_nested__cast! if record.malformed_rejected__cast?
          errors.add(link.link_name.to_sym, :invalid)
        end
      end
      nil
    end

    # valid?, by the record that will write this one's key.
    # @api private
    def valid_held__assoc?(context)
      before = @owned__assoc
      @owned__assoc = true
      valid = false
      begin
        valid = valid?(context)
      ensure
        @owned__assoc = before
      end
      valid
    end

    # Whether the save fills in the blank key `column`: from the record it
    # belongs to, which was given and is not saved yet, or by the one that is
    # saving or validating it.
    # @api private
    def key_to_come__assoc?(column)
      return true if @owned__assoc
      return false unless @linked__assoc

      to_come = false
      link_names__assoc([:parent], false).each do |name|
        to_come = true if link__assoc(name).link_key == column && !held_one__assoc(name).nil?
      end
      to_come
    end

    # The rules of the associations whose lines have not run.
    def validate_unlined__assoc(context)
      return nil unless @linked__assoc

      link_names__assoc([:parent, :many, :through, :one], true).each do |name|
        validate_association__assoc(name, context)
      end
      nil
    end

    # --- the save -----------------------------------------------------------

    # A save that may write other records: in one transaction with them, and
    # each noted for its end, so that a rollback puts all of them back.
    def linked_outcome__assoc(table, context, validate)
      first = !@saving__assoc
      @saving__assoc = true
      outcome = :stopped
      begin
        outcome = linked_save__assoc(table, context, validate)
      ensure
        @saving__assoc = false if first
      end
      outcome
    end

    def linked_save__assoc(table, context, validate)
      enlist__transaction!
      return save_with_callbacks(table, context, validate) if table.transactional_callbacks?
      return :invalid if validate && !valid?(context)
      return write_outcome__callbacks(table) if Cybertrain::DB.in_transaction?

      upload_attachments__storage
      transaction_outcome__callbacks(false) { write_outcome__callbacks(table) }
    end

    # The callbacks and the write; a record given to an association that
    # cannot be saved ends them, whatever callback they are in.
    def linked_write__assoc(table)
      done = false
      outcome = :stopped
      catch(:refused__assoc) do
        outcome = run_event__callbacks(table, :save) == :done ? :saved : :stopped
        done = true
      end
      return outcome if done

      errors.empty? ? :stopped : :invalid
    end

    # Ends the save because the record of `name` was not saved.
    def refuse_save__assoc(name, record, link)
      if !link.saves_changed? || record.errors.empty?
        errors.add(name.to_sym, :invalid) if errors[name.to_sym].empty?
      elsif errors.empty?
        Model.nested_errors(self, name, record)
      end
      throw :refused__assoc
    end

    # Saves a held record, with its rules unless this record's asked them.
    def held_saved__assoc?(link, record)
      return record.saved_nested__nested? if link.saves_changed?

      record.saved_held__assoc?
    end

    # @api private
    def saved_held__assoc?
      enlist__transaction!
      before = @owned__assoc
      @owned__assoc = true
      saved = false
      begin
        saved = save_outcome__callbacks(nil, true) == :saved
      ensure
        @owned__assoc = before
      end
      saved
    end

    # Of a belongs_to, before this record's row: the parent is saved when it
    # is new (or changed, with `autosave: true`), and its key written.
    # @api private
    def save_parent__assoc(name)
      return nil unless @linked__assoc

      parent = held_one__assoc(name)
      return nil if parent.nil?

      link = link__assoc(name)
      if link.saves_changed? && parent.marked_for_destruction?
        write_attribute(link.link_key.to_sym, nil)
        parent.enlist__transaction!
        parent.destroy
        return nil
      end
      if parent.unsaved__assoc?
        # `autosave: false` leaves it, and a key that takes no NULL has
        # nothing to hold.
        if link.link_autosave == :none
          return nil if link.link_null

          raise RecordNotSaved, "Failed to save the record: its #{name} is not saved (autosave: false)"
        end
        if parent.saving__assoc?
          raise RecordNotSaved, "Failed to save the record: the save of its #{name} is running and has not written the " \
                                "row; save it in an after_ callback of #{parent.model_name}"
        end
        refuse_save__assoc(name, parent, link) unless held_saved__assoc?(link, parent)
      elsif link.saves_changed? && !parent.saving__assoc? && parent.changed_for_autosave?
        refuse_save__assoc(name, parent, link) unless held_saved__assoc?(link, parent)
      end
      return nil unless parent.persisted?

      key = parent.read_attribute(link.link_primary.to_sym)
      return nil if read_attribute(link.link_key.to_sym) == key

      write_attribute(link.link_key.to_sym, key)
      give_one__assoc(name, parent)
      nil
    end

    # Of a has_many, a has_one or a through, after this record's row.
    # @api private
    def save_children__assoc(name)
      return nil unless @linked__assoc

      target = target__assoc(name)
      link = found_link__assoc(name)
      if link.nil?
        return nil if target.nil?

        raise ArgumentError, "Cannot save the records built by #{model_name}##{name}: this through is only read; build " \
                             "them where they belong"
      end
      return save_one__assoc(link) if link.link_kind == :one
      return nil if target.nil? || target.target_busy?

      refused = Array.new(0) { Model.new }
      target.busy_target!(true)
      begin
        if target.target_assigned?
          write_assigned__assoc(name, target)
        else
          write_held__assoc(link, target, refused)
        end
      ensure
        target.busy_target!(false)
      end
      refuse_save__assoc(name, refused[0], link) unless refused.empty?
      nil
    end

    # The records held, those marked for destruction first; the one that was
    # not saved goes to `refused`.
    def write_held__assoc(link, target, refused)
      if link.saves_changed?
        target.target_records.each do |record|
          next unless record.marked_for_destruction? && record.persisted?

          drop_marked__assoc(link, record)
        end
      end
      linked = Array.new(0) { Model.new }
      fresh_any = false
      target.target_records.each do |record|
        next unless refused.empty?
        next if record.destroyed__record? || (link.saves_changed? && record.marked_for_destruction?)

        # One that is being saved writes its own key.
        if record.saving__assoc?
          linked << record
          next
        end
        next if link.link_autosave == :none

        fresh = record.unsaved__assoc?
        fresh_any = true if fresh
        unlinked = target.unlinked_target?(record)
        link_child__assoc(link, record) if (fresh || unlinked) && link.link_kind == :many
        changed = fresh || (unlinked && record.has_changes_to_save?)
        changed = true if link.saves_changed? && !changed && record.changed_for_autosave?
        if changed && !held_saved__assoc?(link, record)
          refused << record
          next
        end
        collection_add__assoc(link.link_name, record.id) if link.link_kind == :through && (fresh || unlinked)
        linked << record if unlinked
      end
      unload__assoc(link.link_name) unless !fresh_any && linked.empty?
      target.link_targets(linked, tracked__transaction?)
      nil
    end

    # Destroys a record marked for destruction, or of a through its row
    # between.
    def drop_marked__assoc(link, record)
      if link.link_kind == :through
        collection_unlink__assoc(link.link_name, [record.id], true)
        return nil
      end
      record.enlist__transaction!
      record.destroy!
      nil
    end

    # Gives the child this record's key, and itself as its parent.
    def link_child__assoc(link, record)
      record.write_attribute(link.link_key.to_sym, read_attribute(link.link_primary.to_sym))
      record.write_attribute(link.link_type.to_sym, link.link_type_value) unless link.link_type == ""
      record.give_one__assoc(link.link_back, self) unless link.link_back == ""
      nil
    end

    # Takes this record's key out of the child; false when the column takes
    # no NULL.
    def unlink_child__assoc(link, record)
      return false unless link.link_null

      record.write_attribute(link.link_key.to_sym, nil)
      record.write_attribute(link.link_type.to_sym, nil) unless link.link_type == ""
      true
    end

    def child_linked__assoc?(link, record)
      return true if record.attribute_missing?(link.link_key)

      record.read_attribute(link.link_key.to_sym) == read_attribute(link.link_primary.to_sym)
    end

    # The has_one: those that nested attributes replace go, then the one the
    # reader keeps is saved when it is new, has another key, or with
    # `autosave: true` when it changed.
    def save_one__assoc(link)
      target = target__assoc(link.link_name)
      target.take_replaced(tracked__transaction?).each { |old| drop_replaced__assoc(link, old) } unless target.nil?
      record = held_one__assoc(link.link_name)
      return nil if record.nil? || record.destroyed__record? || record.saving__assoc?

      if link.saves_changed? && record.marked_for_destruction?
        record.enlist__transaction!
        record.destroy if record.persisted?
        give_one__assoc(link.link_name, nil) unless record.persisted?
        return nil
      end
      return nil if link.link_autosave == :none

      keyed = child_linked__assoc?(link, record)
      return nil unless record.unsaved__assoc? || !keyed || (link.saves_changed? && record.changed_for_autosave?)

      link_child__assoc(link, record) unless keyed && record.persisted?
      refuse_save__assoc(link.link_name, record, link) unless held_saved__assoc?(link, record)
      nil
    end

    # A has_one record that another takes the place of at the save.
    def drop_replaced__assoc(link, old)
      if link.link_null
        columns = { link.link_key => nil }
        columns[link.link_type] = nil unless link.link_type == ""
        old.update_columns(columns)
      else
        old.enlist__transaction!
        old.destroy!
      end
      nil
    end

    # The associations whose lines have not run: parents before the row, the
    # others after it.
    def save_unlined__assoc(parents)
      return nil unless @linked__assoc

      link_names__assoc(parents ? [:parent] : [:many, :through, :one], true).each do |name|
        parents ? save_parent__assoc(name) : save_children__assoc(name)
      end
      nil
    end

    # The end of the transaction, for what the save wrote in it.
    # @api private
    def settle_targets__assoc(committed)
      targets = @targets__assoc
      targets.each { |_name, target| target.settle_target(committed) } unless targets.nil?
      nil
    end

    # --- writers ------------------------------------------------------------

    # `profile = record`, build_profile and create_profile (docs/design.md
    # D152): of a saved owner the record it had goes at once, by the
    # `dependent:` of the line, and with `saving` the new one is saved, both
    # or neither; an unsaved one keeps the record until its save.
    # @api private
    def replace_one__assoc(name, old, record, saving)
      return nil if old.nil? && record.nil?

      link = link__assoc(name)
      linked__assoc!
      record.linked__assoc! unless record.nil?
      other = record.nil? || !record.equal?(old) && record != old
      return nil if !other && !record.has_changes_to_save?

      if saving && @persisted
        together__assoc { write_one__assoc(link, old, record, other) }
      else
        remove_one__assoc(link, old) if other && !old.nil?
        unless record.nil?
          @persisted ? link_child__assoc(link, record) : wait__assoc(link, record)
        end
      end
      note_assigned__assoc(name, old) if other && !old.nil?
      nil
    end

    def write_one__assoc(link, old, record, other)
      remove_one__assoc(link, old) if other && !old.nil?
      return nil if record.nil?

      before = record.read_attribute(link.link_key.to_sym)
      link_child__assoc(link, record)
      return nil if record.saved_held__assoc?

      record.write_attribute(link.link_key.to_sym, before)
      raise RecordNotSaved, "Failed to save the new associated #{link.link_name}."
    end

    # As Rails, by a save of its own: its rules and callbacks run.
    def remove_one__assoc(link, old)
      unless @persisted && old.persisted?
        unlink_child__assoc(link, old) unless old.persisted?
        old.give_one__assoc(link.link_back, nil) unless link.link_back == ""
        return nil
      end
      old.enlist__transaction!
      case link.link_dependent
      when :destroy
        old.destroy
        return nil
      when :delete_all
        old.delete_parent__assoc
        return nil
      end
      before = old.read_attribute(link.link_key.to_sym)
      return nil if unlink_child__assoc(link, old) && old.save

      old.write_attribute(link.link_key.to_sym, before)
      raise RecordNotSaved, "Failed to remove the existing associated #{link.link_name}. The record failed to save " \
                            "after its foreign key was set to nil."
    end

    # create_profile, create_author: raises why the record was not saved.
    # @api private
    def created__assoc!(saved)
      return nil if saved

      raise_invalid__cast unless errors.empty?
      raise RecordNotSaved, "Failed to save the record"
    end

    # @api private
    def check_saved__assoc!
      return nil if @persisted

      raise RecordNotSaved, "You cannot call create unless the parent is saved"
    end

    # The block in a transaction: the open one, or one of its own.
    # @api private
    def together__assoc(&block)
      if Cybertrain::DB.in_transaction?
        block.call
      else
        Cybertrain::DB.transaction do |_c|
          block.call
          nil
        end
      end
      nil
    end

    # `comments = records` and `tag_ids = ids`: `current` are the records of
    # a saved owner now. Those that are not in the list go as `delete` has
    # them go, and the others are added, in one transaction; an unsaved owner
    # keeps the list for its save.
    # @api private
    def replace_many__assoc(name, rows, current, records)
      link = link__assoc(name)
      list = Array.new(0) { Model.new }
      records.each { |record| list << record unless AssociationTarget.held_in?(list, record) || list.include?(record) }
      if unsaved__assoc?
        target = target_made__assoc(name)
        target.replace_target(list, true, false)
        list.each { |record| wait__assoc(link, record) }
        return nil
      end
      forget_target__assoc(name)
      together__assoc { write_list__assoc(link, rows, current, list) }
      note_list__assoc(name, list)
      nil
    end

    # A record that waits for this one's save, and has it as its parent.
    def wait__assoc(link, record)
      record.linked__assoc!
      record.write_attribute(link.link_type.to_sym, link.link_type_value) unless link.link_type == ""
      record.give_one__assoc(link.link_back, self) unless link.link_back == ""
      nil
    end

    # The list is read again: what includes loaded is no longer what the rows
    # say.
    # @api private
    def unload__assoc(name) = nil

    # @api private
    def forget_target__assoc(name)
      targets = @targets__assoc
      targets.delete(name) unless targets.nil?
      unload__assoc(name)
      nil
    end

    def write_list__assoc(link, rows, current, list)
      gone = current.reject { |record| list.include?(record) }
      remove_many__assoc(link, rows, gone, false) unless gone.empty?
      list.each do |record|
        next if current.include?(record)
        next if add_one__assoc(link, record)

        raise RecordNotSaved, "Failed to replace #{link.link_name} because one or more of the new records could not be " \
                              "saved."
      end
      nil
    end

    # `create` and `create!` of a has_many. Answers nothing: a record that was
    # not saved stays with this one, whose save then says why.
    # @api private
    def create_one__assoc(name, record, strict)
      unload__assoc(name)
      if link__assoc(name).link_kind == :through
        together__assoc do
          strict ? record.save! : record.save
          collection_add__assoc(name, record.id) if record.persisted?
          nil
        end
      else
        strict ? record.save! : record.save
      end
      hold__assoc(name, record) unless record.persisted?
      nil
    end

    # Adds a record to a saved owner's has_many: false when it is not saved.
    # A through's new record that is invalid raises, as Rails' has it.
    # @api private
    def add_one__assoc(link, record)
      unload__assoc(link.link_name)
      if link.link_kind == :through
        record.enlist__transaction!
        record.save! if record.unsaved__assoc? || record.has_changes_to_save?
        collection_add__assoc(link.link_name, record.id)
        return true
      end
      link_child__assoc(link, record)
      record.saved_held__assoc?
    end

    # `<<`: a saved owner writes at once, all of them or none; one that is
    # not saved stays with the owner, whose own save then says why.
    # @api private
    def add_many__assoc(name, records)
      link = link__assoc(name)
      if unsaved__assoc?
        records.each { |record| hold__assoc(name, record) }
        return nil
      end
      if records.size == 1 && link.link_kind == :many
        hold__assoc(name, records[0]) unless add_one__assoc(link, records[0])
        return nil
      end
      done = true
      together__assoc do
        records.each { |record| done = false unless !done || add_one__assoc(link, record) }
        raise Cybertrain::DB::Rollback unless done

        nil
      end
      records.each { |record| hold__assoc(name, record) } unless done
      nil
    end

    # Takes the records out of a has_many: `rows` is its relation, narrowed
    # to nothing yet. By the `dependent:` of the line, or destroyed with
    # `destroying`; of a through only the rows between.
    # @api private
    def remove_many__assoc(link, rows, records, destroying)
      saved = records.select { |record| record.persisted? }
      target = target__assoc(link.link_name)
      records.each { |record| target.remove_target(record) } unless target.nil?
      unload__assoc(link.link_name)
      return nil if saved.empty?

      if link.link_kind == :through
        collection_unlink__assoc(link.link_name, saved.map { |record| record.id }, destroying)
      elsif destroying || link.link_dependent == :destroy
        saved.each do |record|
          record.enlist__transaction!
          record.destroy!
        end
      else
        rows.add_where({ "id" => saved.map { |record| record.id } })
        remove_rows__assoc(link, rows, link.link_dependent == :delete_all)
      end
      nil
    end

    # Deletes the rows of the relation, or sets their key to NULL; how many.
    # @api private
    def remove_rows__assoc(link, rows, deleting)
      count = 0
      if deleting
        count = rows.delete_all
      else
        columns = { link.link_key => nil }
        columns[link.link_type] = nil unless link.link_type == ""
        count = rows.update_all(columns)
      end
      count_rows__assoc(link.link_name, -count) unless count == 0
      count
    end

    # What gen writes for a model with a has_many whose rows a counter_cache
    # of this one counts, which such a statement does not move.
    # @api private
    def count_rows__assoc(name, by) = nil

    # --- update -------------------------------------------------------------

    # update and update! with an association among the attributes, whose rows
    # its writer writes at once: a save that says no undoes that too, and the
    # record keeps what it was given for its next save. Inside a transaction
    # of the application that is left to it, as in Rails.
    def update_rows__assoc?(attrs, strict)
      before = @assigned__assoc
      noted = { "" => Array.new(0) { Model.new } }
      @assigned__assoc = noted
      saved = false
      begin
        if Cybertrain::DB.in_transaction?
          assign_attributes(attrs)
          return strict ? save! : save
        end

        enlist__transaction!
        Cybertrain::DB.transaction(immediate: true) do |_c|
          assign_attributes(attrs)
          saved = strict ? save! : save
          raise Cybertrain::DB::Rollback unless saved

          nil
        end
      ensure
        @assigned__assoc = before
        keep_assigned__assoc(noted) unless saved || Cybertrain::DB.in_transaction?
      end
      saved
    end

    def writes_rows__assoc?(attrs)
      names = link_names__assoc([:many, :through, :one], false)
      return false if names.empty?

      found = false
      PermittedParams.assignable(attrs).each do |key, _value|
        name = Key.string_of(key)
        found = true if names.include?(name) || (name.end_with?("_ids") && !column?(name))
      end
      found
    end

    def note_list__assoc(name, list)
      noted = @assigned__assoc
      noted[name] = list unless noted.nil?
      nil
    end

    def note_assigned__assoc(name, old) = note_list__assoc(name, [old])

    def keep_assigned__assoc(noted)
      noted.each do |name, list|
        next if name == ""

        link = link__assoc(name)
        target = target_made__assoc(name)
        if link.link_kind == :one
          list.each { |old| target.replace_one_target(old) }
        else
          target.replace_target(list, false, true)
        end
      end
      nil
    end

    # The list of an update that was undone, through the writer.
    def write_assigned__assoc(name, target)
      list = target.target_records
      write_attribute(name.to_sym, list)
      target_made__assoc(name).written_target(list, tracked__transaction?)
      nil
    end

    # What gen writes for a model with a through that is written.
    #
    # The rows between of a through: adds one, removes those of the ids
    # (with their callbacks when `destroying`).
    # @api private
    def collection_unlink__assoc(name, ids, destroying)
      raise ArgumentError, "#{model_name} has no association #{name} to delete from"
    end
  end
end
