require "cybertrain/schema"
require "cybertrain/migration"
require "cybertrain/db/ddl_text"

module Cybertrain
  module DB
    # Cybertrain::DB::SqliteDDL -- turns Schema::Table/Migration::Operation
    # data into the SQL strings SQLite understands. Pure text generation:
    # nothing here touches a Connection.
    #
    # Every schema type gets its own declared SQL type name, as Rails'
    # SQLite adapter does (VARCHAR, TEXT, INTEGER, BIGINT, REAL, DECIMAL,
    # BOOLEAN, DATETIME, DATE, BLOB, JSON). SQLite derives the storage
    # affinity from the name (VARCHAR -> TEXT, BOOLEAN/DATETIME/DATE/DECIMAL/
    # JSON -> NUMERIC, which keeps ISO 8601 strings and JSON documents as
    # text) and remembers the name itself, so SchemaDumper can read the
    # original type back: db/schema.rb is dumped from the database and the
    # model generator types attributes from it.
    module SqliteDDL
      # The words SQLite takes for no name unless they are quoted.
      RESERVED = %w[
        add all alter and as autoincrement between case cast check collate commit constraint create current_date
        current_time current_timestamp default deferrable delete distinct drop else escape except exists foreign from
        group having if in index insert intersect into is isnull join limit not nothing notnull null on or order primary
        raise references returning rowid select set table then to transaction union unique update using values when
        where
      ].freeze

      # A name in a statement: as it is, or quoted when it has to be.
      def self.ident(name)
        text = name.to_s
        return text if text.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/) && !RESERVED.include?(text.downcase)

        "`#{text.gsub("`", "``")}`"
      end

      def self.idents(names)
        out = +""
        i = 0
        while i < names.size
          out << ", " if i > 0
          out << ident(names[i])
          i += 1
        end
        out
      end

      # Schema::Table -> the full CREATE TABLE statement, the
      # primary key first (none for an `id: false` table), then declared
      # columns, then foreign keys. `name`
      # replaces the table's own name (rebuild_table's "<table>_new").
      def self.create_table(table, name = "")
        table_name = name == "" ? table.name : name
        parts = Array.new(0) { "" }
        parts << key_def(table) unless table.without_id?
        table.columns.each do |c|
          parts << column_def(c.name, c.type, c.null, c.default, c.limit, c.precision, c.scale, c.declared)
        end
        table.foreign_keys.each do |fk|
          parts << "FOREIGN KEY (#{ident(fk.column)}) REFERENCES #{ident(fk.to_table)}(#{ident(fk.to_key)})" +
                   Cybertrain::DB::DDLText.on_delete_clause(fk.on_delete)
        end
        table.check_constraints.each do |check|
          parts << Cybertrain::DB::DDLText.check_clause(ident(check.check_name), check.check_sql)
        end
        buf = +"CREATE TABLE #{ident(table_name)} ("
        buf << parts.join(", ")
        buf << ")"
        buf
      end

      # The primary key's definition. SQLite takes NULL for a key that is no
      # integer, unless it is told not to.
      def self.key_def(table)
        return "#{ident(table.key_name)} INTEGER PRIMARY KEY AUTOINCREMENT" unless table.text_key?

        "#{column_def(table.key_name, :string, false, nil, table.key_limit)} PRIMARY KEY"
      end

      # Migration::Operation -> the Array<String> of statements it takes to
      # apply that one operation.
      def self.statements(op)
        case op.kind
        when :create_table
          create_table_statements(op)
        when :drop_table
          [drop_table_sql(op)]
        when :add_column
          [add_column_sql(op)]
        when :remove_column
          [remove_column_sql(op)]
        when :rename_column
          [rename_column_sql(op)]
        when :add_index
          [add_index_sql(op)]
        when :add_reference
          add_reference_statements(op)
        when :add_foreign_key
          raise Cybertrain::Migration::IrreversibleMigration,
                "SQLite cannot add a foreign key to an existing table; declare it in create_table " \
                "(or use add_reference, which adds it with the column), or write the migration as an " \
                "ActiveRecord::Migration[8.0], which rebuilds the table"
        when :rename_index
          created = index_sql(op.table_text, op.columns, op.unique, op.new_name, op.where, op.expression)
          [drop_index_sql(op.name), created]
        when :rename_table
          ["ALTER TABLE #{ident(op.table_text)} RENAME TO #{ident(op.new_name)}"]
        when :change_column, :change_column_default, :change_column_null, :remove_reference, :remove_foreign_key,
             :drop_columns, :add_check_constraint, :remove_check_constraint
          message = "#{op.kind} rebuilds the table from the live schema (SqliteDDL.rebuild_table)"
          raise ArgumentError, message
        else
          raise ArgumentError, "unknown operation kind #{op.kind}"
        end
      end

      # SQLite's procedure for a change ALTER TABLE cannot make: the
      # statements that rebuild `table_name` as `definition_after` declares
      # it. `<table>_new` is created from the new definition, the columns it
      # shares with the old table (all of its own but `added`) are copied with
      # their ids (a table without id has none), the old table is dropped and
      # the new one renamed, then the
      # table's indexes and `triggers_sql` (its CREATE TRIGGER statements,
      # read before the drop, which drops them) are recreated. `sequence` is the table's sqlite_sequence value
      # before the drop (-1 for no row): it is put back when it is above the
      # copied rows' highest id, so AUTOINCREMENT never hands out the id of
      # a deleted row again. Run with foreign key enforcement off (the
      # Migrator does), or the DROP would fire the children's ON DELETE.
      def self.rebuild_table(definition_after, table_name, triggers_sql, sequence, added = "")
        stmts = Array.new(0) { "" }
        table = definition_after.table(table_name)
        if table.nil?
          message = "no table #{table_name} to rebuild"
          raise ArgumentError, message
        end
        temp = "#{table_name}_new"
        names = Array.new(0) { "" }
        # A table without id (`id: false`, a join table) has none to copy.
        names << table.key_name unless table.without_id?
        table.columns.each { |c| names << c.name if c.name != added }
        columns = idents(names)
        stmts << create_table(table, temp)
        stmts << "INSERT INTO #{ident(temp)} (#{columns}) SELECT #{columns} FROM #{ident(table_name)}"
        stmts << "DROP TABLE #{ident(table_name)}"
        stmts << rename_new_sql(table_name)
        table.indexes.each do |idx|
          stmts << index_sql(table_name, idx.columns, idx.unique, idx.name, idx.where, idx.expression)
        end
        triggers_sql.each { |sql| stmts << sql }
        if sequence >= 0
          quoted = "'#{table_name.gsub("'", "''")}'"
          stmts << "UPDATE sqlite_sequence SET seq = max(seq, #{sequence}) WHERE name = #{quoted}"
          stmts << "INSERT INTO sqlite_sequence (name, seq) SELECT #{quoted}, #{sequence} " \
                   "WHERE NOT EXISTS (SELECT 1 FROM sqlite_sequence WHERE name = #{quoted})"
        end
        stmts
      end

      # The rebuild's RENAME of `<table>_new` back to `<table>`. The Migrator
      # runs it with `PRAGMA legacy_alter_table = ON`: otherwise SQLite
      # checks every view and trigger that names `<table>` while it does not
      # exist yet and refuses the RENAME.
      def self.rename_new_sql(table_name)
        "ALTER TABLE #{ident("#{table_name}_new")} RENAME TO #{ident(table_name)}"
      end

      # What a rebuild of the table declared by `create_sql` (its CREATE
      # TABLE text from sqlite_master) would silently lose, because the
      # schema (and so the rebuilt table) does not model it: "a CHECK
      # constraint" (without a name), "a UNIQUE constraint" (a UNIQUE INDEX is kept), "a
      # COLLATE clause", "a generated column", "an ON UPDATE action", "an ON
      # DELETE SET DEFAULT action", "a DEFERRABLE foreign key", "an ON
      # CONFLICT clause", "a MATCH clause", "a foreign
      # key to <table>(<columns>)" (several), "the untyped
      # column <name>" (the copy would turn its integers into text), "a
      # primary key on <name>" (one that is neither an integer nor a text),
      # "the table option <word>" (WITHOUT ROWID, STRICT). "" when there is nothing. Words
      # inside quotes and comments do not count.
      def self.rebuild_refusal(create_sql)
        tokens = sql_tokens(create_sql)
        i = 0
        while i < tokens.size
          case tokens[i].upcase
          when "CHECK"
            own = exact_check_size(tokens, i)
            own = Cybertrain::Schema.schema_extras.kept_check_size(tokens, i) if own == 0
            return "a CHECK constraint" if own == 0
            # An exact_decimal column's own, or one with a name in a program
            # that keeps those: the rebuild writes them again.
            i += own - 1
          when "UNIQUE" then return "a UNIQUE constraint"
          when "COLLATE" then return "a COLLATE clause"
          when "GENERATED" then return "a generated column"
          when "DEFERRABLE" then return "a DEFERRABLE foreign key"
          # A conflict clause (`NOT NULL ON CONFLICT REPLACE`, ...) and a
          # foreign key's MATCH: Rails writes neither.
          when "CONFLICT" then return "an ON CONFLICT clause"
          when "MATCH" then return "a MATCH clause"
          when "ON"
            return "an ON UPDATE action" if i + 1 < tokens.size && tokens[i + 1].upcase == "UPDATE"
            if i + 3 < tokens.size && tokens[i + 1].upcase == "DELETE" && tokens[i + 2].upcase == "SET" &&
               tokens[i + 3].upcase == "DEFAULT"
              return "an ON DELETE SET DEFAULT action"
            end
          when "REFERENCES"
            target = refused_reference(tokens, i)
            return target if target != ""
          end
          i += 1
        end
        refused_definition(tokens)
      end

      # The CHECK constraints with a name in a CREATE TABLE text, [name,
      # condition] each: the condition as written, without the parentheses
      # around it.
      def self.named_checks(create_sql)
        out = Array.new(0) { ["", ""] }
        s = create_sql.to_s
        return out unless s.upcase.include?("CHECK")

        words = Array.new(0) { "" }
        n = s.bytesize
        i = 0
        while i < n
          b = s.getbyte(i)
          if b == 40 && words.size > 2 && words[-1].upcase == "CHECK" && words[-3].upcase == "CONSTRAINT"
            stop = closing_parenthesis(s, i)
            out << [identifier_text(words[-2]), s.byteslice(i + 1, stop - i - 1).strip]
            i = stop
          elsif b == 39 || b == 34 || b == 96 || b == 91
            stop = quoted_end(s, i)
            words << "\"#{s.byteslice(i + 1, stop - i - 1)}"
            i = stop
          elsif ddl_word_byte?(b)
            j = i
            j += 1 while j < n && ddl_word_byte?(s.getbyte(j))
            words << s.byteslice(i, j - i)
            i = j - 1
          end
          i += 1
        end
        out
      end

      # The offset of the quote that ends the text a quote at `at` begins.
      def self.quoted_end(s, at)
        close = s.getbyte(at) == 91 ? 93 : s.getbyte(at)
        i = at + 1
        while i < s.bytesize
          if s.getbyte(i) == close
            return i unless close != 93 && i + 1 < s.bytesize && s.getbyte(i + 1) == close
            i += 1
          end
          i += 1
        end
        i
      end

      # The offset of the parenthesis that closes the one at `at`.
      def self.closing_parenthesis(s, at)
        depth = 0
        i = at
        while i < s.bytesize
          b = s.getbyte(i)
          if b == 39 || b == 34 || b == 96 || b == 91
            i = quoted_end(s, i)
          elsif b == 40
            depth += 1
          elsif b == 41
            depth -= 1
            return i if depth == 0
          end
          i += 1
        end
        i
      end

      # How many tokens the CHECK at `at` has when it is the one column_def
      # writes for an exact_decimal column (DecimalUnits.check_sql), else 0.
      def self.exact_check_size(tokens, at)
        limit_at = at + 17
        return 0 if limit_at >= tokens.size

        name = identifier_text(tokens[at + 2])
        expected = sql_tokens(Cybertrain::DecimalUnits.check_sql(name, tokens[limit_at].size))
        return 0 if at + expected.size > tokens.size

        j = 0
        while j < expected.size
          return 0 unless identifier_text(tokens[at + j]) == expected[j]
          j += 1
        end
        expected.size
      end

      # "a foreign key to t(a, b)" when the REFERENCES at `at` names more
      # than one column, else "".
      def self.refused_reference(tokens, at)
        return "" if at + 2 >= tokens.size || tokens[at + 2] != "("
        target = identifier_text(tokens[at + 1])
        names = Array.new(0) { "" }
        j = at + 3
        while j < tokens.size && tokens[j] != ")"
          names << identifier_text(tokens[j]) if tokens[j] != ","
          j += 1
        end
        names.size > 1 ? "a foreign key to #{target}(#{names.join(", ")})" : ""
      end

      # The column definitions and table options: an untyped column, a
      # primary key other than id, a generated column's `AS (...)`, a word
      # after the closing parenthesis.
      def self.refused_definition(tokens)
        i = 0
        i += 1 while i < tokens.size && tokens[i] != "("
        i += 1
        depth = 1
        segment = Array.new(0) { "" }
        while i < tokens.size
          token = tokens[i]
          if depth == 1 && (token == "," || token == ")")
            refused = refused_segment(segment)
            return refused if refused != ""
            segment = Array.new(0) { "" }
            if token == ")"
              i += 1
              break
            end
          else
            depth += 1 if token == "("
            depth -= 1 if token == ")"
            segment << token
          end
          i += 1
        end
        return "the table option #{tokens[i]}" if i < tokens.size
        ""
      end

      CONSTRAINT_WORDS = ["CONSTRAINT", "PRIMARY", "NOT", "NULL", "UNIQUE", "CHECK", "DEFAULT", "COLLATE",
                          "REFERENCES", "GENERATED", "AS"].freeze

      def self.refused_segment(segment)
        return "" if segment.empty?
        first = segment[0].upcase
        return "a PRIMARY KEY table constraint" if first == "PRIMARY"
        if first == "CONSTRAINT"
          return segment.size > 2 && segment[2].upcase == "PRIMARY" ? "a PRIMARY KEY table constraint" : ""
        end
        return "" if first == "FOREIGN" || first == "UNIQUE" || first == "CHECK"
        name = identifier_text(segment[0])
        if segment.size < 2 || CONSTRAINT_WORDS.include?(segment[1].upcase) || segment[1] == "("
          return "the untyped column #{name}"
        end
        depth = 0
        segment.each do |token|
          depth += 1 if token == "("
          depth -= 1 if token == ")"
          word = token.upcase
          return "a generated column" if depth == 0 && word == "AS"
          next unless depth == 0 && word == "PRIMARY"
          return "a primary key on #{name}" unless Cybertrain::Schema::Table.key_type?(segment[1])
        end
        ""
      end

      # A quoted identifier token ("\"name") as its name; any other token
      # as it is.
      def self.identifier_text(token)
        t = token.to_s
        return t.byteslice(1, t.bytesize - 1) if t.start_with?("\"")
        t
      end

      # SQL text -> tokens: unquoted words as written, a quoted identifier
      # ("...", `...`, [...]) as `"` plus its text, a '...' string as `'`,
      # every other character but white space on its own; comments
      # dropped. Byte-level on a `to_s` local (spikes/NOTES.md rule 62).
      def self.sql_tokens(sql)
        s = sql.to_s
        n = s.bytesize
        tokens = Array.new(0) { "" }
        i = 0
        while i < n
          b = s.getbyte(i)
          if b == 32 || b == 9 || b == 10 || b == 13
            i += 1
          elsif b == 45 && i + 1 < n && s.getbyte(i + 1) == 45
            i += 1 while i < n && s.getbyte(i) != 10
          elsif b == 47 && i + 1 < n && s.getbyte(i + 1) == 42
            i += 2
            i += 1 while i + 1 < n && !(s.getbyte(i) == 42 && s.getbyte(i + 1) == 47)
            i += 2
          elsif b == 39 || b == 34 || b == 96 || b == 91
            close = b == 91 ? 93 : b
            j = i + 1
            while j < n
              if s.getbyte(j) == close
                break unless close != 93 && j + 1 < n && s.getbyte(j + 1) == close
                j += 1
              end
              j += 1
            end
            tokens << (b == 39 ? "'" : "\"#{s.byteslice(i + 1, j - i - 1)}")
            i = j + 1
          elsif ddl_word_byte?(b)
            j = i
            j += 1 while j < n && ddl_word_byte?(s.getbyte(j))
            tokens << s.byteslice(i, j - i)
            i = j
          else
            tokens << s.byteslice(i, 1)
            i += 1
          end
        end
        tokens
      end

      def self.ddl_word_byte?(b)
        (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95 || b == 36 || b >= 128
      end

      # A copy of `table` with the rebuild operation `op` applied
      # (DDLText.table_after, shared with MySQL's DDL).
      def self.table_after(table, op)
        Cybertrain::DB::DDLText.table_after(table, op)
      end

      # The bind of a change_column_null's backfill: the value given, or the
      # count an exact_decimal column stores for it.
      def self.backfill_binds(table, op)
        column = table.column(op.name)
        return op.exec_binds if column.nil? || column.type != :exact_decimal

        out = Cybertrain::Cast.empty_binds
        op.exec_binds.each do |v|
          out << Cybertrain::DecimalUnits.exactly(v, column.scale, "change_column_null: #{op.name}")
        end
        out
      end

      def self.create_table_statements(op)
        stmts = Array.new(0) { "" }
        table = op.table
        case table
        when Cybertrain::Schema::Table
          stmts << create_table(table)
          table.indexes.each do |idx|
            stmts << index_sql(idx.table, idx.columns, idx.unique, idx.name, idx.where, idx.expression)
          end
        end
        stmts
      end

      def self.drop_table_sql(op)
        "DROP TABLE #{ident(op.table_text)}"
      end

      def self.add_column_sql(op)
        column = column_def(op.name, op.type, op.null, op.default, op.limit, op.precision, op.scale)
        "ALTER TABLE #{ident(op.table_text)} ADD COLUMN #{column}"
      end

      def self.remove_column_sql(op)
        "ALTER TABLE #{ident(op.table_text)} DROP COLUMN #{ident(op.name)}"
      end

      def self.rename_column_sql(op)
        "ALTER TABLE #{ident(op.table_text)} RENAME COLUMN #{ident(op.name)} TO #{ident(op.new_name)}"
      end

      def self.add_index_sql(op)
        table = op.table_text
        index_sql(table, op.columns, op.unique, op.name, op.where, op.expression)
      end

      # `to_table` non-empty adds the foreign key inline: SQLite cannot add a
      # constraint to an existing table, but it does accept a REFERENCES
      # clause on the column ALTER TABLE ADD COLUMN creates. Its ON DELETE
      # is the reference's own `on_delete` (Base#add_reference records the
      # same action on both operations).
      def self.add_reference_statements(op, to_table = "", to_key = "id")
        table = op.table_text
        column = add_column_sql(op)
        on_delete = Cybertrain::DB::DDLText.on_delete_clause(op.on_delete)
        column = "#{column} REFERENCES #{ident(to_table)}(#{ident(to_key)})#{on_delete}" if to_table != ""
        [column, index_sql(table, [op.name], false, "")]
      end

      # Base#add_reference (foreign_key: true, the default) records
      # :add_reference followed by :add_foreign_key for the same table and
      # column; true when `fk_op` is that follower, so the caller can emit
      # both through add_reference_statements(ref_op, fk_op.to_table).
      def self.folds_foreign_key?(ref_op, fk_op)
        return false unless ref_op.kind == :add_reference && fk_op.kind == :add_foreign_key
        ref_table = ref_op.table_text
        fk_table = fk_op.table_text
        ref_table == fk_table && ref_op.name == fk_op.name
      end

      def self.drop_index_sql(name)
        "DROP INDEX #{ident(name)}"
      end

      # precision/scale: a decimal's DECIMAL(p,s); 0 and -1 mean none. An
      # exact_decimal's default is written as the count it is stored as,
      # and the column carries its CHECK (docs/design.md D187). `declared`: the
      # type as the table had it, written as it is (Column#declare).
      def self.column_def(name, type, null, default, limit, precision = 0, scale = -1, declared = "")
        buf = +""
        exact = type == :exact_decimal
        buf << ident(name) << " "
        if declared != "" && !exact
          buf << declared_type(declared)
        else
          buf << sql_type(type, limit)
          buf << "(#{limit})" if limit != 0 && type == :string
          if type == :decimal && precision > 0
            buf << (scale >= 0 ? "(#{precision},#{scale})" : "(#{precision})")
          end
        end
        buf << "(#{precision},#{scale})" if exact
        buf << " NOT NULL" unless null
        unless default.nil?
          text = exact ? Cybertrain::DecimalUnits.default_sql(name.to_s, default.to_s, precision, scale) : default.to_s
          buf << " DEFAULT " << text
        end
        buf << " " << Cybertrain::DecimalUnits.check_sql(name.to_s, precision) if exact
        buf
      end

      # The words a type cannot hold either, beside RESERVED.
      NOT_IN_TYPE = %w[cross full indexed inner left natural outer right].freeze

      # The type as PRAGMA table_info gives it, which leaves out its quotes:
      # in quotes again, unless it is plain words and numbers. SQLite reads a
      # type in quotes as the same one.
      def self.declared_type(text)
        return text if text == "\"\""

        words = text.sub(/\s*\(\s*[+-]?\d+\s*(?:,\s*[+-]?\d+\s*)?\)\z/, "").split(" ")
        plain = !words.empty? && words.all? { |word| ident(word) == word && !NOT_IN_TYPE.include?(word.downcase) }
        plain ? text : "\"#{text.gsub("\"", "\"\"")}\""
      end

      # An :integer with limit 8 is a bigint.
      def self.sql_type(type, limit = 0)
        case type
        when :string then "VARCHAR"
        when :integer then limit == 8 ? "BIGINT" : "INTEGER"
        when :float then "REAL"
        when :decimal then "DECIMAL"
        when :exact_decimal then Cybertrain::DecimalUnits::SQL_TYPE
        when :json then "JSON"
        when :boolean then "BOOLEAN"
        when :datetime then "DATETIME"
        when :date then "DATE"
        when :binary then "BLOB"
        else "TEXT"
        end
      end

      # `expression` non-empty is the key of an expression index and
      # replaces the column list; `where` non-empty makes it partial.
      def self.index_sql(table, columns, unique, name, where = "", expression = "")
        index_name = name == "" ? Cybertrain::Schema::Index.derived_name(table, columns) : name
        kind = unique ? "CREATE UNIQUE INDEX" : "CREATE INDEX"
        key = expression == "" ? idents(columns) : expression
        sql = "#{kind} #{ident(index_name)} ON #{ident(table)}(#{key})"
        sql = "#{sql} WHERE #{where}" if where != ""
        sql
      end
    end
  end
end
