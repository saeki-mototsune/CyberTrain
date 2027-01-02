# Gen::FixtureScan -- reads test/fixtures/*.yml at build time
# (docs/design.md D83) into one FixtureRow per label: the table, Rails' id
# for the label (or its `id:`), and the INSERT's columns and SQL literals.
#
#   rows = Gen::FixtureScan.scan(root, Cybertrain::Schema.current, ModelScan.scan_dir("#{root}/app/models"))
#
# A file is `test/fixtures/<table>.yml` (subdirectories, such as Rails'
# test/fixtures/files, are not fixtures), read with Gen::LocaleYaml (its
# refusals apply, with file and line) with labels at the top and one level
# of columns under each. A key is a column of the table or a `belongs_to`
# of the table's model, whose value is the parent's label (`post: one` sets
# post_id to one's id, as Rails does; the label is not checked against the
# other file). Values are converted by the column's type: strings, text,
# json and binary as written, integers, floats and decimals as numbers,
# booleans true / false as 1 / 0, dates as YYYY-MM-DD and datetimes read
# as UTC into Cast.sql_datetime's text; `~`, `null` and an empty value are
# NULL. A table's created_at / updated_at that a row leaves out are bound
# at insert to the Clock's time (row_timestamps, each a `?`). A column the
# table's model `encrypts` is written as plain text and stored encrypted:
# its value is a `?` too, its text kept in row_encrypted, which
# Test::Database encrypts with the configured key at load time
# (docs/design.md D110).
#
# Refused, as ArgumentError "<path>:<line>: problem": ERB (`<%` anywhere),
# a file that names no table of db/schema.rb, a key that is neither a
# column nor a belongs_to, two keys setting one column, two labels with
# one id, a nested mapping or a sequence under a label, a value its
# column's type cannot take, and a NUL byte.
#
# Spinel rules followed: 58 (each message is built into a local before
# raise), 62 (the file text is read through a fresh local), 9 (seeded
# containers), 10/34/41 (every method name here is new).
require "cybertrain/schema"
require "cybertrain/generator/inflector"
require "cybertrain/generator/crc32"
require "cybertrain/generator/label_uuid"
require "cybertrain/generator/locale_yaml"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_naming"

module Cybertrain
  module Gen
    # One fixture: an INSERT into row_table of row_values (SQL literals, a
    # `?` for each of row_timestamps) for row_columns ("id" first, then the
    # file's keys in order with a belongs_to as its foreign key, then the
    # filled timestamps). row_id is -1 for a table without an id column.
    # row_refs holds each belongs_to by label as "<parent table>\t<label>\t
    # <line>\t<association>", checked against the parent's file by scan.
    # row_encrypted holds the text of each value of an `encrypts` column,
    # in column order, and row_encrypted_columns those columns: each is a
    # `?` of row_values, all before the timestamps' (D110). row_file is the
    # file under test/fixtures without its .yml ("posts", "account/imports").
    # row_key is the id as text: of a table with a String key it is the key,
    # row_text_key? is true and row_id is 0.
    class FixtureRow
      attr_reader :row_table, :row_label, :row_id, :row_columns, :row_values, :row_line, :row_timestamps, :row_refs,
                  :row_encrypted, :row_encrypted_columns, :row_file, :row_key

      def initialize(table, label, id, columns, values, line, timestamps, refs)
        @row_table = table
        @row_label = label
        @row_id = id
        @row_columns = columns
        @row_values = values
        @row_line = line
        @row_timestamps = timestamps
        @row_refs = refs
        @row_encrypted = Array.new(0) { "" }
        @row_encrypted_columns = Array.new(0) { "" }
        @row_file = table
        @row_key = id.to_s
        @row_text_key = false
      end

      def row_text_key? = @row_text_key

      # The key of a row whose table has a String one.
      def assign_text_key(key)
        @row_key = key
        @row_text_key = true
        nil
      end

      def assign_file(name)
        @row_file = name
        nil
      end

      # The accessor's name, as Rails': account_imports of
      # account/imports.yml.
      def row_set = @row_file.tr("/", "_")

      # Sets row_encrypted and row_encrypted_columns after `new`, so the
      # eight arguments every caller passes stay as they are.
      def assign_encrypted(values, columns)
        @row_encrypted = values
        @row_encrypted_columns = columns
        nil
      end
    end

    module FixtureScan
      ERB_REFUSAL = "ERB is not supported in fixtures (there is no eval); " \
                    "set the value in setup or use travel_to".freeze
      NESTED_REFUSAL = "fixtures hold one level of columns under each label".freeze
      TIMESTAMPS = %w[created_at updated_at].freeze
      # Rails' label for a fixture file's shared values: never a row.
      DEFAULTS_LABEL = "DEFAULTS".freeze
      # Methods an accessor `def <table>(label)` would replace or be
      # shadowed by: the test harness's top-level ones (cybertrain/test.rb,
      # cybertrain/test/*.rb), those of the test base classes
      # (IntegrationTest's get, post, response, cookies, ...; a `cookies`
      # table's accessor would lose to IntegrationTest#cookies), and
      # Kernel's. script/check-reserved-names fails when the harness gains
      # one this list lacks. The last two names are quoted, apart from the
      # word list: the CLI reads a line that starts with either word as a
      # require (CLI::ToolBinary.requirement), and one it cannot follow
      # costs gen its reuse.
      TAKEN_NAMES = (%w[assert assert_broadcasts assert_changes assert_difference assert_emails assert_empty assert_enqueued_jobs
                       assert_performed_jobs assert_no_performed_jobs assert_performed_with capture_emails deliver_enqueued_emails read_fixture
                       assert_enqueued_email_with assert_enqueued_emails assert_no_enqueued_emails assert_enqueued_with assert_equal assert_in_delta assert_includes assert_match assert_nil
                       assert_no_broadcasts assert_no_difference assert_no_emails assert_no_enqueued_jobs assert_no_match
                       assert_not assert_not_empty assert_not_equal assert_not_includes assert_not_nil assert_nothing_raised
                       assert_raises assert_redirected_to assert_response assert_select assert_turbo_stream clear_enqueued_jobs
                       flunk freeze_time perform_enqueued_jobs refute render_inline setup teardown test travel travel_back
                       travel_to url_base__routes cookies delete encoded_request fixture_file_upload form_request get head header_names initialize
                       integration_response integration_target json_request pairs_request raw_request patch post put query_pairs response with_forgery_protection with_query abort at_exit binding caller catch exit fail fork format
                       gets lambda load loop open p print printf proc putc puts raise rand readline readlines
                       select sleep spawn sprintf srand system throw trap warn] +
                    ["require", "require_relative"]).freeze
      INT64_MAX = "9223372036854775807".freeze
      INT64_MIN = "9223372036854775808".freeze

      # Directories of test/fixtures whose files are no rows of a model: the
      # files a test uploads, and the tables that the framework writes itself.
      OTHER_DIRS = %w[files active_storage action_text].freeze

      # Every row of root/test/fixtures/**/*.yml, the files in name order and
      # each file's labels in file order.
      def self.scan(root, schema, model_infos)
        rows = Array.new(0) { FixtureScan.empty_row }
        dir = "#{root}/test/fixtures"
        return rows unless File.directory?(dir)

        # The file of each table that has one.
        files = { "" => "" }
        files.delete("")
        FixtureScan.names_under(dir, "").each do |name|
          FixtureScan.scan_file(root, name, schema, model_infos).each { |r| rows << r }
          table = FixtureScan.table_of_file(schema, name.delete_suffix(".yml"))
          files[table.name] = name unless table.nil?
        end
        rows.each { |r| r.row_refs.each { |ref| FixtureScan.check_ref(r, ref, files, rows) } }
        rows
      end

      # "posts.yml", "account/imports.yml": dir's own files, sorted, then those
      # of each directory in it.
      def self.names_under(dir, prefix)
        names = Array.new(0) { "" }
        below = Array.new(0) { "" }
        Dir.children(dir).sort.each do |entry|
          path = "#{dir}/#{entry}"
          if File.directory?(path)
            next if prefix == "" && OTHER_DIRS.include?(entry)

            names_under(path, "#{prefix}#{entry}/").each { |name| below << name }
          elsif entry.end_with?(".yml") && File.file?(path)
            names << "#{prefix}#{entry}"
          end
        end
        below.each { |name| names << name }
        names
      end

      # The table of a fixture file, as Rails finds it: that of the class the
      # path names (billboards of Billboard, whose table_name is display_ads),
      # else the table of that name; nil for none.
      def self.table_of_file(schema, name)
        class_name = Inflector.camelize(Inflector.singularize(name))
        schema.tables.each { |table| return table if table.model_class == class_name }
        schema.table(name.tr("/", "_"))
      end

      # The table of the model a belongs_to (or a has_and_belongs_to_many)
      # leads to.
      def self.table_led_to(association, info, schema)
        class_name = ModelValidation.declared_class(association, info.class_name, schema)
        table = ModelValidation.table_for_model(schema, class_name)
        table.nil? ? Inflector.pluralize(Inflector.underscore(class_name)) : table.name
      end

      # A belongs_to label checked against the parent's file, when there is
      # one: the label must be there, and its id must be the label's CRC
      # (Rails' rule; an explicit `id:` is not what the label stands for).
      # Without the parent's file the database's foreign-key check at load
      # time reports it (Test::Database).
      def self.check_ref(row, ref, files, rows)
        parts = ref.split("\t")
        parent = parts[0].to_s
        label = parts[1].to_s
        line = parts[2].to_i
        name = parts[3].to_s
        return nil unless files.key?(parent)

        path = "test/fixtures/#{row.row_file}.yml"
        parent_path = "test/fixtures/#{files[parent]}"
        found = FixtureScan.empty_row
        hit = false
        rows.each do |r|
          next unless r.row_table == parent && r.row_label == label

          found = r
          hit = true
        end
        FixtureScan.refuse_fixture(path, line, "#{row.row_table}: #{name} #{label.inspect} names no label of #{parent_path}") unless hit
        id = parts[4].to_s
        unless found.row_key == id
          message = "#{row.row_table}: #{name} #{label.inspect} stands for id #{id} (Rails' id for the label), but that label has " \
                    "id: #{found.row_key} in #{parent_path}; write #{name}_id: #{found.row_key}"
          FixtureScan.refuse_fixture(path, line, message)
        end
        nil
      end

      # Refuses a fixture file whose accessor (`def <table>(label)` at the
      # top level and in ActiveSupport::TestCase) would replace a method of
      # the harness, of Kernel, or a top-level def of the app's test files
      # (TestScan.scan's test_helpers).
      def self.refuse_accessor_clashes(rows, files)
        seen = Array.new(0) { "" }
        rows.each do |r|
          set = r.row_set
          next if seen.include?(set) || r.row_id < 0

          seen << set
          path = "test/fixtures/#{r.row_file}.yml"
          if TAKEN_NAMES.include?(set)
            FixtureScan.refuse_fixture(path, 1, "the fixture accessor #{set}(label) would replace the top-level #{set} of the test harness or Kernel, or lose to a test class's own #{set}")
          end
          files.each do |f|
            f.test_helpers.each do |h|
              next unless h.helper_kind == "def" && h.helper_name == set

              FixtureScan.refuse_fixture(path, 1, "the fixture accessor #{set}(label) would replace the top-level def #{set} at " \
                                                  "#{f.test_path}:#{h.helper_line}; rename that helper")
            end
          end
        end
        nil
      end

      def self.empty_row
        FixtureRow.new("", "", 0, Array.new(0) { "" }, Array.new(0) { "" }, 0, Array.new(0) { "" }, Array.new(0) { "" })
      end

      # The rows of test/fixtures/<name>.
      def self.scan_file(root, name, schema, model_infos)
        path = "test/fixtures/#{name}"
        raw = File.read("#{root}/#{path}")
        text = raw.to_s
        erb = text.index("<%")
        FixtureScan.refuse_fixture(path, FixtureScan.line_at(text, erb.to_i), ERB_REFUSAL) unless erb.nil?
        table_name = name.delete_suffix(".yml")
        table = FixtureScan.table_of_file(schema, table_name)
        if table.nil?
          wanted = table_name.tr("/", "_")
          FixtureScan.refuse_fixture(path, 1, "no table named #{wanted.inspect} in db/schema.rb")
        end

        mappings = { "" => 0 }
        mappings.delete("")
        entries = LocaleYaml.parse_recording(text, path, mappings, false)
        info = FixtureScan.model_info(table, model_infos)
        rows = Array.new(0) { FixtureScan.empty_row }
        label = ""
        label_line = 0
        keys = LocaleYaml.no_locale_entries
        entries.each do |entry|
          key = entry.entry_key
          dot = key.index(".")
          if dot.nil?
            # A label with nothing under it: a row of defaults.
            if entry.entry_is_list || !entry.entry_null
              FixtureScan.refuse_fixture(path, entry.entry_line, NESTED_REFUSAL)
            end
            rows << FixtureScan.build_row(path, table, info, label, label_line, keys, schema) unless label.empty?
            label = key
            label_line = entry.entry_line
            keys = LocaleYaml.no_locale_entries
            next
          end
          owner = key[0, dot].to_s
          column = key[dot + 1, key.size - dot - 1].to_s
          FixtureScan.refuse_fixture(path, entry.entry_line, NESTED_REFUSAL) if entry.entry_is_list || column.include?(".")
          if owner != label
            rows << FixtureScan.build_row(path, table, info, label, label_line, keys, schema) unless label.empty?
            label = owner
            label_line = mappings.key?(owner) ? mappings[owner] : entry.entry_line
            keys = LocaleYaml.no_locale_entries
          end
          keys << LocaleEntry.new(column, entry.entry_text, Array.new(0) { "" }, false, path, entry.entry_line,
                                  entry.entry_null)
        end
        rows << FixtureScan.build_row(path, table, info, label, label_line, keys, schema) unless label.empty?
        # DEFAULTS is checked like any label but never inserted: Rails
        # deletes it (it only carries anchors, which this reader refuses).
        kept = Array.new(0) { FixtureScan.empty_row }
        rows.each do |r|
          r.assign_file(table_name)
          kept << r unless r.row_label == DEFAULTS_LABEL
        end
        FixtureScan.refuse_same_ids(path, table_name, kept)
        kept
      end

      # One label's row from its keys (each a LocaleEntry whose entry_key
      # is the column as written).
      def self.build_row(path, table, info, label, line, keys, schema)
        columns = Array.new(0) { "" }
        values = Array.new(0) { "" }
        refs = Array.new(0) { "" }
        encrypted = Array.new(0) { "" }
        encrypted_columns = Array.new(0) { "" }
        id = ""
        keys.each do |k|
          name = k.entry_key
          target = name
          literal = "NULL"
          if name == table.key_name && !table.without_id?
            id = FixtureScan.given_key(path, table, k) unless k.entry_null
            next
          end
          column = table.column(name)
          if column.nil?
            association = FixtureScan.belongs_to_named(info, name)
            if association.nil?
              FixtureScan.refuse_labels(path, k, info, table, schema)
              FixtureScan.refuse_fixture(path, k.entry_line, "#{table.name} has no column or belongs_to named #{name.inspect}")
            elsif association.polymorphic
              # docs/design.md D94: no `commentable: one (Post)` labels.
              type = association.foreign_type.empty? ? "#{name}_type" : association.foreign_type
              key = association.foreign_key.empty? ? "#{name}_id" : association.foreign_key
              FixtureScan.refuse_fixture(path, k.entry_line, "#{name} is a polymorphic belongs_to: set #{type} " \
                                                             "and #{key} instead")
            elsif !k.entry_null && !["", "id"].include?(association.primary_key)
              FixtureScan.refuse_fixture(path, k.entry_line, "#{name} is matched by primary_key: " \
                                                             "#{association.primary_key}, and a label gives an id: set " \
                                                             "#{association.foreign_key.empty? ? "#{name}_id" : association.foreign_key} instead")
            else
              target = association.foreign_key.empty? ? "#{name}_id" : association.foreign_key
              unless k.entry_null
                led = FixtureScan.table_led_to(association, info, schema)
                parent = schema.table(led)
                key = parent.nil? ? Crc32.fixture_id(k.entry_text).to_s : FixtureScan.label_key(parent, k.entry_text)
                literal = !parent.nil? && parent.text_key? ? "'#{key}'" : key
                refs << "#{led}\t#{k.entry_text}\t#{k.entry_line}\t#{name}\t#{key}"
                # The foreign key is the key itself (`foreign_key: :id`).
                if target == table.key_name
                  id = key
                  next
                end
              end
            end
          elsif !k.entry_null && !FixtureScan.enum_named(info, name).nil?
            literal = FixtureScan.enum_literal(path, k, table.name, FixtureScan.enum_named(info, name))
          else
            literal = FixtureScan.column_literal(path, k, table.name, column) unless k.entry_null
            if !k.entry_null && FixtureScan.encrypts_column?(info, name)
              # Checked as the column's type above; bound at load time to
              # its payload (Test::Database, D110).
              literal = "?"
              encrypted << k.entry_text
              encrypted_columns << name
            end
          end
          if columns.include?(target)
            FixtureScan.refuse_fixture(path, k.entry_line, "#{table.name}: #{target} is set twice in #{label.inspect}")
          end
          columns << target
          values << literal
        end
        id = FixtureScan.label_key(table, label) if id == ""
        id = "-1" if table.without_id?
        timestamps = Array.new(0) { "" }
        TIMESTAMPS.each do |t|
          next if table.column(t).nil? || columns.include?(t)

          columns << t
          values << "?"
          timestamps << t
        end
        unless table.without_id?
          columns.unshift(table.key_name)
          values.unshift(table.text_key? ? "'#{id.gsub("'", "''")}'" : id)
        end
        row = FixtureRow.new(table.name, label, table.text_key? ? 0 : id.to_i, columns, values, line, timestamps, refs)
        row.assign_text_key(id) if table.text_key?
        row.assign_encrypted(encrypted, encrypted_columns)
        row
      end

      # The id a label stands for in `table`, as Rails gives it: a number,
      # its digits in a string key, or a UUID.
      def self.label_key(table, label)
        return LabelUuid.of(label) if table.uuid_key?

        Crc32.fixture_id(label).to_s
      end

      # The id a fixture writes itself.
      def self.given_key(path, table, key)
        text = key.entry_text
        if table.text_key?
          FixtureScan.refuse_type(path, key, table.name, "a String without NUL bytes") if text == "" || text.include?("\0")
          return text
        end
        positive = FixtureScan.int64_text?(text) && !text.start_with?("-") && text.to_i > 0
        FixtureScan.refuse_type(path, key, table.name, "a positive integer") unless positive
        text.to_i.to_s
      end

      # Two labels of one file with one id, named at the second's line.
      def self.refuse_same_ids(path, table_name, rows)
        i = 0
        while i < rows.size
          j = 0
          while j < i
            if rows[i].row_id >= 0 && rows[i].row_key == rows[j].row_key
              message = "#{table_name}: labels #{rows[j].row_label.inspect} and #{rows[i].row_label.inspect} (line #{rows[j].row_line}) have the same id #{rows[i].row_key}"
              FixtureScan.refuse_fixture(path, rows[i].row_line, message)
            end
            j += 1
          end
          i += 1
        end
        nil
      end

      # sql_literal, and for an exact_decimal column the count it stores
      # (docs/design.md D187): a value of more places than the scale, or
      # past the precision, is refused.
      def self.column_literal(path, key, table_name, column)
        return FixtureScan.sql_literal(path, key, table_name, column.type) unless column.type == :exact_decimal

        text = key.entry_text
        d = FixtureScan.number_text?(text) ? DecimalUnits.digits_of(text) : nil
        what = "a number of at most #{column.precision} digits, #{column.scale} of them decimal places"
        fits = !d.nil? && DecimalUnits.fits?(d, column.scale)
        n = d.nil? ? 0 : DecimalUnits.units_of(d, column.scale, :half)
        FixtureScan.refuse_type(path, key, table_name, what) unless fits && n.abs.to_s.size <= column.precision
        n.to_s
      end

      # The SQL literal for a value of a column of `type`.
      def self.sql_literal(path, key, table_name, type)
        text = key.entry_text
        if text.include?("\0")
          FixtureScan.refuse_fixture(path, key.entry_line, "a NUL byte is not allowed")
        end
        case type
        when :integer
          FixtureScan.refuse_type(path, key, table_name, "a 64-bit integer") unless FixtureScan.int64_text?(text)
          text.to_i.to_s
        when :float, :decimal
          FixtureScan.refuse_type(path, key, table_name, "a number") unless FixtureScan.number_text?(text)
          text
        when :boolean
          FixtureScan.refuse_type(path, key, table_name, "true or false") unless text == "true" || text == "false"
          text == "true" ? "1" : "0"
        when :date
          unless FixtureScan.date_text?(text)
            FixtureScan.refuse_type(path, key, table_name, "a date such as 2026-11-01")
          end
          "'#{text}'"
        when :datetime
          stamp = FixtureScan.datetime_text(text)
          FixtureScan.refuse_type(path, key, table_name, "a UTC time such as 2026-11-01 09:00:00") if stamp.empty?
          "'#{stamp}'"
        else
          "'#{text.gsub("'", "''")}'"
        end
      end

      def self.refuse_type(path, key, table_name, what)
        FixtureScan.refuse_fixture(path, key.entry_line, "#{table_name}.#{key.entry_key} takes #{what} (got #{key.entry_text.inspect})")
      end

      def self.integer_text?(text) = text.match?(/\A[-+]?[0-9]+\z/)

      def self.number_text?(text) = text.match?(/\A[-+]?[0-9]+(\.[0-9]+)?\z/)

      # An integer that fits a signed 64-bit column (SQLite's INTEGER).
      def self.int64_text?(text)
        return false unless FixtureScan.integer_text?(text)

        negative = text.start_with?("-")
        body = text.delete_prefix("-").delete_prefix("+").sub(/\A0+/, "")
        return true if body.size < 19
        return false if body.size > 19

        body <= (negative ? INT64_MIN : INT64_MAX)
      end

      # YYYY-MM-DD naming a day of the calendar (2026-02-30 is not one).
      def self.date_text?(text)
        return false unless text.match?(/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/)

        year = text[0, 4].to_i
        month = text[5, 2].to_i
        day = text[8, 2].to_i
        return false if month < 1 || month > 12 || day < 1

        days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
        leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        days = 29 if month == 2 && leap
        day <= days
      end

      # "2026-11-01 09:00:00" (also with T, without seconds, with a
      # fraction, with a trailing Z or UTC, or a bare date) as
      # the stored text (Cast.sql_datetime's): "2026-11-01 09:00:00", and
      # with six fraction digits when the fraction is not zero
      # ("2026-11-01 09:00:00.250000"); "" when the text is none of those.
      def self.datetime_text(text)
        t = text.strip
        t = t.delete_suffix("UTC").strip if t.end_with?("UTC")
        t = t.delete_suffix("Z") if t.end_with?("Z")
        return "#{t} 00:00:00" if FixtureScan.date_text?(t)
        return "" unless t.match?(/\A[0-9]{4}-[0-9]{2}-[0-9]{2}[ T][0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]+)?)?\z/)

        date = t[0, 10].to_s
        clock = t[11, t.size - 11].to_s
        hm = clock[0, 5].to_s
        seconds = clock.size >= 8 ? clock[6, 2].to_s : "00"
        return "" unless FixtureScan.date_text?(date) && hm[0, 2].to_i < 24 && hm[3, 2].to_i < 60 && seconds.to_i < 60
        fraction = clock.size > 9 ? clock[9, clock.size - 9].to_s : ""
        fraction = "#{fraction}000000"[0, 6].to_s
        return "#{date} #{hm}:#{seconds}" if fraction == "000000"

        "#{date} #{hm}:#{seconds}.#{fraction}"
      end

      # The ModelInfo of the table's model, or nil when app/models has none.
      def self.model_info(table, model_infos)
        class_name = ModelNaming.class_of(table)
        model_infos.each { |info| return info if info.class_name == class_name }
        nil
      end

      # Whether the table's model declares `encrypts <name>`.
      def self.encrypts_column?(info, name)
        return false if info.nil?

        info.encrypted.include?(name)
      end

      # The model's `enum :<name>` (docs/design.md D136), or nil.
      def self.enum_named(info, name)
        return nil if info.nil?

        info.enums.each { |e| return e if e.enum_attr == name }
        nil
      end

      # The SQL literal of an enum attribute's fixture value: a label's
      # stored value (`role: administrator` is 1), or a stored value as
      # written; anything else is refused with the labels.
      def self.enum_literal(path, key, table_name, e)
        text = key.entry_text
        stored = e.enum_value_of(text)
        if stored == ""
          e.enum_values.each { |v| stored = v if FixtureScan.enum_value_text(v) == text }
        end
        if stored == ""
          FixtureScan.refuse_type(path, key, table_name, "one of the labels of enum :#{e.enum_attr} (#{e.enum_labels.join(", ")})")
        end
        return stored if e.enum_kind == :integer

        "'#{FixtureScan.enum_value_text(stored).gsub("'", "''")}'"
      end

      # A stored value literal's text: an Integer's digits, a String
      # literal's characters (EnumScan.ruby_string, undone).
      def self.enum_value_text(literal)
        return literal unless literal.start_with?("\"")

        out = +""
        i = 1
        while i < literal.size - 1
          i += 1 if literal[i, 1] == "\\"
          out << literal[i, 1]
          i += 1
        end
        out
      end

      # The model's `belongs_to <name>`, or nil.
      def self.belongs_to_named(info, name)
        return nil if info.nil?

        info.associations.each { |a| return a if a.kind == :belongs_to && a.name == name }
        nil
      end

      # `tags: a, b` under a has_and_belongs_to_many: its rows are in a table
      # of their own, which has a fixture file as any other.
      def self.refuse_labels(path, entry, info, table, schema)
        return nil if info.nil?

        name = entry.entry_key
        found = info.associations.find { |a| a.kind == :has_and_belongs_to_many && a.name == name }
        return nil if found.nil?

        other = FixtureScan.table_led_to(found, info, schema)
        join = found.join_table.empty? ? ModelValidation.join_table_name(table.name, other) : found.join_table
        refuse_fixture(path, entry.entry_line, "#{name} is a has_and_belongs_to_many: write its rows in " \
                                               "test/fixtures/#{join}.yml, with the ids of both records")
      end

      # The 1-based line of character index `at` in text.
      def self.line_at(text, at)
        before = text[0, at].to_s
        before.count("\n") + 1
      end

      def self.refuse_fixture(path, line, problem)
        message = "#{path}:#{line}: #{problem}"
        raise ArgumentError, message
      end
    end
  end
end
