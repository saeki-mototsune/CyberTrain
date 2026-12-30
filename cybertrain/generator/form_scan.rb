require "cybertrain/generator/job_scan"
require "cybertrain/generator/literal_scan"
require "cybertrain/generator/model_callback_scan"
require "cybertrain/generator/model_lift"
require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # A class of the application that is a form object (docs/design.md D274):
    # it has `include ActiveModel::Model` or another of FormScan::MARKERS, or
    # inherits from one that has. form_marks are its own, short ("Model");
    # form_parent is the form above it, "" for none; form_scopes the keyword
    # of each module or class around it.
    class FormFile
      attr_reader :form_path, :form_name, :form_line, :form_marks, :form_mark_lines, :form_scopes, :form_parent

      def initialize(form_path, form_name, form_line, form_scopes)
        @form_path = form_path
        @form_name = form_name
        @form_line = form_line
        @form_scopes = form_scopes
        @form_marks = Array.new(0) { "" }
        @form_mark_lines = Array.new(0) { 0 }
        @form_parent = ""
      end

      def self.none = Array.new(0) { FormFile.new("", "", 0, Array.new(0) { "" }) }

      def add_mark(name, line)
        @form_marks << name
        @form_mark_lines << line
        nil
      end

      def under_form(name)
        @form_parent = name
        nil
      end
    end

    # The methods a form's class body gives its objects, by their names:
    # `readers` the public ones without a parameter, `writers` the public
    # `x=` without the sign, `form_methods` all of them.
    class FormNames
      # fields: the readers of attr_ lines. hidden_readers / hidden_writers:
      # the names that the class makes private or takes away, its own or those
      # of a form above it. gone_names: those it takes away (`undef_method`).
      # shown_names: those of a form above it that it makes public.
      attr_reader :readers, :writers, :fields, :form_methods, :hidden_readers, :hidden_writers, :gone_names,
                  :shown_names

      # strict: whether a line whose names gen cannot read is refused, with
      # its line; else the names are open.
      def initialize(strict = true)
        @strict = strict
        @alias_names = Array.new(0) { "" }
        @alias_targets = Array.new(0) { "" }
        @readers = Array.new(0) { "" }
        @writers = Array.new(0) { "" }
        @fields = Array.new(0) { "" }
        @form_methods = Array.new(0) { "" }
        @hidden_readers = Array.new(0) { "" }
        @hidden_writers = Array.new(0) { "" }
        @gone_names = Array.new(0) { "" }
        @shown_names = Array.new(0) { "" }
        # Those without a parameter, public or not.
        @plain = Array.new(0) { "" }
        @open = false
        @others = ModelCallbackSource.new
      end

      # Whether it may have methods gen cannot name.
      def open_names? = @open

      def open_names!
        @open = true
        nil
      end

      # The last line that defines a name or says who may call it counts.
      def add_reader(name, shown)
        note(name)
        @plain << name unless @plain.include?(name)
        return hide(name) unless shown

        @hidden_readers.delete(name)
        @readers << name unless @readers.include?(name)
        nil
      end

      def add_writer(name, shown)
        note("#{name}=")
        return hide("#{name}=") unless shown

        @hidden_writers.delete(name)
        @writers << name unless @writers.include?(name)
        nil
      end

      # A method that takes a parameter.
      def add_call(name)
        note(name)
        @plain.delete(name)
        @readers.delete(name)
        @fields.delete(name)
        nil
      end

      # The names of a line cannot be read.
      # @raise [ArgumentError] why
      def unreadable!(why)
        raise ArgumentError, why if @strict

        open_names!
      end

      # The methods without a parameter, public or not, whatever class above
      # they are read beside: an alias counts when its method is one of these
      # or of `others`.
      def plain_names(others)
        out = @plain.dup
        @alias_names.each_with_index do |name, k|
          next if out.include?(name) || !@form_methods.include?(name)

          of = @alias_targets[k].to_s
          out << name if out.include?(of) || others.include?(of)
        end
        out
      end

      def note_alias(name, of)
        note(name)
        @alias_names << name
        @alias_targets << of
        nil
      end

      def note(name)
        @gone_names.delete(name)
        @form_methods << name unless @form_methods.include?(name)
        nil
      end

      def add_field(name, shown)
        add_reader(name, shown)
        @fields << name if shown && !@fields.include?(name)
        nil
      end

      # `private :name` or `private :name=`.
      def hide(name)
        if name.end_with?("=")
          bare = name.delete_suffix("=")
          @writers.delete(bare)
          @hidden_writers << bare unless @hidden_writers.include?(bare)
        else
          @readers.delete(name)
          @fields.delete(name)
          @hidden_readers << name unless @hidden_readers.include?(name)
        end
        nil
      end

      # `public :name` or `public :name=`.
      def show(name)
        return add_writer(name.delete_suffix("="), true) if name.end_with?("=")
        return add_reader(name, true) if @plain.include?(name)

        @hidden_readers.delete(name)
        @shown_names << name unless @shown_names.include?(name)
        nil
      end

      def plain?(name) = @plain.include?(name)

      # `remove_method :name`: that of a form above it is left.
      def forget(name)
        @hidden_readers.delete(name)
        @hidden_writers.delete(name.delete_suffix("="))
        @readers.delete(name)
        @fields.delete(name)
        @writers.delete(name.delete_suffix("=")) if name.end_with?("=")
        @plain.delete(name)
        @form_methods.delete(name)
        nil
      end

      # Where ModelCallbackScan puts what `def_delegators` and its kin define;
      # note_others takes it from there.
      def others = @others

      def note_others
        @others.source_methods.each { |name| note(name) }
        open_names! if @others.open_source?
        nil
      end

      # `undef_method :name`.
      def take_away(name)
        hide(name)
        @plain.delete(name)
        @form_methods.delete(name)
        @gone_names << name unless @gone_names.include?(name)
        nil
      end
    end

    # Finds the form objects of app/models/** and app/forms/**, and reads the
    # names of one. What a form declares is read as a model's lines are
    # (ModelScan.scan_source).
    module FormScan
      # What makes a class a form object.
      MARKERS = %w[Model API Validations Attributes Validations::Callbacks].freeze
      LINE = /\A(include|extend|prepend)[\s(]\s*(.*)\z/
      NAMED = /(?<![\w:])(?:::)?ActiveModel::([A-Z][\w:]*)/
      # The folders whose files gen/app.rb loads, beside those of forms.
      LOADED = %w[controllers helpers components validators jobs mailers].freeze
      FOLDERS = %w[app/models app/forms].freeze
      BASES = ["ApplicationRecord", "Cybertrain::Model", "ActiveRecord::Base"].freeze

      # The form objects, each after the one it inherits from. None in an
      # application that defines ActiveModel::Model or another of the modules
      # itself: its classes stay as they are.
      # @raise [ArgumentError] "<file>:<line>: ..."
      def self.find(root)
        found = FormFile.none
        paths = marked_folders(root)
        return found if paths.empty? || own_modules?(root)

        classes = Array.new(0) { JobScan.empty_class }
        paths.each { |path| JobScan.class_definitions(path, SourceText.ruby_text(path)).each { |c| classes << c } }
        paths.each { |path| add_marked(root, path, classes, found) }
        return found if found.empty?

        add_subclasses(root, classes, found)
        check_files(root, found)
        parents_first(found)
      end

      # The files of the two folders, none when no file names a marker.
      def self.marked_folders(root)
        paths = Array.new(0) { "" }
        FOLDERS.each { |dir| SourceText.ruby_files("#{root}/#{dir}").each { |path| paths << path } }
        return paths if paths.any? { |path| marks_in?(SourceText.ruby_text(path)) }

        Array.new(0) { "" }
      end

      def self.marks_in?(source) = source.include?("ActiveModel::") && !marks(source).empty?

      def self.marks(source)
        names = Array.new(0) { "" }
        source.scan(NAMED) { |found| names << found[0].to_s if MARKERS.include?(found[0].to_s) }
        names
      end

      # Whether the application defines one of the modules.
      def self.own_modules?(root)
        short = MARKERS.map { |name| name.split("::").last.to_s }.uniq.join("|")
        nested = /^\s*module\s+(?:#{short})\b/
        full = /(?:^\s*module\s+(?:::)?ActiveModel::(?:#{short})\b|ActiveModel::(?:#{short})\s*=(?!=))/
        Dir.glob("#{root}/{app,config,lib}/**/*.rb").any? do |path|
          source = File.file?(path) ? SourceText.ruby_text(path) : ""
          next false unless source.include?("ActiveModel")

          source.match?(full) || (source.match?(/^\s*module\s+(?:::)?ActiveModel\s*$/) && source.match?(nested))
        end
      end

      # Adds the classes of a file that have a marker.
      def self.add_marked(root, path, classes, found)
        source = SourceText.ruby_text(path)
        return nil unless marks_in?(source)

        view = SourceView.of(path, source)
        own = classes.select { |c| c.defined_file == path }
        each_mark(view) do |name, line|
          around = class_around(view, own, line)
          if around.nil?
            raise ArgumentError, "#{path}:#{line}: write include ActiveModel::#{name} in the class itself, where gen " \
                                 "reads it"
          end
          next if model?(around, classes)

          form = found.find { |f| f.form_name == around.defined_name }
          if form.nil?
            form = FormFile.new(path, around.defined_name, around.defined_line, around.defined_scopes)
            found << form
          elsif form.form_path != path
            raise ArgumentError, "#{path}:#{around.defined_line}: #{form.form_name} is a form object of " \
                                 "#{form.form_path.delete_prefix("#{root}/")} already; keep one of them"
          end
          form.add_mark(name, line)
        end
        nil
      end

      # Yields each marker of an `include` line, and its line.
      def self.each_mark(view)
        i = 0
        while i < view.codes.size
          code = view.codes[i].to_s.strip
          at = i
          i += 1
          next unless code.match?(LINE)

          view.code_of(at, view.statement_end(at)).scan(NAMED) do |m|
            yield m[0].to_s, at + 1 if MARKERS.include?(m[0].to_s)
          end
        end
        nil
      end

      # The innermost of the classes whose body holds the line; nil for none.
      def self.class_around(view, classes, line)
        found = nil
        classes.each do |c|
          next if c.defined_line >= line || c.defined_one_line

          found = c if line <= ModelCallbackScan.closing_line(view, c.defined_line)
        end
        found
      end

      # Whether the class is a model: Rails' models have the modules already.
      def self.model?(definition, classes)
        seen = Array.new(0) { "" }
        c = definition
        until c.nil? || seen.include?(c.defined_name)
          parent = c.defined_super.delete_prefix("::")
          return true if BASES.include?(parent)

          seen << c.defined_name
          c = parent_of(c, classes)
        end
        false
      end

      # The class that the superclass of `definition` names, looked up as Ruby
      # does; nil for one that is not among them.
      def self.parent_of(definition, classes)
        written = definition.defined_super
        return nil if written == ""
        return classes.find { |c| c.defined_name == written.delete_prefix("::") } if written.start_with?("::")

        around = definition.defined_name.split("::")
        around.pop
        loop do
          name = (around + [written]).join("::")
          found = classes.find { |c| c.defined_name == name && !c.equal?(definition) }
          return found unless found.nil?
          return nil if around.empty?

          around.pop
        end
      end

      # Adds the classes that inherit from a form.
      def self.add_subclasses(root, classes, found)
        before = -1
        while before < found.size
          before = found.size
          classes.each do |c|
            parent = parent_of(c, classes)
            next if parent.nil? || found.none? { |f| f.form_name == parent.defined_name }

            form = found.find { |f| f.form_name == c.defined_name }
            if form.nil?
              form = FormFile.new(c.defined_file, c.defined_name, c.defined_line, c.defined_scopes)
              found << form
            end
            form.under_form(parent.defined_name)
          end
        end
        found.each do |form|
          c = classes.find { |d| d.defined_name == form.form_name && d.defined_file == form.form_path }
          next if c.nil? || c.defined_super == "" || form.form_parent != ""

          raise ArgumentError, "#{form.form_path}:#{form.form_line}: gen reads a form object without a superclass, or " \
                               "with a form object as its superclass; #{c.defined_super} is none"
        end
        nil
      end

      # Raises for a form that is not the class its file is named after.
      def self.check_files(root, found)
        found.each do |form|
          view = SourceView.of(form.form_path, SourceText.ruby_text(form.form_path))
          next if ModelScan.class_line_of(form.form_path, view, Array.new(0) { "" }) == form.form_line

          folder = form.form_path.start_with?("#{root}/app/forms/") ? "app/forms" : "app/models"
          place = "#{folder}/#{Inflector.underscore(form.form_name)}.rb"
          if form.form_path == "#{root}/#{place}"
            raise ArgumentError, "#{form.form_path}:#{form.form_line}: gen reads no form object in the body of another " \
                                 "class; write class #{form.form_name} outside of it, as the file's one class"
          end
          raise ArgumentError, "#{form.form_path}:#{form.form_line}: gen reads one form object a file, which has its " \
                               "name; move #{form.form_name} to #{place}"
        end
        nil
      end

      def self.parents_first(found)
        out = FormFile.none
        until out.size == found.size
          before = out.size
          found.each do |form|
            next if out.include?(form)

            waits = found.any? do |f|
              !out.include?(f) && (f.form_name == form.form_parent || form.form_name.start_with?("#{f.form_name}::"))
            end
            out << form unless waits
          end
          break if out.size == before
        end
        out
      end

      # The keyword each module or class around the form is opened with, "class"
      # where the application has a class of that name.
      # @param models [Array<String>] the classes of gen/models
      def self.keywords(root, form, all, models)
        parts = form.form_name.split("::")
        parts.pop
        out = Array.new(0) { "" }
        return out if parts.empty?

        classes = Array.new(0) { JobScan.empty_class }
        FOLDERS.each do |dir|
          SourceText.ruby_files("#{root}/#{dir}").each do |path|
            JobScan.class_definitions(path, SourceText.ruby_text(path)).each { |c| classes << c }
          end
        end
        parts.each_with_index do |_part, k|
          name = parts[0, k + 1].to_a.join("::")
          known = models.include?(name) || all.any? { |f| f.form_name == name }
          owner = classes.find { |c| c.defined_name == name }
          if !known && !owner.nil? && owner.defined_super != ""
            raise ArgumentError, "#{form.form_path}:#{form.form_line}: gen cannot open #{name}, which inherits from " \
                                 "#{owner.defined_super}, before its file; name the form object in a module"
          end
          out << (known || !owner.nil? ? "class" : "module")
        end
        out
      end

      # The forms above the form, the topmost first.
      def self.above(form, all)
        out = FormFile.none
        name = form.form_parent
        until name == ""
          parent = all.find { |f| f.form_name == name }
          break if parent.nil?

          out.unshift(parent)
          name = parent.form_parent
        end
        out
      end

      # What is written about the classes with a marker, or below a form
      # object, that no form is made of: in a file that the application loads,
      # a refusal; in any other, a line of the answer.
      # @return [Array<String>] warnings
      # @raise [ArgumentError] "<file>:<line>: ..."
      def self.elsewhere(root)
        out = Array.new(0) { "" }
        files = Dir.glob("#{root}/{app,bin,config,db,lib,test}/**/*.{rb,rake}").sort.reject do |path|
          FOLDERS.any? { |dir| path.start_with?("#{root}/#{dir}/") } || !File.file?(path)
        end
        marked = files.select { |path| marks_in?(SourceText.ruby_text(path)) }
        forms = find(root)
        return out if (marked.empty? && forms.empty?) || own_modules?(root)

        marked.each do |path|
          each_mark(SourceView.of(path, SourceText.ruby_text(path))) do |name, line|
            tell(root, path, out, "#{path}:#{line}: gen makes a form object of a class with ActiveModel::#{name} in " \
                                  "app/forms or app/models alone, and this one would validate nothing; move its file " \
                                  "there")
          end
        end
        below_elsewhere(root, files, forms, out) unless forms.empty?
        out
      end

      # @raise [ArgumentError] `what`, about a file that the application loads
      def self.tell(root, path, out, what)
        raise ArgumentError, what if loaded?(root, path)

        out << what unless out.any? { |text| text.start_with?("#{path}:") }
        nil
      end

      # The same about the classes that inherit from a form object: those of
      # the files outside of the folders of forms, and those that `Class.new`
      # makes anywhere.
      def self.below_elsewhere(root, files, forms, out)
        inside = Array.new(0) { "" }
        FOLDERS.each { |dir| SourceText.ruby_files("#{root}/#{dir}").each { |path| inside << path } }
        classes = Array.new(0) { JobScan.empty_class }
        (inside + files).each do |path|
          source = SourceText.ruby_text(path)
          JobScan.class_definitions(path, source).each { |c| classes << c } if source.include?("class ")
        end
        names = forms.map { |form| form.form_name }
        classes.each do |c|
          next unless files.include?(c.defined_file) && under?(c, names, classes)

          tell(root, c.defined_file, out,
               "#{c.defined_file}:#{c.defined_line}: gen makes a form object of a class below another one in app/forms " \
               "or app/models alone, and the rules of #{c.defined_name} would not run; move it to a file there")
        end
        (inside + files).each do |path|
          source = SourceText.ruby_text(path)
          next unless source.include?("Class.new")

          view = SourceView.of(path, source)
          view.codes.each_with_index do |code, n|
            code.to_s.scan(MADE) do |m|
              name = m[0].to_s
              next unless named?(name, name_around(view, n), names, classes)

              what = "#{path}:#{n + 1}: gen makes no form object of Class.new(#{name}), whose rules would not run; " \
                     "write class X < #{name} in a file of its own in app/forms"
              raise ArgumentError, what if inside.include?(path)

              tell(root, path, out, what)
            end
          end
        end
        nil
      end

      # `Class.new(SignupForm)`
      MADE = /\bClass\.new[\s(]\s*((?:::)?[A-Z][\w:]*)/

      # Whether one of the classes above `definition` is a form.
      def self.under?(definition, names, classes)
        seen = Array.new(0) { "" }
        c = definition
        until c.nil? || seen.include?(c.defined_name)
          seen << c.defined_name
          c = parent_of(c, classes)
          return true if !c.nil? && names.include?(c.defined_name)
        end
        false
      end

      # The full name of the module or class whose body holds the line of
      # index n, "" at the top.
      def self.name_around(view, n)
        parts = Array.new(0) { "" }
        view.codes.each_with_index do |code, k|
          break if k >= n

          m = code.to_s.strip.match(/\A(?:class|module)\s+(?:::)?([A-Z][\w:]*)/)
          next if m.nil? || SourceText.one_line_block?(code.to_s.strip)

          parts << m[1].to_s if n < ModelCallbackScan.closing_line(view, k + 1)
        end
        parts.join("::")
      end

      # Whether `written`, in the module or class `around`, is a form or below one.
      def self.named?(written, around, names, classes)
        here = around.split("::")
        here = Array.new(0) { "" } if written.start_with?("::")
        bare = written.delete_prefix("::")
        loop do
          name = (here + [bare]).join("::")
          found = classes.find { |c| c.defined_name == name }
          return names.include?(name) || under?(found, names, classes) unless found.nil?
          return false if here.empty?

          here.pop
        end
      end

      def self.loaded?(root, path)
        return true if LOADED.any? { |dir| path.start_with?("#{root}/app/#{dir}/") }
        return true if path.start_with?("#{root}/bin/") || path == "#{root}/db/seeds.rb" || path.end_with?(".rake")
        # A test that cannot run is told of, as gen does with the others.
        return false if path.start_with?("#{root}/test/")

        base = File.basename(path, ".rb")
        named = %r{["'/]#{Regexp.escape(base)}(?:\.rb)?["']}
        Dir.glob("#{root}/{app,bin,config,lib,test}/**/*.rb").any? do |other|
          source = File.file?(other) ? SourceText.ruby_text(other) : ""
          source.include?(base) && source.lines.any? { |l| l.strip.start_with?("require") && l.match?(named) }
        end
      end

      # Whether gen/app.rb loads app/forms: once a class there is a form.
      def self.forms_folder?(root, forms) = forms.any? { |f| f.form_path.start_with?("#{root}/app/forms/") }

      # The concerns that a model or a form object may include: those of
      # app/models, and of app/forms once that folder is loaded.
      def self.concerns(root)
        forms = find(root)
        dirs = ["#{root}/app/models"]
        dirs << "#{root}/app/forms" if forms_folder?(root, forms)
        ConcernScan.scan_dirs(dirs, forms.map { |form| form.form_path })
      end

      # --- the names of one form ------------------------------------------------

      WORDS = %w[attr_accessor attr_reader attr_writer attr alias_method define_method delegate].freeze
      # What takes a method away.
      TAKES = %w[undef undef_method remove_method].freeze
      # A block whose methods are another class's.
      HOLDS = /\b(?:Struct|Data|Class|Module)\.(?:new|define)\b/
      HIDDEN = /\A(private|protected|public)(?:[\s(]+(.*))?\z/
      MAKES = /(?<![.:\w])(define_method|attr_accessor|attr_reader|attr_writer|class_eval|instance_variable_set)\b/

      LISTING = /\A(?:(?:private|protected|public)[\s(]+)?(attr_accessor|attr_reader|attr_writer|validates\w*)[\s(]/
      SPLAT = /\A\*[A-Z][\w:]*(?![\w(\[.])/

      # The file with the names of a constant (`attr_accessor(*KEYS)`,
      # `validates(*KEYS, presence: true)`) written out: Spinel reads the
      # attr_ lines, gen the others. The constant is a list of literals in the
      # same file; a line of another one is refused.
      def self.with_names(file, source)
        return source unless source.match?(/^\s*[a-z_ (]*(?:attr_|validates)\w*[ (]+.*\*/)

        view = SourceView.of(file, source)
        reader = LiteralReader.new(file, source, Array.new(0) { ["", ""] })
        lines = source.lines
        i = 0
        while i < lines.size
          stop = view.statement_end(i)
          m = view.code_of(i, stop).match(LISTING)
          write_names(lines, view, i, stop, m[1].to_s, reader, file) unless m.nil?
          i = stop + 1
        end
        lines.join
      end

      # Writes out the constants among the names of one line, those before its
      # first option: `in: [*KINDS]` is no list of names.
      def self.write_names(lines, view, first, stop, word, reader, file)
        at = view.codes[first].to_s.index(word).to_i + word.size
        at += 1 if view.codes[first].to_s[at, 1] == "("
        depth = 0
        starts = true
        n = first
        while n <= stop
          code = view.codes[n].to_s.chomp
          raw = lines[n].to_s
          out = +""
          out << raw[0, at].to_s
          k = at
          while k < code.size
            ch = code[k, 1].to_s
            if starts && ch != " " && ch != "\t" && ch != "\\"
              rest = raw[k, raw.size].to_s
              if ModelCallbackScan.option_key(rest) != ""
                lines[n] = "#{out}#{rest}"
                return nil
              end
              starts = false
              splat = code[k, code.size].to_s.match(SPLAT)
              unless splat.nil?
                out << names_of_list(reader, word, splat[0].to_s, "#{file}:#{n + 1}")
                k += splat[0].to_s.size
                next
              end
            end
            depth += 1 if ch == "(" || ch == "[" || ch == "{"
            depth -= 1 if ch == ")" || ch == "]" || ch == "}"
            if depth < 0
              lines[n] = "#{out}#{raw[k, raw.size]}"
              return nil
            end
            starts = true if ch == "," && depth.zero?
            out << raw[k, 1].to_s
            k += 1
          end
          at = 0
          lines[n] = "#{out}#{raw[k, raw.size]}"
          n += 1
        end
        nil
      end

      # ":one, :two" of "*KEYS".
      def self.names_of_list(reader, word, splat, place)
        value = reader.value_in(splat[1, splat.size].to_s)
        if value.nil? || value.literal_kind != :list || value.literal_items.any? { |item| !item.names? }
          raise ArgumentError, "#{place}: gen cannot read the names of #{word} #{splat}: write them in the line, or in a " \
                               "constant of the class (KEYS = %i[one two])"
        end
        value.literal_items.map { |item| ":#{item.literal_text}" }.join(", ")
      end

      # `source`: the file as gen loads it (ModelLift), first: the class's
      # line (1-based).
      def self.names_of(file, source, first, strict = true)
        view = SourceView.of(file, source)
        out = FormNames.new(strict)
        last = ModelCallbackScan.closing_line(view, first) - 1
        shown = true
        i = first
        while i < last
          stop = view.statement_end(i)
          code = view.code_of(i, stop)
          text = view.text_of(i, stop)
          m = code.match(HIDDEN)
          visible = shown
          unless m.nil?
            rest = m[2].to_s.strip
            visible = m[1] == "public"
            if rest == ""
              shown = visible
              i = stop + 1
              next
            end
            from = code.index(rest).to_i
            unless rest.start_with?("def ") || WORDS.include?(SourceText.word_at(rest, 0))
              name_visibility(out, text[from, text.size].to_s, visible)
              i = stop + 1
              next
            end
            code = rest
            text = text[from, rest.size].to_s
          end
          i = read_statement(out, view, i, stop, code, text, visible, file)
        end
        out
      end

      # Reads one statement; answers the index after it.
      def self.read_statement(out, view, i, stop, code, text, visible, file)
        word = SourceText.word_at(code, 0)
        if code.start_with?("def ")
          add_def(out, code, visible)
          # `def a = 1; def b = 2`
          code.scan(/;\s*(def\s[^;]*)/) { |found| add_def(out, found[0].to_s, visible) }
          return stop + 1 unless SourceText.def_opens_body?(code)

          return ModelCallbackScan.closing_line(view, i + 1)
        end
        if WORDS.include?(word)
          add_word(out, word, text, code, visible, "#{file}:#{i + 1}")
        elsif word == "alias"
          m = code.match(/\Aalias\s+:?(\S+)\s+:?(\S+)/)
          add_alias(out, m[1].to_s, m[2].to_s, visible) unless m.nil?
        elsif TAKES.include?(word)
          names = method_names(text[word.size, text.size].to_s.strip.delete_prefix("(").delete_suffix(")"))
          names.each { |name| word == "remove_method" ? out.forget(name) : out.take_away(name) }
        elsif ModelCallbackScan::NAMING_CALLS.include?(word)
          ModelCallbackScan.note_named_methods(out.others, word, ModelCallbackScan.call_arguments(view, i, word))
          out.note_others
        elsif !SourceText.opens_block?(code) && !code.match?(HOLDS)
          made = code.match(MAKES)
          out.unreadable!(unread("#{file}:#{i + 1}", made[1].to_s)) unless made.nil?
        end
        return stop + 1 unless opens?(view, stop)

        last = braces_end(view, i, stop)
        last = ModelCallbackScan.closing_line(view, stop + 1) if last.zero?
        unless SourceText.opens_block?(code) || word == "define_method" || code.match?(HOLDS)
          k = i
          while k < last
            made = view.codes[k].to_s.match(MAKES)
            out.unreadable!(unread("#{file}:#{k + 1}", made[1].to_s)) unless made.nil?

            k += 1
          end
        end
        last
      end

      # The lines of the file with the bodies of the form's own classes and
      # modules blank, those of `Struct.new(...) do` too: what stands in them
      # is not the form's. `class << self` stays. first: the class's line.
      def self.own_codes(file, source, first)
        view = SourceView.of(file, source)
        out = view.codes.map { |code| code.to_s }
        last = ModelCallbackScan.closing_line(view, first) - 1
        i = first
        while i < last
          stop = view.statement_end(i)
          code = view.code_of(i, stop)
          inner = SourceText.opens_block?(code) && !code.match?(/\Aclass\s*<</)
          unless inner || code.match?(HOLDS)
            i += 1
            next
          end
          upto = stop + 1
          if opens?(view, stop)
            upto = braces_end(view, i, stop)
            upto = ModelCallbackScan.closing_line(view, stop + 1) if upto.zero?
          end
          k = i
          while k < upto
            kept = k <= stop && !inner ? out[k].to_s.sub(/(?:\{|\bdo\b).*/, "") : ""
            out[k] = kept
            k += 1
          end
          i = upto
        end
        out
      end

      # The line (1-based) that closes the braces lines i to stop leave open; 0
      # when they leave none.
      def self.braces_end(view, i, stop)
        depth = 0
        n = i
        while n < view.codes.size
          code = view.codes[n].to_s
          depth += code.count("{") - code.count("}")
          return 0 if n == stop && depth <= 0
          return n + 1 if n > stop && depth <= 0

          n += 1
        end
        0
      end

      def self.unread(place, word)
        "#{place}: gen cannot read the names #{word} gets here; write each method out (attr_accessor :one, :two)"
      end

      # Whether the line leaves a block or a class open.
      def self.opens?(view, i)
        code = view.codes[i].to_s.strip
        return !SourceText.one_line_block?(code) if SourceText.opens_block?(code)

        code.match?(/(?:\bdo|\{)\s*(?:\|[^|]*\|)?\s*\z/) || code.match?(/\A(?:if|unless|case|begin|while)(?:\s|\z)/)
      end

      def self.add_def(out, code, visible)
        m = code.match(/\Adef\s+([a-zA-Z_]\w*[?!=]?|[^\s\w(]+)\s*(\(\s*\)|\([^)]*|[^(=;\s][^;]*)?/)
        return nil if m.nil? || code.match?(/\Adef\s+(?:self|[A-Z]\w*)\./)

        name = m[1].to_s
        return nil if name == "initialize"
        # `def x = 1`, which the name's own `=` cannot be told from by itself.
        return out.add_writer(name.delete_suffix("="), visible) if name.end_with?("=") && name.match?(/\w=\z/)

        given = m[2].to_s.delete("() ")
        # A parameter that has to be given.
        needs = given.split(",").any? { |part| !part.match?(/=|\A[*&]|:./) }
        needs ? out.add_call(name) : out.add_reader(name, visible)
        nil
      end

      def self.add_word(out, word, text, code, visible, place)
        from = ModelCallbackScan.arguments_from(code, word.size)
        to = ModelCallbackScan.arguments_end(code, from)
        parts = ModelCallbackScan.split_arguments(text[from, to - from].to_s, code[from, to - from].to_s)
        case word
        when "alias_method"
          add_alias(out, AttributesScan.symbol(parts[0].to_s), AttributesScan.symbol(parts[1].to_s), visible)
        when "define_method"
          name = ModelCallbackScan.literal_name(parts[0].to_s)
          return out.unreadable!(unread(place, word)) if name == ""

          # Its block may take a parameter.
          block = code.match(/(?:\{|\bdo\b)\s*(\|)?/)
          block.nil? || !block[1].nil? ? out.note(name) : out.add_reader(name, visible)
        when "delegate"
          add_delegated(out, parts, visible)
        else
          each_name(out, parts, word, place) do |name|
            out.add_field(name, visible) unless word == "attr_writer"
            out.add_writer(name, visible) if word == "attr_accessor" || word == "attr_writer"
          end
        end
        nil
      end

      # Yields each name of an attr_ line.
      def self.each_name(out, parts, word, place)
        parts.each do |part|
          next if part == ""

          name = ModelCallbackScan.literal_name(part)
          if name == ""
            out.unreadable!("#{place}: gen cannot read the names of #{word} #{part}: write them in the line, or in a " \
                            "constant of the class (KEYS = %i[one two])")
            next
          end
          yield name
        end
        nil
      end

      def self.add_delegated(out, parts, visible)
        plain = parts.none? { |part| ModelCallbackScan.option_key(part) == "prefix" }
        parts.each do |part|
          name = ModelCallbackScan.literal_name(part)
          next if name == ""

          if !plain
            out.open_names!
          elsif name.end_with?("=")
            out.add_writer(name.delete_suffix("="), visible)
          else
            # Whether it takes a parameter, only its target knows.
            out.note(name)
          end
        end
        nil
      end

      def self.add_alias(out, name, of, visible)
        return out.open_names! if name == "" || of == ""

        if name.end_with?("=")
          out.add_writer(name.delete_suffix("="), visible)
        elsif out.readers.include?(of)
          out.add_reader(name, visible)
        else
          out.note_alias(name, of)
        end
        nil
      end

      # `private :one, :two=`, `public ...` with these arguments.
      def self.name_visibility(out, text, visible)
        method_names(text.delete_suffix(")")).each { |name| visible ? out.show(name) : out.hide(name) }
        nil
      end

      # The methods that the arguments name, writers too.
      def self.method_names(text)
        names = Array.new(0) { "" }
        ModelCallbackScan.split_arguments(text, text).each do |part|
          m = part.match(/\A:?"?([A-Za-z_]\w*[?!=]?)"?\z/)
          if m.nil?
            list = part.match(/\A\*?%[iw][\[({<|]([^\])}>|]*)[\])}>|]\z/)
            words = list.nil? ? Array.new(0) { "" } : list[1].to_s.split(" ")
            words = ModelCallbackScan.literal_list(part.delete_prefix("*")) if list.nil?
            words.each { |name| names << name }
          else
            names << m[1].to_s
          end
        end
        names
      end
    end
  end
end
