# cybertrain/raw_connection: `ActiveRecord::Base.connection`, for statements
# that an application writes itself (docs/design.md D278). gen/app.rb
# requires it when a file of the application calls `connection` on a model.
require "cybertrain/model"
require "cybertrain/sql_literal"

module Cybertrain
  # The rows of a statement, as Rails' ActiveRecord::Result: `each` yields a
  # Hash for each, `rows` has them as Arrays. A cell is what the database
  # answers: an Integer, a Float, a String, nil, a Time of a DATETIME column.
  #
  # Two columns of one name are one here: give each a name of its own with
  # AS. `columns` is empty when there is no row.
  # @api public
  class SqlRows
    def initialize(found)
      @found = found
    end

    # @return [Array<Hash{String => Object}>]
    # @api public
    def to_a = @found
    # @api public
    def to_ary = @found
    # @api public
    def each(&blk) = @found.each(&blk)
    # @api public
    def map(&blk) = @found.map(&blk)
    # @api public
    def first = @found.empty? ? nil : @found[0]
    # @api public
    def last = @found.empty? ? nil : @found[@found.size - 1]
    # @api public
    def [](index) = @found[index]
    # @api public
    def size = @found.size
    # @api public
    def length = @found.size
    # @api public
    def count = @found.size
    # @api public
    def empty? = @found.empty?
    # @api public
    def any? = !@found.empty?

    # @return [Array<String>]
    # @api public
    def columns = @found.empty? ? Array.new(0) { "" } : @found[0].keys

    # @return [Array<Array<Object>>]
    # @api public
    def rows
      out = Array.new(0) { Cast.empty_array }
      @found.each do |row|
        cells = Cast.empty_array
        row.each_value { |cell| cells << cell }
        out << cells
      end
      out
    end
  end

  # What `connection` answers: each call takes a connection of the pool for
  # its statement, or the one of the open transaction. It takes SQL, a
  # relation or what Arel makes. Never build SQL from request data: give the
  # values as binds (`["... WHERE id = ?", id]` through sanitize_sql, or
  # `quote`).
  # @api public
  class RawConnection
    # --- rows ------------------------------------------------------------------

    # Any statement.
    # @param sql [String]
    # @return [Array<Hash{String => Object}>] its rows, none of a write
    # @api public
    def execute(sql, name = nil) = run__sql(sql, name, [])

    # @param binds [Array<Object>] a value for each `?`
    # @return [Cybertrain::SqlRows]
    # @api public
    def exec_query(sql, name = nil, binds = [], **_options) = SqlRows.new(run__sql(sql, name, binds))

    # A SELECT; inside connected_to(role: :reading) on the replica.
    # @return [Cybertrain::SqlRows]
    # @api public
    def select_all(sql, name = nil, binds = []) = SqlRows.new(read__sql(sql, name, binds))

    # The first row, nil without one.
    # @return [Hash{String => Object}, nil]
    # @api public
    def select_one(sql, name = nil, binds = [])
      found = read__sql(sql, name, binds)
      found.empty? ? nil : found[0]
    end

    # The rows as Arrays.
    # @return [Array<Array<Object>>]
    # @api public
    def select_rows(sql, name = nil, binds = []) = SqlRows.new(read__sql(sql, name, binds)).rows

    # The first cell of the first row, nil without one.
    # @api public
    def select_value(sql, name = nil, binds = [])
      found = read__sql(sql, name, binds)
      found.empty? ? nil : found[0].values[0]
    end

    # The first cell of each row.
    # @return [Array<Object>]
    # @api public
    def select_values(sql, name = nil, binds = [])
      out = Cast.empty_array
      read__sql(sql, name, binds).each { |row| out << row.values[0] }
      out
    end

    # --- writes ------------------------------------------------------------------

    # @return [Integer] the number of rows changed
    # @api public
    def exec_update(sql, name = nil, binds = []) = write__sql(sql, name, binds)
    # @api public
    def exec_delete(sql, name = nil, binds = []) = write__sql(sql, name, binds)
    # @api public
    def update(sql, name = nil, binds = []) = write__sql(sql, name, binds)
    # @api public
    def delete(sql, name = nil, binds = []) = write__sql(sql, name, binds)

    # @return [Integer] the number the database gave the row
    # @api public
    def insert(sql, name = nil, _key = nil, id = nil, _sequence = nil, binds = [])
      given = id
      number = DB.with do |c|
        c.execute(text__sql(sql), binds__sql(sql, binds), label__sql(name))
        c.last_insert_id
      end
      given.nil? ? number : given
    end

    # @return [Cybertrain::SqlRows] the rows of its RETURNING
    # @api public
    def exec_insert(sql, name = nil, binds = [], **_options) = exec_query(sql, name, binds)

    # --- text --------------------------------------------------------------------

    # `value` as a literal: `'it''s'`, `12`, `NULL`.
    # @return [String]
    # @raise [ArgumentError] for a list or a record
    # @api public
    def quote(value)
      case value
      when SqlLiteral then value.text__literal
      when Array, Hash, Model, Relation
        raise ArgumentError, "quote takes one value, got #{value.class.name}; write sanitize_sql([\"... IN (?)\", list])"
      else Model.literal__sanitize(Cast.to_sql(value))
      end
    end

    # A String as it stands between the quotes of a literal.
    # @return [String]
    # @api public
    def quote_string(text)
      quoted = Model.literal__sanitize(text.to_s)
      quoted[1, quoted.size - 2].to_s
    end

    # @return [String]
    # @api public
    def quote_column_name(name) = Relation.quote_ident(Key.string_of(name))

    # `posts`, or `posts.title` with both quoted.
    # @return [String]
    # @api public
    def quote_table_name(name)
      Key.string_of(name).split(".").map { |part| Relation.quote_ident(part) }.join(".")
    end

    # --- the connection ------------------------------------------------------------

    # @return [String] "SQLite" or "Mysql2"
    # @api public
    def adapter_name = DB::Dialect.transactional_ddl? ? "SQLite" : "Mysql2"

    # {Cybertrain::Model.transaction}.
    # @api public
    def transaction(requires_new: false, isolation: nil, &block)
      DB.transaction(requires_new: requires_new, isolation: isolation, &block)
    end

    # @return [Boolean]
    # @api public
    def transaction_open? = DB.in_transaction?

    # @return [Boolean]
    # @api public
    def table_exists?(name) = answers__sql?("SELECT 1 FROM #{quote_table_name(name)} LIMIT 0")
    # @api public
    def data_source_exists?(name) = table_exists?(name)

    # @return [Boolean]
    # @api public
    def column_exists?(table, name)
      answers__sql?("SELECT #{quote_table_name(table)}.#{quote_column_name(name)} FROM #{quote_table_name(table)} LIMIT 0")
    end

    # Whether a connection answers.
    # @return [Boolean]
    # @api public
    def active? = answers__sql?("SELECT 1")

    # --- how ---------------------------------------------------------------------------

    private

    def answers__sql?(sql)
      DB.with { |c| c.execute(sql, Cast.empty_binds, "SCHEMA") }
      true
    rescue DB::Error
      false
    end

    def run__sql(sql, name, binds)
      DB.with { |c| c.execute_models(text__sql(sql), binds__sql(sql, binds), label__sql(name)) }
    end

    def read__sql(sql, name, binds)
      Relation.select_models(text__sql(sql), binds__sql(sql, binds), label__sql(name))
    end

    def write__sql(sql, name, binds) = Relation.execute_write(text__sql(sql), binds__sql(sql, binds), label__sql(name))

    def label__sql(name) = name.nil? ? "SQL" : name.to_s

    def text__sql(sql)
      case sql
      when String then sql
      when SqlLiteral then sql.bound_sql__literal
      when Relation then sql.asked_sql__sql
      else raise ArgumentError, "connection: SQL is a String, got #{sql.class.name}; write sanitize_sql([sql, *values])"
      end
    end

    def binds__sql(sql, binds)
      out = Cast.empty_binds
      case sql
      when SqlLiteral then Relation.append_binds(out, sql.binds__literal)
      when Relation then Relation.append_binds(out, sql.binds)
      end
      binds.each do |value|
        case value
        when Array, Hash, Params, UploadedFile
          raise ArgumentError, "connection: a bind is one value, got #{value.class.name}"
        when Model then out << value.id
        else out << Cast.to_sql(value)
        end
      end
      out
    end
  end

  class Model
    # The one there is: it holds no connection of its own.
    RAW_CONNECTION = RawConnection.new

    # The database, for SQL of your own.
    # @example
    #   ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM posts")
    # @return [Cybertrain::RawConnection]
    # @api public
    def self.connection = RAW_CONNECTION

    # @api public
    def self.lease_connection = RAW_CONNECTION

    # @yieldparam connection [Cybertrain::RawConnection]
    # @api public
    def self.with_connection(&blk) = blk.call(RAW_CONNECTION)
  end
end
