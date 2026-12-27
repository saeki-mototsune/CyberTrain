# Cybertrain::TypedRelation, continued: the finders, and what finds or
# creates (find, take, sole, find_or_create_by, create_or_find_by,
# first_or_create, ...). Required at the end of cybertrain/relation.rb,
# after relation/typed.rb.
require "cybertrain/generator/inflector"

module Cybertrain
  # Raised by `sole` and `find_sole_by` when more than one record matches,
  # as Rails' ActiveRecord::SoleRecordExceeded.
  # @api public
  class SoleRecordExceeded < StandardError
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
      return nil if @none || @limit == 0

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
    # it has one. RecordNotFound when one is missing.
    def find(id, *more)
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
      raise Cybertrain::RecordNotFound, "Couldn't find #{record_class_name} without an ID" if id.nil?

      row = Cybertrain::Relation.row_id__find(id)
      rec = row.nil? ? nil : where(id: row).first
      raise Cybertrain::RecordNotFound, "Couldn't find #{record_class_name} with id=#{id}" if rec.nil?
      rec
    end

    def find_all__write(given)
      out = empty_records
      return out if given.empty?

      ids = Array.new(0) { 0 }
      names = Array.new(0) { "" }
      given.each do |value|
        next if value.nil?

        row = Cybertrain::Relation.row_id__find(value)
        fits = !row.nil?
        id = fits ? row.to_i : 0
        name = fits ? id.to_s : value.to_s
        next if names.include?(name)

        names << name
        ids << id if fits
      end
      raise Cybertrain::RecordNotFound, "Couldn't find #{record_class_name} without an ID" if names.empty?

      find_beside__write(ids, names) if names.size > ids.size

      rel = copied__write
      sorted = ordered__find?
      asked = ids_in_window__find(ids)
      rel.unwindow__find unless sorted
      found = rel.where(id: sorted ? ids : asked).to_a
      at = { 0 => 0 }
      at.delete(0)
      found.each_with_index { |rec, i| at[rec.id] = i }
      if at.size != asked.size
        # With an order and a window the query itself left some out.
        lost = ids.reject { |id| at.key?(id) || (sorted && asked.size < ids.size) }.map { |id| id.to_s }
        raise Cybertrain::RecordNotFound,
              Cybertrain::Relation.missing_ids__find(record_class_name, asked.map { |id| id.to_s }, at.size, lost)
      end
      return found if sorted

      asked.each { |id| out << found[at[id].to_i] }
      out
    end

    # Raises for ids of which some no row can have (`names` has them all,
    # `ids` the others).
    def find_beside__write(ids, names)
      rel = copied__write
      rel.unwindow__find
      there = rel.where(id: ids).ids.map { |id| id.to_s }
      lost = names.reject { |name| there.include?(name) }
      raise Cybertrain::RecordNotFound,
            Cybertrain::Relation.missing_ids__find(record_class_name, names, names.size - lost.size, lost)
    end

    # A record, in no order but the relation's own; `take(n)` an Array of
    # up to n.
    def take(count = nil)
      unless count.nil?
        raise ArgumentError, "take: the count must not be negative" if count < 0
        return to_a.take(count) if records_preloaded?

        rel = copied__write
        rel.set_limit(count)
        return rel.to_a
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
    def third = nth__write(2)

    def nth__write(index)
      if records_preloaded?
        return nil if index >= @preloaded.size

        return @preloaded[index]
      end
      row = nth_row__find(index)
      return nil if row.nil?

      load_one(row)
    end

    def found__write!(rec)
      raise Cybertrain::RecordNotFound, "Couldn't find #{record_class_name}" if rec.nil?

      rec
    end

    # The one record there is: RecordNotFound without one,
    # SoleRecordExceeded with several.
    def sole
      rel = copied__write
      rel.set_limit(2) if @limit < 0 || @limit > 2
      rel.order(:id) unless ordered__find?
      found = records_preloaded? ? @preloaded : rel.to_a
      raise Cybertrain::RecordNotFound, "Couldn't find #{record_class_name}" if found.empty?
      raise Cybertrain::SoleRecordExceeded, "Wanted only one #{record_class_name}" if found.size > 1

      found[0]
    end

    def find_sole_by(cond, *binds) = where(cond, *binds).sole

    # This relation's chain on another object, without preloaded records.
    def copied__write
      rel = same_relation
      copy_chain_to(rel)
      rel
    end

    # --- find or create -----------------------------------------------------
    #
    # A new record starts with the relation's own equality conditions and
    # the ones given, as in Rails; a block gets it before it is saved.

    def find_or_initialize_by(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("find_or_initialize_by", cond)
      rec = copied__write.find_by(given)
      return rec unless rec.nil?

      made = build_given_id__write(given)
      blk.call(made) unless blk.nil?
      made
    end

    # build, for a record that keeps the id it is asked for by: under a new
    # one the next call would not find it, and add another.
    def build_given_id__write(given)
      attrs = PermittedParams.assignable(given)
      id = Cybertrain::Relation.given_id__write(attrs, create_with_attrs)
      return build(attrs) if id.nil?

      made = Cybertrain::Cast.int_fits?(id) ? build(attrs) : nil
      if made.nil? || made.id == 0
        raise ArgumentError, "a new #{record_class_name} cannot have the id it is asked for by: it is no id"
      end
      made.keep_id__write
      made
    end

    # The record `given` finds, else a new one, saved or not (its errors say
    # why). When another process inserts the row between the two, the unique
    # index refuses this INSERT and that row is answered
    # (create_or_find__write).
    def find_or_create_by(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("find_or_create_by", cond)
      rec = copied__write.find_by(given)
      return rec unless rec.nil?

      create_or_find__write(given, false, blk)
    end

    def find_or_create_by!(cond, &blk)
      given = Cybertrain::Relation.check_attributes__find("find_or_create_by!", cond)
      rec = copied__write.find_by(given)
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

      copied__write.where(cond).lock.first!
    end

    # Saves what build made; a has_many :through also writes the middle row.
    def save_built__write(rec, strict)
      strict ? rec.save! : rec.save
      association_owner.collection_add__assoc(association_name, rec.id) if association_through? && rec.persisted?
      nil
    end

    def first_or_initialize(attrs = {}, &blk)
      rec = first
      return rec unless rec.nil?

      made = build_given_id__write(attrs)
      blk.call(made) unless blk.nil?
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
