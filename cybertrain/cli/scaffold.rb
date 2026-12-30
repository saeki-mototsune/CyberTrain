# `cybertrain generate scaffold post title:string body:text`: writes the
# migration, model, controller and views of a resource, its fixtures
# (test/fixtures/posts.yml), a model test and a controller test, and adds
# `resources :posts` to config/routes.rb, the way Rails' scaffold does.
#
# A `cover:attachment` field is a stored file rather than a column: the
# scaffold writes its five metadata columns and its form and show markup,
# then hands the model, controller, route and test edits to
# CLI::Attachment (cli/attachment.rb, loaded by cybertrain/cli.rb).
require "cybertrain/generator/inflector"
require "cybertrain/ident"
require "cybertrain/cli/templates"
require "cybertrain/cli/source_edit"

module Cybertrain
  module CLI
    class InvalidArgument < StandardError
    end

    # One "name:type" argument. A references field ("post:references")
    # becomes the post_id column.
    class Field
      TYPES = %w[string text integer float boolean date datetime references attachment]

      # Columns every table already has (the primary key and t.timestamps).
      # Everything else a column may not be called -- Ruby keywords, names
      # that collide with the generated model -- comes from Cybertrain::Ident,
      # the same rules the generator applies, so the scaffold refuses the
      # name instead of writing files that `spin run gen` then rejects.
      RESERVED_COLUMNS = %w[id created_at updated_at]

      attr_reader :field_name, :field_type

      def self.parse(arg)
        colons = 0
        arg.each_char { |ch| colons += 1 if ch == ":" }
        if colons > 1
          raise InvalidArgument, "bad field '#{arg}': use name:type (modifiers such as :index are not supported)"
        end

        parts = arg.split(":")
        name = parts[0].to_s
        type = parts.size > 1 ? parts[1].to_s : "string"
        type = "references" if type == "belongs_to"
        raise InvalidArgument, "bad field name '#{name}'" unless Templates.identifier?(name)
        unless TYPES.include?(type)
          raise InvalidArgument, "unknown type '#{type}' for #{name} (use #{TYPES.join(", ")})"
        end

        field = Field.new(name, type)
        if RESERVED_COLUMNS.include?(field.column_name)
          raise InvalidArgument, "'#{field.column_name}' is a column every table already has"
        end
        # Ident.unusable_reason is the one definition of a name the scaffold
        # must not invent; Scaffold.refuse_unusable! turns its answer into the
        # message. A name that only shadows an Object method is accepted, as the
        # generator accepts it, and Scaffold.generate prints a note.
        Scaffold.refuse_unusable!(field.column_name, "field")
        # An attachment is not a column; the five columns it expands to
        # (cover_key ...) answer to the same rules, and so does the name
        # the model methods are built from. The download action `def <name>`
        # is checked by Scaffold.generate, which knows the resource.
        field.expanded_columns.each { |col| Scaffold.refuse_unusable!(col, "field") } if field.attachment?
        # A references field also defines the reader `def <name>` (post:references
        # -> def post), which answers to the same rules as a column.
        Scaffold.refuse_unusable!(name, "reference") if field.reference?
        # A column or reader named like a framework method with one fixed
        # type (Ident::FRAMEWORK_METHOD_TYPES) must answer that type, as gen
        # demands of the schema afterwards.
        Scaffold.refuse_framework_type!(field)

        field
      end

      def initialize(field_name, field_type)
        @field_name = field_name
        @field_type = field_type
      end

      def reference?
        @field_type == "references"
      end

      # A stored file (cover:attachment): five columns, not one.
      def attachment?
        @field_type == "attachment"
      end

      # The column names this field adds to its table.
      def expanded_columns
        attachment? ? Templates.attachment_column_names(@field_name) : [column_name]
      end

      def column_name
        reference? ? "#{@field_name}_id" : @field_name
      end

      def label
        Templates.humanize(@field_name)
      end

      # The create_table lines of this field's columns.
      def migration_lines
        return Templates.attachment_table_lines(@field_name) if attachment?

        [reference? ? "t.references :#{@field_name}" : "t.#{@field_type} \"#{@field_name}\""]
      end

      # The FormBuilder method that edits this column.
      def form_input
        case @field_type
        when "text" then "text_area"
        when "integer", "float" then "number_field"
        when "boolean" then "check_box"
        when "attachment" then "file_field"
        else "text_field"
        end
      end
    end

    # The names a scaffold derives from its NAME argument ("post", "Post"
    # or "posts" all give post / posts / Post / Posts).
    class Resource
      attr_reader :singular, :plural, :class_name, :plural_class, :fields, :any

      # `any` is the --any option: attachments accept any detected file type,
      # not only the four raster image types.
      def initialize(name, fields, any = false)
        @singular = Inflector.singularize(Inflector.underscore(name))
        @plural = Inflector.pluralize(@singular)
        @class_name = Inflector.camelize(@singular)
        @plural_class = Inflector.camelize(@plural)
        @fields = fields
        @any = any
      end

      # The index route helper's name without _path, as Rails' scaffold
      # names it: the plural, or "<plural>_index" for a word that is its own
      # plural (sheep_index_path), matching the routes DSL.
      def index_helper
        @plural == @singular ? "#{@plural}_index" : @plural
      end

      # Whether any field is a stored file (the form then needs multipart).
      def attachments?
        found = false
        @fields.each { |f| found = true if f.attachment? }
        found
      end

      # The column the model validates for presence ("" when there is none).
      def first_string_field
        @fields.each { |f| return f.field_name if f.field_type == "string" }
        ""
      end
    end

    module Scaffold
      # The line `cybertrain new` wrote up to 0.6.1.
      DRAW_LINE = "Cybertrain::Routes.draw do"
      # The same line as Rails writes it, and `cybertrain new` (docs/design.md
      # D272).
      RAILS_DRAW_LINE = "Rails.application.routes.draw do"

      # The line of source after which a route goes, "" for none.
      def self.draw_line(source)
        [DRAW_LINE, RAILS_DRAW_LINE].find { |line| source.include?(line) } || ""
      end

      # Policy: the scaffold refuses what the generator would RENAME (Ruby
      # keywords, Ident::RESERVED_COLUMN_NAMES): its views and controller call
      # the reader by the field's name, so a renamed reader would break them.
      # It accepts what the generator only annotates (a name that shadows an
      # Object method, `method`, `display`, `send`) and says so on stdout
      # (shadow_notes), as the generator does in the model file.
      #
      # Raises InvalidArgument when `name` is a name the scaffold must not
      # invent, with the message for the reason Ident.unusable_reason gives;
      # `what` says what the name would name ("field", "reference",
      # "resource"). The one place that maps a reason to a message, shared by the
      # field column, the references reader and the resource singular: a
      # reason Ident adds must be added here, and the `else` raises for one
      # that is not (a `case` without it would return nil and let the name
      # through silently). Returns nil, explicitly, for a usable name (NOTES
      # rules 10/34: one return type).
      def self.refuse_unusable!(name, what)
        case Ident.unusable_reason(name)
        when ""
          nil
        when "keyword"
          raise InvalidArgument, "'#{name}' is a Ruby keyword and cannot name a #{what}"
        when "reserved"
          raise InvalidArgument, "'#{name}' would shadow a method of the generated model (Cybertrain::Model); pick another #{what}"
        when "framework"
          raise InvalidArgument, "'#{name}' names framework methods that answer different types " \
                                 "(#{Ident.untyped_framework_methods(name)}), and a model reader of that name would be " \
                                 "one more; pick another #{what}"
        else
          raise RuntimeError, "Ident.unusable_reason('#{name}') answered a reason Scaffold.refuse_unusable! has no message for"
        end
        nil
      end

      # Raises InvalidArgument when `field` would give the model a reader
      # named like a framework method with one fixed return type
      # (Ident::FRAMEWORK_METHOD_TYPES: request_id, release) that answers
      # another type: gen refuses such a column (one method name answers one
      # type across the program, spikes/NOTES.md rules 10, 34), so the
      # scaffold refuses the field before it writes anything, with the same
      # table and type mapping (Ident.reader_type, Ident.type_fits?). The
      # column of a plain field is nullable (its migration line has no
      # null: false); a references field's column is a NOT NULL Integer
      # (t.references), and its reader `def <name>` answers a record, which
      # never fits. An attachment's columns end in _key, _filename, ... and
      # cannot be such a name. Returns nil.
      def self.refuse_framework_type!(field)
        name = field.field_name
        return nil if field.attachment?

        if field.reference?
          column = field.column_name
          want = Ident.framework_type(column)
          if want != "" && !Ident.type_fits?(want, Ident.reader_type(:integer, false))
            raise InvalidArgument, "'#{name}:references' adds the column #{column}, an Integer, but the framework's " \
                                   "#{Ident.framework_method(column)} answers #{want}, and one method name answers one " \
                                   "type in the program; name the reference differently: the scaffold cannot point " \
                                   "another name at #{Inflector.pluralize(name)}, so add an integer field such as " \
                                   "source_#{column}:integer and write the foreign key and belongs_to :source_#{name}, " \
                                   "class_name: \"#{Inflector.camelize(name)}\", foreign_key: :source_#{column} by hand"
          end
          want = Ident.framework_type(name)
          if want != ""
            raise InvalidArgument, "'#{name}:references' would give the model a belongs_to reader #{name} answering " \
                                   "a record, but the framework's #{Ident.framework_method(name)} answers #{want}, and " \
                                   "one method name answers one type in the program; name the reference differently"
          end
          return nil
        end

        want = Ident.framework_type(name)
        return nil if want == ""

        got = Ident.reader_type(Scaffold.schema_type(field.field_type), true)
        return nil if Ident.type_fits?(want, got)

        raise InvalidArgument,
          "'#{name}:#{field.field_type}' would give the model a reader #{name} answering #{got}, " \
                               "but the framework's #{Ident.framework_method(name)} answers #{want}, and one method name " \
                               "answers one type in the program; pick another field name, or make it a string or text field"
      end

      # The schema type (Schema::Table's column type Symbol) of a plain
      # scaffold field type (Field::TYPES but references and attachment).
      def self.schema_type(field_type)
        if field_type == "text"
          :text
        elsif field_type == "integer"
          :integer
        elsif field_type == "float"
          :float
        elsif field_type == "boolean"
          :boolean
        elsif field_type == "date"
          :date
        elsif field_type == "datetime"
          :datetime
        else
          :string
        end
      end

      # Returns the paths it created (files that already exist are reported
      # as "identical" or "exist" and left alone). Raises InvalidArgument on a
      # bad name, a bad or duplicate field, or a routes file without a
      # `Rails.application.routes.draw do` line, before anything is written.
      def self.generate(root, name, fields, any = false)
        routes_path = require_routes!(root)

        underscored = Inflector.underscore(name)
        raise InvalidArgument, "bad resource name '#{name}'" unless Templates.identifier?(underscored)
        singular = Inflector.singularize(underscored)
        # Policy (refuse_unusable!): the scaffold refuses a singular the
        # generator would RENAME. A reserved one (update, save) would give
        # every referencing model a `<stem>_as_<col>` reader, and the singular
        # is also the model class name. A shadowing one (display, tap) is
        # accepted with a note (shadow_notes). The generator itself still
        # generates a schema with a reserved table (a hand-written table named
        # `updates` works), so this is the scaffold's choice, not the
        # generator's refusal. The plural (the has_many side) is left to the
        # generator, which renames such a reader (`errors_as_post`) -- and
        # nothing may reference the table.
        Scaffold.refuse_unusable!(singular, "resource")

        parsed = Array.new(0) { Field.new("", "") }
        columns = Array.new(0) { "" }
        fields.each do |arg|
          field = Field.parse(arg)
          if field.attachment? && Templates.attachment_action_clash?(field.field_name, singular)
            raise InvalidArgument, "'#{field.field_name}' would redefine a method of #{Inflector.camelize(Inflector.pluralize(singular))}Controller (the download action is `def #{field.field_name}`); pick another field name"
          end
          field.expanded_columns.each do |col|
            raise InvalidArgument, "duplicate column '#{col}'" if columns.include?(col)

            columns << col
          end
          parsed << field
        end
        res = Resource.new(name, parsed, any)
        refuse_test_class_clash!(root, "test/models/#{res.singular}_test.rb", "#{res.class_name}Test")
        refuse_test_class_clash!(root, "test/controllers/#{res.plural}_controller_test.rb", "#{res.plural_class}ControllerTest")

        res.fields.each do |f|
          next unless f.attachment?

          spec = AttachmentSpec.new(res.singular, f.field_name, any)
          controller_path = File.join(root, Attachment.controller_file(spec))
          source = File.file?(controller_path) ? File.read(controller_path) : Templates.controller(res)
          Attachment.check_download_policy!(root, spec, source)
        end

        created = Array.new(0) { "" }
        migration = migration_path(root, res)
        record(created, root, migration, Templates.migration(res))
        record(created, root, "app/models/#{res.singular}.rb", Templates.model(res))
        record(created, root, "test/models/#{res.singular}_test.rb", Templates.model_test(res))
        record(created, root, "test/fixtures/#{res.plural}.yml", Templates.fixture_file(res))
        record(created, root, "app/controllers/#{res.plural}_controller.rb", Templates.controller(res))
        views = "app/views/#{res.plural}"
        record(created, root, "#{views}/index.html.erb", Templates.index_view(res))
        record(created, root, "#{views}/show.html.erb", Templates.show_view(res))
        record(created, root, "#{views}/new.html.erb", Templates.new_view(res))
        record(created, root, "#{views}/edit.html.erb", Templates.edit_view(res))
        record(created, root, "#{views}/_form.html.erb", Templates.form_partial(res))
        record(created, root, "test/controllers/#{res.plural}_controller_test.rb",
               Templates.controller_test(res, Templates.signs_in_tests?(root)))
        add_route(routes_path, res.plural)
        attachments = false
        res.fields.each do |f|
          next unless f.attachment?

          attachments = true
          Attachment.install_code(root, AttachmentSpec.new(res.singular, f.field_name, any), created)
        end
        puts Attachment.backup_note(root) if attachments
        shadow_notes(res).each { |note| puts note }
        created
      end

      # One line per name the scaffold accepted that shadows an Object method
      # (Ident::SHADOWING_COLUMN_NAMES), the generator's own note told on
      # stdout: a field (or references reader) on the model, the resource
      # singular on every model that references it.
      def self.shadow_notes(res)
        notes = Array.new(0) { "" }
        res.fields.each do |f|
          notes << "note: '#{f.field_name}' shadows Object##{f.field_name} on the generated model; call it as #{res.singular}.#{f.field_name}" if Ident.shadowing_column?(f.field_name)
        end
        if Ident.shadowing_column?(res.singular)
          notes << "note: '#{res.singular}' shadows Object##{res.singular} on a model that references #{res.plural} (belongs_to reader); call it as record.#{res.singular}"
        end
        notes
      end

      # `cybertrain test` compiles every test into one program, where a class
      # opened in two files is one class (gen refuses that, and stops): the
      # scaffold's test class must not be another file's already, as
      # `scaffold health` would reopen `cybertrain new`'s HealthTest.
      # Raises InvalidArgument before anything is written; nil otherwise.
      def self.refuse_test_class_clash!(root, path, class_name)
        Dir.glob(File.join(root, "test/**/*.rb")).sort.each do |file|
          rel = file.delete_prefix("#{root}/")
          next if rel == path

          File.read(file).each_line do |line|
            text = line.chomp
            next unless text == "class #{class_name}" || text.start_with?("class #{class_name} ") || text.start_with?("class #{class_name};")

            message = "#{rel} already defines #{class_name}, the class of #{path}: every test runs in one program, " \
                      "so pick another name for the scaffold, or rename that test class"
            raise InvalidArgument, message
          end
        end
        nil
      end

      def self.record(created, root, path, content)
        created << path if Templates.write(root, path, content) == "create"
        nil
      end

      # What every generator that edits the routes asks of `root` first: the
      # path of its config/routes.rb, which exists and has the draw line.
      # Raises InvalidArgument otherwise.
      def self.require_routes!(root)
        routes_path = File.join(root, "config/routes.rb")
        unless File.exist?(routes_path)
          raise InvalidArgument, "#{routes_path} not found: run this inside a cybertrain app"
        end
        if draw_line(File.read(routes_path)).empty?
          raise InvalidArgument, "#{routes_path} has no `#{RAILS_DRAW_LINE}` line"
        end

        routes_path
      end

      # db/migrate/<timestamp>_create_posts.rb, or the existing
      # *_create_posts.rb when the scaffold already ran.
      def self.migration_path(root, res)
        migration_file(root, "_create_#{res.plural}.rb")
      end

      # db/migrate/<version><suffix> for a migration about to be written, or
      # the existing db/migrate/*<suffix> when the generator already ran.
      def self.migration_file(root, suffix)
        existing = Dir.glob(File.join(root, "db/migrate/*#{suffix}")).sort
        return "db/migrate/#{File.basename(existing[0])}" unless existing.empty?

        "db/migrate/#{next_version(root, timestamp)}#{suffix}"
      end

      # The version a new migration gets: stamp, unless db/migrate already
      # holds a version >= stamp (two scaffolds in the same second, or a
      # fixed CYBERTRAIN_TIMESTAMP), in which case the largest one + 1, the
      # way Rails does it. Versions must stay unique (schema_migrations keys
      # on them) and increasing (they order the migrations).
      def self.next_version(root, stamp)
        largest = 0
        Dir.glob(File.join(root, "db/migrate/*.rb")).each do |path|
          digits = leading_digits(File.basename(path))
          next if digits == ""

          v = digits.to_i
          largest = v if v > largest
        end
        return stamp if stamp.to_i > largest

        (largest + 1).to_s
      end

      def self.leading_digits(name)
        out = +""
        name.each_char do |ch|
          break unless ch >= "0" && ch <= "9"

          out << ch
        end
        out
      end

      def self.timestamp
        fixed = ENV["CYBERTRAIN_TIMESTAMP"]
        return fixed.to_s unless fixed.nil? || fixed == ""

        Time.now.utc.strftime("%Y%m%d%H%M%S")
      end

      # Inserts `  resources :posts` right after the routes' draw line
      # unless a `resources :posts` line is already there.
      def self.add_route(routes_path, plural)
        route = "resources :#{plural}"
        source = File.read(routes_path)
        lines = source.split("\n")
        present = false
        lines.each do |line|
          l = line.strip
          present = true if l == route || l.start_with?("#{route} ") || l.start_with?("#{route},")
        end
        if present
          puts "identical route #{route}"
          return false
        end

        raise InvalidArgument, "#{routes_path} has no `#{RAILS_DRAW_LINE}` line" if draw_line(source).empty?

        File.write(routes_path, SourceEdit.insert_after_line(source, draw_line(source), "  #{route}\n"))
        puts "route #{route}"
        true
      end
    end
  end
end
