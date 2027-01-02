require "cybertrain/schema"
require "cybertrain/generator/inflector"
require "cybertrain/generator/model_naming"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # A class or module a file of app/models opens: its full name, the
    # modules and classes around it ("Feeds", "" for none), the superclass as
    # written and as Ruby finds it, and the table names it sets.
    class ModelPlace
      # place_kind: :module, :model (of a table of its own), :sti (a subclass
      # of a model), :abstract, :bare (a class without a superclass: a model
      # when the schema has its table) or :other.
      attr_reader :place_file, :place_line, :place_name, :place_around, :place_super, :place_kind,
                  :place_table, :place_prefix, :place_key, :place_key_line, :place_order, :place_order_line

      def initialize(place_file, place_line, place_name, place_around, place_super, place_module)
        @place_file = place_file
        @place_line = place_line
        @place_name = place_name
        @place_around = place_around
        @place_super = place_super
        @place_kind = place_module ? :module : :other
        @place_abstract = false
        @place_table = ""
        @place_prefix = ""
        @prefixed = false
        @place_key = ""
        @place_key_line = 0
        @place_order = ""
        @place_order_line = 0
      end

      def self.none = Array.new(0) { ModelPlace.new("", 0, "", "", "", false) }

      def module? = @place_kind == :module
      def nested? = @place_name.include?("::")
      def prefixed? = @prefixed
      def abstract_class? = @place_abstract

      # Whether it may be the class of a table. A class without a superclass is
      # one only outside every module, as applications of 0.6 wrote them.
      def tabled? = @place_kind == :model || (@place_kind == :bare && !nested?)

      def place_at = "#{@place_file}:#{@place_line}"

      def assign_kind(kind)
        @place_kind = kind
        nil
      end

      def assign_super(name)
        @place_super = name
        nil
      end

      def assign_table(name)
        @place_table = name
        nil
      end

      def assign_key(name, line)
        @place_key = name
        @place_key_line = line
        nil
      end

      def assign_order(name, line)
        @place_order = name
        @place_order_line = line
        nil
      end

      def assign_prefix(text)
        @place_prefix = text
        @prefixed = true
        nil
      end

      def abstract_class!
        @place_abstract = true
        nil
      end
    end

    # Which class of app/models reads which table (docs/design.md D276), as
    # Rails names them: `Account::Import` account_imports under a model
    # Account, `Feeds::Source` sources under a module, feeds_sources when the
    # module has `def self.table_name_prefix = "feeds_"`, and any class the
    # one its `self.table_name =` says. It reads the class lines alone, before
    # ModelScan reads what the classes declare, since most of gen asks for the
    # names of the models.
    module ModelPlaces
      BASES = ["ApplicationRecord", "Cybertrain::Model", "ActiveRecord::Base"].freeze

      OPENER = /\A(class|module)\s+((?:::)?[A-Z][\w:]*)/
      TABLE_NAME = /\A(?:self\.table_name\s*=(?![=~])|def\s+self\.table_name(?![\w?!]))/
      PREFIX = /\A(?:self\.table_name_prefix\s*=(?![=~])|def\s+self\.table_name_prefix(?!\w))/
      SUFFIX = /\A(?:self\.table_name_suffix\s*=(?![=~])|def\s+self\.table_name_suffix(?!\w))/
      PRIMARY_KEY = /\A(?:self\.primary_key\s*=(?![=~])|def\s+self\.primary_key(?![\w?!]))/
      ORDER_COLUMN = /\A(?:self\.implicit_order_column\s*=(?![=~])|def\s+self\.implicit_order_column(?![\w?!]))/
      LITERAL = /\A(?:"([^"#\\]*)"|'([^'\\]*)'|:([A-Za-z_]\w*)|:"([^"#\\]*)")(?:\.freeze)?\z/

      # The places of dir's files but its concerns, by file; a class written
      # in several files (or a module in each of its own) once a file.
      def self.scan_dir(dir)
        places = ModelPlace.none
        SourceText.ruby_files(dir).each do |path|
          next if path.start_with?("#{dir}/concerns/")

          source = SourceText.ruby_text(path)
          places_in(path, source).each { |place| places << place } if source.match?(/^\s*(?:class|module)\s/)
        end
        settle(places)
        places
      end

      # Those of one file, its superclasses as they are written.
      def self.places_in(path, source)
        places = ModelPlace.none
        view = view_of(path, source)
        open = ModelPlace.none
        indents = Array.new(0) { 0 }
        i = 0
        while i < view.codes.size
          raw = view.codes[i].to_s
          code = raw.strip
          i += 1
          next if code == ""

          indent = SourceText.indent_of(raw)
          while !indents.empty? && indents.last.to_i >= indent && SourceText.closing_end?(code)
            indents.pop
            open.pop
            code = ""
          end
          next if code == ""

          m = code.match(OPENER)
          unless m.nil?
            around = open.empty? ? "" : open.last.place_name
            name = m[2].to_s
            full = name.start_with?("::") || around == "" ? name.delete_prefix("::") : "#{around}::#{name}"
            parent = m[1].to_s == "class" ? superclass_of(code, name) : ""
            place = ModelPlace.new(path, i, full, around, parent, m[1].to_s == "module")
            places << place
            next if SourceText.one_line_block?(code)

            open << place
            indents << indent
            next
          end
          next if open.empty? || !direct?(indent, indents.last.to_i, view, open.last)

          read_line(view, i - 1, code, open.last)
        end
        places
      end

      # Whether the class is a model of a table: a :bare one, or a subclass of
      # one, when the schema has the table.
      def self.model?(place, places)
        return true if place.place_kind == :model || place.place_kind == :abstract
        return false unless place.place_kind == :bare || place.place_kind == :sti

        top = place
        while top.place_kind == :sti
          above = class_named(places, top.place_super)
          return false if above.nil?

          top = above
        end
        return true if top.place_kind == :model
        return false unless top.tabled?

        schema = Schema.current
        !schema.nil? && !schema.table(table_of(top, places)).nil?
      end

      # Whether a line of that indent stands in the class body itself, not in
      # a method or a block of it: as deep as the body's first line.
      def self.direct?(indent, outer, view, place)
        k = place.place_line
        while k < view.codes.size
          raw = view.codes[k].to_s
          return indent <= SourceText.indent_of(raw) && indent > outer unless raw.strip == ""

          k += 1
        end
        false
      end

      def self.superclass_of(code, name)
        rest = code.delete_prefix("class").lstrip
        rest = rest[name.size, rest.size - name.size].to_s.lstrip
        return "" unless rest.start_with?("<") && !rest.start_with?("<<")

        found = SourceText.constant_path_at(rest[1, rest.size - 1].to_s.lstrip)
        # `Struct.new(:a)`: a superclass with no name.
        found == "" ? "?" : found
      end

      def self.read_line(view, at, code, place)
        place.abstract_class! if code.match?(/\A(?:self\.)?(?:primary_abstract_class\b|abstract_class\s*=\s*true\b)/)
        if code.match?(TABLE_NAME)
          place.assign_table(text_set(view, at, place, "table_name"))
        elsif code.match?(PREFIX)
          place.assign_prefix(text_set(view, at, place, "table_name_prefix"))
        elsif code.match?(PRIMARY_KEY)
          place.assign_key(text_set(view, at, place, "primary_key"), at + 1)
        elsif code.match?(ORDER_COLUMN)
          place.assign_order(text_set(view, at, place, "implicit_order_column"), at + 1)
        elsif code.match?(SUFFIX)
          raise ArgumentError, "#{place.place_file}:#{at + 1}: gen reads no table_name_suffix; write the table in each " \
                               "model it is for: self.table_name = \"...\""
        end
        nil
      end

      # The String or Symbol that `self.x = "a"`, `def self.x = "a"` or a
      # `def self.x` of that one line gives.
      def self.text_set(view, at, place, what)
        line = view.lines[at].to_s.strip
        eq = line.index("=")
        value = eq.nil? ? "" : line[eq + 1, line.size - eq - 1].to_s.strip
        value = view.lines[at + 1].to_s.strip if eq.nil? && view.codes[at + 2].to_s.strip == "end"
        m = value.match(LITERAL)
        if m.nil?
          raise ArgumentError, "#{place.place_file}:#{at + 1}: #{what} of #{place.place_name}: gen needs the name to " \
                               "write the model's queries; write it as a String: self.#{what} = \"...\""
        end
        "#{m[1]}#{m[2]}#{m[3]}#{m[4]}"
      end

      def self.view_of(path, source) = SourceView.of(path, source)

      # Finds each superclass as Ruby does, and from it each class's kind.
      def self.settle(places)
        known = { "" => false }
        places.each { |place| known[place.place_name] = true }
        places.each do |place|
          next if place.module? || place.place_super == "" || place.place_super == "?"

          place.assign_super(constant_in(place.place_around, place.place_super, known))
        end
        places.each { |place| place.assign_kind(kind_of(place, places, Array.new(0) { "" })) unless place.module? }
        nil
      end

      # The full name of the constant `name` written inside `around`, one of
      # known, else as it is written.
      def self.constant_in(around, name, known)
        return name.delete_prefix("::") if name.start_with?("::")

        parts = around.split("::")
        until parts.empty?
          full = "#{parts.join("::")}::#{name}"
          return full if known.key?(full)

          parts.pop
        end
        name
      end

      def self.kind_of(place, places, seen)
        return :abstract if place.abstract_class? || place.place_name == "ApplicationRecord"
        return :model if BASES.include?(place.place_super)
        return :bare if place.place_super == ""
        return :other if seen.include?(place.place_name)

        above = class_named(places, place.place_super)
        return :other if above.nil?

        case kind_of(above, places, seen + [place.place_name])
        when :abstract then :model
        when :model, :sti then :sti
        when :bare then :sti
        else :other
        end
      end

      # The class line of `name` that says most: one with a superclass, else
      # the first.
      def self.class_named(places, name)
        found = nil
        places.each do |place|
          next if place.module? || place.place_name != name
          return place if place.place_super != ""

          found = place if found.nil?
        end
        found
      end

      # The table Rails gives the class.
      def self.table_of(place, places)
        return place.place_table if place.place_table != ""

        parts = place.place_name.split("::")
        own = Inflector.pluralize(Inflector.underscore(parts.pop.to_s))
        return "#{place.place_prefix}#{own}" if place.prefixed?
        return own if parts.empty?

        above = class_named(places, parts.join("::"))
        if !above.nil? && above.tabled? && !above.abstract_class?
          return "#{Inflector.singularize(table_of(above, places))}_#{own}"
        end
        until parts.empty?
          name = parts.join("::")
          places.each { |other| return "#{other.place_prefix}#{own}" if other.place_name == name && other.prefixed? }
          parts.pop
        end
        own
      end

      # The lines of gen/app.rb that open what the classes of app/models stand
      # in, before the first file is loaded: `module Feeds` of Feeds::Source,
      # written or not, as Rails' autoloader makes one of a directory.
      # `tabled`: the classes of gen/models.
      def self.modules_opened(places, tabled)
        out = Array.new(0) { "" }
        places.each do |place|
          outer_names(place.place_name).each do |name|
            next if out.include?(name) || tabled.include?(name)

            above = first_named(places, name)
            if above.nil?
              out << name if model?(place, places) || place.place_file.include?("/#{Inflector.underscore(name)}/")
            elsif above.module? && model?(place, places)
              out << name
            end
            out << name if !above.nil? && !above.module? && place.place_kind == :abstract && plain_class?(above)
          end
        end
        out.map { |name| "#{opener_of(places, name)} #{name}\nend\n" }
      end

      def self.opener_of(places, name)
        above = first_named(places, name)
        above.nil? || above.module? ? "module" : "class"
      end

      # The same of the classes that hold a model (`class Account <
      # ApplicationRecord` of Account::Import), after the abstract classes: a
      # generated file may be loaded before the one of the class around it.
      def self.classes_opened(places, tabled)
        out = Array.new(0) { "" }
        places.each do |place|
          next if !place.nested? || place.module? || !model?(place, places)

          outer_names(place.place_name).each { |name| open_class(places, tabled, name, place, out) }
        end
        out
      end

      def self.open_class(places, tabled, name, place, out)
        return nil if out.any? { |text| text.start_with?("class #{name} ") || text.start_with?("class #{name}\n") }

        above = class_named(places, name)
        if above.nil?
          out << "class #{name} < Cybertrain::Model\nend\n" if tabled.include?(name)
          return nil
        end
        if place.place_kind == :abstract && !plain_class?(above)
          raise ArgumentError, "#{place.place_at}: #{place.place_name} is an abstract class in the model #{name}, which is " \
                               "loaded after it; give it a module of its own"
        end
        parent = above.place_super
        if parent == ""
          out << (tabled.include?(name) ? "class #{name} < Cybertrain::Model\nend\n" : "class #{name}\nend\n")
          return nil
        end
        unless model?(above, places)
          raise ArgumentError, "#{place.place_at}: #{place.place_name} stands in #{name} (#{above.place_at}), a class of " \
                               "the application with a superclass, which is loaded after the models; move the model out of it"
        end
        # An STI subclass: what it inherits from, first.
        if above.place_kind == :sti
          (outer_names(parent) + [parent]).each { |other| open_class(places, tabled, other, above, out) }
        end
        out << "class #{name} < #{parent}\nend\n"
        nil
      end

      # The classes and modules that the body of the class `name` in file names
      # without what is around them, each as [what is around it, its name]:
      # those in the class, then those in the modules its file opens around it.
      def self.names_around(places, file, name)
        out = [["", ""]]
        out.clear
        own = places.find { |place| place.place_file == file && place.place_name == name }
        return out if own.nil?

        around = [name]
        around += (outer_names(own.place_around) + [own.place_around]).reverse unless own.place_around == ""
        around.each do |outer|
          places.each do |place|
            next unless place.place_name.start_with?("#{outer}::")

            last = place.place_name.delete_prefix("#{outer}::")
            out << [outer, last] unless last.include?("::") || out.any? { |pair| pair[1] == last }
          end
        end
        out
      end

      def self.plain_class?(place) = place.place_kind == :bare

      # "A", "A::B" of "A::B::C".
      def self.outer_names(name)
        parts = name.split("::")
        out = Array.new(0) { "" }
        k = 1
        while k < parts.size
          out << parts.first(k).join("::")
          k += 1
        end
        out
      end

      def self.first_named(places, name)
        places.each { |place| return place if place.place_name == name }
        nil
      end

      # Gives each table of the schema the class that reads it
      # (Schema::Table#model_class), which ModelNaming.class_of answers.
      # Raises ArgumentError for a table of two classes.
      def self.name_tables(definition, places)
        definition.tables.each { |table| table.assign_model_class("") }
        named = ModelPlace.none
        places.each do |place|
          next unless place.tabled?
          # Of a class written in several files, the line that says most.
          next if class_named(places, place.place_name) != place

          table = definition.table(table_of(place, places))
          next if table.nil?

          unless table.model_class == ""
            first = class_named(named, table.model_class)
            # A class that says nothing of a table gives way to one that does.
            next if place.place_kind == :bare && first.place_kind == :model

            unless first.place_kind == :bare && place.place_kind == :model
              raise ArgumentError, "#{place.place_at}: #{place.place_name} and #{first.place_name} (#{first.place_at}) are " \
                                   "both models of the table #{table.name}; gen writes one model a table, so keep one of them"
            end
          end
          table.assign_model_class(place.place_name)
          named << place
        end
        named.each do |place|
          table = definition.tables.find { |t| t.model_class == place.place_name }
          next if table.nil?

          give_key(table, place)
          give_order(table, place, places)
        end
        refuse_taken_names(definition, named)
        nil
      end

      # `self.primary_key =`: the key db/schema.rb gives the table, or a String
      # column of a table that has none. The database numbers no other
      # integer, and a new record would have no key.
      def self.give_key(table, place)
        return nil if place.place_key == "" || (!table.without_id? && place.place_key == table.key_name)

        at = "#{place.place_file}:#{place.place_key_line}: primary_key of #{place.place_name}: "
        column = table.column(place.place_key)
        raise ArgumentError, "#{at}no column #{table.name}.#{place.place_key}" if column.nil?
        unless table.without_id?
          raise ArgumentError, "#{at}the key of #{table.name} in db/schema.rb is #{table.key_name}; make " \
                               "#{column.name} the key there: create_table \"#{table.name}\", primary_key: \"#{column.name}\""
        end
        unless column.type == :string
          raise ArgumentError, "#{at}#{table.name}.#{column.name} is not a String, and the database gives a new row " \
                               "none; make it the key in db/schema.rb: create_table \"#{table.name}\", " \
                               "primary_key: \"#{column.name}\""
        end
        table.take_key(column)
      end

      # `self.implicit_order_column =`, the class's own or that of an abstract
      # class above, whose column a table may not have.
      def self.give_order(table, place, places)
        table.assign_implicit_order("")
        found = place
        while !found.nil? && found.place_order == "" && found.place_super != ""
          above = class_named(places, found.place_super)
          found = above.nil? || above.place_name == found.place_name ? nil : above
        end
        return nil if found.nil? || found.place_order == "" || found.place_order == table.key_name
        if table.column(found.place_order).nil?
          return nil unless found.place_name == place.place_name

          raise ArgumentError, "#{place.place_file}:#{place.place_order_line}: implicit_order_column of " \
                               "#{place.place_name}: no column #{table.name}.#{place.place_order}"
        end

        table.assign_implicit_order(found.place_order)
      end

      # A table without a class whose own name is the class of another table.
      def self.refuse_taken_names(definition, named)
        ModelNaming.modelled_tables(definition).each do |table|
          next unless table.model_class == ""

          name = ModelNaming.model_class_name(table.name)
          other = class_named(named, name)
          next if other.nil?

          raise ArgumentError, "#{other.place_at}: #{name} reads another table than #{table.name}, and gen writes a model " \
                               "for each table of db/schema.rb; give #{table.name} a class with " \
                               "self.table_name = \"#{table.name}\""
        end
        nil
      end
    end
  end
end
