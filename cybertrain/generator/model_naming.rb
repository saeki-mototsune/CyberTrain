require "cybertrain/schema"
require "cybertrain/generator/code_view"
require "cybertrain/generator/inflector"
require "cybertrain/generator/source_text"
require "cybertrain/ident"

module Cybertrain
  module Gen
    # The names a table and its columns carry in a generated model: the
    # class, the file, a column's reader and ivar. Both the semantic
    # validation (ModelValidation) and the emitter (ModelsEmitter, which
    # answers the same names by delegating here) spell them, so they live
    # below both.
    module ModelNaming
      # "posts" -> "Post"; "blog_posts" -> "BlogPost".
      def self.model_class_name(table)
        Inflector.camelize(Inflector.singularize(table.to_s))
      end

      # The class of a table: the one of app/models that reads it
      # (ModelPlaces.name_tables), else the one its name gives.
      def self.class_of(table)
        table.model_class == "" ? model_class_name(table.name) : table.model_class
      end

      # class_of the table of that name.
      def self.class_of_name(definition, name)
        table = definition.table(name)
        table.nil? ? model_class_name(name) : class_of(table)
      end

      # The model that `name`, written in the class `owner`, is: owner's
      # own (`Account::Import` of `Import` in Account), then one of what is
      # around it, else the name itself.
      def self.class_seen_from(definition, owner, name)
        return name.delete_prefix("::") if name.start_with?("::")

        outer = owner.split("::")
        until outer.empty?
          full = "#{outer.join("::")}::#{name}"
          return full if definition.tables.any? { |table| table.model_class == full }

          outer.pop
        end
        name
      end

      # The file of a table's model, under app/models and gen/models:
      # "post.rb", "account/import.rb" of Account::Import.
      def self.file_name(table)
        return Inflector.singularize(table.name) + ".rb" if table.model_class == ""

        Inflector.underscore(table.model_class) + ".rb"
      end

      # The generated lines of a model's body with each of `names` (and its
      # relation) from the top level, `::Export`: in `class Account`, which has
      # an Account::Export, Ruby reads Export as that.
      def self.from_top(source, names)
        return source if names.empty?

        codes = CodeView.of(source).codes
        out = +""
        source.each_line.with_index do |line, n|
          code = codes[n].to_s
          at = 0
          names_at(code, names).each do |found|
            out << line[at, found - at].to_s << "::"
            at = found
          end
          out << line[at, line.size - at].to_s
        end
        out
      end

      def self.names_at(code, names)
        out = Array.new(0) { 0 }
        i = 0
        while i < code.size
          word = SourceText.word_at(code, i)
          if word == ""
            i += 1
            next
          end
          before = i == 0 ? "" : code[i - 1, 1].to_s
          known = names.include?(word) || names.include?(word.delete_suffix("Relation"))
          out << i if known && (before == "" || !":.@$".include?(before))
          i += word.size
        end
        out
      end

      # The tables that get a model: every table but an `id: false` one (a
      # join table, or a table a dump found without an id primary key),
      # which is reached with DB.with.
      def self.modelled_tables(definition)
        definition.tables.reject { |t| t.without_id? || ModelNaming.framework_table?(t.name) }
      end

      # Rails' Active Storage tables (`active_storage_blobs` and the
      # others) and Action Text's: cybertrain/storage and
      # cybertrain/rich_text read and write them with their own SQL (D166,
      # D168), so gen writes no model for them, as Rails has none in app/.
      def self.framework_table?(name)
        name.start_with?("active_storage_") || name.start_with?("action_text_")
      end

      # The Ruby name a column's reader, writer and ivar carry: the column's
      # own name, except for Ident::RESERVED_COLUMN_NAMES and Ruby keywords
      # (Ident::RUBY_KEYWORDS), which take `<column>_column`. This is the one
      # place that decides it. A reader named `errors`, `save`, `hash` or
      # `to_ary` would shadow a method of Cybertrain::Model or Object that
      # the framework (or Ruby itself) calls on the record, and an ivar named
      # `@errors` / `@persisted` is one the Model owns; a keyword column
      # (`end`, `begin`, `class`) would need `def class` / `@class`, which is
      # not a shape worth supporting. All of them are renamed; everything
      # keyed by the column's SQL name (column_names, to_row, load_row,
      # params) stays keyed by it; read_attribute / write_attribute answer
      # both spellings (attribute_keys), so a template, which reaches a column
      # through read_attribute, can always use the Ruby name. The query API
      # (Relation#where / order / find_by, order_sql) does not: Relation is
      # built from a table name and knows no per-model rename table, and a
      # column is its SQL name there, so `Post.where(hash: 1)` is right and
      # `Post.where(hash_column: 1)` is "no such column". The Ruby name is the
      # reader, the writer, the constructor key and the template name only
      # (rename_note says so beside the accessor). An existing
      # schema must keep generating on upgrade, so such a column is renamed
      # rather than refused (`cybertrain generate scaffold` still refuses to
      # invent one).
      def self.reader_name(column_name)
        renamed?(column_name) ? column_name + "_column" : column_name
      end

      # The Ruby type a column's reader answers, as the refusal spells it
      # (Ident.reader_type: the Cast helper load_row reads it through,
      # ModelsEmitter.cast_for). The table of column names typed like a
      # framework method is Ident::FRAMEWORK_METHOD_TYPES, which the
      # scaffold reads too.
      def self.reader_type(column)
        Ident.reader_type(column.type, column.null)
      end

      # The type a column's reader must answer because a framework method has
      # its name (Ident::FRAMEWORK_METHOD_TYPES), "" for any other name.
      def self.framework_type(column_name)
        Ident.framework_type(column_name)
      end

      # Whether reader_name renames the column.
      def self.renamed?(column_name)
        Ident.reserved_column?(column_name) || Ident.keyword?(column_name)
      end

      # The ivar behind reader_name.
      def self.ivar_name(column_name)
        "@" + reader_name(column_name)
      end

      # Same note a column gets (emit_model_head) when the reader's name is an
      # Object method nothing in Cybertrain calls on a record: the association
      # keeps its name, the generated file says what it shadows.
      def self.shadow_note(what, name)
        "# NOTE: #{what} #{name.inspect} shadows Object##{name} on this model (nothing in " \
          "Cybertrain calls it on a record; Ident::SHADOWING_COLUMN_NAMES)"
      end

      # "sender_id" -> "sender"; a column without the suffix is its own stem.
      def self.column_stem(column)
        column.end_with?("_id") ? column[0, column.size - 3] : column
      end
    end
  end
end
