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

    # @api private
    def whole__assoc? = @whole__assoc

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
      owner.no_key__id? && owner.unsaved__assoc? && @readonly_reason == ""
    end

    # How many records the owner holds beside the rows; -1 when the records
    # are not to be counted so.
    # @api private
    def beside_rows__assoc
      return -1 if @records_preloaded

      target = held_target__assoc
      return -1 if target.nil? || rowless__assoc?(target)

      count = 0
      target.target_records.each do |record|
        # One that has a row may be linked by now.
        return -1 if record.persisted? && target.unlinked_target?(record)

        count += 1 if record.unsaved__assoc?
      end
      count
    end

    # Whether the target has a record that the rows do not say all of.
    # @api private
    def self.beside_rows__assoc?(target)
      beside = false
      target.target_records.each do |rec|
        beside = true if target.pending_target?(rec) || (rec.persisted? && rec.has_changes_to_save?)
      end
      beside
    end

    # The owner has got its id since this was read from it: the conditions
    # ask for that one, and not for the 0 there was.
    # @api private
    def rekey__assoc
      return nil if @association_owners.empty?

      owner = @association_owners[0]
      return nil unless owner.persisted?

      key = @waiting_key
      at = @where_columns.index(key)
      if at.nil?
        raise ArgumentError, "#{owner.model_name}##{@association_name} was read before the #{owner.model_name} was " \
                             "saved; read it again"
      end
      dot = key.index(".")
      table = dot.nil? ? "" : key[0, dot].to_s
      name = dot.nil? ? key : key[dot + 1, key.size].to_s
      value = owner.id
      link = owner.found_link__assoc(@association_name)
      value = owner.read_attribute(link.link_primary.to_sym) unless link.nil? || link.link_kind == :through
      own_terms__copy
      first = 0
      i = 0
      while i < at
        first += @where_bind_counts[i]
        i += 1
      end
      rest = @binds.drop(first + @where_bind_counts[at])
      @binds = @binds.take(first)
      # value_term__where appends to the binds.
      @wheres[at] = value_term__where(table == "" ? self : Relation.of_table__where(table), table, name, value)
      @where_bind_counts[at] = @binds.size - first
      Relation.append_binds(@binds, rest)
      if @owner_keys.key?(name)
        @owner_keys = @owner_keys.dup
        @owner_keys[name] = value
        @create_with[name] = value if @create_with.key?(name)
      end
      nil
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
      raise ArgumentError, "#{@association_name} takes #{record_class_name} records, new or saved " \
                           "(got #{record.class.name})"
    end

    # A record of an owner that has no id yet has no key: 0 is the id of no
    # record. The owner's save writes it.
    # @api private
    def unkeyed__assoc(record)
      owner = @association_owners[0]
      return nil unless owner.no_key__id? && owner.unsaved__assoc?

      @owner_keys.each { |name, _value| record.write_attribute(name.to_sym, nil) if name == @waiting_key }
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
      times_of = { "" => 0 }
      ids.each { |id| times_of[id.to_s] = (times_of[id.to_s] || 0) + 1 }
      by = { 1 => Cast.empty_array }
      ids.each do |id|
        next if id.to_s == "" || id.to_s == "0"

        times = times_of.delete(id.to_s)
        (by[times] ||= Cast.empty_array) << id unless times.nil?
      end
      by.each do |times, same|
        next if same.empty?

        rows = Relation.new(@table)
        rows.add_where({ key_name__id => same })
        rows.update_counters({ column => -times })
      end
      nil
    end

    # Whether the loaded records are to be made of what the owner holds: it
    # has some that the rows do not have, or were given to it since.
    # @api private
    def held_unread__assoc?
      return false unless @whole__assoc

      target = held_target__assoc
      return !@records_preloaded && rowless__assoc?(nil) if target.nil?
      return false if @records_preloaded && @held_version == target.target_version
      return true if rowless__assoc?(target)

      held = target.target_records
      @autosaved__assoc ? !held.empty? : Cybertrain::Relation.beside_rows__assoc?(target)
    end

    # The rows, a held record in the place of its own, then the new ones.
    # @api private
    def merged_rows__assoc(rows, rowless)
      out = Cybertrain::Relation.no_owners__assoc.dup
      target = held_target__assoc
      return out if target.nil?

      by_id = target.target_by_id
      read = Cybertrain::Relation.no_owners__assoc.dup
      rows.each do |row|
        next unless row.persisted?

        key = row.id.to_s
        held = by_id.key?(key)
        read << row unless held
        out << (held ? by_id[key] : row)
        by_id.delete(key) if held
      end
      target.target_records.each do |record|
        next if record.destroyed__record?

        # One that waits for its row between may have got it since.
        waits = record.unsaved__assoc? || (target.unlinked_target?(record) && by_id.key?(record.id.to_s))
        out << record if rowless || waits
      end
      target.keep_rows_target(read) if @autosaved__assoc
      @held_version = target.target_version
      @held_merged = true
      out
    end

    # Those of the records that the owner does not hold yet, kept by it.
    # @api private
    def keep_loaded__assoc(records)
      return nil if records.empty?

      target = @association_owners[0].target_made__assoc(@association_name)
      by_id = target.target_by_id
      read = Cybertrain::Relation.no_owners__assoc.dup
      records.each { |rec| read << rec unless by_id.key?(rec.id.to_s) }
      target.keep_rows_target(read)
      nil
    end

    # The records given to a writer, one or several, each a record of this
    # association's model.
    # @api private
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

    # The attributes of a record built here: what the conditions say, then
    # `attrs`, then the owner's keys, last, after an attribute that writes
    # the key too (`post: other`).
    # @api private
    def made_attributes__assoc(attrs)
      check_writable__assoc(true)
      refuse_list__assoc(attrs)
      rekey__assoc unless @waiting_key == ""
      h = Cybertrain::Cast.empty_hash
      create_with_attrs.each { |k, v| h[k] = v }
      PermittedParams.assignable(attrs).each { |k, v| h[k.to_s] = v }
      @owner_keys.each do |k, v|
        h.delete(k)
        h[k] = v
      end
      h
    end

    # A record that build has made, given its owner.
    # @api private
    def own_made__assoc(rec)
      return nil if @association_owners.empty?

      unkeyed__assoc(rec)
      rec.give_one__assoc(@inverse_name, @association_owners[0]) unless @inverse_name == ""
      nil
    end

    # @api private
    def owned_rows__bulk(rows)
      check_writable__assoc
      if association_through?
        raise ArgumentError, "#{@association_name}: a through writes no rows in bulk, as in Rails; write them with " \
                             "#{record_class_name}"
      end
      out = [Cybertrain::Model.bulk_empty_row]
      out.clear
      given = create_with_attrs
      Cybertrain::Model.bulk_given(rows).each do |row|
        cells = Cybertrain::Model.bulk_empty_row
        row.each { |name, value| cells[name.to_s] = value }
        given.each { |name, value| cells[name] = value }
        out << cells
      end
      out
    end

    # `<<`: the key is set by the owner, which saves the records, and here
    # what else the chain says.
    # @api private
    def push__assoc(rec)
      check_writable__assoc
      owner = association_owner
      records = given__assoc([rec])
      unless association_through?
        rekey__assoc unless @waiting_key == ""
        values = pushed_values__assoc.reject { |k, _v| @owner_keys.key?(k) }
        records.each { |record| record.assign_attributes(values) } unless values.empty?
      end
      owner.add_many__assoc(@association_name, records)
    end

    # delete and destroy: `rows` is the association's, narrowed to nothing.
    # @api private
    def remove_found__assoc(rows, records, destroying)
      link = written_link__assoc
      owner = association_owner
      owner.together__assoc { owner.remove_many__assoc(link, rows, records, destroying) }
      @records_preloaded = false
      nil
    end

    # @api private
    def replace_rows__assoc(rows, current, list)
      association_owner.replace_many__assoc(@association_name, rows, current, list)
      @records_preloaded = false
      nil
    end

    # What only the relation of an association has (TypedAssociation): of
    # any other these say so.
    # @api private
    def refuse_association__assoc
      written_link__assoc
      raise ArgumentError, "#{record_class_name}: no has_many of a model leads to it; nothing to add to or take from"
    end

    def <<(_record) = refuse_association__assoc
    def push(*_records) = refuse_association__assoc
    def append(*_records) = refuse_association__assoc
    def concat(*_records) = refuse_association__assoc
    def delete(*_records) = refuse_association__assoc
    def destroy(*_records) = refuse_association__assoc
    def replace(_records) = refuse_association__assoc
    def clear = refuse_association__assoc
  end

  module TypedRelation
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
      rec = build_record(made_attributes__assoc(attrs))
      own_made__assoc(rec)
      rec
    end

    # The bulk writes of the model for rows of this relation: each row gets
    # what a record built here starts with.
    def insert_all(rows, returning: [:id], record_timestamps: true)
      build_record(Cybertrain::Cast.empty_hash).class
        .insert_all(owned_rows__bulk(rows), returning: returning, record_timestamps: record_timestamps)
    end

    def upsert_all(rows, unique_by: [:id], update_only: nil, returning: [:id], record_timestamps: true)
      build_record(Cybertrain::Cast.empty_hash).class
        .upsert_all(owned_rows__bulk(rows), unique_by: unique_by, update_only: update_only, returning: returning,
                                            record_timestamps: record_timestamps)
    end

    def upsert(attrs, unique_by: nil, update_only: nil, on_duplicate: nil, returning: nil, record_timestamps: true)
      build_record(Cybertrain::Cast.empty_hash).class
        .upsert(owned_rows__bulk([attrs])[0], unique_by: unique_by, update_only: update_only,
                                              on_duplicate: on_duplicate, returning: returning,
                                              record_timestamps: record_timestamps)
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

    # The rows are deleted by one statement: no callback runs. An
    # association's own delete_all is TypedAssociation's.
    def delete_all(dependent = nil)
      raise ArgumentError, "delete_all takes no argument here: only that of an association does" unless dependent.nil?

      delete_rows__write
    end

    # Loads the records and destroys each, so callbacks run.
    def destroy_all = destroy_each__write(to_a)

    def destroy_each__write(records)
      i = 0
      while i < records.size
        records[i].destroy
        i += 1
      end
      records
    end

    # From memory when preloaded (Rails' size on a loaded relation), else how
    # many records to_a has.
    def size = records_preloaded? ? @preloaded.size : selected_rows__sql
    def empty? = records_preloaded? ? @preloaded.empty? : !exists?

    # TypedAssociation's, for `autosave: true`.
    # @api private
    def keep_read__assoc(_records) = nil
  end

  # What the relations of a model have that a has_many leads to, beside
  # TypedRelation: the others are compiled without it.
  # @api private
  module TypedAssociation
    # As base (Relation#records_preloaded?), and when the owner holds records
    # that the rows do not have: those are then the loaded ones, with the
    # rows'. Asked again after each record given to the owner.
    def records_preloaded?
      merge_held__assoc if held_unread__assoc?
      @records_preloaded
    end

    def merge_held__assoc
      rowless = rowless__assoc?(held_target__assoc)
      rows = empty_records
      rows = @records_preloaded ? @preloaded : loaded_rows__assoc unless rowless
      @preloaded = typed_rows__assoc(merged_rows__assoc(plain_rows__assoc(rows), rowless))
      mark_records_preloaded
      nil
    end

    # The records as Model's, for the methods that are compiled once, and
    # back.
    def plain_rows__assoc(rows)
      out = Cybertrain::Relation.no_owners__assoc.dup
      i = 0
      while i < rows.size
        out << rows[i]
        i += 1
      end
      out
    end

    def typed_rows__assoc(records)
      out = empty_records
      records.each do |record|
        rec = typed_record__assoc(record)
        out << rec unless rec.nil?
      end
      out
    end

    # Of an association with `autosave: true`: the records that are read are
    # kept in the owner, whose save writes their changes, as Rails does with
    # its loaded target. The next read asks the database again, like that of
    # any association here, and answers the kept record for its row.
    # @api private
    def autosaved__assoc
      @autosaved__assoc = true
      keep_loaded__assoc(plain_rows__assoc(@preloaded)) if @records_preloaded
      self
    end

    # @api private
    def keep_read__assoc(records)
      keep_loaded__assoc(plain_rows__assoc(records)) if @autosaved__assoc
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
      if found.empty? && !(owner.no_key__id? && owner.unsaved__assoc?)
        chained__copy.where(id: id).to_a.each do |rec|
          found << rec
          owner.put_row__assoc(@association_name, rec)
        end
      end
      found.empty? ? nil : found[0]
    end

    # `post.comments << comment` (D152): sets the key and what the chain
    # says, and saves the record; `post.tags << tag` saves a new tag and
    # writes the middle row. Takes an Array of records too, which are saved
    # all or none. An unsaved owner holds them until its save. Answers self.
    def <<(rec)
      push__assoc(rec)
      self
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
      records = Cybertrain::Relation.no_owners__assoc.dup
      given.each do |value|
        case value
        when Integer, String then records << find(value)
        else given__assoc([value]).each { |record| records << record }
        end
      end
      remove_found__assoc(chained__copy, records, destroying)
      typed_rows__assoc(records)
    end

    # `post.comments = comments`: the records that are not in the list go as
    # `delete` has them go, the others are added; an unsaved owner holds the
    # list until its save. Answers self.
    def replace(records)
      written_link__assoc
      list = given__assoc([records])
      rows = association_owner.unsaved__assoc? ? empty_records : loaded_rows__assoc
      replace_rows__assoc(chained__copy, plain_rows__assoc(rows), list)
      self
    end

    # `post.comment_ids = ids`: an id that no record has raises
    # RecordNotFound before anything is written, as in Rails. A through takes
    # a record as often as its id is there.
    # @api private
    def replace_ids__assoc(value)
      ids = collection_ids__id(value)
      found = same_relation.find_all__write(ids)
      if association_through? && found.size < ids.size
        list = empty_records
        ids.each { |id| found.each { |record| list << record if record.id == id } }
        found = list
      end
      replace(found)
      nil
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

    # Of an association as its reader answers it, one that a callback keeps
    # raises RecordNotDestroyed and all stay; of a through the rows between
    # are destroyed, not the records.
    def destroy_all
      out = to_a
      return destroy_each__write(out) unless @whole__assoc

      remove_found__assoc(chained__copy, plain_rows__assoc(out), true)
      association_owner.forget_target__assoc(@association_name)
      out
    end

    # The new records that the owner holds count too.
    def size
      beside = beside_rows__assoc
      return selected_rows__sql + beside if beside > 0

      records_preloaded? ? @preloaded.size : selected_rows__sql
    end

    def empty?
      return false if beside_rows__assoc > 0

      records_preloaded? ? @preloaded.empty? : !exists?
    end
  end
end
