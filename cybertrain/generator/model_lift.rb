require "cybertrain/schema"
require "cybertrain/generator/closure_lift"
require "cybertrain/generator/query_rewrite"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/model_naming"
require "cybertrain/generator/model_places"
require "cybertrain/generator/model_callback_scan"
require "cybertrain/generator/rule_scan"

module Cybertrain
  module Gen
    # The closures of a model's declarations as methods (ClosureLift, whose
    # contract this fills in for a model; docs/design.md D267): the callback
    # macros take closures, blocks and callback objects, `validate` and
    # `validates_each` closures, every `if:` and `unless:` one, and the options
    # of a rule that Rails asks each record for (`in:`, a limit, `message:`)
    # one, and a belongs_to's `default:`. The application loads the rewritten
    # copy (gen/lifted/models/**, for a concern gen/concerns/**), and
    # ModelScan and ConcernScan read it.
    #
    # The class's and the record's names come from the file, the concerns it
    # includes and the classes above it, found by their names as Rails finds
    # them (`Post::Expiry` in app/models/concerns/post/expiry.rb).
    #
    # A callback's block that does not need the record for `self` is left as
    # it is: `before_save { |post| post.slug = "x" }` gets the record at run
    # time without a method.
    module ModelLift
      # The names a file gives, by itself: given_record the methods of its
      # record, given_class those of its class. given_from: the constants its
      # class inherits from, includes and extends, in order, each after the
      # word for it in given_words ("<", "include", "prepend", "extend").
      class GivenNames
        # enum_record and enum_class: those its enums make.
        attr_reader :given_record, :given_class, :given_words, :given_from, :enum_record, :enum_class

        def initialize
          @given_record = Array.new(0) { "" }
          @given_class = Array.new(0) { "" }
          @given_words = Array.new(0) { "" }
          @given_from = Array.new(0) { "" }
          @enum_record = Array.new(0) { "" }
          @enum_class = Array.new(0) { "" }
        end
      end

      AROUND = %w[around_save around_create around_update around_destroy].freeze
      # The methods of every record (test/cruby/record_methods.rb compares them
      # with Cybertrain::Model's).
      RECORD_METHODS = %w[as_json assign_attributes attribute_changed? attribute_missing?
                          attribute_previously_changed? attributes cache_key
                          cache_key_with_version cache_version changed? changed_for_autosave? changes clone
                          decrement decrement! destroy destroy! destroyed? display dup eql? equal? errors extend
                          freeze frozen? generate_token_for has_changes_to_save? hash id
                          increment increment! inspect instance_of? instance_variable_get
                          instance_variable_set invalid? is_a? itself kind_of? lock! mark_for_destruction
                          marked_for_destruction? method methods model_name
                          new_record? nil? object_id persisted? public_send read_attribute
                          regenerate_secure_token reload respond_to? save save!
                          saved_change_to_attribute? saved_changes? send tap to_json to_param to_s toggle toggle! touch
                          unreadable_attribute?
                          update update! update_attribute update_column update_columns valid? validate!
                          validation_context will_save_change_to_attribute? with_lock write_attribute].freeze

      BROUGHT_IN = /^\s*(include|prepend|extend)[ (]\s*([A-Z:][\w:, ]*)/
      ABOVE = /^\s*class\s+[\w:]+\s*<\s*([A-Z:][\w:]*)/

      # A name gen gives a method it makes of a closure, which an application
      # may not use (the callback chain treats it as a closure's).
      RESERVED = /(?:before|after|around|validates?|generates|skip|with|belongs)_[a-z_]*l\d+(?:_\d+)?__[a-z]/

      # The files of the form objects (FormScan.find), whose records have no
      # columns, and whose callbacks are all called by name.
      def self.use_forms(paths)
        @form_paths = paths
        nil
      end

      def self.lift_rules(form = false)
        rules = ClosureLift.no_rules
        rules << LiftRule.new(%w[before_validation after_validation], %w[* & object if unless], :self) if form
        rules << LiftRule.new(ModelCallbackScan::NAMES - AROUND - [ModelCallbackScan::SKIP],
                              %w[* &self object if unless], :self)
        rules << LiftRule.new(AROUND, %w[* &self object if unless], :around)
        rules << LiftRule.new([ModelCallbackScan::SKIP], %w[if unless], :self)
        rules << LiftRule.new(["validate"], %w[* & if unless], :self)
        rules << LiftRule.new(%w[validates_associated validates_with], %w[if unless], :self, "", true)
        rules << LiftRule.new(["validates_each"], %w[& if unless], :each, "with", true)
        values = ["message"]
        RuleScan::OF.values.uniq.each do |name|
          options = RuleScan.lambda_options(name)
          options.each { |option| values << "#{name}.#{option}" }
          rules << LiftRule.new(RuleScan.macros_of(name), %w[if unless], :self, "", true, options)
        end
        rules << LiftRule.new(["validates", "validates!"], %w[if unless], :self, "", true, values)
        rules << LiftRule.new(["generates_token_for"], %w[&self], :self, "with", true)
        rules << LiftRule.new(["belongs_to"], %w[default], :self, "", true)
        rules
      end

      # The file as the application loads it and the scans read it.
      # @param file [String]
      # @param source [String]
      # @return [LiftResult]
      # @raise [ArgumentError] "<file>:<line>: ..." for what cannot be lifted
      def self.lifted(file, source)
        path = ControllerScan.app_path(file)
        written = source
        source = QueryRewrite.of(path, source)
        form = @form_paths.include?(file)
        of_record = form ? Array.new(0) { "" } : columns_of(source)
        of_class = Array.new(0) { "" }
        # Only a block with a parameter asks whose a name is, and an option's.
        if source.include?("|") || (source.include?("validates") && source.match?(/->|\blambda\b|\bproc\b/))
          root = file[0, file.size - path.size].to_s
          given = given_by(path, source)
          given.enum_record.each { |n| of_record << n }
          given.enum_class.each { |n| of_class << n }
          add_names(root, path, given, of_record, of_class, [path])
        end
        key = "#{form}#{path}\n#{of_record.join(",")}\n#{of_class.join(",")}\n#{source}"
        found = @lifts[key]
        return found unless found.nil?

        source.lines.each_with_index do |line, n|
          next unless line.include?("__") && line.match?(RESERVED)

          raise ArgumentError, "#{path}:#{n + 1}: names like before_save_l3__post are gen's, for the methods it makes " \
                               "of blocks; choose another"
        end
        text = without_index_by(source)
        text = FormScan.with_names(file, text) if form
        found = ClosureLift.lift(path, text, lift_rules(form), of_record, of_class, RECORD_METHODS)
        found = ClosureLift.with_methods(path, text, ClosureLift.no_methods) if text != written && !found.lift_changed?
        SourceView.of(path, found.lift_text).number_lines(found.line_origins) if found.lift_changed?
        @lifts[key] = found
        found
      end

      INDEXED = /\.index_(by|with)\s*(?:\(\s*&:(itself|to_s|to_sym)\s*\)|\s&:(itself|to_s|to_sym)\b)/

      # The file with ActiveSupport's `index_by(&:itself)`, which an enum's
      # labels are written with, as Array#to_h: Array has no such method here.
      # In an `enum` and the constants alone, whose value is a list.
      def self.without_index_by(source)
        return source unless source.include?(".index_")

        inside = false
        source.lines.map do |line|
          code = line.strip
          inside = code.match?(/\A(?:enum[ (]|[A-Z]\w*\s*=)/) unless inside && !code.match?(/\A(?:[a-z_]+[ (]:|def |end\b|\z)/)
          next line unless inside

          line.gsub(INDEXED) do |found|
            call = found.include?(":to_s") ? ".to_s" : ""
            call = ".to_sym" if found.include?(":to_sym")
            found.include?(".index_by") ? ".to_h { |x| [x#{call}, x] }" : ".to_h { |x| [x, x#{call}] }"
          end
        end.join
      end

      # The columns the records of the file's class have, and the associations
      # that the foreign keys give them: those of the table
      # its name gives, of every table when there is none (a concern, an STI
      # subclass, another table_name).
      def self.columns_of(source)
        names = Array.new(0) { "" }
        schema = Schema.current
        return names if schema.nil?

        own = ""
        place = ModelPlaces.places_in("", source).find { |other| !other.module? }
        schema.tables.each { |t| own = t.name if !place.nil? && ModelNaming.class_of(t) == place.place_name }
        schema.tables.each do |t|
          next unless own == "" || t.name == own

          t.columns.each { |c| names << c.name }
          add_references(schema, t, source, names)
        end
        names
      end

      # Adds the associations gen makes of the schema's foreign keys without a
      # declaration, on both sides, by the names ModelValidation gives them:
      # `order` for posts.order_id, `posts` for the order.
      def self.add_references(schema, table, source, names)
        table.foreign_keys.each do |fk|
          next if !fk.column.end_with?("_id") || names_key?(source, fk.column)

          stem = ModelNaming.column_stem(fk.column)
          names << (table.column(stem).nil? ? stem : "#{stem}_as_#{fk.column}")
        end
        schema.tables.each do |other|
          next if other.name == table.name || other.without_id?

          pointing = other.foreign_keys.select { |fk| fk.to_table == table.name }
          pointing.each do |fk|
            next if names_key?(source, fk.column)

            stem = "#{other.name}_as_#{ModelNaming.column_stem(fk.column)}"
            plain = pointing.size > 1 ? stem : other.name
            fallback = pointing.size > 1 ? "#{other.name}_as_#{fk.column}" : stem
            names << (table.column(plain).nil? ? plain : fallback)
          end
        end
        nil
      end

      # Whether an association of the file names the key itself, under a name
      # of its own.
      def self.names_key?(source, column) = source.match?(/\bforeign_key:\s*[:"']#{column}\b/)

      # Adds the names that the concerns and the classes above the file `path`
      # give the record and the class. `seen`: the files read so far.
      def self.add_names(root, path, given, of_record, of_class, seen)
        given.given_from.each_with_index do |name, k|
          found = file_of(root, path, name)
          next if found == "" || seen.include?(found)

          if given.given_words[k] == "extend"
            # The module's methods are the class's.
            seen << found
            given_by(found, SourceText.ruby_text("#{root}#{found}")).given_record.each { |n| of_class << n }
          else
            add_file(root, found, of_record, of_class, seen)
          end
        end
        nil
      end

      def self.add_file(root, path, of_record, of_class, seen)
        seen << path
        source = SourceText.ruby_text("#{root}#{path}")
        given = given_by(path, source)
        given.given_record.each { |n| of_record << n }
        given.given_class.each { |n| of_class << n }
        given.enum_record.each { |n| of_record << n }
        given.enum_class.each { |n| of_class << n }
        add_names(root, path, given, of_record, of_class, seen)
      end

      # Read once for a path and a text: every model that includes a concern
      # asks for the concern's.
      def self.given_by(path, source)
        key = "#{path}\n#{source}"
        found = @given[key]
        return found unless found.nil?

        found = GivenNames.new
        ClosureLift.names_in(path, source, false).each { |n| found.given_record << n }
        ClosureLift.names_in(path, source, true).each { |n| found.given_class << n }
        source.each_line { |line| add_from(found, line) }
        add_enums(path, source, found.enum_record, found.enum_class)
        @given[key] = found
        found
      end

      def self.add_from(given, line)
        m = line.match(ABOVE)
        unless m.nil?
          given.given_words << "<"
          given.given_from << m[1].to_s
        end
        m = line.match(BROUGHT_IN)
        return nil if m.nil?

        m[2].to_s.split(",").each do |name|
          given.given_words << m[1].to_s
          given.given_from << name.strip
        end
        nil
      end

      # Adds the methods the enums of a file make: the scopes and the plural are
      # the class's, `draft?` and `draft!` the record's. An enum that gen
      # cannot read is refused by the scan.
      def self.add_enums(path, source, of_record, of_class)
        return nil unless source.include?("enum")

        reader = LiteralReader.new(path, source, Array.new(0) { ["", ""] })
        DeclarationLines.of(path, without_index_by(source), ["enum"]).lines.each_with_index do |raw, n|
          line = raw.strip
          next unless EnumScan.enum_line?(line)

          info = enum_at(path, line, n + 1, reader)
          next if info.nil?

          EnumNames.enum_names_of(info).each do |name|
            mine = name.end_with?("?") || name.end_with?("!") || name.end_with?("_before_type_cast")
            mine ? of_record << name : of_class << name
          end
        end
        nil
      end

      def self.enum_at(path, line, lineno, reader)
        EnumScan.enum_parse(path, line, lineno, reader)
      rescue ModelScan::Error, ArgumentError
        nil
      end

      # The file under app/models of the constant `name` written in the file
      # `path`: looked up in the file's own class, then in the modules around
      # it; "" for none.
      def self.file_of(root, path, name)
        around = path.delete_prefix("app/models/").delete_prefix("app/forms/").delete_prefix("concerns/").delete_suffix(".rb").split("/")
        around = Array.new(0) { "" } if name.start_with?("::")
        words = name.delete_prefix("::").split("::").map { |word| Inflector.underscore(word) }.join("/")
        return "" if words == ""

        loop do
          inner = (around + [words]).join("/")
          ["app/models/concerns/#{inner}.rb", "app/models/#{inner}.rb", "app/forms/concerns/#{inner}.rb",
           "app/forms/#{inner}.rb"].each do |found|
            return found if File.file?("#{root}#{found}")
          end
          return "" if around.empty?

          around.pop
        end
      end

      # What lifted answered, by the path and the source: the scans of one
      # run read a file several times.
      @lifts = { "" => ClosureLift.unchanged("") }
      @given = { "" => GivenNames.new }
      @form_paths = Array.new(0) { "" }
    end
  end
end
