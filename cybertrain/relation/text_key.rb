# Cybertrain::Relation, continued: a table whose primary key is a String
# (`id: :uuid`, `id: :string`; docs/design.md D277). Required at the end of
# cybertrain/relation.rb, after relation/finders.rb.
module Cybertrain
  # The generated Relation of such a table includes this after TypedRelation.
  # The ids are Strings in methods of their own, not in the base class's:
  # one method or variable with both would have Spinel box the ids of every
  # model (spikes/NOTES.md rule 5).
  # @api private
  module TextKeyRelation
    def text_key__id? = true
    def cell_key__id(cell) = cell.to_s

    # Any text may be a key; a level or a file that a request sent is none.
    def asked_key__id(value)
      return nil if Cybertrain::Relation.request_object?(value)

      case value
      when Cybertrain::Model then value.id.to_s
      else value.to_s
      end
    end

    def id_asked__find(_value, row) = row
    def collection_ids__id(value) = Cybertrain::Model.collection_text_ids(value)

    def ids
      out = Array.new(0) { "" }
      return out if @none

      target = held_target__assoc
      if !target.nil? && rowless__assoc?(target)
        target.target_records.each { |record| out << record.id.to_s if record.persisted? }
        return out
      end

      id_rows__id.each { |row| out << row["v"].to_s }
      out
    end

    def find_all__write(given)
      out = empty_records
      return out if given.empty?

      ids = Array.new(0) { "" }
      names = Array.new(0) { "" }
      given.each do |value|
        next if value.nil?

        row = asked_key__id(value)
        name = row.nil? ? value.to_s : row.to_s
        next if names.include?(name)

        names << name
        ids << name unless row.nil?
      end
      raise not_found__find("Couldn't find #{record_class_name} without an ID", nil) if names.empty?

      find_beside__write(ids, names) if names.size > ids.size

      rel = chained__copy
      sorted = ordered__find?
      asked = ids_in_window__find(ids)
      rel.unwindow__find unless sorted
      found = rel.where(id: sorted ? ids : asked).to_a
      at = { "" => 0 }
      at.delete("")
      i = -1
      found.each do |rec|
        i += 1
        at[rec.id] = i
      end
      if at.size != asked.size
        lost = ids.reject { |id| at.key?(id) || (sorted && asked.size < ids.size) }
        text = Cybertrain::Relation.missing_ids__find(record_class_name, key_name__id, asked, at.size, lost)
        raise not_found__find(text, names.size == 1 ? names[0] : nil)
      end
      return found if sorted

      asked.each { |id| out << found[at[id].to_i] }
      out
    end
  end
end
