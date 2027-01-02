# Cybertrain::Relation, continued: reading and writing in batches by id
# (find_each, find_in_batches, in_batches). Required at the end of
# cybertrain/relation.rb, after relation/typed.rb.
module Cybertrain
  # Where a walk over a relation in batches is: `start` and `finish`, both
  # inclusive, the id the last batch ended at, and what the relation's limit
  # and offset leave.
  # @api private
  class BatchCursor
    # The most rows of the next batch.
    attr_reader :size__batch
    # The rows to skip: the relation's offset, for the first batch.
    attr_reader :skip__batch

    # `text`: whether the ids are Strings.
    def initialize(method, size, start, finish, order, limit, offset, text)
      raise ArgumentError, "#{method}: batch must be at least 1 (got #{size})" if size < 1

      direction = order.to_s
      unless direction == "asc" || direction == "desc"
        raise ArgumentError, "#{method}: order: is :asc or :desc, got #{order.inspect}"
      end

      @down = direction == "desc"
      @bounds = Array.new(0) { "" }
      @binds = Cast.empty_binds
      bound__batch(@down ? "<=" : ">=", BatchCursor.id__batch(method, "start", start, text)) unless start.nil?
      bound__batch(@down ? ">=" : "<=", BatchCursor.id__batch(method, "finish", finish, text)) unless finish.nil?
      @begun = false
      @last = 0
      @most = size
      @left = limit
      @skip__batch = offset
      @size__batch = limit >= 0 && limit < size ? limit : size
    end

    def self.id__batch(method, name, value, text)
      case value
      when Integer then text ? value.to_s : value
      when String
        return value if text
        return value.to_i if Cast.int_fits?(value) && value.to_i.to_s == value

        raise ArgumentError, "#{method}: #{name}: takes an id, got #{value.inspect}"
      else raise ArgumentError, "#{method}: #{name}: takes an id"
      end
    end

    def bound__batch(operator, id)
      @bounds << operator
      @binds << id
      nil
    end

    # The conditions of the next batch on the SQL of the id column, their
    # binds onto `binds`; "" for none.
    def condition__batch(id, binds)
      terms = @bounds.map { |operator| "#{id} #{operator} ?" }
      Relation.append_binds(binds, @binds)
      if @begun
        terms << "#{id} #{@down ? "<" : ">"} ?"
        binds << @last
      end
      terms.join(" AND ")
    end

    def direction__batch = @down ? " DESC" : ""

    # Moves past a batch of `count` rows that ended at the id `last`.
    # Answers whether there may be another.
    def advance__batch(count, last)
      more = count == @size__batch
      @begun = true
      @last = last
      @skip__batch = 0
      return more if @left < 0

      @left -= count
      @size__batch = @left if @left < @most
      more && @left > 0
    end
  end

  class Relation
    # The next batch of a walk: its rows, or with `ids` true their ids
    # alone, by id, under the relation's conditions. As in Rails the
    # relation's order is not used, and its limit and offset hold for the
    # walk as a whole.
    def batch_rows(cursor, ids = false)
      refuse_having
      none = Array.new(0) { Cast.empty_hash }
      return none if @none || cursor.size__batch < 1

      id = OWN + Relation.quote_ident(key_name__id)
      binds = Cast.empty_binds
      Relation.append_binds(binds, @binds)
      terms = Array.new(0) { "" }
      where = condition_sql
      terms << "(#{where})" unless where == ""
      clause = cursor.condition__batch(id, binds)
      terms << clause unless clause == ""
      # A row that a join repeats counts each time, as in Rails.
      once = @distinct || repeats_records__order?
      sql = +"#{once ? "SELECT DISTINCT" : "SELECT"} #{ids ? id : record_columns_sql(true)}"
      sql << tables_sql__order
      sql << " WHERE " << terms.join(" AND ") unless terms.empty?
      sql << groups_sql__order
      sql << " ORDER BY " << id << cursor.direction__batch
      sql << Relation.window_sql__order(cursor.size__batch, cursor.skip__batch)
      locked_rows__sql(qualify(sql), binds)
    end

    # A walk over this relation (BatchCursor).
    def batch_cursor__batch(method, size, start, finish, order)
      BatchCursor.new(method, size, start, finish, order, @limit, @offset, text_key__id?)
    end

    # Whether the relation is the table as it stands: every row between two
    # ids, which are numbers, is then in their batch.
    def bare__batch?
      return false if @row_groups != "" || @source__sql != ""

      !text_key__id? && condition_sql == "" && @joins.empty? && @having == "" && !windowed? && !@none
    end

    # The most rows of a batch that its ids pick: a batch's own statements
    # bind them, beside values of their own.
    def most_ids__batch(size)
      return size if bare__batch?

      most = (Cybertrain::DB.with { |c| c.variable_limit } - @binds.size) / 2
      most = 1 if most < 1
      size < most ? size : most
    end

    # Narrows this relation to a batch, whose rows a limit and offset have
    # picked already: the ids read, so that a row which has come to meet the
    # conditions since is not among them, or their range on a bare table.
    def narrow_to_batch__batch(rows, bare)
      drop_preloaded
      @limit = -1
      @offset = 0
      @offset_given = false
      ids = Cast.empty_array
      rows.each do |row|
        id = cell_key__id(row[key_name__id])
        ids << id unless ids.size > 0 && ids[ids.size - 1] == id
      end
      return add_conditions__where({ id: ids }, Cast.empty_array) unless bare

      first = Cast.int(ids[0])
      last = Cast.int(ids[ids.size - 1])
      own_terms__copy
      @binds << (first < last ? first : last)
      @binds << (first < last ? last : first)
      add_term__where("#{OWN}#{Relation.quote_ident(key_name__id)} BETWEEN ? AND ?", "", 2)
    end

    # As Rails: batches go by id, whatever order the relation has.
    def warn_order__batch(method)
      return nil if @order == ""

      Cybertrain.logger.warn("Scoped order is ignored: #{method} goes by id (order: :asc or :desc)")
      nil
    end
  end

  # What `in_batches` answers, as Rails' BatchEnumerator: `Post.in_batches(
  # of: 500).update_all(seen: true)` writes 500 rows at a time and answers
  # how many it wrote in all.
  # @api public
  class BatchEnumerator
    # @api private
    def initialize(relation, of, start, finish, order)
      @relation = relation
      @of = of
      @start = start
      @finish = finish
      @order = order
    end

    # {Relation#update_all} of each batch.
    # @return [Integer] the rows updated
    # @api public
    def update_all(updates)
      total = 0
      each { |batch| total += batch.update_all(updates) }
      total
    end

    # {Relation#touch_all} of each batch.
    # @return [Integer] the rows updated
    # @api public
    def touch_all(*names, time: nil)
      total = 0
      each { |batch| total += batch.touch_all(*names, time: time) }
      total
    end

    # {Relation#delete_all} of each batch.
    # @return [Integer] the rows deleted
    # @api public
    def delete_all
      total = 0
      each { |batch| total += batch.delete_all }
      total
    end

    # Loads each batch and destroys its records, so callbacks run.
    # @return [Integer] the records destroyed
    # @api public
    def destroy_all
      total = 0
      each { |batch| batch.to_a.each { |record| total += 1 if record.destroy } }
      total
    end

    # Yields each batch as a relation.
    # @api public
    def each(&blk)
      raise ArgumentError, "in_batches.each takes a block" if blk.nil?

      @relation.walk_batches__batch(@of, @start, @finish, @order, blk)
    end

    # {#each}, with the number of the batch, from 0.
    # @api public
    def each_with_index(&blk)
      raise ArgumentError, "in_batches.each_with_index takes a block" if blk.nil?

      at = 0
      each do |batch|
        blk.call(batch, at)
        at += 1
      end
      nil
    end

    # What the block answers for each batch.
    # @return [Array]
    # @api public
    def map(&blk)
      raise ArgumentError, "in_batches.map takes a block" if blk.nil?

      out = Cast.empty_array
      each { |batch| out << blk.call(batch) }
      out
    end

    # Yields each record, a batch loaded at a time, by id in the direction of
    # `order:`.
    # @api public
    def each_record(&blk)
      raise ArgumentError, "in_batches.each_record takes a block" if blk.nil?

      each { |batch| batch.reorder(id: @order).to_a.each { |record| blk.call(record) } }
      nil
    end
  end

  module TypedRelation
    # Loads the records `batch_size` at a time and yields each: by id
    # (`order: :desc` from the last), whatever the relation's order. `batch:`
    # is the older name of batch_size:. The `includes` are preloaded for
    # each batch.
    def find_each(batch_size: 1000, batch: nil, start: nil, finish: nil, order: :asc, &blk)
      return RecordWalk.new(self, batch.nil? ? batch_size : batch, start, finish, order) if blk.nil?

      walk = batch_cursor__batch("find_each", batch.nil? ? batch_size : batch, start, finish, order)
      warn_order__batch("find_each")
      more = true
      while more
        out = batch_records__batch(walk)
        break if out.empty?

        more = walk.advance__batch(out.size, out[out.size - 1].id)
        i = 0
        while i < out.size
          blk.call(out[i])
          i += 1
        end
      end
      nil
    end

    # find_each that yields each batch as an Array.
    def find_in_batches(batch_size: 1000, start: nil, finish: nil, order: :asc, &blk)
      return BatchWalk.new(self, batch_size, start, finish, order) if blk.nil?

      walk = batch_cursor__batch("find_in_batches", batch_size, start, finish, order)
      warn_order__batch("find_in_batches")
      more = true
      while more
        out = batch_records__batch(walk)
        break if out.empty?

        more = walk.advance__batch(out.size, out[out.size - 1].id)
        blk.call(out)
      end
      nil
    end

    # Yields each batch as a relation. Answers a BatchEnumerator, with a
    # block too, so that the method has one return type.
    def in_batches(of: 1000, start: nil, finish: nil, order: :asc, &blk)
      batches = BatchEnumerator.new(self, of, start, finish, order)
      # Refuses wrong options at once, without a block too.
      batch_cursor__batch("in_batches", of, start, finish, order)
      warn_order__batch("in_batches")
      walk_batches__batch(of, start, finish, order, blk) unless blk.nil?
      batches
    end

    # The walk of in_batches and of what it answers.
    def walk_batches__batch(of, start, finish, order, blk)
      walk = batch_cursor__batch("in_batches", of < 1 ? of : most_ids__batch(of), start, finish, order)
      bare = bare__batch?
      more = true
      while more
        found = batch_rows(walk, true)
        break if found.empty?

        # Before the block, which may change the rows.
        last = found[found.size - 1]
        more = walk.advance__batch(found.size, cell_key__id(last[key_name__id]))
        batch = chained__copy
        batch.narrow_to_batch__batch(found, bare)
        blk.call(batch)
      end
      nil
    end

    def batch_records__batch(walk)
      found = batch_rows(walk)
      missing = missing_columns(record_column_names)
      out = empty_records
      i = 0
      while i < found.size
        out << load_record(found[i], missing)
        i += 1
      end
      preload_included(out)
      out
    end
  end
end
