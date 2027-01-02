# Cybertrain::Model, continued: the class-level writes that build no model,
# upsert and the bulk writes (insert_all, insert_all!, upsert_all), with their
# helpers. Split out of cybertrain/model.rb, which requires this file at its
# end, after the subclass-hook stubs, so a program that requires model.rb
# gets all of Model before any generated model loads.
module Cybertrain
  class Model
    # Inserts one row, or, when it collides with an existing row on the
    # `conflict` columns (a UNIQUE index or the primary key), updates that
    # row instead: SQLite's `INSERT ... ON CONFLICT (...) DO UPDATE SET`.
    # The counter-and-statistics shape in one statement.
    #
    # `attrs` are column => value, bound, never interpolated; a generated
    # model casts each by its column's type as a save does
    # (a decimal rounded to its scale, a boolean as
    # 1/0, a Hash as JSON, a Time in the storage format) and refuses an
    # encrypted column (`encrypts`) among the attrs, the conflict columns
    # and the update keys, which only a save can encrypt. A hand-written
    # subclass binds through Cast.to_sql. `update` is column => SQL expression, where `excluded.x`
    # is the value this INSERT tried to write; like {ArticleRelation#order_sql}
    # it is the developer's SQL text and must never see request data. An
    # empty `update` is `DO NOTHING`. Every column name (attrs, conflict,
    # update keys) must be a column name (Ident), or ArgumentError.
    #
    # No model is built, no validation or callback runs, and
    # `created_at` / `updated_at` are not filled in: pass them in `attrs`
    # (and in `update`, `updated_at: "excluded.updated_at"`) when the table
    # has them. Use Symbol keys throughout (NOTES rule 51).
    # @example
    #   Stat.upsert({ project_id: 1, key: "GET /", calls: 1, max_ms: 12.5 },
    #               conflict: [:project_id, :key],
    #               update: { calls: "calls + excluded.calls",
    #                         max_ms: "MAX(max_ms, excluded.max_ms)" })
    #
    # Without `conflict:` it is Rails' `upsert(row)`, one row of a generated
    # model's `upsert_all`: a row that is there under `unique_by` (the
    # primary key by default) gets every supplied value (`update_only:`
    # narrows them), and `created_at` / `updated_at` are filled in unless
    # `record_timestamps: false`.
    # `on_duplicate: Arel.sql("calls = calls + excluded.calls")` says instead
    # what a row that is there gets, `:skip` nothing. With `returning:` it
    # answers the rows written, as {.upsert_all} does, not how many.
    # @example
    #   Stat.upsert({ key: "GET /", calls: 1 }, unique_by: :key)
    #   Stat.upsert({ key: "GET /", calls: 1 }, unique_by: :key, returning: :calls).first["calls"]
    # @param attrs [Hash{Symbol => Object}] the row to insert
    # @param conflict [Array<Symbol>, nil] the conflict target's columns
    # @param update [Hash{Symbol => String}] column => SQL expression, with
    #   `conflict:`
    # @param unique_by [Array<Symbol>, Symbol, nil]
    # @param update_only [Array<Symbol>, Symbol, nil]
    # @param record_timestamps [Boolean]
    # @param on_duplicate [SqlLiteral, Symbol, nil] the assignments of an
    #   UPDATE, `:skip` or `:update`, without `update_only:`
    # @param returning [Array<Symbol>, Symbol, false, nil] the columns of the
    #   row to answer
    # @return [Integer, Array<Hash{String => Object}>] rows written: 1
    #   inserted or updated, 0 when an empty `update` skipped a conflicting
    #   row; with `returning:` the row, [] for one that was skipped
    # @raise [ArgumentError] on an empty `attrs` or `conflict`, a name
    #   that is not a column name, or an encrypted column
    # @raise [DB::Error] when SQLite refuses the statement (no UNIQUE index
    #   matches `conflict`, a NOT NULL column is missing)
    # @api public
    def self.upsert(attrs, conflict: nil, update: {}, unique_by: nil, update_only: nil, record_timestamps: true,
                    on_duplicate: nil, returning: nil)
      Model.upsert_row__bulk(table_name, attrs, conflict, update, unique_by, update_only, record_timestamps,
                             Model.no_column_types, Model.no_decimal_scales, Model.no_encrypted_columns,
                             on_duplicate, returning)
    end

    # {.upsert} in its two forms: with `conflict` upsert_into as it is, else
    # the row, its timestamps and what a collision sets, worked out as
    # upsert_all does.
    def self.upsert_row__bulk(table, given, conflict, update, unique_by, update_only, record_timestamps, column_types,
                              scales, encrypted, on_duplicate = nil, returning = nil)
      attrs = PermittedParams.assignable(given)
      unless conflict.nil?
        unless unique_by.nil? && update_only.nil? && on_duplicate.nil? && !returning
          raise ArgumentError, "upsert: conflict: goes with update:, not with unique_by:, update_only:, on_duplicate: " \
                               "or returning:"
        end

        return Model.upsert_into(table, attrs, conflict, update, column_types, scales, encrypted)
      end
      raise ArgumentError, "upsert: update: goes with conflict:" unless update.empty?
      raise ArgumentError, "upsert: no attributes" if attrs.empty?

      row = Model.bulk_cells(attrs)
      if record_timestamps
        now = Model.now_string
        row["created_at"] = now if column_types.key?("created_at") && !row.key?("created_at")
        row["updated_at"] = now if column_types.key?("updated_at") && !row.key?("updated_at")
      end
      names = Array.new(0) { "" }
      row.each_key { |name| names << Model.bulk_column("upsert", name, column_types) }
      key = Relation.of_table__where(table).key_name__id
      targets = Model.bulk_columns("upsert", "unique_by", Model.key_named__bulk(unique_by.nil? ? "id" : unique_by, key),
                                   column_types)
      raise ArgumentError, "upsert: unique_by names no column" if targets.empty?

      only = Model.bulk_columns("upsert", "update_only", update_only, column_types)
      Model.refuse_encrypted("upsert", "unique_by: ", targets, encrypted)
      Model.refuse_encrypted("upsert", "update_only: ", only, encrypted)
      sets = { "" => "" }
      sets.delete("")
      updated = Model.bulk_updated_columns(names, key, targets, !update_only.nil?, only, record_timestamps,
                                           column_types)
      updated.each do |name|
        sets[name] = "excluded.#{Cybertrain::DB::Dialect.quote_ident(name)}"
      end
      unless on_duplicate.nil? || on_duplicate == :update
        raise ArgumentError, "upsert: on_duplicate: goes without update_only:" unless update_only.nil?

        sets = Model.duplicate_sets__bulk(on_duplicate)
      end
      return Model.upsert_into(table, row, targets, sets, column_types, scales, encrypted) unless returning

      returned = Model.bulk_columns("upsert", "returning", Model.key_named__bulk(returning, key), column_types)
      Model.refuse_encrypted("upsert", "returning: ", returned, encrypted)
      Model.upsert_returning__bulk(table, row, targets, sets, column_types, scales, encrypted, returned)
    end

    # What `on_duplicate:` sets, column => SQL: the assignments of its text.
    def self.duplicate_sets__bulk(given)
      sets = { "" => "" }
      sets.delete("")
      return sets if given == :skip

      case given
      when SqlLiteral
        Relation.order_parts__order(given.text__literal).each do |part|
          at = part.index("=").to_i
          name = Relation.unquoted__order(part[0, at].to_s.strip)
          unless at > 0 && Ident.column?(name)
            raise ArgumentError, "upsert: on_duplicate: #{part.strip.inspect} is not `column = SQL`"
          end

          sets[name] = part[at + 1, part.size].to_s.strip
        end
      else raise ArgumentError, "upsert: on_duplicate: takes :skip, :update or Arel.sql(\"column = SQL\")"
      end
      sets
    end

    # upsert_into, then the columns `returned` of the row it wrote, found by
    # the conflict target's values, or by the id that the database gave.
    def self.upsert_returning__bulk(table, row, targets, sets, column_types, scales, encrypted, returned)
      out = [Model.bulk_empty_row]
      out.clear
      types = Array.new(0) { :unknown }
      returned.each { |name| types << column_types[name] }
      Cybertrain::DB.transaction do |c|
        next if Model.upsert_into(table, row, targets, sets, column_types, scales, encrypted) == 0

        rel = Relation.of_table__where(table)
        targets.each do |name|
          pair = Cybertrain::Cast.empty_hash
          pair[name] = row.key?(name) || name != rel.key_name__id ? row[name] : c.last_insert_id
          rel.add_where(pair)
        end
        list = returned.map { |name| Cybertrain::DB::Dialect.quote_ident(name) }.join(", ")
        sql = "SELECT #{list} FROM #{Cybertrain::DB::Dialect.quote_ident(table)} WHERE #{rel.condition_sql}"
        found = c.execute(sql.delete(Relation::OWN), rel.binds)
        found.each { |cells| out << Model.bulk_returned_row(cells, returned, types) }
      end
      out
    end

    # The work of {.upsert}, given the table and its schema: a class method
    # on Model itself. The generated model's own `upsert` passes its
    # COLUMN_TYPES, DECIMAL_SCALES and ENCRYPTED_COLUMNS (a base-class
    # method cannot read a subclass's constants, NOTES rules 3 and 4); the
    # base {.upsert} passes none, so every value binds through Cast.to_sql.
    def self.upsert_into(table, attributes, conflict, update, column_types, scales, encrypted)
      attrs = PermittedParams.assignable(attributes)
      raise ArgumentError, "upsert: no attributes" if attrs.empty?
      raise ArgumentError, "upsert: no conflict columns" if conflict.empty?

      columns = Array.new(0) { "" }
      names = Array.new(0) { "" }
      binds = Cybertrain::Cast.empty_binds
      attrs.each do |key, value|
        columns << Relation.checked_column("upsert", key)
        name = key.to_s
        names << name
        if encrypted.include?(name)
          message = "upsert: #{name} is an encrypted column"
          raise ArgumentError, message
        end

        type = column_types.key?(name) ? column_types[name] : :unknown
        scale = scales.key?(name) ? scales[name].to_i : -1
        binds << Relation.typed_bind(type, scale, value)
      end
      target = Array.new(0) { "" }
      conflict.each do |key|
        Relation.checked_column("upsert", key)
        name = key.to_s
        target << name
        if encrypted.include?(name)
          message = "upsert: conflict: #{name} is an encrypted column"
          raise ArgumentError, message
        end
      end
      set_cols = Array.new(0) { "" }
      set_exprs = Array.new(0) { "" }
      update.each do |key, expr|
        Relation.checked_column("upsert", key)
        name = key.to_s
        if encrypted.include?(name)
          message = "upsert: update: #{name} is an encrypted column"
          raise ArgumentError, message
        end

        Model.check_exact_update(name, expr.to_s) if column_types.key?(name) && column_types[name] == :exact_decimal
        set_cols << name
        set_exprs << expr.to_s
      end
      marks = Array.new(columns.size) { "?" }
      # Each piece in a local before it is interpolated (NOTES rule 65).
      quoted_table = Cybertrain::DB::Dialect.quote_ident(table)
      column_list = columns.join(", ")
      mark_list = marks.join(", ")
      skips = set_cols.empty?
      # The adapter writes the tail (MySQL checks the target against the
      # table's unique keys) and counts the rows written as SQLite does
      # (DB::Dialect.bulk_writes_upsert_sql, bulk_writes_upsert_count).
      Cybertrain::DB.with do |c|
        tail = Cybertrain::DB::Dialect.bulk_writes_upsert_sql(c, table, names, target, set_cols, set_exprs, true)
        sql = "INSERT INTO #{quoted_table} (#{column_list}) VALUES (#{mark_list})#{tail}"
        Cybertrain::DB::Dialect.bulk_writes_upsert_count(c, sql, binds, skips)
      end
    end

    # An upsert's SQL for an exact_decimal column (D187) may only be the
    # inserted value or the stored one: a number in the text would be taken
    # as a count of the last decimal place.
    def self.check_exact_update(name, expr)
      return nil if expr.strip == "excluded.#{name}" || expr.strip == name
      return nil if expr == "excluded.#{Cybertrain::DB::Dialect.quote_ident(name)}"
      return nil if expr.delete(" ") == "#{name}+excluded.#{name}"

      raise ArgumentError, "upsert: update: #{name} is an exact_decimal column, stored as a count of its last decimal " \
                           "place: the SQL may be \"excluded.#{name}\" or \"#{name} + excluded.#{name}\""
    end

    # --- bulk writes (insert_all, insert_all!, upsert_all) ------------------

    # A typed empty `DECIMAL_SCALES` (column => scale) for a generated model
    # whose table has no decimal column with a scale (NOTES rule 9).
    # @return [Hash{String => Integer}]
    def self.no_decimal_scales
      h = { "" => 0 }
      h.delete("")
      h
    end

    # A typed empty `COLUMN_TYPES` (column => type), for the base
    # {.upsert}, which knows no schema (NOTES rule 9).
    # @return [Hash{String => Symbol}]
    def self.no_column_types
      h = { "" => :unknown }
      h.delete("")
      h
    end

    # A typed empty `ENCRYPTED_COLUMNS` for a generated model with no
    # encrypted column (a model that declares `encrypts` lists them).
    # @return [Array<String>]
    def self.no_encrypted_columns = Array.new(0) { "" }

    # The work of the generated `insert_all`, `insert_all!` and
    # `upsert_all` class methods, given the table and its schema (the
    # model's COLUMN_TYPES, DECIMAL_SCALES and ENCRYPTED_COLUMNS constants).
    #
    # `rows` is an Array of Hashes, Symbol or String keys, every row with
    # the same key set (any order), else ArgumentError before anything is
    # written. Only the supplied columns are named in the INSERT, so a column
    # no row mentions takes the table's DEFAULT. Each value takes the cast a
    # save gives it: a decimal rounded to its scale (nil stays NULL), a Hash
    # as JSON text, a Date as `YYYY-MM-DD`, a Time in the storage format, a
    # binary value as a DB::Blob, a boolean as 1/0. With `record_timestamps`
    # true, `created_at` / `updated_at` columns the table has and the rows do
    # not supply are filled with one `now` for the whole call.
    #
    # `on_conflict` is `:nothing` (insert_all: `ON CONFLICT DO NOTHING`, a
    # duplicate is skipped), `:raise` (insert_all!: a plain INSERT, a
    # duplicate raises DB::Error) or `:update` (upsert_all: `ON CONFLICT
    # (unique_by) DO UPDATE SET c = excluded.c` for each supplied column
    # except `id`, the `unique_by` columns and `created_at`, narrowed to
    # `update_only` when that is not nil; `updated_at` is set when
    # `record_timestamps` is true and the table has it; nothing left to set
    # is `DO NOTHING`).
    #
    # The rows go in statements of `variable_limit / columns` rows each, all
    # inside one {DB.transaction} (joining one already open on this thread),
    # so a failure in any statement leaves nothing of the call written
    # (inside a transaction the caller opened, which nested transactions
    # join, the caller's rollback decides: rescued and committed, the
    # earlier statements stay). No model is built, no validation or callback runs, and a column in
    # `encrypted` is refused (ArgumentError), as a row key and in
    # `returning`, `unique_by` and `update_only` alike.
    #
    # Returns the `RETURNING` rows, `returning`'s columns each cast by its
    # type as {Relation#pluck} casts it (an Integer id, a Time for a
    # datetime, ...): one Hash per row actually inserted or updated, so a
    # skipped duplicate has none. `returning` empty or nil returns `[]`.
    # @param table [String]
    # @param given [Array<Hash{Symbol, String => Object}>] the rows
    # @param column_types [Hash{String => Symbol}] every column, `id` included
    # @param scales [Hash{String => Integer}] decimal column => scale
    # @param encrypted [Array<String>] the encrypted columns
    # @param returning [Array<Symbol, String>, Symbol, String, false, nil]
    #   an Array of names, or one name; false or nil is none
    # @param record_timestamps [Boolean]
    # @param on_conflict [Symbol] `:nothing`, `:raise` or `:update`
    # @param unique_by [Array<Symbol, String>, Symbol, String, nil] the
    #   conflict target (`:update`)
    # @param update_only [Array<Symbol, String>, Symbol, String, false, nil]
    #   the columns an upsert may set; false (as `[]`) sets none
    # @return [Array<Hash{String => Object}>]
    # @raise [ForbiddenAttributesError] for parameters nothing permitted
    # @raise [ArgumentError] on rows with no keys or different key sets, a name that is
    #   not a column of the table, an encrypted column, an upsert without
    #   `unique_by`, or a `returning`, `unique_by` or `update_only` that is
    #   neither an Array, a Symbol or String, false nor nil
    # @raise [Cybertrain::DB::Error] when SQLite refuses a statement
    #   (a constraint, a duplicate under insert_all!); nothing is written
    def self.insert_all_into(table, given, column_types, scales, encrypted, returning, record_timestamps, on_conflict,
                             unique_by, update_only)
      caller_name = Model.bulk_method_name(on_conflict)
      out = [Model.bulk_empty_row]
      out.clear

      key = Relation.of_table__where(table).key_name__id
      returned = Model.bulk_columns(caller_name, "returning", Model.key_named__bulk(returning, key), column_types)
      targets = Model.bulk_columns(caller_name, "unique_by", Model.key_named__bulk(unique_by, key), column_types)
      restricted = !update_only.nil?
      only = Model.bulk_columns(caller_name, "update_only", update_only, column_types)
      # An encrypted column holds payloads: returned, it would be the
      # ciphertext; as a conflict target or an update it would compare or
      # copy ciphertext. Refused wherever it is named.
      Model.refuse_encrypted(caller_name, "returning: ", returned, encrypted)
      Model.refuse_encrypted(caller_name, "unique_by: ", targets, encrypted)
      Model.refuse_encrypted(caller_name, "update_only: ", only, encrypted)
      if on_conflict == :update && targets.empty?
        raise ArgumentError, "#{caller_name}: unique_by names no column"
      end
      returned.each do |name|
        next unless column_types[name] == :exact_decimal

        raise ArgumentError, "#{caller_name}: returning: #{name} is an exact_decimal column; read it with pluck_decimal"
      end
      return out if given.empty?

      rows = Model.bulk_given(given)
      # The first row's keys are the column list; every row must have the
      # same set.
      columns = Array.new(0) { "" }
      rows[0].each_key { |k| columns << k.to_s }
      j = 0
      while j < columns.size
        name = Model.bulk_column(caller_name, columns[j], column_types)
        raise ArgumentError, "#{caller_name}: #{name} is an encrypted column" if encrypted.include?(name)
        j += 1
      end
      supplied = columns.size
      # Rails: "Empty list of attributes passed" (and no column would divide
      # the bind limit by zero below).
      if supplied == 0
        message = "#{caller_name}: rows have no columns"
        raise ArgumentError, message
      end

      now = Model.now_string
      fill_created = record_timestamps && column_types.key?("created_at") && !columns.include?("created_at")
      fill_updated = record_timestamps && column_types.key?("updated_at") && !columns.include?("updated_at")
      columns << "created_at" if fill_created
      columns << "updated_at" if fill_updated
      types = Array.new(0) { :unknown }
      column_scales = Array.new(0) { 0 }
      columns.each do |name|
        types << column_types[name]
        column_scales << (scales.key?(name) ? scales[name].to_i : -1)
      end

      binds = Cybertrain::Cast.empty_binds
      i = 0
      while i < rows.size
        cells = Model.bulk_cells(rows[i])
        same = cells.size == supplied && rows[i].size == supplied
        j = 0
        while same && j < supplied
          same = cells.key?(columns[j])
          j += 1
        end
        unless same
          raise ArgumentError, "#{caller_name}: every row must have the same keys (row #{i} has " \
                               "#{cells.keys.join(", ")}, row 0 has #{columns[0, supplied].join(", ")})"
        end
        j = 0
        while j < supplied
          binds << Relation.typed_bind(types[j], column_scales[j], cells[columns[j]])
          j += 1
        end
        binds << now if fill_created
        binds << now if fill_updated
        i += 1
      end

      # Each piece in a local before it is interpolated (NOTES rule 65).
      quoted_table = Cybertrain::DB::Dialect.quote_ident(table)
      column_list = columns.map { |name| Cybertrain::DB::Dialect.quote_ident(name) }.join(", ")
      marks = Array.new(columns.size) { "?" }
      one_row = "(" + marks.join(", ") + ")"
      conflict = Cybertrain::DB.with do |c|
        Model.bulk_conflict_sql(c, table, on_conflict, columns, targets, restricted, only, record_timestamps,
                                column_types)
      end
      returning = ""
      unless returned.empty?
        quoted_returned = returned.map { |name| Cybertrain::DB::Dialect.quote_ident(name) }
        returning = Cybertrain::DB::Dialect.bulk_writes_returning_tail(quoted_returned)
      end
      tail = conflict + returning
      returned_types = Array.new(0) { :unknown }
      returned.each { |name| returned_types << column_types[name] }

      limit = Cybertrain::DB.with { |c| c.variable_limit }
      per = limit / columns.size
      per = 1 if per < 1
      statements = Array.new(0) { "" }
      bind_sets = [binds]
      bind_sets.clear
      start = 0
      while start < rows.size
        count = rows.size - start
        count = per if count > per
        values = Array.new(count) { one_row }.join(", ")
        statements << "INSERT INTO #{quoted_table} (#{column_list}) VALUES #{values}#{tail}"
        bind_sets << binds[start * columns.size, count * columns.size]
        start += count
      end

      unless Cybertrain::DB::Dialect.returning?
        # Whether a colliding row may be left as it is: insert_all, or an
        # upsert with nothing to set.
        skips = on_conflict == :nothing ||
                (on_conflict == :update &&
                 Model.bulk_updated_columns(columns, Relation.of_table__where(table).key_name__id, targets, restricted,
                                           only, record_timestamps, column_types).empty?)
        Model.bulk_write_and_select(out, table, statements, bind_sets, columns, returned, returned_types,
                                    on_conflict, targets, skips, column_types)
        return out
      end

      Cybertrain::DB.transaction do |c|
        k = 0
        while k < statements.size
          found = Cybertrain::DB::Dialect.bulk_writes_execute(c, statements[k], bind_sets[k])
          m = 0
          while m < found.size
            out << Model.bulk_returned_row(found[m], returned, returned_types)
            m += 1
          end
          k += 1
        end
      end
      out
    end

    # insert_all_into's statements where the adapter has no RETURNING
    # (DB::Dialect.returning? false: MySQL), with `returning`'s rows read
    # back by a SELECT after each statement, in the same transaction, in the
    # order of the input rows and with the rows SQLite's RETURNING would
    # answer: one per row inserted or updated, none for a skipped duplicate.
    # Never a row this call did not write.
    #
    # - The id window, only where every row is new: the rows supply no
    #   `id`, the table has one (AUTO_INCREMENT), and no row can collide
    #   (insert_all!, which raises on a duplicate; insert_all on a table
    #   with no unique index but its primary key; upsert_all by the id, which
    #   is then new). The ids one INSERT makes
    #   are in row order, from the first
    #   (DB::Dialect.bulk_writes_first_insert_id), `step` apart
    #   (DB::Dialect.bulk_writes_id_step: MySQL's auto_increment_increment),
    #   so the rows are those with an id first + k * step for k in
    #   [0, rows); the affected-row count must equal the rows, or DB::Error.
    # - Otherwise the rows are looked up by their key: upsert_all's
    #   unique_by; the supplied id; or, for insert_all on a table with a
    #   unique index, the first unique index whose columns the rows supply
    #   (Model.bulk_unique_key; DB::Error when the table has unique indexes
    #   and the rows supply none of them whole). Where a collision leaves
    #   the row as it is (insert_all, an upsert with nothing to set), a key
    #   that was there before the statement answers nothing; a row skipped
    #   on another unique index has no row under its key.
    #
    # A table without an `id` column answers only upserts (the key is
    # unique_by); insert_all with `returning:` there raises ArgumentError
    # before anything is written.
    def self.bulk_write_and_select(out, table, statements, bind_sets, columns, returned, returned_types, on_conflict,
                                   targets, skips, column_types)
      if returned.empty?
        Cybertrain::DB.transaction do |c|
          k = -1
          statements.each do |sql|
            k += 1
            Cybertrain::DB::Dialect.bulk_writes_execute(c, sql, bind_sets[k])
          end
        end
        return nil
      end

      caller_name = Model.bulk_method_name(on_conflict)
      key_name = Relation.of_table__where(table).key_name__id
      supplied_id = columns.include?(key_name)
      # A String key is no AUTO_INCREMENT.
      auto = column_types[key_name] == :integer && !supplied_id
      if on_conflict != :update && !auto && !supplied_id
        message = "#{caller_name}: returning: needs an id column on this database (it has no RETURNING)"
        raise ArgumentError, message
      end

      quoted_table = Cybertrain::DB::Dialect.quote_ident(table)
      id_column = Cybertrain::DB::Dialect.quote_ident(key_name)

      Cybertrain::DB.transaction do |c|
        keys = Array.new(0) { "" }
        if on_conflict == :update && targets == [key_name] && !supplied_id
          # Each row gets a new id: the id window.
        elsif on_conflict == :update
          targets.each { |name| keys << name }
        elsif supplied_id
          keys << key_name
        elsif on_conflict == :nothing
          Model.bulk_unique_key(c, caller_name, table, columns).each { |name| keys << name }
        end
        key_positions = Array.new(0) { 0 }
        keys.each { |name| key_positions << columns.index(name).to_i }
        selected = Array.new(0) { "" }
        returned.each { |name| selected << Cybertrain::DB::Dialect.quote_ident(name) }
        i = -1
        keys.each do |name|
          i += 1
          selected << "#{Cybertrain::DB::Dialect.quote_ident(name)} AS cybertrain_k#{i}"
        end
        select_list = selected.join(", ")

        k = 0
        while k < statements.size
          binds = bind_sets[k]
          count = binds.size / columns.size
          if keys.empty?
            # Every row is new (see above): the id window.
            Cybertrain::DB::Dialect.bulk_writes_mark_insert_id(c)
            Cybertrain::DB::Dialect.bulk_writes_execute(c, statements[k], binds)
            first_id = Cybertrain::DB::Dialect.bulk_writes_first_insert_id(c)
            if first_id <= 0 || c.changes != count
              message = "#{caller_name}: returning: the INSERT wrote #{c.changes} of #{count} rows; " \
                        "their ids cannot be read back"
              raise Cybertrain::DB::Error, message
            end
            # The ids are first, first + step, ... (step is the server's
            # auto_increment_increment, 1 but on some replicated set-ups).
            step = Cybertrain::DB::Dialect.bulk_writes_id_step(c)
            sql = "SELECT #{select_list} FROM #{quoted_table} WHERE #{id_column} >= ? AND #{id_column} < ? " \
                  "ORDER BY #{id_column}"
            window = Cybertrain::Cast.binds(first_id, first_id + count)
            if step > 1
              sql = "SELECT #{select_list} FROM #{quoted_table} WHERE #{id_column} >= ? AND #{id_column} < ? " \
                    "AND MOD(#{id_column} - ?, ?) = 0 ORDER BY #{id_column}"
              window = Cybertrain::Cast.binds(first_id, first_id + count * step, first_id, step)
            end
            found = c.execute(sql, window)
            found.each { |row| out << Model.bulk_returned_row(row, returned, returned_types) }
          else
            # Read before the statement only where a collision leaves the
            # row as it is (and so answers nothing for it).
            before = Model.bulk_index_rows(Array.new(0) { Model.bulk_found_row }, keys.size)
            if skips
              before = Model.bulk_key_index(c, quoted_table, select_list, keys, key_positions, binds, columns.size)
            end
            Cybertrain::DB::Dialect.bulk_writes_execute(c, statements[k], binds)
            found = Model.bulk_key_rows(c, quoted_table, select_list, keys, key_positions, binds, columns.size)
            after = Model.bulk_index_rows(found, keys.size)
            r = 0
            while r < count
              key = Model.bulk_row_key(binds, r * columns.size, key_positions)
              if after.key?(key) && !before.key?(key)
                out << Model.bulk_returned_row(found[after[key]], returned, returned_types)
              end
              r += 1
            end
          end
          k += 1
        end
      end
      nil
    end

    # The rows given to insert_all or upsert_all, each as PermittedParams.assignable answers it.
    # @api private
    def self.bulk_given(given)
      case given
      when Array
        rows = [Model.bulk_empty_row]
        rows.clear
        given.each { |row| rows << PermittedParams.assignable(row) }
        rows
      when Params
        PermittedParams.assignable(given)
        raise ArgumentError, "insert_all and upsert_all take an Array of rows, got one row"
      else
        raise ArgumentError, "insert_all and upsert_all take an Array of rows, got #{given.class.name}"
      end
    end

    # The key insert_all's `returning:` reads its rows back by, for rows
    # that supply no id (bulk_write_and_select): the columns of the
    # table's first unique index (by name, the primary key aside) that the
    # rows supply whole; [] when the table has no such index, so that no
    # row can collide. DB::Error when it has unique indexes and the rows
    # supply none whole: a skipped duplicate could not be told apart.
    def self.bulk_unique_key(c, caller_name, table, columns)
      covered = Array.new(0) { "" }
      unique = false
      Cybertrain::DB::Dialect.schema_index_rows(c, table).each do |r|
        next unless Cybertrain::Cast.int(r["unique"]) == 1

        unique = true
        next unless covered.empty?

        names = Cybertrain::DB::Dialect.schema_index_columns(c, table, Cybertrain::Cast.str(r["name"]))
        whole = !names.empty?
        names.each { |name| whole = false unless columns.include?(name) }
        names.each { |name| covered << name } if whole
      end
      if unique && covered.empty?
        message = "#{caller_name}: returning: on this database (it has no RETURNING) needs the rows to supply " \
                  "every column of a unique index of #{table}, so that a skipped duplicate is told apart"
        raise Cybertrain::DB::Error, message
      end
      covered
    end

    # The rows of `quoted_table` whose key columns hold one of the
    # statement's rows' key values (`binds`, `width` per row, the key
    # columns at `positions`): `select_list` with each key as
    # cybertrain_k<i>.
    def self.bulk_key_rows(c, quoted_table, select_list, keys, positions, binds, width)
      tuple = "(" + keys.map { |name| Cybertrain::DB::Dialect.quote_ident(name) }.join(", ") + ")"
      marks = "(" + keys.map { "?" }.join(", ") + ")"
      count = binds.size / width
      key_binds = Cybertrain::Cast.empty_binds
      r = 0
      while r < count
        positions.each { |p| key_binds << binds[r * width + p] }
        r += 1
      end
      list = Array.new(count) { marks }.join(", ")
      sql = "SELECT #{select_list} FROM #{quoted_table} WHERE #{tuple} IN (#{list})"
      c.execute(sql, key_binds)
    end

    # bulk_key_rows, as bulk_index_rows indexes them.
    def self.bulk_key_index(c, quoted_table, select_list, keys, positions, binds, width)
      found = Model.bulk_key_rows(c, quoted_table, select_list, keys, positions, binds, width)
      Model.bulk_index_rows(found, keys.size)
    end

    # An empty row as Connection#execute answers it (NOTES rule 9).
    def self.bulk_found_row
      row = { "" => [nil, 0, 0.0, ""][0] }
      row.delete("")
      row
    end

    # `found`'s rows by their key (bulk_row_key's text of cybertrain_k0,
    # cybertrain_k1, ...) => position in `found`.
    def self.bulk_index_rows(found, key_count)
      index = { "" => 0 }
      index.delete("")
      i = -1
      found.each do |row|
        i += 1
        parts = Array.new(0) { "" }
        j = 0
        while j < key_count
          parts << Cybertrain::Cast.str(row["cybertrain_k#{j}"])
          j += 1
        end
        index[parts.join("\u001f")] = i
      end
      index
    end

    # One input row's key as bulk_index_rows writes it: the bound values
    # at `positions` from `offset`, each as its text.
    def self.bulk_row_key(binds, offset, positions)
      parts = Array.new(0) { "" }
      positions.each { |p| parts << Cybertrain::Cast.str(binds[offset + p]) }
      parts.join("\u001f")
    end

    # Raises ArgumentError when one of `names` is in `encrypted`
    # (insert_all_into's returning:, unique_by: and update_only:).
    def self.refuse_encrypted(caller_name, option, names, encrypted)
      i = 0
      while i < names.size
        name = names[i]
        raise ArgumentError, "#{caller_name}: #{option}#{name} is an encrypted column" if encrypted.include?(name)

        i += 1
      end
      nil
    end

    # The generated method an `on_conflict` belongs to, for messages.
    def self.bulk_method_name(on_conflict)
      case on_conflict
      when :raise then "insert_all!"
      when :update then "upsert_all"
      else "insert_all"
      end
    end

    # An empty row (a RETURNING row, or the cells of an input row), seeded
    # with every type a cell can be (NOTES rules 9 and 46).
    def self.bulk_empty_row
      row = { "" => [nil, 0, 0.0, "", true, Time.at(0), Date.new(1970, 1, 1)][0] }
      row.delete("")
      row
    end

    # A column name of the table, as a String: a column name (Ident) the
    # schema has, else ArgumentError.
    def self.bulk_column(caller_name, name, column_types)
      Relation.checked_column(caller_name, name)
      # A hand-written model's upsert knows no columns.
      unless column_types.key?(name) || column_types.empty?
        raise ArgumentError, "#{caller_name}: #{name} is not a column of this table"
      end

      name
    end

    # `list`'s names as checked column Strings (the value of the keyword
    # `option`): an Array of names, or one Symbol or String as one name
    # (Rails accepts `returning: :id`); nil and false are none (Rails'
    # `returning: false`). Anything else raises rather than answer no
    # columns, which would make an upsert update nothing.
    def self.bulk_columns(caller_name, option, list, column_types)
      out = Array.new(0) { "" }
      case list
      when nil, false then nil
      when Array then list.each { |k| out << Model.bulk_column(caller_name, k.to_s, column_types) }
      when Symbol, String then out << Model.bulk_column(caller_name, list.to_s, column_types)
      else
        example = option == "update_only" ? "[:name]" : "[:id]"
        message = "#{caller_name}: #{option}: takes an Array of column names, e.g. #{option}: #{example}"
        raise ArgumentError, message
      end
      out
    end

    # Names of columns as a caller gives them, with `id` for the key
    # whatever its column is called.
    # @api private
    def self.key_named__bulk(given, key)
      return given if key == "id"

      case given
      when Array
        out = Cybertrain::Cast.empty_array
        given.each { |name| out << (name.to_s == "id" ? key : name) }
        out
      when Symbol, String then given.to_s == "id" ? key : given
      else given
      end
    end

    # A bulk write's row with its key under the key's column, and with a new
    # UUID where the table of `rel` has such keys and the row has none.
    # @api private
    def self.keyed_row__bulk(row, rel)
      key = rel.key_name__id
      out = Model.bulk_empty_row
      PermittedParams.assignable(row).each { |name, value| out[name.to_s == "id" ? key : name.to_s] = value }
      out[key] = Cybertrain::Crypto.uuid if rel.uuid_key__id? && !out.key?(key)
      out
    end

    # @api private
    def self.keyed_rows__bulk(rows, rel)
      out = [Model.bulk_empty_row]
      out.clear
      Model.bulk_given(rows).each { |row| out << Model.keyed_row__bulk(row, rel) }
      out
    end

    # One row's values keyed by the String of each key.
    def self.bulk_cells(row)
      cells = Model.bulk_empty_row
      row.each { |k, v| cells[k.to_s] = v }
      cells
    end

    # A bulk write's row, and its rows, with each value as the model of `rel`
    # normalizes it.
    def self.normal_row__bulk(row, rel)
      cells = Model.bulk_empty_row
      PermittedParams.assignable(row).each do |k, v|
        cells[k.to_s] = Relation.normalized_value__norm(rel, k.to_s, v)
      end
      cells
    end

    def self.normal_rows__bulk(rows, rel)
      out = [Model.bulk_empty_row]
      out.clear
      Model.bulk_given(rows).each { |row| out << Model.normal_row__bulk(row, rel) }
      out
    end

    # A bulk write's row, and its rows, for the STI class `name`: its `type`
    # is the class unless the row says another.
    def self.sti_row__bulk(row, name)
      cells = Model.bulk_cells(PermittedParams.assignable(row))
      cells["type"] = name unless cells.key?("type")
      cells
    end

    def self.sti_rows__bulk(rows, name)
      out = [Model.bulk_empty_row]
      out.clear
      Model.bulk_given(rows).each { |row| out << Model.sti_row__bulk(row, name) }
      out
    end

    # The conflict clause of a bulk statement (the adapter's
    # DB::Dialect.bulk_writes_ignore_tail / bulk_writes_upsert_sql, which on
    # MySQL checks `targets` against `table`'s unique keys over `c`; "" for
    # insert_all!).
    def self.bulk_conflict_sql(c, table, on_conflict, columns, targets, restricted, only, record_timestamps,
                               column_types)
      key = Relation.of_table__where(table).key_name__id
      return Cybertrain::DB::Dialect.bulk_writes_ignore_tail(key) if on_conflict == :nothing
      return "" unless on_conflict == :update
      # A row without the key has a new one, which collides with none.
      return "" if key != "id" && targets == [key] && !columns.include?(key)

      updated = Model.bulk_updated_columns(columns, key, targets, restricted, only, record_timestamps, column_types)
      exprs = Array.new(0) { "" }
      updated.each do |name|
        quoted = Cybertrain::DB::Dialect.quote_ident(name)
        exprs << "excluded.#{quoted}"
      end
      Cybertrain::DB::Dialect.bulk_writes_upsert_sql(c, table, columns, targets, updated, exprs, false)
    end

    # The columns an upsert sets on a collision, by name: each supplied
    # column but the key, `created_at` and the conflict target, narrowed to
    # `only` when `restricted` (updated_at, filled by record_timestamps,
    # stays).
    def self.bulk_updated_columns(columns, key, targets, restricted, only, record_timestamps, column_types)
      updated = Array.new(0) { "" }
      columns.each do |name|
        next if name == key || name == "created_at" || targets.include?(name)

        stamp = name == "updated_at" && record_timestamps && column_types.key?("updated_at")
        next if restricted && !stamp && !only.include?(name)

        updated << name
      end
      updated
    end

    # A RETURNING row with each named column cast by its type.
    def self.bulk_returned_row(found, names, types)
      row = Model.bulk_empty_row
      i = 0
      while i < names.size
        row[names[i]] = Relation.typed_cell(types[i], found[names[i]])
        i += 1
      end
      row
    end
  end
end
