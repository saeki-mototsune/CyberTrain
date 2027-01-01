require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/model_callback_scan"

module Cybertrain
  module Gen
    # The abstract classes above an application's models (docs/design.md
    # D267): ApplicationRecord of app/models/application_record.rb, and any
    # class there with `self.abstract_class = true` or
    # `primary_abstract_class`. Each is a class of the program between
    # Cybertrain::Model and the models, loaded before gen/models/**, so its
    # methods are inherited and its callbacks and rules run as it declares
    # them (Model.inherit_declarations__callbacks). What gen writes a method
    # for (scopes, associations, the names of callbacks) it writes into each
    # model: ModelBases.merge adds what the class declares to the ModelInfo
    # of each class below it.
    module ModelBases
      # One method an abstract class defines: its name, "file:line", and
      # whether it is one of the class (`def self.x`, `class << self`).
      class BaseDef
        attr_reader :def_name, :def_place, :def_of_class, :def_text

        # def_text: what the line writes, `def x` or `attr_reader :x`.
        def initialize(def_name, def_place, def_of_class, def_text)
          @def_name = def_name
          @def_place = def_place
          @def_of_class = def_of_class
          @def_text = def_text
        end
      end

      DEF = /\A(?:(?:private|protected|public|private_class_method)[ (]\s*)?def\s+(self\.|[A-Z]\w*\.)?([A-Za-z_]\w*[?!=]?)/

      # A line that makes methods by the names it is given, and each name.
      NAMES = /\A(?:(?:private|protected|public)[ (]\s*)?(attr_accessor|attr_reader|attr_writer|attr|alias_method|define_method|delegate)\b(.*)/
      ALIAS = /\Aalias\s+:?([A-Za-z_]\w*[?!=]?)\s/

      # The one that is abstract by its name, and the framework's (its class
      # is in cybertrain/active_record.rb).
      APPLICATION = "ApplicationRecord"
      ACTIVE_RECORD = "ActiveRecord::Base"

      ABSTRACT_LINE = /\A(?:self\.)?(?:primary_abstract_class\s*(?:\(\s*\))?\z|abstract_class\s*=\s*true\b)/

      # What does nothing as the class loads, gen having written it into the
      # models, and cannot be compiled or run there: a scope's body calls what
      # only the models answer (`where`), and an application's validator is
      # loaded after the class: of `validates_with GoodnessValidator` its place
      # among the rules stays, `validates_with "GoodnessValidator"`.
      MODEL_ONLY = %w[scope validates_with].freeze

      # Calls about a second database, which no line of the model can give.
      DATABASES = %w[connects_to establish_connection connected_to].freeze

      # Whether the class of span (Unread.class_spans) is one.
      def self.abstract_span?(view, span)
        return true if span.span_name == APPLICATION

        i = span.span_first
        while i < span.span_last
          return true if view.codes[i].to_s.strip.match?(ABSTRACT_LINE)

          i += 1
        end
        false
      end

      # The infos of the abstract classes of dir's files, each after the one
      # it inherits from. `concerns`: those under dir.
      def self.scan_dir(dir, concerns)
        paths = Array.new(0) { "" }
        names = Array.new(0) { "" }
        above = Array.new(0) { "" }
        Dir.glob(dir + "/*.rb").sort.each do |path|
          source = SourceText.ruby_text(path)
          next unless source.include?("abstract_class") || path.end_with?("/application_record.rb")

          view = ModelScan.model_view(path, source)
          line = ModelScan.class_line_of(path, view, Array.new(0) { "" })
          Unread.class_spans(view).each do |span|
            next unless span.span_first == line && abstract_span?(view, span)

            paths << path
            names << span.span_name
            above << span.span_super
          end
        end
        infos = ModelBases.none
        until paths.empty?
          k = 0
          names.each_with_index { |_name, n| k = n if names.include?(above[k]) && !names.include?(above[n]) }
          info = ModelScan.scan_source(paths[k], SourceText.ruby_text(paths[k]), concerns, Array.new(0) { "" }, infos)
          unless info.nil?
            info.abstract!
            info.read_from(loaded(info))
            refuse_own_rules(info)
            infos << info
          end
          paths.delete_at(k)
          names.delete_at(k)
          above.delete_at(k)
        end
        infos
      end

      def self.none = Array.new(0) { ModelInfo.empty("", "", Array.new(0) { "" }) }

      # The abstract class called name; nil for none.
      def self.find(bases, name)
        bases.each { |b| return b if b.class_name == name }
        nil
      end

      # The file as the application loads it, without MODEL_ONLY's lines.
      def self.loaded(info)
        lift = info.lift
        text = DeclarationLines.without(info.file, lift.lift_text, MODEL_ONLY)
        return lift if text == lift.lift_text

        LiftResult.new(true, lift.lift_source, lift.lift_methods, text, lift.line_origins)
      end

      # Raises ModelScan::Error for a `validates :email, email: true` with a
      # key of the application's: the class is loaded before the models say
      # which keys there are.
      def self.refuse_own_rules(info)
        info.custom_validations.each do |v|
          next unless v.kind == :rule

          key = Inflector.underscore(v.name.delete_suffix("Validator"))
          raise ModelScan::Error, "#{info.place(v.line, v.name)}: validates ... #{key}: gen reads the key of an " \
                                  "application's validator in a model, not in a class above the models; write " \
                                  "validates_with #{v.name}, #{v.options}"
        end
        nil
      end

      # The abstract classes among infos, each after the one it inherits from.
      def self.parents_first(infos)
        out = ModelBases.none
        left = infos.select(&:abstract?)
        until left.empty?
          k = left.index { |info| left.none? { |other| other.class_name == info.model_base } }.to_i
          out << left[k]
          left.delete_at(k)
        end
        out
      end

      # Whether a model names ApplicationRecord and none of infos is it.
      def self.missing_application?(infos)
        infos.any? { |info| info.model_base == APPLICATION } && ModelBases.find(infos, APPLICATION).nil?
      end

      # The methods the abstract class info writes itself (its closures' too).
      def self.defs_of(info)
        out = no_defs
        return out if info.lift.lift_text == ""

        view = ModelScan.model_view(info.file, info.lift.lift_text)
        singleton = -1
        i = info.class_line
        while i < view.codes.size
          code = view.codes[i].to_s.strip
          i += 1
          indent = SourceText.indent_of(view.codes[i - 1].to_s)
          singleton = -1 if singleton >= 0 && indent <= singleton && SourceText.closing_end?(code)
          singleton = indent if code.start_with?("class << self") && !SourceText.one_line_block?(code)
          m = code.match(DEF)
          if m.nil?
            # `delegate :a,` goes on below.
            code = view.code_of(i - 1, view.statement_end(i - 1)) if code.match?(NAMES)
            named_on(code, "#{info.file}:#{i}", singleton >= 0).each { |d| out << d }
            next
          end
          of_class = singleton >= 0 || m[1].to_s != ""
          out << BaseDef.new(m[2].to_s, "#{info.file}:#{i}", of_class, "def #{"self." if of_class}#{m[2]}")
        end
        out
      end

      def self.no_defs = Array.new(0) { BaseDef.new("", "", false, "") }

      # The methods of a line that makes them without a `def`.
      def self.named_on(code, place, of_class)
        out = no_defs
        m = code.match(ALIAS)
        out << BaseDef.new(m[1].to_s, place, of_class, "alias #{m[1]}") unless m.nil?
        m = code.match(NAMES)
        return out if m.nil?

        macro = m[1].to_s
        # An option's name (`to:`) and its value are none.
        names = m[2].to_s.split(/\b[a-z_]+:\s/).first.to_s.scan(/:([A-Za-z_]\w*[?!=]?)/).map { |found| found[0].to_s }
        names = names.first(1) if macro == "alias_method" || macro == "define_method"
        prefix = macro == "delegate" ? delegate_prefix(m[2].to_s) : ""
        names = names.map { |name| "#{prefix}#{name}" }
        names.each do |name|
          written = "#{macro} :#{name.delete_prefix(prefix)}#{", prefix: #{prefix.delete_suffix("_")}" if prefix != ""}"
          out << BaseDef.new(name, place, of_class, written)
        end
        out
      end

      # What `prefix:` among a delegate's arguments puts before each name:
      # "owner_" for `to: :owner, prefix: true`.
      def self.delegate_prefix(args)
        m = args.match(/\bprefix:\s*:?(\w+)/)
        return "" if m.nil? || m[1] == "false" || m[1] == "nil"
        return "#{m[1]}_" unless m[1] == "true"

        to = args.match(/\bto:\s*:?(\w+)/)
        to.nil? ? "" : "#{to[1]}_"
      end

      # Whether base, or a class above it, includes the concern.
      def self.concern?(base, name) = base.concern_names.include?(name) || base.inherited_concerns.include?(name)

      # The concerns that the classes above a model include: an STI
      # subclass's models (D164), the abstract classes (ModelBases).
      def self.concerns_above(info, model_infos)
        names = info.inherited_concerns.dup
        parent = info.superclass
        while parent != ""
          found = model_infos.find { |other| other.class_name == parent }
          break if found.nil?

          found.concern_names.each { |name| names << name }
          found.inherited_concerns.each { |name| names << name }
          parent = found.superclass
        end
        names
      end

      # Whether a line of the class body asks for another database.
      def self.database_call?(line)
        DATABASES.include?(SourceText.word_at(line.delete_prefix("self."), 0))
      end

      def self.refuse_database(file, number, line)
        raise ModelScan::Error, "#{ControllerScan.app_path(file)}:#{number}: " \
                                "#{SourceText.word_at(line.delete_prefix("self."), 0)}: an application has one database, " \
                                "that of its environment; remove this line"
      end

      # Raises ModelScan::Error for a class method of info with the name of a
      # scope it inherits. Rails calls that method on a relation too, with the
      # relation's conditions; gen writes the scope into the relation, so
      # Post.newest and Post.all.newest would differ.
      def self.refuse_hidden_scope(info, scopes, base)
        return nil if scopes.empty?

        defs_of(info).each do |d|
          next unless d.def_of_class && scopes.any? { |sc| sc.name == d.def_name }

          line = 0
          scopes.each { |sc| line = sc.line if sc.name == d.def_name }
          raise ModelScan::Error, "#{d.def_place}: #{d.def_text}: #{base.class_name} has a scope of this name " \
                                  "(#{base.place(line, d.def_name)}), which a relation would still call; write scope " \
                                  ":#{d.def_name}, -> { ... }, or choose another name"
        end
        nil
      end

      # Adds what base (an abstract class, with what the classes above it
      # declare) has to info, a class below it, as declared before info's
      # own: a scope or an association info declares itself stays info's.
      def self.merge(info, base)
        taken = Array.new(0) { "" }
        info.scopes.each { |sc| taken << sc.name }
        scopes = base.scopes.reject { |sc| taken.include?(sc.name) }
        refuse_hidden_scope(info, scopes, base)
        info.scopes.each { |sc| scopes << sc }
        info.assign_scopes(scopes)

        taken = Array.new(0) { "" }
        info.associations.each { |a| taken << a.name }
        associations = base.associations.reject { |a| taken.include?(a.name) }
        info.associations.each { |a| associations << a }
        info.assign_associations(associations)

        validations = base.custom_validations.dup
        info.custom_validations.each { |v| validations << v }
        info.assign_custom_validations(validations)

        source = ModelCallbackSource.new
        source.merge_source(base.callback_source)
        source.merge_source(info.callback_source)
        info.assign_callback_source(source)

        info.take_base(base)
        info.take_declarations(base)
        nil
      end
    end
  end
end
