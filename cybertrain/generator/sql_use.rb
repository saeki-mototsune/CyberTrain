require "cybertrain/generator/association_handle_emitter"
require "cybertrain/generator/query_rewrite"
require "cybertrain/generator/rails_errors"
require "cybertrain/generator/source_text"
require "cybertrain/ident"

module Cybertrain
  module Gen
    # What an application uses of SQL of its own (docs/design.md D278): the
    # files of the framework that hold it, which every other application is
    # built without, and the names its SELECTs give to what they work out.
    module SqlUse
      # `Post.connection`, `self.class.connection`, and `connection.execute`
      # in a class method.
      CONNECTED = /(?:\b(?:[A-Z]\w*|class|self)\.(?:connection|lease_connection|with_connection)\b(?!\s*=[^=]))|
                   (?:(?<![.\w@:$])connection\.(?:exec|select_|quote|insert|update|delete|transaction|active\?|adapter_name))/x

      # What cybertrain/arel gives to a piece of SQL, beside `Arel.sql`.
      BUILT = /\barel_table\b|\bArel\.star\b|\.(?:arel|exists)\b(?![?!])|
               \.(?:as|asc|desc|eq|not_eq|gt|gteq|lt|lteq|in|not_in|matches|does_not_match|between|not_between|lower|
               sum|count|average|minimum|maximum|and|or|not|nulls_first|nulls_last)\b/x

      # `COUNT(*) AS total`.
      SQL_NAME = /\bAS\s+["`]?([a-z_][a-z0-9_]*)\b/i
      # `.as("total")`, `.as(:total)`.
      ARE_NAME = /\.as\(?\s*[:"']([a-z_][a-z0-9_]*)\b/
      # `FROM posts AS p`, a name of a table.
      OF_TABLE = /\b(?:FROM|JOIN|,)\s+[\w."`]+\s+AS\s+["`]?\w+/i

      # What an application writes a SELECT of its own with.
      NAMING = ["Arel.", "arel_table", "find_by_sql"].freeze

      # `select("COUNT(*) AS total")`, before its arguments.
      SELECTS = /\b(?:re)?select(?=\(|[ ]+["'])/

      # The files of the framework that what the files hold needs.
      # @return [Array<String>]
      def self.framework_specs(sources)
        arel = sources.any? do |source|
          source.include?("arel_table") || (source.include?("Arel.") && source.match?(BUILT))
        end
        out = Array.new(0) { "" }
        out << "cybertrain/arel" if arel
        out << "cybertrain/association_handle" unless AssociationHandleEmitter.names_in(sources).empty?
        out << "cybertrain/raw_connection" if sources.any? { |source| connected?(source) }
        out
      end

      def self.connected?(source) = source.include?("connection") && source.match?(CONNECTED)

      # Tells the models what the application asks of them by these files.
      def self.mark(validated, sources)
        handled = AssociationHandleEmitter.names_in(sources)
        selects = sources.any? { |source| naming?(source) || named_in_select?(source) }
        validated.each do |model|
          model.assign_handled_names(handled)
          model.reads_selects! if selects
        end
        nil
      end

      # The text of each file gen/app.rb or a test loads.
      def self.sources(root)
        Dir.glob("#{root}/#{RailsErrors::LOADED}").sort.map { |path| RailsErrors.text_of(path) }
      end

      # The names the SELECTs of the application give to what is no column
      # and that it calls: `record.total`.
      # @return [Array<String>] sorted
      def self.selected_names(sources)
        out = Array.new(0) { "" }
        sources.each do |source|
          texts = naming?(source) ? [source] : select_texts(source)
          texts.each do |text|
            text.gsub(OF_TABLE, "").scan(SQL_NAME).each { |found| out << found[0].to_s }
          end
          next unless naming?(source)

          source.scan(ARE_NAME).each { |found| out << found[0].to_s }
        end
        out = out.uniq.sort.reject { |name| taken?(name) }
        return out if out.empty?

        called = Hash.new(false)
        sources.each { |source| source.scan(/\.([a-z_][a-z0-9_]*)\b/).each { |found| called[found[0].to_s] = true } }
        out.select { |name| called[name] }
      end

      def self.naming?(source) = NAMING.any? { |word| source.include?(word) }

      def self.named_in_select?(source) = select_texts(source).any? { |text| text.match?(SQL_NAME) }

      # What each `select(...)` of the file with SQL in it is given, a heredoc
      # with its lines.
      # @return [Array<String>]
      def self.select_texts(source)
        out = Array.new(0) { "" }
        return out unless source.include?("select") && source.match?(SQL_NAME)

        from = 0
        while (m = source[from, source.size - from].to_s.match(SELECTS))
          from += m.end(0)
          last = source[from, 1] == "(" ? QueryRewrite.after_brackets(source, from) : source.index("\n", from)
          last = source.size if last.nil?
          given = source[from, last - from].to_s
          tag = given.match(/<<[~-]?["']?([A-Z_]+)/)
          unless tag.nil?
            close = source.index(/^\s*#{tag[1]}\b/, last)
            given = source[from, close - from].to_s unless close.nil?
          end
          out << given if given.include?("\"") || given.include?("'") || !tag.nil?
        end
        out
      end

      # A name every model answers already, or a word of Ruby.
      def self.taken?(name) = Ident.shadowing_column?(name) || Ident.keyword?(name) || name == "id"

      # The methods by which a record answers them. A column, an association
      # or a method of the application's own of that name is the model's, and
      # so before these.
      def self.readers(names)
        return "" if names.empty?

        out = +"# What the application's own SELECTs name.\nclass Cybertrain::Model\n"
        names.each { |name| out << "  def #{name} = selected_cell__sql(\"#{name}\")\n" }
        out << "end\n"
        out
      end
    end
  end
end
