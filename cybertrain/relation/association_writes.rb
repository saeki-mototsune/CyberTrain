# Cybertrain::Relation, continued: writing through an association
# (`post.comments << comment`, docs/design.md D152), and the records its owner
# holds for its save (cybertrain/model/association_writes.rb), which the
# relation of the association itself lists with its rows. A chain method's
# copy is a query and nothing else, as in Rails. What does not name the
# records' type is the base class's, compiled once. Required at the end of
# cybertrain/relation.rb.
module Cybertrain
  class Relation
    # A query on the association, no longer the association as its reader
    # answers it (@whole__assoc).
    # @api private
    def part__assoc!
      @whole__assoc = false
      nil
    end

    # What the owner holds for this association, nil for nothing that its
    # rows do not say.
    # @api private
    def held_target__assoc
      return nil unless @whole__assoc

      @association_owners[0].target__assoc(@association_name)
    end

    # Whether the rows have nothing to add: the owner has no row that they
    # could name, or holds all there are.
    # @api private
    def rowless__assoc?(target)
      return true if !target.nil? && target.target_assigned?

      owner = @association_owners[0]
      owner.id == 0 && owner.unsaved__assoc? && @readonly_reason == ""
    end

    # How many records the owner holds beside the rows; -1 when the records
    # are not to be counted so.
    # @api private
    def beside_rows__assoc
      return -1 if @records_preloaded

      target = held_target__assoc
      return -1 if target.nil? || rowless__assoc?(target)

      target.target_records.count { |record| record.unsaved__assoc? }
    end

    # Whether the list has a record that the rows do not say all of.
    # @api private
    def self.beside_rows__assoc?(records)
      records.any? { |record| record.unsaved__assoc? || (record.persisted? && record.has_changes_to_save?) }
    end

    # The link of this association, and its owner once it is one that can be
    # written.
    def written_link__assoc
      check_writable__assoc
      association_owner.link__assoc(@association_name)
    end

    # Raises unless each is a record of this association's model.
    # @api private
    def refuse_type__assoc(record)
      raise ArgumentError, "#{@association_name} takes #{record_class_name} (got #{record.class.name})"
    end

    # A record of an owner that has no id yet has no key: 0 is the id of no
    # record. The owner's save writes it.
    # @api private
    def unkeyed__assoc(record)
      owner = @association_owners[0]
      return nil unless owner.id == 0 && owner.unsaved__assoc?

      @owner_keys.each { |name, value| record.write_attribute(name.to_sym, nil) if value == 0 }
      nil
    end

    # The owner holds a record built here until its save.
    # @api private
    def hold_built__assoc(record)
      return nil if @association_owners.empty?

      @association_owners[0].hold__assoc(@association_name, record)
    end

    # @api private
    def create_owned__assoc(record, strict)
      owner = @association_owners[0]
      owner.check_saved__assoc!
      owner.create_one__assoc(@association_name, record, strict)
    end

    # Rails builds several of an Array.
    # @api private
    def refuse_list__assoc(attrs)
      case attrs
      when Array
        raise ArgumentError, "build and create take the attributes of one record; for several write " \
                             "list.each { |attrs| #{@association_name == "" ? "relation" : @association_name}.build(attrs) }"
      end
      nil
    end

    # The rows to delete or to take the key from, of the whole association.
    # @api private
    def delete_association__assoc(rows, dependent)
      link = written_link__assoc
      owner = association_owner
      deleting = link.link_dependent == :delete_all || link.link_dependent == :destroy
      case dependent
      when nil then deleting = true unless link.link_declared
      when :delete_all then deleting = true
      when :nullify then deleting = false
      else raise ArgumentError, "Valid values are :nullify or :delete_all"
      end
      owner.forget_target__assoc(@association_name)
      return owner.collection_unlink__assoc(@association_name, rows.ids, false) if link.link_kind == :through

      count = 0
      owner.together__assoc { count = owner.remove_rows__assoc(link, rows, deleting) }
      count
    end

    # The counter column of the rows that `ids` name, less one for each time
    # an id is there (a through's `delete`, whose rows between go without
    # callbacks).
    # @api private
    def uncount_rows__assoc(column, ids)
      # Not Array#tally: compiled, the ids of a relation have none.
      times_of = { 0 => 0 }
      ids.each { |id| times_of[id] = (times_of[id] || 0) + 1 }
      by = { 1 => Array.new(0) { 0 } }
      times_of.each { |id, times| (by[times] ||= Array.new(0) { 0 }) << id unless id == 0 }
      by.each do |times, same|
        next if same.empty?

        rows = Relation.new(@table)
        rows.add_where({ "id" => same })
        rows.update_counters({ column => -times })
      end
      nil
    end
  end

  module TypedRelation
    # As base (Relation#records_preloaded?), and when the owner holds records
    # that the rows do not have: those are then the loaded ones, with the
    # rows'. Asked again after each record given to the owner.
    def records_preloaded?
      return @records_preloaded unless @whole__assoc

      target = held_target__assoc
      rowless = rowless__assoc?(target)
      if target.nil?
        return true if @records_preloaded
        return false unless rowless

        @preloaded = empty_records
        mark_records_preloaded
        return true
      end
      return true if @records_preloaded && @held_version == target.target_version
      held = target.target_records
      beside = @autosaved__assoc ? !held.empty? : Cybertrain::Relation.beside_rows__assoc?(held)
      return @records_preloaded unless rowless || beside

      merge_held__assoc(target, rowless)
      @held_version = target.target_version
      @held_merged = true
      mark_records_preloaded
      true
    end

    # The rows, a held record in the place of its own, then the new ones.
    def merge_held__assoc(target, rowless)
      rows = empty_records
      rows = @records_preloaded ? @preloaded : loaded_rows__assoc unless rowless
      by_id = target.target_by_id
      out = empty_records
      read = Cybertrain::Relation.no_owners__assoc.dup
      rows.each do |row|
        next unless row.persisted?

        same = by_id.key?(row.id) ? typed_record__assoc(by_id[row.id]) : nil
        read << row if same.nil?
        out << (same.nil? ? row : same)
      end
      target.target_records.each do |record|
        rec = typed_record__assoc(record)
        next if rec.nil? || rec.destroyed__record?

        out << rec if rowless || rec.unsaved__assoc?
      end
      target.keep_rows_target(read) if @autosaved__assoc
      @preloaded = out
      nil
    end

    # Of an association with `autosave: true`: the records that are read are
    # kept in the owner, whose save writes their changes, as Rails does with
    # its loaded target. The next read asks the database again, like that of
    # any association here, and answers the kept record for its row.
    # @api private
    def autosaved__assoc
      @autosaved__assoc = true
      keep_loaded__assoc(@preloaded) if @records_preloaded
      self
    end

    def keep_loaded__assoc(records)
      return nil if records.empty?

      target = @association_owners[0].target_made__assoc(@association_name)
      by_id = target.target_by_id
      read = Cybertrain::Relation.no_owners__assoc.dup
      records.each { |rec| read << rec unless by_id.key?(rec.id) }
      target.keep_rows_target(read)
      nil
    end

    # The record of the association that has this id, held by the owner from
    # now on: nested attributes change it. nil without one.
    def nested_row__assoc(id)
      owner = @association_owners[0]
      found = empty_records
      held = owner.held_row__assoc(@association_name, id)
      unless held.nil?
        rec = typed_record__assoc(held)
        found << rec unless rec.nil?
      end
      if found.empty? && !(owner.id == 0 && owner.unsaved__assoc?)
        chained__copy.where(id: id).to_a.each do |rec|
          found << rec
          owner.put_row__assoc(@association_name, rec)
        end
      end
      found.empty? ? nil : found[0]
    end

    # The records given to a writer, one or several, each a record of this
    # association's model.
    def given__assoc(records)
      out = Cybertrain::Relation.no_owners__assoc.dup
      records.each do |given|
        case given
        when Array then given__assoc(given).each { |record| out << record }
        when Cybertrain::Relation then given__assoc(given.to_a).each { |record| out << record }
        when Cybertrain::Model
          refuse_type__assoc(given) if typed_record__assoc(given).nil?
          out << given
        else refuse_type__assoc(given)
        end
      end
      out
    end

    # A new record with this relation's `where` equality values and
    # `attrs` (D152, Rails' scope_for_create): `post.comments.build(body:
    # "x")` has its post_id, whatever attrs say of that. The owner of an
    # association holds it: it is listed with the others, and saved with the
    # owner. A block gets it.
    def build(attrs = {}, &blk)
      rec = made__assoc(attrs)
      blk.call(rec) unless blk.nil?
      hold_built__assoc(rec)
      rec
    end

    # build, but for the owner's holding it.
    def made__assoc(attrs)
      check_writable__assoc(true)
      refuse_list__assoc(attrs)
      h = Cybertrain::Cast.empty_hash
      create_with_attrs.each { |k, v| h[k] = v }
      PermittedParams.assignable(attrs).each { |k, v| h[k.to_s] = v }
      # Last, after an attribute that writes the key too (`post: other`).
      @owner_keys.each do |k, v|
        h.delete(k)
        h[k] = v
      end
      rec = build_record(h)
      return rec if @association_owners.empty?

      unkeyed__assoc(rec)
      return rec if @inverse_name == ""

      owner = @association_owners[0]
      set_inverse__assoc(rec, owner, @inverse_name)
      rec.give_one__assoc(@inverse_name, owner) if owner.unsaved__assoc?
      rec
    end

    # build, then save; a has_many :through also writes the middle row.
    # Answers the record, saved or not (its errors say why).
    def create(attrs = {}, &blk)
      rec = made__assoc(attrs)
      blk.call(rec) unless blk.nil?
      save_built__write(rec, false)
      rec
    end

    # build, then save!.
    def create!(attrs = {}, &blk)
      rec = made__assoc(attrs)
      blk.call(rec) unless blk.nil?
      save_built__write(rec, true)
      rec
    end

    # `post.comments << comment` (D152): sets the key and what the chain
    # says, and saves the record; `post.tags << tag` saves a new tag and
    # writes the middle row. Takes an Array of records too, which are saved
    # all or none. An unsaved owner holds them until its save. Answers self.
    def <<(rec)
      check_writable__assoc
      owner = association_owner
      records = given__assoc([rec])
      values = pushed_values__assoc
      records.each { |record| push__assoc(record, values) }
      owner.add_many__assoc(@association_name, records)
      self
    end

    # What the chain says, but for the owner's key, which its save or this
    # write sets.
    def push__assoc(record, values)
      values.each { |k, v| record.write_attribute(k.to_sym, v) unless @owner_keys.key?(k) } unless association_through?
      nil
    end

    def push(*records) = self << records
    def append(*records) = self << records
    def concat(*records) = self << records

    # `post.comments.delete(comment)` (D152): the owner's dependent:
    # strategy for a has_many (destroy, delete, else the key set to NULL);
    # the middle rows for a has_many :through. Takes records and ids.
    # Answers nil (Rails answers the records; NOTES rule 34 keeps one return
    # type per name).
    def delete(*records)
      remove__assoc(records, false)
      nil
    end

    # `post.comments.destroy(comment)`: destroys the records, or of a through
    # the rows between, with their callbacks; one that a callback keeps
    # raises RecordNotDestroyed. Takes records and ids. Answers the records.
    def destroy(*records) = remove__assoc(records, true)

    def remove__assoc(given, destroying)
      link = written_link__assoc
      found = empty_records
      given.each do |value|
        case value
        when Integer, String then found << find(value)
        else
          given__assoc([value]).each do |record|
            rec = typed_record__assoc(record)
            found << rec unless rec.nil?
          end
        end
      end
      remove_found__assoc(link, found, destroying)
      found
    end

    def remove_found__assoc(link, found, destroying)
      owner = association_owner
      records = Cybertrain::Relation.no_owners__assoc.dup
      found.each { |rec| records << rec }
      rows = chained__copy
      owner.together__assoc { owner.remove_many__assoc(link, rows, records, destroying) }
      @records_preloaded = false
      nil
    end

    # `post.comments = comments`: the records that are not in the list go as
    # `delete` has them go, the others are added; an unsaved owner holds the
    # list until its save. Answers self.
    def replace(records)
      written_link__assoc
      list = given__assoc([records])
      current = Cybertrain::Relation.no_owners__assoc.dup
      owner = association_owner
      loaded_rows__assoc.each { |rec| current << rec } unless owner.unsaved__assoc?
      owner.replace_many__assoc(@association_name, chained__copy, current, list)
      @records_preloaded = false
      self
    end

    # `delete_all` of the association: its records lose their key, or go
    # with `dependent: :destroy` or `:delete_all`, by one statement without
    # callbacks; of a through the rows between go. Answers self.
    def clear
      delete_all
      self
    end

    # Of an association as its reader answers it, what `dependent:` says is
    # done to the rows, or what is given: `:nullify` or `:delete_all`. Of any
    # other relation the rows are deleted (Relation#delete_all).
    def delete_all(dependent = nil)
      return delete_rows__write if !@whole__assoc && dependent.nil?
      raise ArgumentError, "delete_all takes no argument here: only that of an association does" unless @whole__assoc

      count = delete_association__assoc(chained__copy, dependent)
      @records_preloaded = false
      count
    end

    # Loads the records and destroys each, so callbacks run. Of an
    # association as its reader answers it, one that a callback keeps raises
    # RecordNotDestroyed and all stay; of a through the rows between are
    # destroyed, not the records.
    def destroy_all
      out = to_a
      if @whole__assoc
        remove_found__assoc(written_link__assoc, out, true)
        association_owner.forget_target__assoc(@association_name)
        return out
      end

      i = 0
      while i < out.size
        out[i].destroy
        i += 1
      end
      out
    end

    # From memory when preloaded (Rails' size on a loaded relation), else how
    # many records to_a has: a select's carry their id, so distinct takes
    # none of them away. The new ones that the owner holds count too.
    def size
      beside = beside_rows__assoc
      return count_rows__sql + beside if beside > 0

      records_preloaded? ? @preloaded.size : count_rows__sql
    end

    def empty?
      return false if beside_rows__assoc > 0

      records_preloaded? ? @preloaded.empty? : !exists?
    end
  end
end
