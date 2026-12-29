module Cybertrain
  # The query and record methods every generated `<Model>Relation` shares
  # (docs/design.md D137). The generated class includes this module and
  # writes only what names its model: the hooks below, its columns, its
  # associations and its scopes.
  #
  # A module, not methods of Relation: Spinel compiles an included module's
  # methods once per class that includes it, typed for that class, so
  # `Post.where(...)` answers a PostRelation and `find_by` a Post or nil, as
  # when the generator wrote these methods into each class. A method of the
  # base class that returned `self` would be typed as the base
  # (spikes/NOTES.md rule 5).
  #
  # The hooks each generated Relation defines, one line each:
  #
  #     def record_from_row(row) = Post.from_row(row)
  #     def empty_records = Array.new(0) { Post.new }
  #     def record_column_names = Post.column_names
  #     def same_relation = PostRelation.new(@table)
  #     def build_record(attrs) = Post.new(attrs)
  #     def record_class_name = "Post"
  #     def check_include(path) = PostRelation.check_include_path(path)
  #     def join_through(path, kind) = PostRelation.join_path(path, kind, join_fragments, join_table_names)
  #
  # and, for an STI subclass, record_class_names__where and
  # whole_table__rewrite.
  module TypedRelation
    # What a chain method changes and answers: a copy of this relation, which
    # stays as it was (D72). The copy queries, whatever was preloaded here.
    def chained__copy
      rel = dup
      rel.drop_preloaded
      rel
    end

    # `where(hash)`, `where("sql ?", binds)`, `where("sql :name", name: v)`,
    # `where(["sql ?", v])`, and `where` alone for `where.not(...)` (D43). As
    # in Rails, one that adds no condition keeps the preloaded records.
    def where(cond = nil, *binds) = (rel = dup; rel.add_conditions__where(cond, binds); rel)
    def not(cond, *binds) = (rel = chained__copy; rel.add_conditions_not__where(cond, binds); rel)
    def where_sql(s, b = []) = (rel = chained__copy; rel.add_where_sql(s, b); rel)
    def where_like(c, t) = (rel = chained__copy; rel.add_where_like(c, t); rel)
    def where_between(c, from, to, exclude_end: false)
      rel = chained__copy
      rel.add_where_between(c, from, to, exclude_end)
      rel
    end
    def or(other) = (rel = chained__copy; rel.merge_or(other); rel)

    # `rewhere(title: "x")`: in place of the earlier conditions on title.
    def rewhere(cond, *binds) = (rel = chained__copy; rel.set_rewhere__rewrite(cond, binds); rel)
    def invert_where = (rel = chained__copy; rel.set_inverted__rewrite; rel)
    # `excluding(post, other)`, `excluding(posts)`, `excluding(5)`.
    def excluding(*given) = (rel = chained__copy; rel.add_excluding__rewrite(given); rel)
    def without(*given) = excluding(*given)

    # `order(:title, id: :desc)`, added to the order there is; `reorder`
    # replaces it.
    def order(*args) = (rel = chained__copy; rel.add_orders__order(args); rel)
    def reorder(*args) = (rel = chained__copy; rel.set_reorder__order(args); rel)
    def reverse_order = (rel = chained__copy; rel.set_reversed__order; rel)
    def in_order_of(column, values, filter: true)
      rel = chained__copy
      rel.set_in_order_of__order(column, values, filter)
      rel
    end
    # `unscope(:order, where: :title)`.
    def unscope(*args) = (rel = chained__copy; rel.set_unscope__rewrite(args); rel)
    # A relation, or a Hash of the parts of a query as Rails' has them:
    # `merge(where: { title: "x" }, order: :id)`.
    def merge(other)
      rel = chained__copy
      case other
      when Hash
        given = same_relation
        other.each { |key, value| given.take_part__rewrite(Cybertrain::Key.string_of(key), value) }
        rel.add_merge__rewrite(given)
      else rel.add_merge__rewrite(other)
      end
      rel
    end

    # One of them, on a new relation.
    def take_part__rewrite(name, value)
      case name
      when "includes" then add_includes__copy([value])
      when "preload" then add_preload__copy([value])
      when "eager_load" then add_eager_load__copy([value])
      else set_part__rewrite(name, value)
      end
      nil
    end

    # This relation of an association, narrowed by its scope
    # (Relation#take_scope__assoc).
    # @api private
    def scoped__assoc(scope) = (rel = chained__copy; rel.take_scope__assoc(scope); rel)

    # This relation of a through, of one owner or several
    # (Relation#add_owner__assoc).
    # @api private
    def owned__assoc(table, as, column, value, kept = false)
      rel = chained__copy
      rel.add_owner__assoc(table, as, column, value, kept)
      rel
    end

    # This association's records that have the owner's key, whatever its
    # scope unscoped (Relation#add_lifted_keys__assoc).
    # @api private
    def keyed__assoc = (rel = chained__copy; rel.add_lifted_keys__assoc; rel)

    # The records of `rows` that `index` (by id) has not, loaded with what
    # this relation includes and put there.
    # @api private
    def new_records__assoc(rows, index)
      out = empty_records
      missing = missing_columns(record_column_names)
      i = 0
      while i < rows.size
        id = Cybertrain::Cast.int(rows[i]["id"])
        unless index.key?(id)
          rec = load_record(rows[i], missing)
          index[id] = rec
          out << rec
        end
        i += 1
      end
      preload_included(out)
      out
    end

    # In a scope's body: the relation the scope is called on.
    def all = dup

    # A new relation of all the model's rows: there is no default_scope to
    # take off.
    def unscoped(&blk)
      raise ArgumentError, "unscoped takes no block: call the query on what it answers" unless blk.nil?

      whole_table__rewrite
    end

    # Every row of the model; an STI subclass's generated Relation overrides
    # it with its own class's (D164).
    def whole_table__rewrite = same_relation

    def order_sql(s) = (rel = chained__copy; rel.add_order_sql(s); rel)
    def limit(n) = (rel = chained__copy; rel.set_limit(n); rel)
    def offset(n) = (rel = chained__copy; rel.set_offset(n); rel)
    def distinct = (rel = chained__copy; rel.set_distinct; rel)
    def lock(value = true) = (rel = chained__copy; rel.set_lock(value); rel)
    # joins / left_outer_joins (D148): association names (Symbols, Arrays
    # and Hashes of them, as includes) or a JOIN clause String.
    def joins(*specs) = (rel = chained__copy; rel.add_join_specs(specs, " INNER JOIN "); rel)
    def left_outer_joins(*specs) = (rel = chained__copy; rel.add_join_specs(specs, " LEFT OUTER JOIN "); rel)
    def left_joins(*specs) = left_outer_joins(*specs)
    # `where.missing(:author)` / `where.associated(:author)` (Rails 6.1 / 7).
    def missing(*names) = (rel = chained__copy; rel.add_presence_joins(names, true); rel)
    def associated(*names) = (rel = chained__copy; rel.add_presence_joins(names, false); rel)
    def none = (rel = chained__copy; rel.set_none; rel)
    def having_sql(s, b = []) = (rel = chained__copy; rel.set_having_sql(s, b); rel)
    # `having("COUNT(*) > ?", 1)`, `having(kind: "news")`: conditions on the
    # groups of the `group` that follows, or came before (GroupedRelation).
    def having(cond = nil, *binds) = (rel = chained__copy; rel.add_having__calc(cond, binds); rel)
    # The records load these columns and id (issue #358, D122); with a block
    # instead, an Array of the records it is true for.
    def select(*names, &blk)
      unless blk.nil?
        raise ArgumentError, "select takes columns or a block, not both" unless names.empty?

        return to_a.select(&blk)
      end
      # Never taken: from it Spinel knows that a relation is among the answers,
      # without which `select(:a).find(1)` is Enumerable's (NOTES rule 137).
      return same_relation if names.nil?

      rel = chained__copy
      rel.set_select(names)
      rel
    end
    def includes(*names) = (rel = chained__copy; rel.add_includes__copy(names); rel)
    def preload(*names) = (rel = chained__copy; rel.add_preload__copy(names); rel)

    # includes, with a LEFT OUTER JOIN of each first-level association, so
    # that conditions and the order may name its table.
    def eager_load(*names) = (rel = chained__copy; rel.add_eager_load__copy(names); rel)

    # What includes does to the copy: preload's part, and what Rails would
    # join for a calculation.
    def add_includes__copy(names)
      add_preload__copy(names)
      add_included__calc(Cybertrain::Relation.include_spec_paths(names))
    end

    # What preload does to it (D47, D95).
    def add_preload__copy(names)
      paths = Cybertrain::Relation.include_spec_paths(names)
      i = 0
      while i < paths.size
        check_include(paths[i])
        include_path(paths[i])
        i += 1
      end
      nil
    end

    def add_eager_load__copy(names)
      Cybertrain::Relation.include_spec_paths(names).each { |path| check_include(path) }
      add_eager_joins__rewrite(names)
      add_preload__copy(names)
    end

    # Rails' hint for includes; joins and eager_load say it here.
    def references(*names)
      raise ArgumentError, "references: name at least one table" if names.empty?

      chained__copy
    end

    # Preloads the nested paths of an `includes` on records another
    # relation loaded (D95).
    def preload_nested(records, paths)
      i = 0
      while i < paths.size
        include_path(Cybertrain::Relation.unmarked__assoc(paths[i]))
        take_mark__assoc(paths[i])
        i += 1
      end
      preload_included(records)
    end

    # One query per `includes` name for all the records (D47).
    def preload_included(records)
      names = includes_names
      i = 0
      while i < names.size
        preload_association(names[i], records) unless preloaded_inverse__assoc?(names[i])
        i += 1
      end
      nil
    end

    # Whether `name` is the inverse and its records have the owner as it:
    # `post.comments.includes(:post)` sends no query for the post.
    def preloaded_inverse__assoc?(name)
      return false if @inverse_name == ""

      name.to_s == @inverse_name && nested_include_paths(@inverse_name).empty?
    end

    def preloaded(records)
      @preloaded = records
      mark_records_preloaded
      self
    end

    # The records of a group's keys (Relation#group_records__calc).
    def add_records__calc(ids, out)
      where(id: ids).to_a.each { |rec| out[rec.id] = rec }
      nil
    end

    # A preloaded relation hands out a copy: the Array is a record's cache,
    # and the caller may change what to_a returns. While loops: an each
    # block is a Proc per query.
    def to_a
      if records_preloaded?
        copy = empty_records
        i = 0
        while i < @preloaded.size
          copy << @preloaded[i]
          i += 1
        end
        return copy
      end

      out = empty_records
      return out if no_rows__sql?

      found = rows
      missing = missing_columns(record_column_names)
      i = 0
      while i < found.size
        out << load_record(found[i], missing)
        i += 1
      end
      preload_included(out)
      out
    end

    def each(&blk) = to_a.each(&blk)

    # The first record, by id when the relation has no order; `first(n)` an
    # Array of up to n.
    def first(count = nil)
      return first_records__find(count) unless count.nil?
      if records_preloaded?
        return nil if @preloaded.empty?

        return @preloaded[0]
      end
      r = first_row
      return nil if r.nil?
      load_one(r)
    end

    # The last record; `last(n)` an Array of up to n, in the relation's order.
    def last(count = nil)
      return last_records__find(count) unless count.nil?
      if records_preloaded?
        return nil if @preloaded.empty?

        return @preloaded[@preloaded.size - 1]
      end
      r = last_row
      return nil if r.nil?
      load_one(r)
    end

    def find_by(cond, *binds) = where(cond, *binds).first

    def find_by!(cond, *binds)
      rec = find_by(cond, *binds)
      raise Cybertrain::RecordNotFound, "Couldn't find #{record_class_name}" if rec.nil?
      rec
    end

    # A new record with this relation's `where` equality values and
    # `attrs` (D152, Rails' scope_for_create): `post.comments.build(body:
    # "x")` has its post_id.
    def build(attrs = {})
      check_writable__assoc(true)
      h = Cybertrain::Cast.empty_hash
      create_with_attrs.each { |k, v| h[k] = v }
      PermittedParams.assignable(attrs).each { |k, v| h[k.to_s] = v }
      rec = build_record(h)
      set_inverse__assoc(rec, @association_owners[0], @inverse_name) unless @inverse_name == ""
      rec
    end

    # build, then save; a has_many :through also writes the middle row.
    # Answers the record, saved or not (its errors say why).
    def create(attrs = {})
      check_writable__assoc
      rec = build(attrs)
      association_owner.collection_add__assoc(association_name, rec.id) if rec.save && association_through?
      rec
    end

    # build, then save!.
    def create!(attrs = {})
      check_writable__assoc
      rec = build(attrs)
      rec.save!
      association_owner.collection_add__assoc(association_name, rec.id) if association_through?
      rec
    end

    # `post.comments << comment` (D152): sets the key and what
    # the chain says, and saves the record; `post.tags << tag` saves a new tag
    # and writes the middle row (on the owner's save when the owner is new).
    # Answers self.
    def <<(rec)
      check_writable__assoc
      owner = association_owner
      if association_through?
        rec.save! if rec.new_record?
        owner.collection_add__assoc(association_name, rec.id)
        return self
      end
      if owner.new_record?
        raise ArgumentError, "#{association_name} <<: the #{owner.model_name} is not saved yet; save it first"
      end

      pushed_values__assoc.each { |k, v| rec.write_attribute(k.to_sym, v) }
      set_inverse__assoc(rec, owner, @inverse_name) unless @inverse_name == ""
      rec.save
      self
    end

    # `post.comments.delete(comment)` (D152): the owner's dependent:
    # strategy for a has_many (destroy, delete, else the key set to NULL);
    # the middle rows for a has_many :through. Answers nil (Rails answers
    # the records; NOTES rule 34 keeps one return type per name).
    def delete(rec)
      check_writable__assoc
      association_owner.collection_delete__assoc(association_name, rec.id)
      nil
    end

    # Loads the records and destroys each, so callbacks run.
    def destroy_all
      out = to_a
      i = 0
      while i < out.size
        out[i].destroy
        i += 1
      end
      out
    end

    # The children `includes` loaded into the owner, for
    # destroy_dependent__assoc.
    # @api private
    def loaded_before__assoc(records)
      @preloaded = records
      nil
    end

    # A record's `dependent: :destroy` children, each destroyed: those in
    # the table now, one the owner holds as the object it holds. One that a
    # callback of its own keeps raises RecordNotDestroyed, which keeps the
    # record too (Model#destroy), as in Rails.
    # @api private
    def destroy_dependent__assoc(key)
      out = to_a
      unless @preloaded.empty?
        at = {}
        out.each_with_index { |rec, k| at[rec.id] = k }
        @preloaded.each { |rec| out[at[rec.id]] = rec if at.key?(rec.id) }
      end
      i = 0
      while i < out.size
        out[i].destroy_with_owner__assoc!(key)
        i += 1
      end
      nil
    end

    # What `build` makes in a model with after_initialize: those callbacks
    # see the attributes and the owner, as in Rails.
    # @api private
    def build_owned__assoc(rec, attrs)
      rec.assign_defaults__attribute
      rec.assign_attributes(attrs) unless attrs.empty?
      set_inverse__assoc(rec, @association_owners[0], @inverse_name) unless @inverse_name == ""
      rec.run_initialized__callbacks
      rec
    end

    # A record from a row, marked with the columns select left out and given
    # the owner of an association as its inverse, its after_find and
    # after_initialize callbacks run.
    def load_record(row, missing)
      rec = record_from_row(row)
      rec.missing_columns!(missing) unless missing.empty?
      set_inverse__assoc(rec, @association_owners[0], @inverse_name) unless @inverse_name == ""
      rec.loaded__callbacks
      rec
    end

    # The record of `first` and `last`, preloaded as `to_a` preloads its own.
    def load_one(row)
      rec = load_record(row, missing_columns(record_column_names))
      unless includes_names.empty?
        list = empty_records
        list << rec
        preload_included(list)
      end
      rec
    end

    # @api private
    def collection_size__rule = size
    # From memory when preloaded (Rails' size on a loaded relation), else how
    # many records to_a has: a select's carry their id, so distinct takes
    # none of them away.
    def size = records_preloaded? ? @preloaded.size : count_rows__sql
    def empty? = records_preloaded? ? @preloaded.empty? : !exists?

    # `Post.exists?(5)`, `Post.exists?(slug: "x")`, `Post.exists?(["slug =
    # ?", "x"])`: exists? of the relation with that id or those conditions
    # added, as Rails.
    def exists?(conditions = nil)
      return row_found__sql? if conditions.nil?

      case conditions
      when Hash, Params, Array then where(conditions).row_found__sql?
      when false then false
      else where(id: conditions).row_found__sql?
      end
    end

    # With a block, over the records (Enumerable's).
    def any?(&blk)
      return !empty? if blk.nil?

      to_a.any?(&blk)
    end

    def none?(&blk)
      return empty? if blk.nil?

      to_a.none?(&blk)
    end

    def one?(&blk)
      return size == 1 if blk.nil?

      to_a.one?(&blk)
    end

    def many?(&blk)
      return size > 1 if blk.nil?

      to_a.count(&blk) > 1
    end
  end

  # The model class's query methods (D43's class delegations): each is the
  # same method of `all`, the model's Relation. A generated model extends
  # this module; Spinel compiles its methods once per model class, so
  # `Post.where(...)` answers a PostRelation (D137).
  module RelationDelegation
    def where(...) = all.where(...)
    def where_like(...) = all.where_like(...)
    def where_between(...) = all.where_between(...)
    def order(...) = all.order(...)
    def order_sql(...) = all.order_sql(...)
    def reorder(...) = all.reorder(...)
    def in_order_of(...) = all.in_order_of(...)
    def rewhere(...) = all.rewhere(...)
    def invert_where(...) = all.invert_where(...)
    def excluding(...) = all.excluding(...)
    def without(...) = all.without(...)
    def unscope(...) = all.unscope(...)
    def unscoped(...) = all.unscoped(...)
    def merge(...) = all.merge(...)
    def eager_load(...) = all.eager_load(...)
    def references(...) = all.references(...)
    def limit(...) = all.limit(...)
    def offset(...) = all.offset(...)
    def distinct(...) = all.distinct(...)
    def lock(...) = all.lock(...)
    def joins(...) = all.joins(...)
    def left_outer_joins(...) = all.left_outer_joins(...)
    def left_joins(...) = all.left_joins(...)
    def none(...) = all.none(...)
    def select(...) = all.select(...)
    def ids(...) = all.ids(...)
    def find(...) = all.find(...)
    def find_by(...) = all.find_by(...)
    def find_by!(...) = all.find_by!(...)
    def delete_by(...) = all.delete_by(...)
    def destroy_by(...) = all.destroy_by(...)
    def find_sole_by(...) = all.find_sole_by(...)
    def find_or_create_by(...) = all.find_or_create_by(...)
    def find_or_create_by!(...) = all.find_or_create_by!(...)
    def create_or_find_by(...) = all.create_or_find_by(...)
    def create_or_find_by!(...) = all.create_or_find_by!(...)
    def find_or_initialize_by(...) = all.find_or_initialize_by(...)
    def first_or_create(...) = all.first_or_create(...)
    def first_or_create!(...) = all.first_or_create!(...)
    def first_or_initialize(...) = all.first_or_initialize(...)
    def first(...) = all.first(...)
    def first!(...) = all.first!(...)
    def last(...) = all.last(...)
    def last!(...) = all.last!(...)
    def second(...) = all.second(...)
    def second!(...) = all.second!(...)
    def third(...) = all.third(...)
    def third!(...) = all.third!(...)
    def fourth(...) = all.fourth(...)
    def fourth!(...) = all.fourth!(...)
    def fifth(...) = all.fifth(...)
    def fifth!(...) = all.fifth!(...)
    def forty_two(...) = all.forty_two(...)
    def forty_two!(...) = all.forty_two!(...)
    def second_to_last(...) = all.second_to_last(...)
    def second_to_last!(...) = all.second_to_last!(...)
    def third_to_last(...) = all.third_to_last(...)
    def third_to_last!(...) = all.third_to_last!(...)
    def take(...) = all.take(...)
    def take!(...) = all.take!(...)
    def sole(...) = all.sole(...)
    def count(...) = all.count(...)
    def sum(...) = all.sum(...)
    def exists?(...) = all.exists?(...)
    def any?(...) = all.any?(...)
    def none?(...) = all.none?(...)
    def one?(...) = all.one?(...)
    def many?(...) = all.many?(...)
    def update_all(...) = all.update_all(...)
    def delete_all(...) = all.delete_all(...)
    def destroy_all(...) = all.destroy_all(...)
    def touch_all(...) = all.touch_all(...)
    def find_each(...) = all.find_each(...)
    def find_in_batches(...) = all.find_in_batches(...)
    def in_batches(...) = all.in_batches(...)
    def pluck(...) = all.pluck(...)
    def pick(...) = all.pick(...)
    def minimum(...) = all.minimum(...)
    def maximum(...) = all.maximum(...)
    def calculate(...) = all.calculate(...)
    def group(...) = all.group(...)
    def having(...) = all.having(...)
    def minimum_int(...) = all.minimum_int(...)
    def minimum_float(...) = all.minimum_float(...)
    def minimum_time(...) = all.minimum_time(...)
    def maximum_int(...) = all.maximum_int(...)
    def maximum_float(...) = all.maximum_float(...)
    def maximum_time(...) = all.maximum_time(...)
    def average(...) = all.average(...)
    def minimum_int_by(...) = all.minimum_int_by(...)
    def minimum_float_by(...) = all.minimum_float_by(...)
    def minimum_time_by(...) = all.minimum_time_by(...)
    def maximum_int_by(...) = all.maximum_int_by(...)
    def maximum_float_by(...) = all.maximum_float_by(...)
    def maximum_time_by(...) = all.maximum_time_by(...)
    def average_by(...) = all.average_by(...)
    def sum_int_by(...) = all.sum_int_by(...)
    def sum_float_by(...) = all.sum_float_by(...)
    def sum_float_sql(...) = all.sum_float_sql(...)
    def minimum_float_sql(...) = all.minimum_float_sql(...)
    def maximum_float_sql(...) = all.maximum_float_sql(...)
    def average_sql(...) = all.average_sql(...)
    def having_sql(...) = all.having_sql(...)
    def includes(...) = all.includes(...)
    def preload(...) = all.preload(...)
    def where_sql(...) = all.where_sql(...)
    def pluck_str(...) = all.pluck_str(...)
    def pluck_int(...) = all.pluck_int(...)
    def pluck_float(...) = all.pluck_float(...)
    def count_by(...) = all.count_by(...)
    def count_by_sql(...) = all.count_by_sql(...)
    def sum_int(...) = all.sum_int(...)
    def sum_float(...) = all.sum_float(...)
    def increment(...) = all.increment(...)

    # `Post.destroy(id)`: find, then destroy, so callbacks run; answers the
    # record, or for an Array of ids the records.
    def destroy(id)
      case id
      when Array
        found = all.find_all__write(id)
        found.each { |rec| rec.destroy }
        return found
      end
      rec = all.find(id)
      rec.destroy
      rec
    end

    # `Post.delete(id)`, or an Array of ids: one DELETE, no callback runs.
    # Answers how many rows went.
    def delete(id)
      given = Cybertrain::Cast.empty_array
      case id
      when Array then id.each { |each| given << each }
      else given << id
      end
      ids = Array.new(0) { 0 }
      given.each do |each|
        row = each.nil? ? nil : Cybertrain::Relation.row_id__find(each)
        ids << row.to_i unless row.nil?
      end
      all.where(id: ids).delete_all
    end

    # `Post.update(id, title: "x")`: find, assign and save. Answers the
    # record, saved or not (its errors say why).
    def update(id, attrs)
      case id
      when Array, Symbol, Hash
        raise ArgumentError, "update takes one id; for several records write find(ids).each { |record| record.update(...) }"
      end
      rec = all.find(id)
      rec.update(attrs)
      rec
    end

    # insert_all and insert_all! of one row, as Rails.
    def insert(row, returning: [:id], record_timestamps: true)
      insert_all([row], returning: returning, record_timestamps: record_timestamps)
    end

    def insert!(row, returning: [:id], record_timestamps: true)
      insert_all!([row], returning: returning, record_timestamps: record_timestamps)
    end

    # Rails' class counters: `Post.update_counters(id, views: 1, touch:
    # true)` (id an Integer or an Array of them), `Post.increment_counter(
    # :views, id)`, `Post.decrement_counter(:views, id, by: 2)`; see
    # Relation#update_counters.
    def update_counters(id, counters) = all.where(id: id).update_counters(counters)
    def increment_counter(column, id, by: 1, touch: nil)
      all.where(id: id).update_counters({ column => by, touch: touch })
    end

    def decrement_counter(column, id, by: 1, touch: nil)
      all.where(id: id).update_counters({ column => -by, touch: touch })
    end
  end
end
