require "cybertrain/schema"
require "cybertrain/generator/closure_lift"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/model_callback_scan"

module Cybertrain
  module Gen
    # The closures of a model's declarations as methods (ClosureLift, whose
    # contract this fills in for a model; docs/design.md D267): the callback
    # macros take closures, blocks and callback objects, `validate` closures,
    # and every `if:` and `unless:` one. The application loads the rewritten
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
      AROUND = %w[around_save around_create around_update around_destroy].freeze
      VALIDATIONS = %w[validates validates_associated validates_with validates_each].freeze

      BROUGHT_IN = /^\s*(include|prepend|extend)[ (]\s*([A-Z:][\w:, ]*)/
      ABOVE = /^\s*class\s+[\w:]+\s*<\s*([A-Z:][\w:]*)/

      # A name gen gives a method it makes of a closure, which an application
      # may not use (the callback chain treats it as a closure's).
      RESERVED = /(?:before|after|around|validates?|skip|with)_[a-z_]*l\d+(?:_\d+)?__[a-z]/

      def self.lift_rules
        rules = ClosureLift.no_rules
        rules << LiftRule.new(ModelCallbackScan::NAMES - AROUND - [ModelCallbackScan::SKIP],
                              %w[* &self object if unless], :self)
        rules << LiftRule.new(AROUND, %w[* &self object if unless], :around)
        rules << LiftRule.new([ModelCallbackScan::SKIP], %w[if unless], :self)
        rules << LiftRule.new(["validate"], %w[* & if unless], :self)
        rules << LiftRule.new(VALIDATIONS, %w[if unless], :self, "", true)
        rules
      end

      # The file as the application loads it and the scans read it.
      # @param file [String]
      # @param source [String]
      # @return [LiftResult]
      # @raise [ArgumentError] "<file>:<line>: ..." for what cannot be lifted
      def self.lifted(file, source)
        path = ControllerScan.app_path(file)
        of_record = columns_of(source)
        of_class = Array.new(0) { "" }
        # Only a block with a parameter asks whose a name is.
        if source.include?("|")
          root = file[0, file.size - path.size].to_s
          add_names(root, path, source, of_record, of_class, [path])
        end
        key = "#{path}\n#{of_record.join(",")}\n#{of_class.join(",")}\n#{source}"
        found = @lifts[key]
        return found unless found.nil?

        source.lines.each_with_index do |line, n|
          next unless line.include?("__") && line.match?(RESERVED)

          raise ArgumentError, "#{path}:#{n + 1}: names like before_save_l3__post are gen's, for the methods it makes " \
                               "of blocks; choose another"
        end
        text = without_index_by(source)
        found = ClosureLift.lift(path, text, lift_rules, of_record, of_class)
        found = ClosureLift.with_methods(path, text, ClosureLift.no_methods) if text != source && !found.lift_changed?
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

      # The columns the records of the file's class have: those of the table
      # its name gives, of every table when there is none (a concern, an STI
      # subclass, another table_name).
      def self.columns_of(source)
        names = Array.new(0) { "" }
        schema = Schema.current
        return names if schema.nil?

        m = source.match(/^\s*class\s+([A-Z][\w:]*)/)
        own = m.nil? ? "" : Inflector.pluralize(Inflector.underscore(m[1].to_s.split("::").last.to_s))
        own = "" unless schema.tables.any? { |t| t.name == own }
        schema.tables.each do |t|
          next unless own == "" || t.name == own

          t.columns.each { |c| names << c.name }
        end
        names
      end

      # Adds the names that the concerns and the classes above the file `path`
      # give the record and the class. `seen`: the files read so far.
      def self.add_names(root, path, source, of_record, of_class, seen)
        source.each_line do |line|
          m = line.match(ABOVE)
          unless m.nil?
            found = file_of(root, path, m[1].to_s)
            add_file(root, found, of_record, of_class, seen) if found != "" && !seen.include?(found)
          end
          m = line.match(BROUGHT_IN)
          next if m.nil?

          m[2].to_s.split(",").each do |name|
            found = file_of(root, path, name.strip)
            next if found == "" || seen.include?(found)

            if m[1] == "extend"
              # The module's methods are the class's.
              seen << found
              ClosureLift.names_in(found, File.read("#{root}#{found}"), false).each { |n| of_class << n }
            else
              add_file(root, found, of_record, of_class, seen)
            end
          end
        end
        nil
      end

      def self.add_file(root, path, of_record, of_class, seen)
        seen << path
        source = File.read("#{root}#{path}")
        ClosureLift.names_in(path, source, false).each { |n| of_record << n }
        ClosureLift.names_in(path, source, true).each { |n| of_class << n }
        add_names(root, path, source, of_record, of_class, seen)
      end

      # The file under app/models of the constant `name` written in the file
      # `path`: looked up in the file's own class, then in the modules around
      # it; "" for none.
      def self.file_of(root, path, name)
        around = path.delete_prefix("app/models/").delete_prefix("concerns/").delete_suffix(".rb").split("/")
        around = Array.new(0) { "" } if name.start_with?("::")
        words = name.delete_prefix("::").split("::").map { |word| Inflector.underscore(word) }.join("/")
        return "" if words == ""

        loop do
          inner = (around + [words]).join("/")
          ["app/models/concerns/#{inner}.rb", "app/models/#{inner}.rb"].each do |found|
            return found if File.file?("#{root}#{found}")
          end
          return "" if around.empty?

          around.pop
        end
      end

      # What lifted answered, by the path and the source: the scans of one
      # run read a file several times.
      @lifts = { "" => ClosureLift.unchanged("") }
    end
  end
end
