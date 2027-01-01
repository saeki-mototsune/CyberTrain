# Cybertrain::TypedRelation, continued: the finders, and what finds or
# creates (find, take, sole, find_or_create_by, create_or_find_by,
# first_or_create, ...). Required at the end of cybertrain/relation.rb,
# after relation/typed.rb.
require "cybertrain/generator/inflector"

module Cybertrain
  # Raised by `sole` and `find_sole_by` when more than one record matches,
  # as Rails' ActiveRecord::SoleRecordExceeded. An application raises it with
  # the model or the relation, as in Rails, or with a message.
  # @api public
  class SoleRecordExceeded < RecordError
    def initialize(given = nil)
      case given
      when nil then super("Wanted only one record")
      when Class then super("Wanted only one #{given.name}")
      when Relation then super("Wanted only one #{given.record_class_name}")
      else super("#{given}")
      end
    end
  end

  class Relation
    # The row at `index` of the relation's window, by its order (by id when
    # it has none).
    def nth_row__find(index)
      return nil if @none || (@limit >= 0 && index >= @limit)

      pick_row(order_or_id, @offset + index)
    end

    # A row, by the relation's order if it has one: `take`.
    def any_row__find
      return nil if no_rows__sql?

      pick_row(@order, @offset)
    end

    # The ids that `find(ids)` looks for: those of the window a limit and
    # offset leave when no order sorts the records, which then come in the
    # order of the ids; [] when the query is to sort and cut them itself.
    def ids_in_window__find(ids)
      from = @offset < ids.size ? @offset : ids.size
      count = ids.size - from
      count = @limit if @limit >= 0 && @limit < count
      ids[from, count]
    end

    def ordered__find? = @order != ""

    # Whether a limit or an offset cuts the relation.
    def cut__find? = @limit >= 0 || @offset > 0

    def unwindow__find
      @limit = -1
      @offset = 0
      @offset_given = false
      nil
    end

    # What `find` is given as an id, as Rails casts it: "01", 1.0 and
    # "1-title" are the id 1, on both databases. A record is its id. Asked
    # only of what Cast.int_fits?: no row has an id outside 64 bits.
    def self.id_of__find(value)
      case value
      when Integer then value
      when String, Float then Cast.int(value)
      when Model then value.id
      else raise ArgumentError, "find: #{value.inspect} is no id"
      end
    end

    # The id of the row that `value` may find, nil for what no row has: past
    # 64 bits, and a level or a file that a request sent for the id.
    def self.row_id__find(value)
      return nil if Relation.request_object?(value) || !Cast.int_fits?(value)

      Relation.id_of__find(value)
    end

    # What finds or creates builds a record from its condition: the Hash of
    # it, of request parameters once they are permitted.
    def self.check_attributes__find(method, cond)
      case cond
      when Hash then cond
      when Params then PermittedParams.assignable(cond)
      else raise ArgumentError, "#{method} takes a Hash of attributes"
      end
    end

    # The id a new record is asked to have, nil for none.
    def self.given_id__write(attrs, conditions)
      attrs.each { |name, value| return value if name.to_s == "id" }
      conditions["id"]
    end

    # The id that `find` names for `value` when no row has it: none for text
    # that is no number, which no row was looked for by.
    def self.id_asked__find(value, row) = value.is_a?(String) && !value.match?(/\A\s*[-+]?\d/) ? nil : row

    # `find`'s exception; `id` nil unless one id was asked for.
    def self.not_found__find(model_name, message, id) = Cybertrain::RecordNotFound.new(message, model_name, "id", id)

    # Rails' message for the ids (as text) `find` did not find.
    def self.missing_ids__find(model_name, ids, found, lost)
      text = "Couldn't find all #{Inflector.pluralize(model_name)} with 'id': (#{ids.join(", ")}) (found #{found} results, but was " \
             "looking for #{ids.size})."
      return text if lost.empty?

      many = lost.size > 1
      "#{text} Couldn't find #{many ? Inflector.pluralize(model_name) : model_name} with id#{"s" if many} " \
        "#{lost.join(", ")}."
    end
  end

  module TypedRelation
    # The record of an id; for several (`find(1, 2)`, `find([1, 2])`) an
    # Array of the records in the order of the ids, or of the relation when
    # it has one. RecordNotFound when one is missing. With a block, the
    # first record it is true for, or nil.
    def find(id = nil, *more, &blk)
      return to_a.detect(&blk) unless blk.nil?

      case id
      when Array
        raise ArgumentError, "find takes ids or one Array of them" unless more.empty?

        return find_all__write(id)
      end
      unless more.empty?
        ids = Cybertrain::Cast.empty_array
        ids << id
        more.each { |other| ids << other }
        return find_all__write(ids)
      end
      if id.nil?
        text = "Couldn't find #{record_class_name} without an ID"
        raise Cybertrain::Relation.not_found__find(record_class_name, text, nil)
      end

      row = Cybertrain::Relation.row_id__find(id)
      rec = row.nil? ? nil : where(id: row).first
      if rec.nil?
        text = "Couldn't find #{record_class_name} with id=#{id}"
        asked = Cybertrain::Relation.id_asked__find(id, row)
        raise Cybertrain::Relation.not_found__find(record_class_name, text, asked)
      end
      rec
    end

    def find_all__write(given)
      out = empty_records
      return out if given.empty?

      ids = Array.new(0) { 0 }
      names = Array.new(0) { "" }
      only = nil
      given.each do |value|
        next if value.nil?

        row = Cybertrain::Relation.row_id__find(value)
        fits = !row.nil?
        id = fits ? row.to_i : 0
        name = fits ? id.to_s : value.to_s
        next if names.include?(name)

        only = names.empty? ? Cybertrain::Relation.id_asked__find(value, row) : nil
        names << name
        ids << id if fits
      end
      if names.empty?
        text = "Couldn't find #{record_class_name} without an ID"
        raise Cybertrain::Relation.not_found__find(record_class_name, text, nil)
      end

      find_beside__write(ids, names) if names.size > ids.size

      rel = chained__copy
      sorted = ordered__find?
      asked = ids_in_window__find(ids)
      rel.unwindow__find unless sorted
      found = rel.where(id: sorted ? ids : asked).to_a
      at = { 0 => 0 }
      at.delete(0)
      i = -1
      found.each do |rec|
        i += 1
        at[rec.id] = i
      end
      if at.size != asked.size
        # With an order and a window the query itself left some out.
        lost = ids.reject { |id| at.key?(id) || (sorted && asked.size < ids.size) }.map { |id| id.to_s }
        text = Cybertrain::Relation.missing_ids__find(record_class_name, asked.map { |id| id.to_s }, at.size, lost)
        raise Cybertrain::Relation.not_found__find(record_class_name, text, only)
      end
      return found if sorted

      asked.each { |id| out << found[at[id].to_i] }
      out
    end

    # Raises for ids of which some no row can have (`names` has them all,
    # `ids` the others).
    def find_beside__write(ids, names)
      rel = chained__copy
      rel.unwindow__find
      there = rel.where(id: ids).ids.map { |id| id.to_s }
      lost = names.reject { |name| there.include?(name) }
      text = Cybertrain::Relation.missing_ids__find(record_class_name, names, names.size - lost.size, lost)
      raise Cybertrain::Relation.not_found__find(record_class_name, text, nil)
    end

    # A record, in no order but the relation's own; `take(n)` an Array of
    # up to n.
    def take(count = nil)
      unless count.nil?
        raise ArgumentError, "take: the count must not be negative" if count < 0
        return to_a.take(count) if records_preloaded?

        return limit(count).to_a
      end
      return first if records_preloaded?

      row = any_row__find
      return nil if row.nil?

      load_one(row)
    end

    def take! = found__write!(take)
    def first! = found__write!(first)
    def last! = found__write!(last)
    def second = nth__write(1)
    def second! = found__write!(nth__write(1))
    def third = nth__write(2)
    def third! = found__write!(nth__write(2))
    def fourth = nth__write(3)
    def fourth! = found__write!(nth__write(3))
    def fifth = nth__write(4)
    def fifth! = found__write!(nth__write(4))
    def forty_two = nth__write(41)
    def forty_two! = found__write!(nth__write(41))
    def second_to_last = nth_from_last__find(2)
    def second_to_last! = found__write!(nth_from_last__find(2))
    def third_to_last = nth_from_last__find(3)
    def third_to_last! = found__write!(nth_from_last__find(3))

    def nth__write(index)
      if records_preloaded?
        return nil if index >= @preloaded.size

        return @preloaded[index]
      end
      row = nth_row__find(index)
      return nil if row.nil?

      load_one(row)
    end

    # The record `place` from the end of the relation's window, the last at 1.
    def nth_from_last__find(place)
      unless records_preloaded? || cut__find?
        rel = chained__copy
        rel.set_reversed__order
        return rel.nth__write(place - 1)
      end
      found = in_order__find
      place > found.size ? nil : found[found.size - place]
    end

    # What `first(count)` answers. As in Rails, no more than the relation's
    # own limit leaves, and none for a negative count.
    def first_records__find(count)
      return empty_records if count < 1
      return to_a.take(count) if records_preloaded?

      rel = chained__copy
      rel.set_order(:id) unless ordered__find?
      rel.set_limit(count) if @limit < 0 || count < @limit
      rel.to_a
    end

    # What `last(count)` answers: of a window its last records, which loads
    # the window.
    def last_records__find(count)
      raise ArgumentError, "last: the count must not be negative" if count < 0
      return in_order__find.last(count) if records_preloaded? || cut__find?

      rel = chained__copy
      rel.set_reversed__order
      rel.set_limit(count)
      rel.to_a.reverse
    end

    # The records by the relation's order, by id when it has none; the
    # preloaded ones as they are.
    def in_order__find
      return to_a if records_preloaded? || ordered__find?

      rel = chained__copy
      rel.set_order(:id)
      rel.to_a
    end

    def found__write!(rec)
      raise Cybertrain::RecordNotFound.new("Couldn't find #{record_class_name}", record_class_name, "id") if rec.nil?

      rec
    end

    # The one record there is: RecordNotFound without one,
    # SoleRecordExceeded with several.
    def sole
      rel = chained__copy
      rel.set_limit(2) if @limit < 0 || @limit > 2
      rel.set_order(:id) unless ordered__find?
      found = records_preloaded? ? @preloaded : rel.to_a
      found__write!(nil) if found.empty?
      raise Cybertrain::SoleRecordExceeded, "Wanted only one #{record_class_name}" if found.size > 1

      found[0]
    end

    def find_sole_by(cond, *binds) = where(cond, *binds).sole

    # --- find or create -----------------------------------------------------
    #
    # A new record starts with the relation's own equality conditions and
    # the ones given, as in Rails; a block gets it before it is saved.

    def find_or_initialize_by(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("find_or_initialize_by", cond)
      rec = find_by(given)
      return rec unless rec.nil?

      made = build_given_id__write(given)
      blk.call(made) unless blk.nil?
      hold_built__assoc(made)
      made
    end

    # build, for a record that keeps the id it is asked for by: under a new
    # one the next call would not find it, and add another.
    def build_given_id__write(given)
      attrs = PermittedParams.assignable(given)
      id = Cybertrain::Relation.given_id__write(attrs, create_with_attrs)
      return made__assoc(attrs) if id.nil?

      made = Cybertrain::Cast.int_fits?(id) ? made__assoc(attrs) : nil
      if made.nil? || made.id == 0
        raise ArgumentError, "a new #{record_class_name} cannot have the id it is asked for by: it is no id"
      end
      made
    end

    # The record `given` finds, else a new one, saved or not (its errors say
    # why). When another process inserts the row between the two, the unique
    # index refuses this INSERT and that row is answered
    # (create_or_find__write).
    def find_or_create_by(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("find_or_create_by", cond)
      rec = find_by(given)
      return rec unless rec.nil?

      create_or_find__write(given, false, blk)
    end

    def find_or_create_by!(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("find_or_create_by!", cond)
      rec = find_by(given)
      return rec unless rec.nil?

      create_or_find__write(given, true, blk)
    end

    # Creates first and finds when a unique index refuses the row.
    def create_or_find_by(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("create_or_find_by", cond)
      create_or_find__write(given, false, blk)
    end

    def create_or_find_by!(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("create_or_find_by!", cond)
      create_or_find__write(given, true, blk)
    end

    # The insert runs in a savepoint when a transaction is open, so that
    # transaction goes on after a refused one. The row is then read with
    # FOR UPDATE: on MySQL a plain read in a transaction would not see what
    # was committed after its first. On SQLite the write lock is taken at
    # BEGIN: a uniqueness validation reads first, and the INSERT of a
    # transaction that has read fails for good once another process commits.
    def create_or_find__write(cond, strict, blk)
      rec = build_given_id__write(cond)
      lost = false
      begin
        Cybertrain::DB.transaction(immediate: true, requires_new: true) do |_c|
          blk.call(rec) unless blk.nil?
          save_built__write(rec, strict)
          nil
        end
      rescue Cybertrain::DB::UniqueViolation
        lost = true
      end
      return rec unless lost

      where(cond).lock.first!
    end

    # Saves what build made; a has_many :through also writes the middle row.
    # The owner of an association must be saved, and holds a record that is
    # not.
    def save_built__write(rec, strict)
      check_writable__assoc
      if @association_owners.empty?
        strict ? rec.save! : rec.save
      else
        create_owned__assoc(rec, strict)
      end
      nil
    end

    def first_or_initialize(attrs = {}, &blk)
      rec = first
      return rec unless rec.nil?

      made = build_given_id__write(attrs)
      blk.call(made) unless blk.nil?
      hold_built__assoc(made)
      made
    end

    def first_or_create(attrs = {}, &blk) = first_or_create__write(attrs, false, blk)
    def first_or_create!(attrs = {}, &blk) = first_or_create__write(attrs, true, blk)

    def first_or_create__write(attrs, strict, blk)
      rec = first
      return rec unless rec.nil?

      made = build_given_id__write(attrs)
      blk.call(made) unless blk.nil?
      save_built__write(made, strict)
      made
    end

    # --- by a condition -----------------------------------------------------

    # delete_all of what `where` matches: no callback runs.
    def delete_by(cond, *binds) = where(cond, *binds).delete_all

    # destroy_all of what `where` matches: callbacks run.
    def destroy_by(cond, *binds) = where(cond, *binds).destroy_all
  end
end
