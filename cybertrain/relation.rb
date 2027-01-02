require "cybertrain/cast"
require "cybertrain/decimal_units"
require "cybertrain/ident"
require "cybertrain/db/base"
require "cybertrain/pagination"
require "cybertrain/request_list"
require "cybertrain/clock"
require "cybertrain/trace_sink"

module Cybertrain
  # A lazily built SELECT over one table: nothing runs until a method that
  # needs rows ({#count}, {#exists?}, `to_a`, `first`, `each`, ...).
  #
  # Each generated model gets its own subclass, `<Model>Relation`, which
  # includes Cybertrain::TypedRelation (cybertrain/relation/typed.rb) for
  # the chainable query methods (`where`, `not`, `where_sql`, `where_like`,
  # `where_between`, `or`, `rewhere`, `invert_where`, `excluding`, `merge`,
  # `unscope`, `order`, `order_sql`, `reorder`, `reverse_order`,
  # `in_order_of`, `limit`, `offset`, `distinct`, `none`, `having`,
  # `having_sql`, `includes`, `preload`, `eager_load`), `dup`, `unscoped`,
  # and the methods that return records (`to_a`, `each`, `first`, `last`, `take`,
  # `sole`, `find`, `find_by`, `find_by!`, `find_or_create_by`,
  # `create_or_find_by`, `first_or_create`, `destroy_all`, `destroy_by`,
  # `find_each`, `in_batches`, `size`, `empty?`, and `preloaded`, which a
  # has_many reader uses after `includes`); see
  # {ArticleRelation}. The model class answers each query method too
  # (`Article.where(...)` is `Article.all.where(...)`). The methods
  # documented here are the ones every relation shares.
  #
  # A chain method answers a new relation and leaves the one it is called on
  # as it was, as in Rails, so several queries can start from one base:
  #
  #     scope = Comment.where(article_id: article.id)
  #     recent = scope.order("created_at DESC").limit(10).to_a
  #     approved = scope.where(approved: true).count
  #     # scope is still only `article_id = ?`
  #
  # So a call whose answer is thrown away does nothing: write
  # `scope = scope.where(...)`. {#page} and {#keyset_page}, which answer a
  # page, are no chain methods: they narrow the relation itself
  # (docs/design.md D72).
  #
  # Implementation: TypedRelation's chain methods call the setters below on a
  # copy and return it; Spinel compiles them once per generated subclass, so
  # `Post.where(...).find_by(...)` is typed Post|nil. A base-class method that
  # returned the copy would be typed as the base (spikes/NOTES.md rule 5),
  # which is why these setters return nil (docs/design.md D137). What a
  # setter has done when it raises is lost with the copy.
  #
  # A copy shares its source's Arrays and Hashes, so none is changed in
  # place: a setter puts a new one into the instance variable. The conditions
  # and their binds, to which one call may add many, are copied by the first
  # write and then appended to (own_terms__copy).
  # @api public
  class Relation
    # The values of the `?` of {#to_sql}, in order.
    def binds = @order_binds.empty? ? @binds : joined_binds__order

    # The conditions' binds alone.
    # @api private
    def condition_binds__where = @binds

    # What a relation starts with, shared by all: frozen, so that a write to
    # one that is not a relation's own raises.
    NO_TEXTS = Array.new(0) { "" }.freeze
    NO_COUNTS = Array.new(0) { 0 }.freeze
    NO_NAMES = Array.new(0) { :x }.freeze
    # Binds hold nil/Integer/Float/String/DB::Blob: Cast.empty_binds is
    # seeded with one of each, so the Array is polymorphic from the start
    # (rule 9).
    NO_BINDS = Cast.empty_binds.freeze
    NO_VALUES = Cast.empty_hash.freeze

    # The same for the owner, made at the first call: this file is loaded
    # before Model.
    # @api private
    def self.no_owners__assoc = @no_owners__assoc ||= Array.new(0) { Cybertrain::Model.new }.freeze

    def initialize(table)
      @table = table
      # Whether the conditions' Arrays (@wheres to @binds, and @create_with)
      # are this relation's alone (own_terms__copy).
      @terms_owned = false
      @wheres = NO_TEXTS
      # Beside each term of @wheres: the column it is about and how many of
      # @binds are its own (add_term__where).
      @where_columns = NO_TEXTS
      @where_bind_counts = NO_COUNTS
      # And the associations it goes by, comma-separated, "" for none: their
      # table must not be joined for another one (check_joined_as__rewrite).
      # @order_joins are those the order goes by.
      @where_joins = NO_TEXTS
      @order_joins = NO_TEXTS
      @binds = NO_BINDS
      @order = ""
      # The binds of @order (in_order_of), and whether reorder set it, which
      # makes a merge replace the other relation's order.
      @order_binds = NO_BINDS
      @reordered = false
      # What unscope took off (unscope_part__rewrite).
      @unscoped_parts = NO_TEXTS
      # The tables on the way of a through (join_step__assoc).
      @way_tables = NO_TEXTS
      # Whether its scope unscoped a condition of a table on the way.
      @way_unscoped = false
      # eager_load: the records are read each once, whatever the joins
      # (repeats_records__order?); and what it added, for unscope: its JOIN
      # clauses, which start with a space, and its includes paths.
      @rows_joined = false
      @eager_parts = NO_TEXTS
      @limit = -1
      @offset = 0
      # Whether an offset was set: a merge brings an offset of 0 too.
      @offset_given = false
      @distinct = false
      @none = false
      # HAVING text for the grouped readers (having_sql) and its binds.
      @having = ""
      @having_binds = NO_BINDS
      # includes / preload (docs/design.md D47): the association names `to_a`
      # preloads, and whether the subclass's `preloaded` records answer the
      # record readers (true from `preloaded` on; a chain method's copy
      # queries).
      @includes = NO_NAMES
      @records_preloaded = false
      # Nested includes (docs/design.md D95): every path below the first
      # level, dotted ("comments.author"), handed on to the child's relation.
      @include_paths = NO_TEXTS
      # Those of both that includes named, not preload: Rails joins them for
      # a calculation of a column (counts_once__calc?).
      @included = NO_TEXTS
      # select (issue #358): the SQL names of the columns the records load,
      # "id" first; empty loads every column (`SELECT *`).
      @select_columns = NO_TEXTS
      # The names select was given, which a subquery takes its one column
      # from ("id" is in the list above whether asked for or not).
      @select_names = NO_TEXTS
      # The expressions of select, and whether it asks for every column too.
      @select_texts = NO_TEXTS
      @select_star = false
      # lock (D147): the locking clause the record SELECT ends with, "" for
      # none.
      @lock = ""
      # joins / left_outer_joins (D148): the JOIN clauses after FROM, and
      # the tables: the relation's own, then one name per join, "" for a
      # clause given as a String. One join per table.
      @joins = NO_TEXTS
      @join_tables = NO_TEXTS
      # build / create (D152): the column values of the `where(col: value)`
      # equality terms, which a record built from the relation starts with
      # (Rails' scope_for_create).
      @create_with = NO_VALUES
      # An association's relation (D152): the record it was read from (at
      # most one; an Array so no nil is stored, NOTES rule 11), the
      # association's name and whether it is a has_many :through that
      # writes its middle rows.
      @association_owners = Relation.no_owners__assoc
      @association_name = ""
      @association_through = false
      # Of one that was read from a record without an id: the column its
      # conditions ask that id of, for rekey__assoc; "" for any other.
      @waiting_key = ""
      # Whether this is the association itself and no query made from it, so
      # that the records its owner holds are listed too; which of them this
      # relation has read (AssociationTarget#target_version); and whether the
      # owner keeps what is read (`autosave: true`).
      @whole__assoc = false
      @held_version = -1
      @held_merged = false
      @autosaved__assoc = false
      # The belongs_to by which its records lead back to the owner, "" for
      # none.
      @inverse_name = ""
      # The column values that make a record the owner's (its key, and type
      # of a polymorphic one).
      @owner_keys = NO_VALUES
      # The values of an association's scope, which `<<` does not write.
      @scope_values = NO_VALUES
      # Why a through cannot be written, "" when it can.
      @readonly_reason = ""
      @readonly_nested = false
      # keyset_page (D196): whether the relation is narrowed to one already.
      @keyset_paged = false
      # What only cybertrain/relation/queries.rb sets (D297): the GROUP BY of
      # a relation that reads a record for each group, the text that `from`
      # has in place of the table, with the name it gives it, and what comes
      # before the SELECT (`with`).
      @row_groups = ""
      @source__sql = ""
      @source_name = ""
      @with__sql = ""
      # The values of create_with, and the associations that a condition, an
      # order or `references` names, which `includes` of one then joins.
      @created_with = NO_VALUES
      @referenced = NO_TEXTS
      @eager_joined = NO_TEXTS
    end

    # --- copying (docs/design.md D72) ---------------------------------------
    # `dup` is Ruby's: a relation of the same class with the same instance
    # variables, which costs one object. A new instance variable needs no
    # line here.

    # What dup and clone call: from now on both relations hold the
    # conditions, so the next write to either copies them. A frozen one is
    # never written to (own_terms__copy).
    # @api private
    def initialize_copy(other)
      super
      other.share_terms__copy unless other.frozen?
      share_terms__copy
      @whole__assoc = false
      @autosaved__assoc = false
    end

    def share_terms__copy
      @terms_owned = false
      nil
    end

    # Before a write to the conditions, their binds or what build takes from
    # them: gives this relation Arrays of its own, unless it has them.
    def own_terms__copy
      # A frozen relation goes on to the assignments, which raise.
      return nil if @terms_owned && !frozen?

      @wheres = @wheres.dup
      @where_columns = @where_columns.dup
      @where_bind_counts = @where_bind_counts.dup
      @where_joins = @where_joins.dup
      @binds = @binds.dup
      @create_with = @create_with.dup
      @terms_owned = true
      nil
    end

    # Marks this relation as `owner.<name>` (D152): `<<`, `delete` and a
    # through `create` reach the owner's generated collection hooks. What
    # its conditions are now, the reader's own, are the owner's keys, which
    # a built record gets whatever happens to the conditions later (Rails
    # takes them from the association too, not from the relation).
    # @api private
    def association_owner!(owner, name, through)
      owners = Array.new(0) { Cybertrain::Model.new }
      owners << owner
      @association_owners = owners
      @association_name = name
      @association_through = through
      @whole__assoc = true
      @owner_keys = @create_with.dup
      return nil unless owner.no_key__id? && owner.unsaved__assoc? && @waiting_key == ""

      link = owner.found_link__assoc(name)
      @waiting_key = link.link_key unless link.nil? || link.link_kind == :through
      nil
    end

    # Of a model that an association leads to, the generated Relation's: the
    # record when it is one of its model, else nil.
    # @api private
    def typed_record__assoc(_record) = nil

    # The owner is what its records' belongs_to `name` answers, without a
    # query (Rails' inverse_of).
    # @api private
    def association_inverse!(name)
      @inverse_name = name
      nil
    end

    # Of a model that is an inverse, the generated Relation's: gives rec the
    # owner as its belongs_to `name`, when it has the owner's key.
    # @api private
    def set_inverse__assoc(_rec, _owner, _name) = nil

    # Of the dotted paths below an association, what those that start with
    # its inverse load for the owners: the rest of each, but for the
    # association `own` itself, which they have.
    # @api private
    def self.paths_back__assoc(paths, inverse, own)
      out = Array.new(0) { "" }
      paths.each do |path|
        next unless Relation.path_head(path) == inverse

        rest = Relation.path_rest(path)
        out << rest unless rest == "" || Relation.unmarked__assoc(rest) == own
      end
      out
    end

    # The others.
    # @api private
    def self.paths_on__assoc(paths, inverse) = paths.reject { |path| Relation.path_head(path) == inverse }

    # What a record built from this relation starts with.
    # @api private
    def create_with_attrs
      return @create_with if @owner_keys.empty? && @created_with.empty?

      out = Cast.empty_hash
      @create_with.each { |k, v| out[k] = v }
      @created_with.each { |k, v| out[k] = v }
      @owner_keys.each { |k, v| out[k] = v }
      out
    end

    # The part of it that comes from the conditions.
    # @api private
    def equalities__rewrite = @create_with
    # @api private
    def association_name = @association_name
    # @api private
    def association_through? = @association_through

    # The record this association relation was read from.
    # @api private
    def association_owner
      if @association_owners.empty?
        raise ArgumentError, "<< and delete are for an association (post.comments << comment)"
      end

      @association_owners[0]
    end

    # Marks a column of this relation's own table in the SQL it builds:
    # select_from_sql replaces it with the quoted table and a dot when the
    # relation joins (so `id` is `posts`.`id`), with nothing otherwise, and
    # write_scope_sql with nothing (D148).
    OWN = "\x01"

    # Table and column names are backtick-quoted in every generated fragment
    # so a column named after an SQL keyword (order, group, on) still works.
    # Backticks, not double quotes: SQLite falls back to reading an unknown
    # "name" as the string literal 'name' (a misspelled key would then match
    # silently), while an unknown `name` is a "no such column" error.
    # Raw fragments (where_sql, order_sql) are the caller's SQL and stay as given.
    #
    # where(title: "x")    -> `title` = ?
    # where(body: nil)     -> `body` IS NULL
    # where(id: [1, 2])    -> `id` IN (?, ?)
    # where(kind: ["a", nil]) -> (`kind` IN (?) OR `kind` IS NULL)
    # where(views: 1..5)   -> `views` BETWEEN ? AND ?   (Integer, Float,
    #                         String, Time or Date ends)
    # where(views: 1...5)  -> `views` >= ? AND `views` < ?
    # where(views: 5..)    -> `views` >= ?
    # where(state: params[:state]) sent as `state[a]=b` (Params), or as a
    # file, matches no row, and neither does its where.not.
    # where(id: Like.where(user_id: 1).select(:post_id))
    #                      -> `id` IN (SELECT `likes`.`post_id` FROM ...)
    # where(article: a)    -> `article_id` = ?          (association_key__where)
    # where(comments: { approved: true }) -> `comments`.`approved` = ?
    # where("comments.approved" => true)  -> the same
    # A json column raises ArgumentError: its stored text is not a value
    # to compare; so does an encrypted one.
    def add_where(hash)
      hash.each { |key, value| add_condition__where(self, "", Key.string_of(key), value, true) }
      nil
    end

    # What `where` was given: a Hash, a SQL String and its binds, or an
    # Array of the two (`where(["title = ?", title])`). nil, a blank String
    # and an empty Array add nothing, as in Rails. Request parameters count
    # as a Hash once permitted, and raise before (PermittedParams.assignable);
    # a list of the request is no SQL text (RequestList).
    def add_conditions__where(cond, binds)
      case cond
      when nil then nil
      when Hash then add_where(cond)
      when Params then add_where(PermittedParams.assignable(cond))
      when String then add_where_sql(cond, binds)
      when SqlLiteral then add_literal__where(cond, binds)
      when Array
        RequestList.refuse_as_sql!(cond, "where(id: list)")
        return nil if cond.empty?

        sql = cond[0]
        case sql
        when String
          values = Cast.empty_binds
          i = 1
          while i < cond.size
            values << cond[i]
            i += 1
          end
          add_where_sql(sql, values)
        else raise ArgumentError, "where: an Array starts with its SQL String"
        end
      else raise ArgumentError, "where takes a Hash, a SQL String or an Array of a SQL String and its values"
      end
      nil
    end

    # The one way into @wheres: `sql`, a term whose binds are the last
    # `count` of @binds. `column` is the SQL name of the column the term is
    # about, "table.column" for a joined table's, "" for SQL text and for a
    # term over several columns. Preloaded records may not meet it.
    def add_term__where(sql, column, count)
      drop_preloaded
      own_terms__copy
      @wheres << sql
      @where_columns << column
      @where_bind_counts << count
      @where_joins << ""
      nil
    end

    # The column of each condition, in their order (add_term__where).
    # @api private
    def where_columns__where = @where_columns
    # How many of `binds` each condition owns, in their order.
    # @api private
    def where_bind_counts__where = @where_bind_counts
    # The associations each condition goes by, in their order.
    # @api private
    def where_joins__where = @where_joins

    # Notes that the terms from `first` on go by the associations `names`.
    def name_terms__where(first, names)
      own_terms__copy
      i = first
      while i < @where_joins.size
        @where_joins[i] = names
        i += 1
      end
      nil
    end

    # Makes one term of those from `first` on: joined by `word` between
    # `open` and `close`, with all their binds and associations. It keeps
    # the column of a single one.
    def fold_terms__where(first, open, word, close)
      return nil if @wheres.size == first

      sql = +""
      column = @wheres.size == first + 1 ? @where_columns[first] : ""
      names = Relation.joined_names__where(@where_joins[first, @where_joins.size - first])
      count = 0
      i = first
      while i < @wheres.size
        sql << word if i > first
        sql << @wheres[i]
        count += @where_bind_counts[i]
        i += 1
      end
      cut_terms__where(first, @binds.size)
      add_term__where(open + sql + close, column, count)
      name_terms__where(first, names)
    end

    # The associations of several terms as those of one.
    def self.joined_names__where(names)
      out = Array.new(0) { "" }
      names.each { |list| list.split(",").each { |name| out << name unless out.include?(name) } }
      out.join(",")
    end

    # Drops the terms from `terms` on and the binds from `binds` on.
    def cut_terms__where(terms, binds)
      own_terms__copy
      while @wheres.size > terms
        @wheres.pop
        @where_columns.pop
        @where_bind_counts.pop
        @where_joins.pop
      end
      @binds.pop while @binds.size > binds
      nil
    end

    # One pair of a `where` Hash. `rel` knows the columns and associations
    # `name` is looked up in: this relation, with `table` "", or a joined
    # table's (Relation.of_table__where). A plain value of this relation's
    # own is also what a record built from it starts with, unless the
    # condition is negated (`positive` false).
    def add_condition__where(rel, table, name, value, positive)
      return add_dotted__where(name, value, positive) if table == "" && name.include?(".")

      name = rel.column_name__alias(name)
      if rel.column_type(name) == :unknown
        case value
        when Hash
          raise ArgumentError, "where: #{table}.#{name} takes a value, not a Hash" unless table == ""

          return add_joined__where(name, value, positive)
        end
        key = rel.association_key__where(name)
        return add_association__where(rel, table, name, key, value, positive) unless key == ""
        unless rel.association_table__where(name) == ""
          raise ArgumentError, "where: #{name} is no belongs_to of #{rel.record_class_name}; " \
                               "write joins(:#{name}).where(#{name}: { ... })"
        end
      end
      value = Relation.normalized_value__norm(rel, name, value) if rel.normalizes_values__norm?
      if table == ""
        case value
        when Hash, Array, Range, Relation, Model, SqlLiteral, Params, UploadedFile then nil
        else
          if positive
            value = Relation.typed_value__where(column_type(name), value)
            own_terms__copy
            @create_with[name] = value
          end
        end
      elsif !Ident.column?(table) || !Ident.column?(name)
        raise ArgumentError, "where: #{table}.#{name} is not a table and column name"
      end
      before = @binds.size
      sql = value_term__where(rel, table, name, value)
      add_term__where(sql, table == "" || table == @table ? name : "#{table}.#{name}", @binds.size - before)
    end

    # `where("films.title" => value)`: what `films: { title: value }` says.
    # Under this table's own name it is the column.
    def add_dotted__where(name, value, positive)
      at = name.index(".").to_i
      table = name[0, at].to_s
      column = name[at + 1, name.size].to_s
      unless Ident.column?(table) && Ident.column?(column)
        raise ArgumentError, "where: #{name.inspect} is not a column name or `table.column`"
      end
      case value
      when Hash then raise ArgumentError, "where: #{name} takes a value, not a Hash"
      end
      return add_condition__where(self, "", column, value, positive) if table == @table

      pair = Cast.empty_hash
      pair[column] = value
      add_joined__where(table, pair, positive)
    end

    # A Hash under a name that is no column of this table (D148): the
    # conditions of a joined table, given by an association's name or its
    # own. An empty one matches no row, as in Rails.
    def add_joined__where(name, hash, positive)
      table = association_table__where(name)
      association = table != ""
      if !association
        table = name
      elsif table == @table && name != table
        raise ArgumentError, "where: #{name} is of the table #{table} itself, which a join cannot tell apart; " \
                             "join it with a JOIN clause String and use where_sql"
      else check_joined_as__rewrite(name, @joins, @join_tables)
      end
      return add_term__where("1 = 0", "", 0) if hash.empty?

      first = @wheres.size
      rel = table == @table ? self : Relation.of_table__where(table)
      hash.each { |key, value| add_condition__where(rel, table, Key.string_of(key), value, positive) }
      name_terms__where(first, name) if association
      refer_to__rewrite(name)
    end

    # `where(article: value)` of a belongs_to with the key column `key`: a
    # record is its id, and one that is not saved matches no row (an id 0
    # or NULL would match the rows without a parent).
    def add_association__where(rel, table, name, key, value, positive)
      type = rel.association_type__where(name)
      return add_polymorphic__where(rel, table, name, key, type, value, positive) unless type == ""

      primary = rel.association_primary__where(name)
      return add_keyed__where(rel, table, name, key, primary, value, positive) unless primary == "id"

      case value
      when Model
        association_target__where(rel, name, value.model_names__sti, value.model_name)
        return add_condition__where(rel, table, key, Cast.empty_array, positive) if value.no_key__id?

        add_condition__where(rel, table, key, value.id, positive)
      when Relation
        if value.selected_nothing__where?
          association_target__where(rel, name, value.record_class_names__where, value.record_class_name)
        end
        add_condition__where(rel, table, key, value, positive)
      when Array
        ids = Cast.empty_array
        value.each do |v|
          case v
          when Model
            association_target__where(rel, name, v.model_names__sti, v.model_name)
            ids << v.id unless v.no_key__id?
          else ids << v
          end
        end
        add_condition__where(rel, table, key, ids, positive)
      else add_condition__where(rel, table, key, value, positive)
      end
    end

    # add_association__where of a belongs_to with a `primary_key:`: a record
    # is its value of that column (nil finds NULL, as in Rails), a relation
    # the ones of its rows.
    def add_keyed__where(rel, table, name, key, primary, value, positive)
      case value
      when Model
        association_target__where(rel, name, value.model_names__sti, value.model_name)
        add_condition__where(rel, table, key, value.read_attribute(primary.to_sym), positive)
      when Relation
        return add_condition__where(rel, table, key, value, positive) unless value.selected_nothing__where?

        association_target__where(rel, name, value.record_class_names__where, value.record_class_name)
        picked = value.dup
        picked.set_select([primary.to_sym])
        add_condition__where(rel, table, key, picked, positive)
      when Array
        keys = Cast.empty_array
        value.each do |v|
          case v
          when Model
            association_target__where(rel, name, v.model_names__sti, v.model_name)
            keys << v.read_attribute(primary.to_sym)
          else keys << v
          end
        end
        add_condition__where(rel, table, key, keys, positive)
      else add_condition__where(rel, table, key, value, positive)
      end
    end

    # add_association__where of a polymorphic belongs_to (D94): the type
    # column and the key are a term each; records of several types are one
    # term, `((type = ? AND key IN (?)) OR (...))`. nil and a plain id
    # compare the key alone, as in Rails.
    def add_polymorphic__where(rel, table, name, key, type, value, positive)
      case value
      when Model
        stored = association_target__where(rel, name, value.model_names__sti, value.model_name)
        return add_condition__where(rel, table, key, Cast.empty_array, positive) if value.no_key__id?

        add_condition__where(rel, table, type, stored, positive)
        add_condition__where(rel, table, key, value.id, positive)
      when Relation
        stored = association_target__where(rel, name, value.record_class_names__where, value.record_class_name)
        add_condition__where(rel, table, type, stored, positive)
        add_condition__where(rel, table, key, value, positive)
      when Array then add_polymorphic_list__where(rel, table, name, key, type, value)
      else add_condition__where(rel, table, key, value, positive)
      end
    end

    # The Array of add_polymorphic__where, grouped by type.
    def add_polymorphic_list__where(rel, table, name, key, type, list)
      stored = Array.new(0) { "" }
      ids = Array.new(0) { Cast.empty_array }
      list.each do |v|
        of = ""
        id = v
        case v
        when Model
          of = association_target__where(rel, name, v.model_names__sti, v.model_name)
          next if v.no_key__id?

          id = v.id
        end
        at = stored.index(of)
        if at.nil?
          at = stored.size
          stored << of
          ids << Cast.empty_array
        end
        ids[at] << id
      end
      return add_condition__where(rel, table, key, Cast.empty_array, false) if stored.empty?

      first = @wheres.size
      i = 0
      while i < stored.size
        group = @wheres.size
        add_condition__where(rel, table, type, stored[i], false) unless stored[i] == ""
        add_condition__where(rel, table, key, ids[i], false)
        fold_terms__where(group, "(", " AND ", ")") if stored.size > 1
        i += 1
      end
      fold_terms__where(first, "(", " OR ", ")") if stored.size > 1
      nil
    end

    # The class name the association `name` stores for a record of the
    # classes `names` (table model first: D164): its target among them.
    # Raises ArgumentError when there is none.
    def association_target__where(rel, name, names, given)
      targets = rel.association_targets__where(name)
      targets.each { |target| return target if names.include?(target) }
      raise ArgumentError, "where: #{name} takes #{targets.join(" or ")} (a record, an Array of them, a Relation or " \
                           "nil), not #{given}"
    end

    # --- hooks of the generated Relation (ModelsEmitter.emit_where_hooks) ---

    # The key column of the belongs_to `name` ("article_id"), "" for any
    # other name.
    # @api private
    def association_key__where(name) = ""

    # The column of its parent that the key of the belongs_to `name` holds
    # the value of.
    # @api private
    def association_primary__where(name) = "id"

    # The type column of the polymorphic belongs_to `name`
    # ("commentable_type"), "" for any other name.
    # @api private
    def association_type__where(name) = ""

    # The models a record of the belongs_to `name` may be of; a polymorphic
    # one stores the name in its type column.
    # @api private
    def association_targets__where(name) = Array.new(0) { "" }

    # The table a join of the association `name` ends in, "" for a name that
    # is no association and for a polymorphic belongs_to.
    # @api private
    def association_table__where(name) = ""

    # The model's class names, the table's model first (an STI subclass has
    # several: D164).
    # @api private
    def record_class_names__where = [record_class_name]

    # A relation of each model's table, by the table's name: what a
    # condition on a joined table asks for its columns' types and its
    # belongs_to's, however many joins away it is. Filled while the model
    # files load, only read after.
    MODEL_TABLES = {}

    # The line gen writes below the Relation of a table's model.
    # @api private
    def self.model_table__where(table, rel)
      MODEL_TABLES[table] = rel
      nil
    end

    # The relation that knows the columns of `table`; for a table without a
    # model, and for an alias a JOIN clause String gave, one that knows
    # none, so its values are bound as given.
    # @api private
    def self.of_table__where(table)
      return MODEL_TABLES[table] if MODEL_TABLES.key?(table)

      Relation.new(table)
    end

    # --- subqueries ---------------------------------------------------------

    # Whether select named no column.
    # @api private
    def selected_nothing__where? = @select_names.empty? && @select_texts.empty?

    # The one column a subquery of this relation selects: select's, else id.
    # @api private
    def subquery_column__where
      return key_name__id if @select_names.empty?
      return @select_names[0] if @select_names.size == 1

      raise ArgumentError, "where: a subquery selects one column, not #{@select_names.size} (#{@select_names.join(", ")})"
    end

    # This relation as what `IN (...)` holds: the SELECT of
    # subquery_column__where, with `?` for each of `binds`. Its columns are
    # always qualified, so a name its table does not have is an error and
    # never a column of the statement around it. The order is written only
    # where a limit or offset makes it count. `outer` is the table of the
    # statement around it, which MySQL reads only from a derived table when
    # that statement changes it.
    # @api private
    def subquery_sql__where(outer = "")
      return subquery_of__where(subquery_column__where, outer) if @select_texts.empty?
      if @select_texts.size > 1 || !@select_names.empty? || @select_star
        raise ArgumentError, "where: a subquery selects one column"
      end

      refuse_having
      text = @select_texts[0]
      return select_from_sql(text, "", @limit, @offset, true) unless windowed? || outer == @table

      Cybertrain::DB::Dialect.relation_window_ids("v", select_from_sql("#{text} AS v", @order, @limit, @offset, true))
    end

    # subquery_sql__where of the column `name`, whatever select names.
    # @api private
    def subquery_of__where(name, outer)
      refuse_having
      check_not_json("where", name)
      check_not_encrypted("where", name)
      column = Relation.quote_ident(name)
      sql = select_from_sql(OWN + column, windowed? ? @order : "", @limit, @offset, true)
      return sql unless windowed? || outer == @table

      Cybertrain::DB::Dialect.relation_window_ids(column, sql)
    end

    # The binds of subquery_sql__where.
    # @api private
    def subquery_binds__where = windowed? ? binds : @binds

    # A model's `normalizes` (D154) rewrites a value of a query or of
    # update_all as its writer does; its Relation overrides these two.
    def normalizes_values__norm? = false

    def normalize_where_value__norm(name, value) = value

    # A where value, each of a list's and the ends of a Range too, as the
    # model of `rel` normalizes it.
    # @api private
    def self.normalized_value__norm(rel, name, value)
      case value
      when Time then rel.normalize_where_value__norm(name, value)
      when Hash, Relation, Model, SqlLiteral, Params, UploadedFile then value
      when Array
        list = Cast.empty_array
        value.each { |item| list << normalized_value__norm(rel, name, item) }
        list
      when Range
        from = value.begin.nil? ? nil : rel.normalize_where_value__norm(name, value.begin)
        to = value.end.nil? ? nil : rel.normalize_where_value__norm(name, value.end)
        value.exclude_end? ? (from...to) : (from..to)
      else rel.normalize_where_value__norm(name, value)
      end
    end

    # --- the primary key (docs/design.md D277) -------------------------------
    #
    # The generated Relation of a table whose key has another name, or is a
    # String (TextKeyRelation), writes these over.

    # The name of the key's column.
    # @api private
    def key_name__id = "id"

    # Whether the key is a String.
    # @api private
    def text_key__id? = false

    # Whether a new row is given a UUID as its key.
    # @api private
    def uuid_key__id? = false

    # The model's `implicit_order_column`, "" for none.
    # @api private
    def implicit_order__id = ""

    # The cell of a key, as the record's `id` answers it.
    # @api private
    def cell_key__id(cell) = Cast.int(cell)

    # The key that `find` looks for when it is given `value`, nil for none.
    # @api private
    def asked_key__id(value) = Relation.row_id__find(value)

    # The ids that a writer as `tag_ids=` is given.
    # @api private
    def collection_ids__id(value) = Model.collection_ids(value)

    # What the records are in the order of when nothing else says.
    # @api private
    def default_order__id
      id = OWN + Relation.quote_ident(key_name__id)
      implicit_order__id == "" ? id : "#{OWN}#{Relation.quote_ident(implicit_order__id)}, #{id}"
    end

    # The column that `name` stands for: another one for a name that the
    # model gives an attribute with `alias_attribute`, written over by its
    # Relation.
    def column_name__alias(name) = name

    # The same of what a query method takes: a name, or SQL as it is.
    def own_column__alias(column)
      case column
      when Symbol, String then column_name__alias(Key.string_of(column))
      else column
      end
    end

    # The exact_decimal columns of every generated model (docs/design.md
    # D187): "table.column" => scale. A registry, not a method of the
    # generated class, because a condition can name a joined table's column.
    # Filled while the model files load, read-only after.
    EXACT_SCALES = { "" => 0 }
    EXACT_SCALES.delete("")

    # The line gen writes under a Relation for each exact_decimal column.
    # @api private
    def self.exact_decimal_column(table, name, scale)
      EXACT_SCALES["#{table}.#{name}"] = scale
      nil
    end

    # The scale of the exact_decimal column `name` of `table`, -1 when it
    # is not one.
    def self.exact_scale_of(table, name)
      return -1 if EXACT_SCALES.empty?

      key = "#{table}.#{name}"
      EXACT_SCALES.key?(key) ? EXACT_SCALES[key].to_i : -1
    end

    # exact_scale_of a column of this relation's own table.
    def exact_scale(name) = Relation.exact_scale_of(@table, name)

    # exact_scale of a column that must be one.
    def exact_scale!(method, column)
      name = Key.string_of(column)
      scale = exact_scale(name)
      raise ArgumentError, "#{method}: #{name} is not an exact_decimal column of #{@table}" if scale < 0

      scale
    end

    # Refuses `method` on an exact_decimal column: its cells are counts of
    # the last decimal place, which the caller would read as the value.
    def check_not_exact(method, name)
      return nil if exact_scale(name) < 0

      raise ArgumentError, "#{method} on an exact_decimal column (#{name}) is not supported: use where, where_between, " \
                           "sum_decimal, minimum_decimal, maximum_decimal, sum_decimal_by or pluck_decimal"
    end

    # Refuses SQL text that names an exact_decimal column of this table or
    # of one joined so far: `price > 10` would compare counts of the last
    # decimal place with 10. Such SQL goes through Connection#execute, with
    # ExactDecimal.to_units for its values.
    def check_exact_sql(method, sql)
      return nil if EXACT_SCALES.empty?

      EXACT_SCALES.each_key do |key|
        dot = key.index(".").to_i
        table = key[0, dot].to_s
        next unless table == @table || @join_tables.include?(table)

        name = key[dot + 1, key.size - dot - 1].to_s
        next unless Relation.sql_names?(sql, name)

        raise ArgumentError, "#{method}: the SQL names #{key}, an exact_decimal column stored as a count of its last " \
                             "decimal place; use where(#{name}: value) or where_between(:#{name}, from, to), or run " \
                             "your own statement with Cybertrain::ExactDecimal.to_units"
      end
      nil
    end

    # Whether `name` stands in `sql` as a whole word, in any case (SQL
    # names have none).
    def self.sql_names?(sql, name)
      text = sql.downcase
      word = name.downcase
      from = 0
      while from < text.size
        at = text.index(word, from)
        return false if at.nil?

        after = at + word.size
        before_ok = at == 0 || !Relation.word_char?(text[at - 1, 1].to_s)
        return true if before_ok && (after >= text.size || !Relation.word_char?(text[after, 1].to_s))

        from = at + 1
      end
      false
    end

    def self.word_char?(ch)
      (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_"
    end

    # An ORDER BY text may name an exact_decimal column as a term of its
    # own (`price DESC`): the counts sort as the values do. In an
    # expression it is refused, as check_exact_sql does.
    def check_exact_order(sql)
      return nil if EXACT_SCALES.empty?

      rest = Array.new(0) { "" }
      sql.split(",").each { |term| rest << term unless Relation.plain_order_term?(term) }
      check_exact_sql("order_sql", rest.join(","))
    end

    # `price`, `products.price DESC`, `` `price` ASC NULLS LAST ``.
    def self.plain_order_term?(term)
      words = term.strip.split(" ")
      return false if words.empty?

      column = words[0].to_s.delete("`\"").split(".").last.to_s
      return false unless Ident.column?(column)

      i = 1
      while i < words.size
        return false unless ["ASC", "DESC", "NULLS", "FIRST", "LAST"].include?(words[i].to_s.upcase)
        i += 1
      end
      true
    end

    # where.not(hash): the terms add_where would write, ANDed and negated
    # as one: `NOT (a AND b)` (Rails 6.1+). where.not(id: []) is
    # `NOT (1 = 0)`, every row: the complement of where(id: []).
    def add_where_not(hash)
      first = @wheres.size
      hash.each { |key, value| add_condition__where(self, "", Key.string_of(key), value, false) }
      fold_terms__where(first, "NOT (", " AND ", ")")
    end

    # where.not of all that `where` takes (add_conditions__where).
    def add_conditions_not__where(cond, binds)
      case cond
      when Hash then add_where_not(cond)
      when Params then add_where_not(PermittedParams.assignable(cond))
      when nil then raise ArgumentError, "where.not takes a condition, not nil"
      else
        first = @wheres.size
        add_conditions__where(cond, binds)
        fold_terms__where(first, "NOT (", " AND ", ")")
      end
      nil
    end

    # A json column's stored text is not a value to compare: raises
    # `"<method> on a json column (<name>) is not supported"`.
    def check_not_json(method, name)
      if column_type(name) == :json
        raise ArgumentError, "#{method} on a json column (#{name}) is not supported"
      end

      nil
    end

    # An encrypted column (`encrypts` in the model) stores a payload with a
    # fresh nonce per save, so no value compares equal to it: raises
    # `"<method> on an encrypted column (<name>) is not supported"`.
    def check_not_encrypted(method, name)
      if encrypted_column?(name)
        raise ArgumentError, "#{method} on an encrypted column (#{name}) is not supported"
      end

      nil
    end

    # One `column <op> ?` term of add_condition__where, `rel` the relation
    # that knows the column; its binds go onto @binds in order.
    def value_term__where(rel, table, name, value)
      # Of a joined table's json or encrypted column, IS NULL is asked.
      unless table != "" && value.nil?
        rel.check_not_json("where", name)
        rel.check_not_encrypted("where", name)
      end
      own_terms__copy
      column = table == "" ? OWN + Relation.quote_ident(name) : "#{Relation.quote_ident(table)}.#{Relation.quote_ident(name)}"
      case value
      when nil
        "#{column} IS NULL"
      when Time
        # Before `when Array`, the order NOTES rule 8 asks for: on Spinel
        # 2026.09.12 a Time in a polymorphic slot matched Array (status 8
        # has the rule's probe on the pinned build).
        @binds << rel.bind_for(name, value)
        "#{column} = ?"
      when Array then list_term__where(rel, column, name, value)
      when Range then range_term(rel, column, name, value.begin, value.end, value.exclude_end?)
      when Relation
        unless rel.exact_scale(name) == value.exact_scale(value.subquery_column__where)
          raise ArgumentError, "where: #{name} and the subquery's #{value.subquery_column__where} are not exact_decimal " \
                               "columns of one scale"
        end
        inner = value.subquery_sql__where(@table)
        Relation.append_binds(@binds, value.subquery_binds__where)
        "#{column} IN (#{inner})"
      when GroupedRelation then GroupedRelation.refuse_value__calc(name)
      when SqlLiteral
        raise ArgumentError, "where: #{name} takes a value, not Arel.sql; write where(Arel.sql(\"...\"))"
      when Model
        raise ArgumentError, "where: #{name} takes a value, not a #{value.model_name}; write #{name}: record.id, " \
                             "or the association's name"
      when Params, UploadedFile
        # Never true, and never true negated.
        "#{column} = NULL"
      else
        @binds << rel.bind_for(name, value)
        "#{column} = ?"
      end
    end

    # Whether v is a value of a request that no column holds: a nested level
    # or a file. In a list it binds NULL, which equals nothing.
    def self.request_object?(v)
      case v
      when Params, UploadedFile then true
      else false
      end
    end

    # `column IN (?, ?)`, with `OR column IS NULL` for a nil among the
    # values. A record is its id; of which model it is is not checked, as in
    # Rails (the association's name checks it). No value at all matches no row.
    def list_term__where(rel, column, name, list)
      null = false
      ranged = false
      list.each do |v|
        case v
        when nil then null = true
        when Range then ranged = true
        when Relation
          raise ArgumentError, "where: #{name} takes no Relation inside an Array; give it by itself"
        when GroupedRelation then GroupedRelation.refuse_value__calc(name)
        when Array then raise ArgumentError, "where: #{name} takes no Array inside an Array"
        when Hash then raise ArgumentError, "where: #{name} takes no Hash inside an Array"
        when SqlLiteral then raise ArgumentError, "where: #{name} takes no Arel.sql inside an Array"
        end
      end
      own_terms__copy
      return ranged_list__where(rel, column, name, list) if ranged

      before = @binds.size
      list.each do |v|
        case v
        when nil then nil
        when Model then @binds << v.id unless v.no_key__id?
        else @binds << rel.bind_for(name, v)
        end
      end
      count = @binds.size - before
      return null ? "#{column} IS NULL" : "1 = 0" if count == 0

      marks = Array.new(count) { "?" }.join(", ")
      null ? "(#{column} IN (#{marks}) OR #{column} IS NULL)" : "#{column} IN (#{marks})"
    end

    # list_term__where of a list with Ranges in it: the other values, and each
    # Range, joined with OR, as Rails does.
    def ranged_list__where(rel, column, name, list)
      values = list.reject { |v| v.is_a?(Range) }
      terms = Array.new(0) { "" }
      terms << list_term__where(rel, column, name, values) unless values.empty?
      list.each do |v|
        case v
        when Range then terms << "(#{range_term(rel, column, name, v.begin, v.end, v.exclude_end?)})"
        end
      end
      "(#{terms.join(" OR ")})"
    end

    # The term of a Range `from..to` (either end nil for an open range):
    # BETWEEN for a closed inclusive one, `>=` / `<` / `<=` else.
    def range_term(rel, column, name, from, to, exclude_end)
      low = Relation.range_end__where(from)
      high = Relation.range_end__where(to)
      return "1 = 1" if low.nil? && high.nil?

      upper = exclude_end ? "<" : "<="
      if low.nil?
        @binds << rel.upper_bind(name, high, exclude_end)
        return "#{column} #{upper} ?"
      end
      @binds << rel.lower_bind(name, low)
      return "#{column} >= ?" if high.nil?

      @binds << rel.upper_bind(name, high, exclude_end)
      return "#{column} >= ? AND #{column} < ?" if exclude_end

      "#{column} BETWEEN ? AND ?"
    end

    # An end of a Range; an infinite Float is an open one.
    def self.range_end__where(value)
      case value
      when Float then value.infinite? ? nil : value
      else value
      end
    end

    # `value` as a column of `type` holds it, since stored datetimes and
    # dates are compared as text: on a datetime column a Date is its
    # midnight (UTC), a DateTime its instant and a String that reads as a
    # time that time; on a date column a Time or DateTime is its day.
    def self.typed_value__where(type, value)
      case type
      when :datetime
        case value
        when DateTime then value.to_time
        when Date then Time.utc(value.year, value.month, value.day)
        when String
          read = Cast.time_or_nil(value)
          read.nil? ? value : read
        else value
        end
      when :date
        case value
        when Time, DateTime then Date.new(value.year, value.month, value.day)
        else value
        end
      else value
      end
    end

    # where_between(:at, t1, t2): `at` >= ? AND `at` <= ? (`<` with
    # exclude_end), what `where(at: t1..t2)` says too, with the bounds as
    # two arguments. A Time or Date is bound as the stored text of the
    # column's type (typed_value__where), and SQLite compares that text with the
    # cell's: a Time's is Rails' form (Cast.sql_datetime, no fraction for
    # a whole second), so a bound equals, and sorts with, the cell that
    # CyberTrain or Rails wrote for the same instant. nil for an open end;
    # both nil raises ArgumentError.
    def add_where_between(column, from, to, exclude_end)
      column = own_column__alias(column)
      quoted = Relation.own_column("where_between", column)
      check_not_json("where_between", Key.string_of(column))
      check_not_encrypted("where_between", Key.string_of(column))
      if from.nil? && to.nil?
        raise ArgumentError, "where_between: from and to are both nil (give at least one bound)"
      end

      name = Key.string_of(column)
      low = from.nil? ? nil : lower_bind(name, from)
      high = to.nil? ? nil : upper_bind(name, to, exclude_end)
      own_terms__copy
      unless from.nil?
        @binds << low
        add_term__where("#{quoted} >= ?", name, 1)
      end
      unless to.nil?
        @binds << high
        add_term__where("#{quoted} #{exclude_end ? "<" : "<="} ?", name, 1)
      end
      nil
    end

    # a.or(b): one WHERE term `((a) OR (b))`, a's binds then b's. The two
    # relations must agree on order, limit, offset and distinct (as Rails
    # requires them to be structurally compatible), and the other may join
    # nothing that this one does not; a side with no
    # conditions matches every row, so the result has none. A `none` side
    # contributes its `1 = 0`.
    def merge_or(other)
      raise ArgumentError, "or: a relation with having cannot be combined" if @having != ""
      unless relation_shape == other.relation_shape
        raise ArgumentError, "or: the relations differ in order, limit, offset or distinct"
      end
      # Its conditions would be asked of rows that its joins had left out.
      unless other.join_fragments.empty? || other.join_fragments == @joins
        raise ArgumentError, "or: the relation given joins what this one does not; write the same joins on both"
      end

      mine = condition_sql
      theirs = other.condition_sql
      column = @none ? "" : common_column__where(other.where_columns__where)
      theirs_named = Relation.joined_names__where(other.where_joins__where)
      unless mine == "" || theirs == ""
        theirs_named.split(",").each { |name| check_joined_as__rewrite(name, @joins, @join_tables) }
      end
      named = Relation.joined_names__where([Relation.joined_names__where(@where_joins), theirs_named])
      keep_common__where(mine == "" || theirs == "" ? Cast.empty_hash : other.equalities__rewrite)
      clear_terms__where
      @none = @none && @limit != 0 && other.no_rows__sql?
      if mine == "" || theirs == ""
        @binds = NO_BINDS
        return nil
      end

      own_terms__copy
      Relation.append_binds(@binds, other.condition_binds__where)
      add_term__where("((#{mine}) OR (#{theirs}))", column, @binds.size)
      name_terms__where(0, named)
    end

    # Leaves of what build takes from the conditions only what holds on both
    # sides of an `or`, as in Rails: `Post.where(site: 1, draft: true)
    # .or(Post.where(site: 1, author: 2)).build` has the site alone.
    def keep_common__where(theirs)
      kept = Cast.empty_hash
      @create_with.each { |k, v| kept[k] = v if theirs.key?(k) && theirs[k] == v }
      @create_with = kept
      nil
    end

    # The one column that all conditions here and those of `others` are
    # about, "" when there is none: rewhere and unscope then replace the
    # `or` of them as a whole, as in Rails.
    def common_column__where(others)
      return "" if @where_columns.empty?

      column = @where_columns[0]
      @where_columns.each { |other| return "" unless other == column }
      others.each { |other| return "" unless other == column }
      column
    end

    def clear_terms__where
      @wheres = NO_TEXTS
      @where_columns = NO_TEXTS
      @where_bind_counts = NO_COUNTS
      @where_joins = NO_TEXTS
      share_terms__copy
    end

    # What `or` requires two relations to share, as one String.
    def relation_shape
      "#{@order}|#{@order_binds.map { |v| v.to_s.inspect }.join(",")}|#{@limit}|#{@offset}|#{@distinct}|" \
        "#{@row_groups}|#{@source__sql}|#{@with__sql}|#{@having}"
    end

    # The WHERE text without the keyword ("" for none): the terms ANDed,
    # with `1 = 0` when the relation is `none`.
    def condition_sql
      rekey__assoc unless @waiting_key == ""
      text = @wheres.join(" AND ")
      return text unless @none

      text == "" ? "1 = 0" : "#{text} AND 1 = 0"
    end

    # SELECT DISTINCT from now on: the column readers (pluck_*, ids) dedupe;
    # a SELECT * row carries its id, so count and to_a are unchanged.
    def set_distinct
      @distinct = true
      nil
    end

    # lock / lock(true): `FOR UPDATE` on the SELECT that loads the records
    # (MySQL; SQLite has none, D147); a String is the clause itself
    # (`lock("FOR SHARE")`); false or nil takes it off.
    def set_lock(value)
      case value
      when true then @lock = " FOR UPDATE"
      when false, nil then @lock = ""
      when String then @lock = " #{value.strip}"
      else raise ArgumentError, "lock takes true, false or a locking clause String"
      end
      nil
    end

    # joins / left_outer_joins (D148): each spec an association path
    # (join_through, the generated class's join_path) or a JOIN clause
    # String, kept as given.
    def add_join_specs(specs, kind)
      own_joins__copy
      specs.each do |spec|
        case spec
        when String
          @joins << " #{spec.strip}"
          @join_tables << ""
        else
          Relation.include_spec_paths([spec]).each do |path|
            check_way__assoc(path)
            lift_referenced__rewrite(Relation.path_head(path)) unless @eager_joined.empty?
            join_through(path, kind)
          end
        end
      end
      check_named_joins__rewrite
    end

    # Before joins are added, here or by the generated join_path: Arrays of
    # this relation's own, the relation's table the first of the tables.
    def own_joins__copy
      @joins = @joins.dup
      @join_tables = @join_tables.dup
      @join_tables << @table if @join_tables.empty?
      nil
    end

    # where.missing / where.associated (D148): a LEFT OUTER (missing) or
    # INNER join of each association, and its table's id IS (NOT) NULL.
    def add_presence_joins(names, missing)
      own_joins__copy
      names.each do |name|
        check_way__assoc(Key.string_of(name))
        table = join_through(Key.string_of(name), missing ? " LEFT OUTER JOIN " : " INNER JOIN ")
        key = Relation.of_table__where(table).key_name__id
        id = "#{Relation.quote_ident(table)}.#{Relation.quote_ident(key)}"
        add_term__where(missing ? "#{id} IS NULL" : "#{id} IS NOT NULL", "#{table}.#{key}", 0)
      end
      check_named_joins__rewrite
    end

    # The generated class's join_path for one path; here no name is an
    # association.
    def join_through(path, kind)
      raise ArgumentError, "joins: unknown association #{Relation.path_head(path)}"
    end

    # The JOIN clauses and joined tables join_path adds to (D148).
    def join_fragments = @joins
    def join_table_names = @join_tables

    # Adds `kind table ON on` to joins once (the same join again is
    # skipped); another join of a table already in the query raises, since
    # tables are not aliased (D148). Answers the table.
    def self.add_join(joins, tables, kind, table, on)
      clause = "#{kind}#{Relation.quote_ident(table)} ON #{on}"
      return table if Relation.joined__assoc?(joins, clause)

      Relation.refuse_way__assoc(joins, table)
      if tables.include?(table)
        Relation.refuse_same__assoc(joins, clause, table)
        Relation.refuse_join__rewrite(table)
      end

      joins << clause
      tables << table
      table
    end

    # `a`.`x` = `b`.`y`, a join's ON.
    def self.join_on(table, column, other, other_column)
      "#{Relation.quote_ident(table)}.#{Relation.quote_ident(column)} = " \
        "#{Relation.quote_ident(other)}.#{Relation.quote_ident(other_column)}"
    end

    # The type condition of a `has_many ..., as:` join.
    def self.join_type(table, column, value)
      " AND #{Relation.quote_ident(table)}.#{Relation.quote_ident(column)} = '#{value}'"
    end

    # The optimistic locking column of the model (D147), "" when it has
    # none; the generated subclass answers `lock_version` or its own.
    def locking_column__lock = ""

    # having_sql("SUM(value) > ?", [2.0]): a HAVING clause, in parentheses,
    # for the grouped readers only (count_by, sum_int_by, average_by, ...);
    # any other reader of a relation with one raises ArgumentError. A
    # second call ANDs its text onto the first. The text is the
    # developer's SQL, never request data; its values go in `binds`.
    def set_having_sql(sql, binds)
      check_exact_sql("having_sql", sql)
      @having = @having == "" ? "(#{sql})" : "#{@having} AND (#{sql})"
      @having_binds = @having_binds.dup
      binds.each do |v|
        case v
        when Array
          raise ArgumentError, "having_sql: an Array bind is not expanded"
        when Hash, Params, UploadedFile
          raise ArgumentError, "having_sql: a bind is one value, got #{v.class.name}"
        else @having_binds << Cast.to_sql(v)
        end
      end
      settle_having__group
    end

    # The relation matches no row: every reader, update_all and delete_all
    # answer without a statement; a subquery of it has `1 = 0` in its WHERE.
    def set_none
      @none = true
      nil
    end

    # Whether no row can come: the records need no statement then.
    # @api private
    def no_rows__sql? = @none || @limit == 0

    # The type of the column `name` (its SQL name, a String): one of
    # `:integer`, `:float`, `:decimal`, `:exact_decimal`, `:boolean`,
    # `:datetime`, `:date`, `:json`, `:binary`, `:string`, `:text`, or `:unknown` for a name that
    # is not a column. The generated subclass answers from db/schema.rb;
    # here every name is unknown.
    # @param name [String]
    # @return [Symbol]
    def column_type(name)
      :unknown
    end

    # The scale of the decimal column `name`, -1 when it is not a decimal
    # column or declares no scale. The generated subclass answers from
    # db/schema.rb; here none has one.
    # @param name [String]
    # @return [Integer]
    def decimal_scale(name)
      -1
    end

    # Whether `name` is a binary column of the table. The generated
    # subclass answers from the schema; here nothing is.
    # @param name [String]
    # @return [Boolean]
    def binary_column?(name)
      false
    end

    # Whether `name` is an encrypted column of the table (`encrypts` in the
    # model). The generated subclass of a model that declares one answers
    # it; here nothing is.
    # @param name [String]
    # @return [Boolean]
    def encrypted_column?(name)
      false
    end

    # Whether `name` is an enum attribute of the model (`enum` in the
    # model file, docs/design.md D136). The generated subclass of a model
    # that declares one answers it; here nothing is.
    # @param name [String]
    # @return [Boolean]
    def enum_column?(name)
      false
    end

    # The stored value an enum attribute's label stands for in a query
    # (`where(role: :admin)` binds 1): the generated subclass maps a label,
    # a Symbol or a String, to its value and keeps a stored value; anything
    # else is nil, which no row equals. Here, the value itself.
    # @param name [String]
    # @return [Object]
    def enum_stored(name, value)
      value
    end

    # The label of the stored cell `cell` of enum attribute `name`, for
    # pluck, pluck_str and count_by (nil for NULL or an unknown value).
    # Here, the cell itself.
    # @param name [String]
    # @return [Object]
    def enum_cell(name, cell)
      cell
    end

    # The bind of `column >= ?`: bind_for's, except for an exact_decimal
    # column, whose bound is rounded so that the same rows match
    # (DecimalUnits.range_bind).
    def lower_bind(name, value)
      scale = exact_scale(name)
      scale >= 0 ? DecimalUnits.range_bind(value, scale, :ceil) : bind_for(name, value)
    end

    # lower_bind for `column <= ?`, or `column < ?` with exclude_end.
    def upper_bind(name, value, exclude_end)
      scale = exact_scale(name)
      scale >= 0 ? DecimalUnits.range_bind(value, scale, exclude_end ? :ceil : :floor) : bind_for(name, value)
    end

    # The bind for `column = value`: the bytes of a binary column wrapped
    # in a {DB::Blob}, so SQLite compares BLOB to BLOB (a TEXT bind never
    # equals the stored BLOB); a Blob as it is; an exact_decimal's count
    # (DecimalUnits.equal_bind); a time or date as the column's type
    # (typed_value__where); anything else as {Cast.to_sql} writes it.
    def bind_for(column, value)
      return nil if Relation.request_object?(value)

      scale = exact_scale(column)
      return DecimalUnits.equal_bind(value, scale) if scale >= 0

      value = enum_stored(column, value) if enum_column?(column)
      value = Relation.typed_value__where(column_type(column), value)
      case value
      when DB::Blob then value
      else binary_column?(column) ? DB::Blob.new(value.to_s) : Cast.to_sql(value)
      end
    end

    # The value a write binds for a column of type `type` (column_type) and
    # decimal scale `scale`: the cast a save applies (the generated
    # write_attribute's, then to_row's; models_emitter.rb's cast_for and
    # bind_expression, kept in step with this table). update_all and the
    # bulk writes (Model.insert_all_into, Model.upsert_into) bind through
    # it. A boolean is 1/0, a json value its JSON text, a date
    # `YYYY-MM-DD`, a datetime the storage format ({Cast.sql_datetime}), a
    # decimal rounded to its scale, a binary value a {DB::Blob} of its
    # bytes (a Blob given unwrapped first); the `_or_nil` casts
    # throughout, so nil binds NULL for every type, and `""` (an empty form
    # field) binds NULL for an integer, float, decimal, boolean, date,
    # datetime or json column (where save would store 0 / false / `{}` in
    # a NOT NULL one) but stays `""` for a string, text or binary one; a
    # date or datetime text that does not parse, and a value the type
    # cannot hold (an Array for an integer), bind NULL too. `:unknown`
    # binds {Cast.to_sql}'s value.
    # @param type [Symbol]
    # @param scale [Integer] -1 for none
    # @param v [Object]
    # @return [Object]
    def self.typed_bind(type, scale, v)
      case type
      when :integer then Cast.int_or_nil(v)
      when :float then Cast.float_or_nil(v)
      when :decimal then Cast.round_scale_or_nil(v, scale)
      when :exact_decimal then DecimalUnits.stored(v, scale)
      when :boolean then Cast.to_sql(Cast.bool_or_nil(v))
      when :datetime then Cast.to_sql(Cast.time_or_nil(v))
      when :date then Cast.to_sql(Cast.date_or_nil(v))
      when :json then Cast.json_text(Cast.hash_or_nil(v))
      when :binary then DB::Blob.wrap(Cast.binary_or_nil(v))
      when :string, :text then Cast.str_or_nil(v)
      else Cast.to_sql(v)
      end
    end

    # A raw SQL fragment with its own placeholders (SqlBinds):
    # where_sql("views > ?", [10]), where("id IN (?)", ids),
    # where("views > :min", min: 10).
    # The fragment is stored in parentheses, as Rails does, so an `OR`
    # inside it cannot take the ANDed terms around it
    # (where("a = ? OR b = ?", 1, 2).where(c: 3) is `(a = ? OR b = ?) AND c = ?`).
    # A blank one adds nothing.
    def add_where_sql(sql, binds)
      check_exact_sql("where", sql)
      own = Cast.empty_binds
      text = SqlBinds.expand(sql, binds, own)
      return nil if text.strip == ""

      own_terms__copy
      Relation.append_binds(@binds, own)
      add_term__where("(#{text})", "", own.size)
    end

    # add_where_sql of `Arel.sql(...)` and of what Arel makes, whose values
    # are bound already.
    def add_literal__where(literal, binds)
      return add_where_sql(literal.bound_sql__literal, binds) if literal.binds__literal.empty?
      raise ArgumentError, "where: this SQL has its values already" unless binds.empty?

      check_exact_sql("where", literal.bound_sql__literal)
      own_terms__copy
      Relation.append_binds(@binds, literal.binds__literal)
      add_term__where("(#{literal.bound_sql__literal})", "", literal.binds__literal.size)
    end

    def set_limit(n)
      @limit = n
      nil
    end

    def set_offset(n)
      @offset = n
      @offset_given = true
      nil
    end

    # --- includes / preload (docs/design.md D47) ----------------------------
    # The generated subclass's `includes(*names)` checks each name against
    # the model's associations and adds it here; its `to_a` runs
    # `preload_association(name, records)` for each after loading the rows.
    # Its `preloaded(records)` keeps an Array of records (typed by the
    # subclass) and calls mark_records_preloaded, so `to_a`, `each`,
    # `first`, `last`, `size` and `empty?` answer from it; the copy a chain
    # method works on runs drop_preloaded and queries.

    # Adds an association name to preload (once).
    def add_include(name)
      @includes = @includes + [name] unless @includes.include?(name)
      nil
    end

    # The association names `to_a` preloads, in the order given.
    def includes_names
      @includes
    end

    # Whether the subclass's preloaded records answer the record readers.
    def records_preloaded?
      @records_preloaded
    end

    def mark_records_preloaded
      @records_preloaded = true
      nil
    end

    def drop_preloaded
      @held_merged = false
      @records_preloaded = false
      nil
    end

    # --- nested includes (docs/design.md D95) -------------------------------
    # `includes(:a, b: { c: :d }, e: [:f, :g])` is walked into dotted paths
    # ("a", "b", "b.c", "b.c.d", "e", "e.f", "e.g"), which the generated
    # subclass checks against its `check_include_path` case tables (no
    # computed send, NOTES rule 1) before taking any. A first-level name is
    # an add_include; a longer path is kept here, and the subclass's
    # preload_association hands its tail (nested_include_paths) to the
    # child relation's `preload_nested` with every child it loaded, so each
    # level is one more query (per chunk of ids), whatever the depth.

    # The dotted paths of an includes argument list, each once, in the
    # order given. Raises ArgumentError for anything but a Symbol, a
    # String, an Array or a Hash of those.
    # @return [Array<String>]
    def self.include_spec_paths(specs)
      out = Array.new(0) { "" }
      i = 0
      while i < specs.size
        Relation.walk_include_spec(specs[i], "", out)
        i += 1
      end
      out
    end

    def self.walk_include_spec(spec, prefix, out)
      case spec
      when Symbol then Relation.add_spec_path(out, prefix + spec.to_s)
      when String then Relation.add_spec_path(out, prefix + spec)
      when Array
        i = 0
        while i < spec.size
          Relation.walk_include_spec(spec[i], prefix, out)
          i += 1
        end
      when Hash
        spec.each do |key, value|
          name = prefix + key.to_s
          Relation.add_spec_path(out, name)
          Relation.walk_include_spec(value, name + ".", out)
        end
      else raise ArgumentError, "includes takes association names, Arrays and Hashes of them"
      end
      nil
    end

    def self.add_spec_path(out, path)
      out << path unless out.include?(path)
      nil
    end

    # "comments" of "comments.author.profile".
    def self.path_head(path)
      dot = path.index(".")
      return Relation.unmarked__assoc(path) if dot.nil?

      path[0, dot]
    end

    # "author.profile" of "comments.author.profile"; "" for one name.
    def self.path_rest(path)
      dot = path.index(".")
      return "" if dot.nil?

      path[dot + 1, path.size - dot - 1]
    end

    # Keeps a path below the first level (once).
    def add_nested_include(path)
      @include_paths = @include_paths + [path] unless @include_paths.include?(path)
      nil
    end

    # The paths below association `name`, with "name." taken off:
    # ["author", "likes"] of "comments" for comments: [:author, :likes].
    # @return [Array<String>]
    def nested_include_paths(name)
      out = Array.new(0) { "" }
      prefix = name + "."
      i = 0
      while i < @include_paths.size
        path = @include_paths[i]
        if path.start_with?(prefix)
          rest = path[prefix.size, path.size - prefix.size].to_s
          out << (eager_loaded__assoc?(path) ? rest + ONCE : rest)
        end
        i += 1
      end
      out
    end

    # `select(:a, :b)` (issue #358): the records load only these columns,
    # and "id", which every record keeps (a record is saved, destroyed and
    # preloaded by it). Each name must be a column of the table
    # (column_type, from the generated subclass); a String or a Symbol. A
    # later select adds to the list, as in Rails (`unscope(:select)` clears
    # it). The readers of the columns left out
    # raise MissingAttributeError, and `save` leaves them as they are.
    # Only the record readers use it (to_a, each, first, last, find,
    # find_by, find_each): count, exists?, pluck and the aggregates keep
    # their own SELECT.
    def set_select(names)
      raise ArgumentError, "select: name at least one column" if names.empty?

      list = Array.new(0) { "" }
      key = key_name__id
      list << key
      @select_columns.each { |name| list << name unless name == key }
      asked = Array.new(0) { "" }
      @select_names.each { |name| asked << name }
      names.each do |n|
        case n
        when SqlLiteral
          next add_selected__sql(n) unless n.table__literal == @table && n.column__literal != "*"

          name = n.column__literal
        when Integer then next add_selected__sql(SqlLiteral.new(n.to_s))
        else
          name = Key.string_of(n)
          unless Ident.column?(name)
            listed_columns__sql(name).each do |one|
              list << one unless list.include?(one)
              asked << one unless asked.include?(one)
            end
            next
          end

          name = column_name__alias(name)
        end
        if name != key && column_type(name) == :unknown && @source__sql == ""
          raise ArgumentError, "select: #{name.inspect} is not a column of #{@table}"
        end

        list << name unless list.include?(name)
        asked << name unless asked.include?(name)
      end
      @select_columns = list
      @select_names = asked
      nil
    end

    # An expression that select is given, or `posts.*`.
    def add_selected__sql(literal)
      if literal.table__literal == @table && literal.column__literal == "*"
        @select_star = true
        return nil
      end
      text = literal.text__literal
      check_exact_sql("select", text)
      @select_texts = @select_texts + [text] unless text.strip == "" || @select_texts.include?(text)
      nil
    end

    # Text that is no column's name, which is SQL here as in Rails:
    # `select("posts.*, COUNT(*) AS total")`. A list of bare columns, or all
    # of them, is read as what it says: answers the columns.
    def listed_columns__sql(text)
      parts = Relation.order_parts__order(text).map { |part| part.strip }
      names = parts.map { |part| own_selected__sql(part) }
      if names.include?("")
        add_selected__sql(SqlLiteral.new(text))
        return NO_TEXTS
      end

      @select_star = true if names.include?("*")
      names.reject { |name| name == "*" }
    end

    # The column of this relation's table that `part` names, `*` for all of
    # them, "" for other text.
    def own_selected__sql(part)
      return "*" if part == "*" && @joins.empty? && @source__sql == ""

      cells = part.split(".").map { |cell| Relation.unquoted__order(cell) }
      return "" if cells.empty? || cells.size > 2 || (cells.size == 2 && cells[0] != @table)
      return "*" if cells.size == 2 && cells[1] == "*"

      name = cells[cells.size - 1]
      Ident.column?(name) && column_type(name) != :unknown ? name : ""
    end

    # Whether the cells of a row are not what the columns say: a record then
    # takes them from the row (Model#selected_row__sql).
    # @api private
    def selects_sql__sql? = @select_star || !@select_texts.empty? || @source__sql != ""

    # The columns of `all` (the model's column_names) that the select list
    # leaves out; empty without a select. Computed once per load and shared
    # by its records (Model#missing_columns!).
    def missing_columns(all)
      out = Array.new(0) { "" }
      return out if @select_columns.empty?

      idless = idless__sql?
      out << "id" if idless
      all.each { |c| out << c unless @select_columns.include?(c) && !(idless && c == key_name__id && c != "id") }
      out
    end

    # What the record readers SELECT: `*`, or the select list quoted. With
    # an expression in it, only what select was given, as in Rails: an `id`
    # beside `COUNT(*)` is another question.
    def record_columns_sql(with_id = false)
      if selects_sql__sql?
        list = Array.new(0) { "" }
        list << "#{OWN}*" if @select_star
        keyless = !@select_star && !@select_names.include?(key_name__id)
        list << OWN + Relation.quote_ident(key_name__id) if with_id && keyless
        @select_names.each { |c| list << OWN + Relation.quote_ident(c) unless @select_star }
        list = ["#{OWN}*"] if @select_names.empty? && @select_texts.empty?
        return (list + @select_texts).join(", ")
      end
      return "#{OWN}*" if @select_columns.empty?

      names = !with_id && idless__sql? ? @select_names : @select_columns
      names.map { |c| OWN + Relation.quote_ident(c) }.join(", ")
    end

    # Whether the records come without their id: under distinct it would make
    # every row another one, so select's columns stand alone, as in Rails.
    # @api private
    def idless__sql?
      return false if @select_names.empty? || selects_sql__sql?

      @distinct && !@rows_joined && !@select_names.include?(key_name__id)
    end

    # Loads the association `name` of `records` in one query per chunk of
    # ids and stores it in each record's cache. The generated subclass
    # answers for its model's associations; here there are none.
    def preload_association(name, records)
      nil
    end

    # Takes one checked `includes` path (the generated subclass's, for its
    # model's associations; TypedRelation#includes calls it); here there are
    # none.
    def include_path(path)
      nil
    end

    # The SELECT this relation runs, its values written in as literals, as
    # in Rails: for `connection.select_all(relation.to_sql)`, a test or a log
    # line.
    # @return [String]
    # @api public
    def to_sql = Model.written_binds__sanitize(bound_sql__sql, binds)

    # The same with a `?` for each of `binds` and, of a select, only what
    # it was given: connection's rows have no `id` nobody asked for.
    # @api private
    def asked_sql__sql
      return bound_sql__sql if @select_names.empty? || selects_sql__sql?

      list = @select_names.map { |c| OWN + Relation.quote_ident(c) }.join(", ")
      select_sql(list, @order, @limit, @offset)
    end

    # The same with a `?` for each of `binds`.
    # @api private
    def bound_sql__sql
      sql = select_sql(record_columns_sql, @order, @limit, @offset)
      return sql if @lock == ""

      sql + Cybertrain::DB::Dialect.relation_lock(@lock)
    end

    # The rows this relation selects, for Model.from_row: a DATETIME column is
    # a UTC Time (see Connection#execute_models) rather than its text;
    # Cast.time_or_nil takes either.
    def rows
      locked_rows__sql(select_sql(record_columns_sql, @order, @limit, @offset), binds)
    end

    # The rows of a SELECT of records, with the relation's locking clause: a
    # locking read (lock / FOR UPDATE) takes its lock on the primary.
    def locked_rows__sql(sql, values)
      name = statement_name__sql("Load")
      return Relation.select_models(sql, values, name) if @lock == ""

      text = sql + Cybertrain::DB::Dialect.relation_lock(@lock)
      Cybertrain::DB.with { |c| c.execute_models(text, values, name) }
    end

    # The rows of a SELECT of columns, with the locking clause as above.
    def locked_cells__sql(sql, values, name)
      return Relation.select_rows(sql, values, name) if @lock == ""

      text = sql + Cybertrain::DB::Dialect.relation_lock(@lock)
      Cybertrain::DB.with { |c| c.execute(text, values, name) }
    end

    # Counts the rows the relation would return: with a limit or offset the
    # count runs over the windowed subquery (Post.limit(2).count is 2).
    # Of a column (`count(:body)`, `count("comments.id")` with a join) it
    # counts the rows where it is not NULL, after `distinct` the different
    # values. With a block, the records it is true for.
    # @example
    #   Comment.where(article_id: article.id).count
    #   Comment.distinct.count(:author)
    #   Comment.recent.count { |comment| comment.body.size > 80 }
    # @param column [Symbol, String, SqlLiteral, nil]
    # @return [Integer]
    # @api public
    def count(column = nil, &blk)
      unless blk.nil?
        raise ArgumentError, "count takes a column or a block, not both" unless column.nil?

        return to_a.count(&blk)
      end
      refuse_rows__group("count")
      return 0 if no_rows__sql?

      once = Relation.distinct_column__sql(column)
      return count_cells__sql(once, true) unless once == ""

      selected = column.nil? ? counted_select__calc : ""
      return count_cells__sql(selected, @distinct) unless selected == ""
      unless Relation.every_row__calc?(column)
        return count_cells__sql(own_column__alias(column), @distinct || counts_once__calc?(true))
      end

      count_rows__sql(@select_names)
    end

    # The column of `count("DISTINCT user_id")`, "" for any other argument.
    def self.distinct_column__sql(given)
      return "" unless given.is_a?(String) && given.downcase.start_with?("distinct ")

      given[9, given.size].to_s.strip
    end

    # How many records there are, or under distinct how many different rows
    # of the columns `names`.
    def count_rows__sql(names = NO_TEXTS)
      return 0 if no_rows__sql?

      sql = if @distinct || repeats_records__order?
              # Over the DISTINCT rows, not `SELECT DISTINCT 1` (one row); with
              # `*` every row is distinct, so this equals the plain count.
              names = NO_TEXTS unless @distinct
              columns = names.map { |name| OWN + Relation.quote_ident(name) }.join(", ")
              inner = select_sql(columns == "" ? "#{OWN}*" : columns, "", @limit, @offset)
              sub = Cybertrain::DB::Dialect.relation_subquery_alias
              "SELECT COUNT(*) AS n FROM (#{inner})#{sub}"
            elsif windowed? || @row_groups != ""
              inner = select_sql(probe__group("1"), "", @limit, @offset)
              sub = Cybertrain::DB::Dialect.relation_subquery_alias
              "SELECT COUNT(*) AS n FROM (#{inner})#{sub}"
            else
              select_sql("COUNT(*) AS n", "", -1, 0)
            end
      found = Relation.select_rows(sql, @binds, statement_name__sql("Count"))
      Cast.int(found[0]["n"])
    end

    # How many records to_a has.
    # @api private
    def selected_rows__sql = count_rows__sql(idless__sql? ? @select_names : NO_TEXTS)

    # count of a column, with `once` of its different values.
    def count_cells__sql(column, once)
      given = column__calc("count", column)
      cell = given.sql__calc
      # Two payloads of one value differ.
      given.check__calc("distinct.count") if once
      word = once ? "DISTINCT " : ""
      if windowed?
        # The order says which rows the window has.
        inner = select_sql("#{word if @rows_joined && !@distinct}#{cell} AS cybertrain_cell", @order, @limit, @offset)
        sub = Cybertrain::DB::Dialect.relation_subquery_alias
        found = Relation.select_rows("SELECT COUNT(cybertrain_cell) AS n FROM (#{inner})#{sub}", binds,
                                     statement_name__sql("Count"))
      else
        sql = qualify("SELECT COUNT(#{word}#{cell}) AS n#{from_sql__order}")
        refuse_having
        found = Relation.select_rows(sql, @binds, statement_name__sql("Count"))
      end
      Cast.int(found[0]["n"])
    end

    # Whether the relation matches any row (a `SELECT 1 ... LIMIT 1`).
    # A model's own also takes an id or conditions: `Post.exists?(5)`,
    # `Post.exists?(slug: s)`.
    # @return [Boolean]
    # @api public
    def exists? = row_found__sql?

    # How many records a validation counts (TypedRelation#size).
    # @api private
    def collection_size__rule = count_rows__sql

    # @api private
    def row_found__sql?
      return false if @limit == 0 || @none

      # Under distinct, `SELECT DISTINCT 1` is one row, so an offset would
      # skip past every match: probe whole rows, as page does.
      probe = @distinct || repeats_records__order? ? "#{OWN}*" : probe__group("1 AS one")
      sql = select_sql(probe, "", 1, @offset)
      found = locked_cells__sql(sql, @binds, statement_name__sql("Exists?"))
      !found.empty?
    end

    # Deletes the matching rows and returns how many went, with one DELETE:
    # no model is loaded and no callback runs. With a limit or
    # offset only the rows of that window go (Post.limit(1).delete_all is one
    # row, as count/exists? read the same window): SQLite has no DELETE ...
    # LIMIT in a default build, so the window is picked by an `id` subselect
    # (the quoted primary key); the where binds appear once, inside it.
    # @example
    #   Comment.where(article_id: article.id).delete_all
    # @return [Integer] the number of rows deleted
    # @api public
    def delete_all = delete_rows__write

    # @api private
    def delete_rows__write
      return 0 if @none

      sql = +"DELETE FROM #{Relation.quote_ident(@table)}"
      sql << write_scope_sql
      Relation.execute_write(sql, write_binds__order, statement_name__sql("Delete All"))
    end

    # The first row by the relation's order (by id when it has none), from
    # the offset on.
    def first_row
      return nil if no_rows__sql?

      pick_row(order_or_id, @offset)
    end

    # The last row of the relation's window. Without limit/offset that is the
    # relation's order reversed (id DESC when it has none); with them it is
    # the last row of the LIMIT/OFFSET window, as in ActiveRecord
    # (Post.offset(1).last is the table's last row, Post.limit(3).last the
    # third), which means loading that window.
    def last_row
      return nil if no_rows__sql?

      order = order_or_id
      if windowed?
        sql = select_sql(record_columns_sql, order, @limit, @offset)
        found = locked_rows__sql(sql, binds)
        return found.last
      end
      pick_row(Relation.reversed__order(order), 0)
    end

    # --- pagination (issue #75) ---------------------------------------------

    # Windows the relation to page `number` of `per` rows and returns where
    # that page sits: `LIMIT per OFFSET (number - 1) * per` replaces any
    # limit/offset set before, so call it last, after where and order.
    # The rows themselves load when the relation does (`to_a`, `each`), as
    # typed records. `number` is clamped to `1..Params.max_page`
    # (Config#max_page, 10000 by default), so the offset never passes
    # `(max_page - 1) * per`; a page past the last row is empty.
    #
    # Whether an older page exists is asked with one `SELECT 1 ... LIMIT
    # per + 1` over the same window, not a COUNT(*) over the whole table.
    # @example
    #   @articles = Article.order("created_at DESC")
    #   @page = @articles.page(params.page_number, per: 20)
    # @param number [Integer] the 1-based page, usually Params#page_number
    # @param per [Integer] rows per page, 1 to 1000 ({Page::MAX_PER})
    # @return [Page]
    # @raise [ArgumentError] when per is out of range (a programmer error)
    # @api public
    def page(number, per: 50)
      drop_preloaded
      if per < 1 || per > Page::MAX_PER
        raise ArgumentError, "page: per must be from 1 to #{Page::MAX_PER} (got #{per})"
      end

      n = Page.clamp_number(number, Params.max_page)
      skip = (n - 1) * per
      # Under distinct, `SELECT DISTINCT 1` would be one row.
      probe = @distinct || repeats_records__order? ? "#{OWN}*" : probe__group("1 AS one")
      sql = select_sql(probe, "", per + 1, skip)
      found = Relation.select_rows(sql, @binds, statement_name__sql("Exists?"))
      @limit = per
      @offset = skip
      @offset_given = true
      Page.new(n, per, found.size > per)
    end

    # Appends the binds of `source` to `target`, both bind Arrays
    # (Cast.empty_binds): by index up to the size read first, so handing in
    # the same Array twice doubles it rather than never ending. For bind
    # Arrays only: the where terms and included names are copied where they
    # are, so the parameters keep one type.
    def self.append_binds(target, source)
      n = source.size
      i = 0
      while i < n
        target << source[i]
        i += 1
      end
      nil
    end

    # The two of them in a new Array.
    def self.joined_binds__copy(first, second)
      out = Cast.empty_binds
      Relation.append_binds(out, first)
      Relation.append_binds(out, second)
      out
    end

    # The model's class name; the generated subclass answers its own
    # (TypedRelation).
    # @api private
    def record_class_name = ""

    # What this relation's statement is called in a log record
    # ({TraceSink.statement_name}): `Article Load`.
    # @api private
    def statement_name__sql(operation)
      TraceSink.statement_name(record_class_name, operation)
    end

    # The rows of a SELECT as Hashes of raw cells. On the replica inside
    # DB.connected_to(role: :reading) (DB.with_reading, D178).
    def self.select_rows(sql, binds, statement_name)
      Cybertrain::DB.with_reading { |c| c.execute(sql, binds, statement_name) }
    end

    # The rows of a SELECT for Model.from_row (Connection#execute_models).
    def self.select_models(sql, binds, statement_name)
      Cybertrain::DB.with_reading { |c| c.execute_models(sql, binds, statement_name) }
    end

    # Runs an UPDATE, DELETE or INSERT and answers how many rows it changed.
    def self.execute_write(sql, binds, statement_name)
      Cybertrain::DB.with do |c|
        c.execute(sql, binds, statement_name)
        c.changes
      end
    end

    # "posts" -> "`posts`" (an embedded backtick is doubled): the
    # adapter's Cybertrain::DB::Dialect.quote_ident.
    def self.quote_ident(name)
      Cybertrain::DB::Dialect.quote_ident(name)
    end

    # --- LIKE, pluck, aggregates and increment (issue #74) ------------------
    # Typed one-column reads (pluck_str, pluck_int, pluck_float, sum_int,
    # sum_float, minimum_int, minimum_time, ...), each with one return type,
    # beside Rails' pluck, sum and minimum, whose values are of whatever type
    # the column has (relation/calculations.rb). Each honours the relation's
    # where, order (pluck), limit and offset. Column names go through
    # Ident.column? and are quoted; the *_sql variants take the developer's
    # SQL text, which must never see request data.

    # A column name for the methods below: checked (a programmer error, an
    # ArgumentError, otherwise) and backtick-quoted.
    def self.checked_column(method, column)
      name = Key.string_of(column)
      raise ArgumentError, "#{method}: #{name.inspect} is not a column name" unless Ident.column?(name)

      Relation.quote_ident(name)
    end

    # checked_column of this relation's own table, marked (OWN) for the
    # SELECT, WHERE and ORDER BY of a relation that may join (D148).
    def self.own_column(method, column)
      OWN + Relation.checked_column(method, column)
    end

    # where_like(:title, "50%") -> `title` LIKE ? ESCAPE '\' with "%50\%%":
    # a substring search, the text's `\`, `%` and `_` escaped (Cast.like_escape).
    def add_where_like(column, text)
      column = own_column__alias(column)
      quoted = Relation.own_column("where_like", column)
      check_not_encrypted("where_like", Key.string_of(column))
      check_not_exact("where_like", Key.string_of(column))
      escape = Cybertrain::DB::Dialect.relation_like_escape
      escaped = Cast.like_escape(text)
      pattern = "%#{escaped}%"
      own_terms__copy
      @binds << pattern
      add_term__where("#{quoted} LIKE ?#{escape}", Key.string_of(column), 1)
    end

    # Adds `by` to `column` in every matching row with one
    # `UPDATE ... SET col = col + ?`: no model is loaded, no callback or
    # validation runs, `updated_at` is left alone. A limit or offset picks
    # the rows by an `id` subselect, as {#delete_all} does.
    # @example
    #   Article.where(id: article.id).increment(:views)
    #   Stat.where(project_id: 1).increment(:calls, by: 5)
    # @param column [Symbol, String] a column name
    # @param by [Integer, Float]
    # @return [Integer] the number of rows updated
    # @raise [ArgumentError] when `column` is not a column name, or is an
    #   encrypted column
    # @api public
    def increment(column, by: 1)
      column = own_column__alias(column)
      quoted = Relation.checked_column("increment", column)
      # A payload plus 1 would destroy it.
      check_not_encrypted("increment", Key.string_of(column))
      table = Relation.quote_ident(@table)
      sql = +"UPDATE #{table} SET #{quoted} = #{quoted} + ?"
      binds = Cast.empty_binds
      scale = exact_scale(Key.string_of(column))
      binds << (scale >= 0 ? DecimalUnits.exactly(by, scale, "increment: by:") : Cast.to_sql(by))
      sql << write_scope_sql
      Relation.append_binds(binds, write_binds__order)
      Relation.execute_write(sql, binds, statement_name__sql("Update All"))
    end

    # Adds to counter columns of every matching row with one `UPDATE ...
    # SET c = COALESCE(c, 0) + ?` (a NULL counts as 0), as Rails'
    # update_counters: no model is loaded and no callback or validation
    # runs. `touch:` true also sets `updated_at` (when the table has it) to
    # now, a column name (or an Array of them) sets those as well.
    # @example
    #   Post.where(id: post.id).update_counters(views: 1, likes: -1, touch: true)
    # @param amounts [Hash{Symbol => Integer}] column => amount, and touch:
    # @return [Integer] the number of rows updated
    # @raise [ArgumentError] without a counter, for a name that is no column
    #   name, a non-Integer amount or an encrypted column
    # @api public
    def update_counters(amounts)
      counters = PermittedParams.assignable(amounts)
      sets = Array.new(0) { "" }
      binds = Cast.empty_binds
      touched = Array.new(0) { "" }
      counters.each do |key, value|
        name = Key.string_of(key)
        if name == "touch"
          Relation.touch_names("update_counters", value).each { |t| touched << t unless touched.include?(t) }
          next
        end
        name = column_name__alias(name)
        quoted = Relation.checked_column("update_counters", name)
        check_not_encrypted("update_counters", name)
        case value
        when Integer
          scale = exact_scale(name)
          binds << (scale >= 0 ? DecimalUnits.exactly(value, scale, "update_counters") : value)
        else raise ArgumentError, "update_counters: #{name}: takes an Integer amount"
        end
        sets << "#{quoted} = COALESCE(#{quoted}, 0) + ?"
      end
      raise ArgumentError, "update_counters: no counter given" if sets.empty?

      touched.unshift("updated_at") if Relation.touch_all?(counters) && column_type("updated_at") != :unknown &&
                                       !touched.include?("updated_at")
      now = Cast.sql_datetime(Clock.now)
      touched.each do |t|
        sets << "#{Relation.checked_column("update_counters", t)} = ?"
        binds << now
      end
      # As Rails: the counters move the optimistic lock on, unchecked.
      lock = locking_column__lock
      unless lock == ""
        quoted_lock = Relation.quote_ident(lock)
        sets << "#{quoted_lock} = COALESCE(#{quoted_lock}, 0) + 1"
      end
      table = Relation.quote_ident(@table)
      sql = +"UPDATE #{table} SET #{sets.join(", ")}"
      sql << write_scope_sql
      Relation.append_binds(binds, write_binds__order)
      Relation.execute_write(sql, binds, statement_name__sql("Update All"))
    end

    # The columns a `touch:` option names beside `updated_at`: none for
    # true, false or nil, the column of a Symbol or String, the columns of
    # an Array of them.
    def self.touch_names(method, value)
      out = Array.new(0) { "" }
      case value
      when nil, true, false then nil
      when Symbol, String then out << Key.string_of(value)
      when Array then value.each { |v| out << Key.string_of(v) }
      else raise ArgumentError, "#{method}: touch: takes true, a column name or an Array of them"
      end
      out
    end

    # Whether counters' touch: asks for any touching (anything but nil or
    # false), so `updated_at` goes too.
    def self.touch_all?(counters)
      counters.each do |key, value|
        next unless Key.string_of(key) == "touch"

        case value
        when nil, false then return false
        else return true
        end
      end
      false
    end

    # Sets columns by SQL in every matching row with one
    # `UPDATE ... SET <sql>`, for what {#update_all}'s Hash cannot say: a
    # value computed from the row, or several columns decided together
    # (every SET expression reads the row as it was before the statement).
    # `?` placeholders take `binds` in order (a Time as its storage text,
    # true/false as 1/0), then the relation's own. The SET list is SQL as
    # written: quote names that need it, and leave encrypted columns alone.
    # No model is loaded, no callback or validation runs, `updated_at` is
    # left alone. A limit or offset picks the rows by an `id` subselect, as
    # {#delete_all} does. (Rails' `update_all(["sql", binds])`.)
    # @example
    #   User.where(id: user.id).update_all_sql(
    #     "failed_attempts = CASE WHEN failed_attempts + 1 >= ? THEN 0 ELSE failed_attempts + 1 END", [10])
    # @param sql [String] the SET list
    # @param binds [Array] one value per `?` in `sql`
    # @return [Integer] the number of rows updated
    # @raise [ArgumentError] on an empty SET list or an Array bind
    # @api public
    def update_all_sql(sql, binds = [])
      raise ArgumentError, "update_all_sql: no SET list" if sql.strip.empty?

      check_exact_sql("update_all_sql", sql)

      all = Cast.empty_binds
      binds.each do |v|
        case v
        when Array
          raise ArgumentError, "update_all_sql: an Array bind is not expanded"
        when Params, UploadedFile
          raise ArgumentError, "update_all_sql: a bind is one value, got #{v.class.name}"
        end
        all << Cast.to_sql(v)
      end
      return 0 if @none

      table = Relation.quote_ident(@table)
      text = +"UPDATE #{table} SET #{sql}"
      text << write_scope_sql
      Relation.append_binds(all, write_binds__order)
      Relation.execute_write(text, all, statement_name__sql("Update All"))
    end

    # Sets each column to its value in every matching row with one
    # `UPDATE ... SET a = ?, b = ?`, each value cast by its column's type as
    # save stores it: a boolean as 1/0 (a form's
    # `"false"` too), a Hash or JSON text as JSON (invalid text as `{}`), a
    # Date or `YYYY-MM-DD` text as that date, a Time or time text in the
    # storage format, a decimal rounded to its scale, binary bytes as a
    # BLOB, other text as save reads it (`"abc"` is 0 in an integer
    # column). nil stores NULL in every column; `""` stores NULL in an
    # integer, float, decimal, boolean, date, datetime or json column (so a
    # NOT NULL one refuses it, where save would store 0 / false / `{}`) and
    # `""` in a string, text or binary one; date or time text that does not
    # parse stores NULL too. `Arel.sql("views + 1")` is written as it
    # stands. A String is the SET list itself, an Array one with its values
    # (`["views = views + ?", 2]`, `?` or `:name` as `where` takes them), as
    # {#update_all_sql}'s. No model is loaded, no
    # callback or validation runs, `updated_at` is left alone. A limit or
    # offset picks the rows by an `id` subselect, as {#delete_all} does.
    # @example
    #   Comment.where(article_id: article.id).update_all(approved: true)
    # @param updates [Hash{Symbol => Object}, String, Array] column => value,
    #   or SQL
    # @return [Integer] the number of rows updated
    # @raise [ArgumentError] on an empty Hash, a key that is not a column
    #   name, or an encrypted column (which only a save can encrypt)
    # @api public
    def update_all(updates)
      case updates
      when Hash then update_columns__sql(updates)
      when Params then update_columns__sql(PermittedParams.assignable(updates))
      when String then update_text__sql(updates, Cast.empty_binds)
      when SqlLiteral then update_text__sql(updates.text__literal, Cast.empty_binds)
      when Array
        RequestList.refuse_as_sql!(updates, "update_all(title: text)")
        first = updates[0]
        values = Cast.empty_array
        i = -1
        updates.each do |value|
          i += 1
          values << value if i > 0
        end
        case first
        when String then update_text__sql(first, values)
        else raise ArgumentError, "update_all: an Array starts with its SQL String"
        end
      else raise ArgumentError, "update_all takes a Hash of columns, SQL, or an Array of SQL and its values"
      end
    end

    # update_all of a SET list and the values of its placeholders.
    def update_text__sql(text, values)
      binds = Cast.empty_binds
      sql = SqlBinds.expand_for("update_all", text, values, binds)
      update_all_sql(sql, binds)
    end

    # update_all of a Hash.
    def update_columns__sql(hash)
      raise ArgumentError, "update_all: no attributes" if hash.empty?
      return 0 if @none

      sets = Array.new(0) { "" }
      binds = Cast.empty_binds
      hash.each do |key, value|
        name = column_name__alias(Key.string_of(key))
        quoted = Relation.checked_column("update_all", name)
        check_not_encrypted("update_all", name)
        case value
        when SqlLiteral
          check_exact_sql("update_all", "#{name} = #{value.text__literal}")
          sets << "#{quoted} = #{value.text__literal}"
          next
        end
        value = Relation.normalized_value__norm(self, name, value) if normalizes_values__norm?
        sets << "#{quoted} = ?"
        value = enum_stored(name, value) if enum_column?(name)
        type = column_type(name)
        # A hand-written relation that knows no types binds as where does
        # (its binary_column? included).
        if type == :unknown
          binds << bind_for(name, value)
        else
          binds << Relation.typed_bind(type, decimal_scale(name), value)
        end
      end
      table = Relation.quote_ident(@table)
      set_list = sets.join(", ")
      sql = +"UPDATE #{table} SET #{set_list}"
      sql << write_scope_sql
      Relation.append_binds(binds, write_binds__order)
      Relation.execute_write(sql, binds, statement_name__sql("Update All"))
    end

    # Sets `updated_at` (when the table has it) and the named columns to
    # `time`, now by default, in every matching row with one UPDATE, and
    # moves the optimistic lock on, as Rails: no model is loaded and no
    # callback runs, {Model.after_touch} included.
    # @example
    #   post.comments.touch_all
    #   Post.where(id: ids).touch_all(:seen_at, time: Time.utc(2026, 1, 1))
    # @param names [Array<Symbol, String>]
    # @param time [Time, nil]
    # @return [Integer] the number of rows updated
    # @raise [ArgumentError] for a name that is no column, or with nothing
    #   to write
    # @api public
    def touch_all(*names, time: nil)
      stamps = Cast.empty_hash
      now = time.nil? ? Clock.now : time
      stamps["updated_at"] = now if column_type("updated_at") != :unknown
      names.each do |given|
        name = column_name__alias(Key.string_of(given))
        raise ArgumentError, "touch_all: #{name.inspect} is not a column of #{@table}" if column_type(name) == :unknown

        stamps[name] = now
      end
      raise ArgumentError, "touch_all: #{@table} has no updated_at; name the columns to touch" if stamps.empty?

      lock = locking_column__lock
      stamps[lock] = SqlLiteral.new("COALESCE(#{Relation.quote_ident(lock)}, 0) + 1") unless lock == ""
      update_columns__sql(stamps)
    end

    # The ids of the matching rows, in the relation's order (by id when it
    # has none).
    # @example
    #   Comment.where(article_id: article.id).ids  # => [3, 7]
    # @return [Array<Integer>]
    # @api public
    def ids
      return Array.new(0) { 0 } if @none

      # What the owner holds in place of rows (`tag_ids=` of an unsaved one).
      target = held_target__assoc
      if !target.nil? && rowless__assoc?(target)
        return target.target_records.select { |record| record.persisted? }.map { |record| record.id }
      end

      found = id_rows__id
      out = Array.new(0) { 0 }
      i = 0
      while i < found.size
        out << Cast.int(found[i]["v"])
        i += 1
      end
      out
    end

    # The cells of `ids`, each as "v".
    # @api private
    def id_rows__id
      columns = "#{OWN}#{Relation.quote_ident(key_name__id)} AS v"
      locked_cells__sql(select_sql(columns, order_or_id, @limit, @offset), binds, statement_name__sql("Ids"))
    end

    private

    # The relation's ORDER BY text, or the quoted primary key when it has
    # none: first_row, last_row and a windowed delete_all all pick rows by
    # id then, so they agree on which row is "first".
    def order_or_id
      @order == "" ? default_order__id : @order
    end

    # Whether a limit or offset narrows the relation to a window of rows.
    def windowed?
      @limit >= 0 || @offset > 0
    end

    def pick_row(order, offset)
      found = locked_rows__sql(select_sql(record_columns_sql, order, 1, offset), binds)
      found.empty? ? nil : found[0]
    end

    # The conditions' binds and then the order's.
    def joined_binds__order = Relation.joined_binds__copy(@binds, @order_binds)

    # The binds of write_scope_sql, which names the order only to pick a
    # window's rows.
    def write_binds__order = windowed? ? binds : @binds

    # The WHERE of an UPDATE or DELETE over this relation: its conditions,
    # or, with a limit or offset, the window picked by an `id` subselect
    # (by id when the relation has no order, as first_row/last_row do, so
    # Post.limit(1).delete_all removes the row Post.limit(1).first returns
    # rather than whichever row SQLite scans first). "" for every row.
    def write_scope_sql
      refuse_having
      if windowed? || !@joins.empty? || @row_groups != "" || @source__sql != ""
        # With joins too (D148): SQLite's UPDATE and DELETE name one table,
        # so the joined rows' ids are picked by a subselect, as Rails does.
        id = Relation.quote_ident(key_name__id)
        window = select_sql(OWN + id, windowed? ? order_or_id : "", @limit, @offset)
        ids = Cybertrain::DB::Dialect.relation_window_ids(id, window)
        return " WHERE #{id} IN (#{ids})"
      end
      where = condition_sql.gsub(OWN, "")
      where == "" ? "" : " WHERE #{where}"
    end

    # Replaces the OWN marks of `sql` with the quoted table and a dot when
    # the relation joins or is a subquery (`always`), with nothing otherwise.
    def qualify(sql, always = false)
      sql = @with__sql + sql unless @with__sql == ""
      return sql unless sql.include?(OWN)

      own = @source_name == "" ? @table : @source_name
      sql.gsub(OWN, @joins.empty? && !always ? "" : "#{Relation.quote_ident(own)}.")
    end

    # The SELECT of every reader but the grouped ones, which alone honour
    # having_sql: with a HAVING set it raises rather than drop it.
    def select_sql(columns, order, limit, offset)
      refuse_having
      select_from_sql(columns, order, limit, offset)
    end

    def refuse_having
      return nil if @having == "" || @row_groups != ""

      raise ArgumentError, "having applies to the calculations of group(...) and to the grouped readers " \
                           "(count_by, sum_int_by, average_by, ...)"
    end

    def select_from_sql(columns, order, limit, offset, always = false)
      once = record_cells__order?(columns) && !(limit == 1 && offset == 0) && repeats_records__order?
      return qualify(ranked_sql__order(columns, order) + Relation.window_sql__order(limit, offset)) if
        once && order != "" && !id_order__order?(order)

      sql = +"#{@distinct || once ? "SELECT DISTINCT" : "SELECT"} #{columns}"
      sql << from_sql__order
      sql << " ORDER BY " << order if order != ""
      sql << Relation.window_sql__order(limit, offset)
      qualify(sql, always)
    end

    # The FROM, joins and WHERE of a SELECT.
    def from_sql__order
      sql = +""
      sql << tables_sql__order
      where = condition_sql
      sql << " WHERE " << where if where != ""
      sql << groups_sql__order
      sql
    end

    # The FROM and the joins: of the table, or of what `from` was given.
    def tables_sql__order
      sql = +" FROM #{@source__sql == "" ? Relation.quote_ident(@table) : @source__sql}"
      @joins.each { |j| sql << j }
      sql
    end

    # The GROUP BY and the HAVING of a relation that reads a record for each
    # group, "" for any other.
    def groups_sql__order
      return "" if @row_groups == ""

      @having == "" ? " GROUP BY #{@row_groups}" : " GROUP BY #{@row_groups} HAVING #{@having}"
    end

    def self.window_sql__order(limit, offset)
      sql = +""
      if limit >= 0
        sql << " LIMIT " << limit.to_s
      elsif offset > 0
        # OFFSET is accepted only after a LIMIT (SQLite's and MySQL's).
        sql << " LIMIT " << Cybertrain::DB::Dialect.relation_no_limit
      end
      sql << " OFFSET " << offset.to_s if offset > 0
      sql
    end
  end
end

require "cybertrain/relation/sql_binds"
require "cybertrain/relation/aggregates"
require "cybertrain/relation/associations"
require "cybertrain/relation/calculations"
require "cybertrain/relation/grouped"
require "cybertrain/relation/keyset"
require "cybertrain/relation/order"
require "cybertrain/relation/rewrite"
require "cybertrain/relation/typed"
require "cybertrain/relation/association_writes"
require "cybertrain/relation/finders"
require "cybertrain/relation/text_key"
require "cybertrain/relation/records"
require "cybertrain/relation/batches"
require "cybertrain/relation/queries"
require "cybertrain/key"
