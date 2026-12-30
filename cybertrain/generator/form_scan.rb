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
      # fields: the readers of attr_ lines.
      attr_reader :readers, :writers, :fields, :form_methods

      def initialize
        @readers = Array.new(0) { "" }
        @writers = Array.new(0) { "" }
        @fields = Array.new(0) { "" }
        @form_methods = Array.new(0) { "" }
        @open = false
      end

      # Whether it may have methods gen cannot name.
      def open_names? = @open

      def open_names!
        @open = true
        nil
      end

      def add_reader(name, shown)
        note(name)
        @readers << name if shown && !@readers.include?(name)
        nil
      end

      def add_writer(name, shown)
        note("#{name}=")
        @writers << name if shown && !@writers.include?(name)
        nil
      end

      def note(name)
        @form_methods << name unless @form_methods.include?(name)
        nil
      end

      def add_field(name, shown)
        add_reader(name, shown)
        @fields << name if shown && !@fields.include?(name)
        nil
      end

      def hide(name)
        @readers.delete(name)
        @fields.delete(name)
        @writers.delete(name.delete_suffix("=")) if name.end_with?("=")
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

          place = "#{Inflector.underscore(form.form_name)}.rb"
          folder = form.form_path.start_with?("#{root}/app/forms/") ? "app/forms" : "app/models"
          raise ArgumentError, "#{form.form_path}:#{form.form_line}: gen reads one form object a file, which has its " \
                               "name; move #{form.form_name} to #{folder}/#{place}"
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

      # What is written about the classes with a marker that no form is made
      # of: in a file that the application loads, a refusal; in any other, a
      # line of the answer.
      # @return [Array<String>] warnings
      # @raise [ArgumentError] "<file>:<line>: ..."
      def self.elsewhere(root)
        out = Array.new(0) { "" }
        files = Dir.glob("#{root}/{app,config,lib}/**/*.rb").sort.reject do |path|
          FOLDERS.any? { |dir| path.start_with?("#{root}/#{dir}/") } || !File.file?(path)
        end
        marked = files.select { |path| marks_in?(SourceText.ruby_text(path)) }
        return out if marked.empty? || own_modules?(root)

        marked.each do |path|
          each_mark(SourceView.of(path, SourceText.ruby_text(path))) do |name, line|
            what = "#{path}:#{line}: gen makes a form object of a class with ActiveModel::#{name} in app/forms or " \
                   "app/models alone, and this one would validate nothing; move its file there"
            raise ArgumentError, what if loaded?(root, path)

            out << what unless out.any? { |text| text.start_with?("#{path}:") }
          end
        end
        out
      end

      def self.loaded?(root, path)
        return true if LOADED.any? { |dir| path.start_with?("#{root}/app/#{dir}/") }

        base = File.basename(path, ".rb")
        named = %r{["'/]#{Regexp.escape(base)}(?:\.rb)?["']}
        Dir.glob("#{root}/{app,bin,config,lib,test}/**/*.rb").any? do |other|
          source = File.file?(other) ? SourceText.ruby_text(other) : ""
          source.include?(base) && source.lines.any? { |l| l.strip.start_with?("require") && l.match?(named) }
        end
      end

      # Whether gen/app.rb loads app/forms: once a class there is a form.
      def self.forms_folder?(root, forms) = forms.any? { |f| f.form_path.start_with?("#{root}/app/forms/") }

      # --- the names of one form ------------------------------------------------

      WORDS = %w[attr_accessor attr_reader attr_writer attr alias_method define_method delegate].freeze
      HIDDEN = /\A(private|protected|public)(?:[\s(]+(.*))?\z/
      MAKES = /(?<![.:\w])(define_method|attr_accessor|attr_reader|attr_writer|class_eval|instance_variable_set)\b/

      LISTING = /\A(?:(?:private|protected|public)[\s(]+)?(attr_accessor|attr_reader|attr_writer|validates\w*)[\s(]/
      SPLAT = /(?<![\w)\]*])\*([A-Z][\w:]*)(?![\w(\[.])/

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
          (i..stop).each { |n| lines[n] = names_in(lines[n].to_s, reader, m[1].to_s, "#{file}:#{n + 1}") } unless m.nil?
          i = stop + 1
        end
        lines.join
      end

      def self.names_in(line, reader, word, place)
        line.gsub(SPLAT) do |splat|
          value = reader.value_in(splat[1, splat.size].to_s)
          if value.nil? || value.literal_kind != :list || value.literal_items.any? { |item| !item.names? }
            raise ArgumentError, "#{place}: gen cannot read the names of #{word} #{splat}: write them in the line, or in a " \
                                 "constant of the class (KEYS = %i[one two])"
          end
          value.literal_items.map { |item| ":#{item.literal_text}" }.join(", ")
        end
      end

      # `source`: the file as gen loads it (ModelLift), first: the class's
      # line (1-based).
      def self.names_of(file, source, first)
        view = SourceView.of(file, source)
        out = FormNames.new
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
              hide_names(out, text[from, text.size].to_s) unless visible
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
          return stop + 1 unless SourceText.def_opens_body?(code)

          return ModelCallbackScan.closing_line(view, i + 1)
        end
        if WORDS.include?(word)
          add_word(out, word, text, code, visible, "#{file}:#{i + 1}")
        elsif word == "alias"
          m = code.match(/\Aalias\s+:?(\S+)\s+:?(\S+)/)
          add_alias(out, m[1].to_s, m[2].to_s, visible) unless m.nil?
        end
        return stop + 1 unless opens?(view, stop)

        last = braces_end(view, i, stop)
        last = ModelCallbackScan.closing_line(view, stop + 1) if last.zero?
        unless SourceText.opens_block?(code) || word == "define_method"
          k = i
          while k < last
            made = view.codes[k].to_s.match(MAKES)
            raise ArgumentError, unread("#{file}:#{k + 1}", made[1].to_s) unless made.nil?

            k += 1
          end
        end
        last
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
        needs ? out.note(name) : out.add_reader(name, visible)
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
          raise ArgumentError, unread(place, word) if name == ""

          out.note(name)
        when "delegate"
          add_delegated(out, parts, visible)
        else
          each_name(parts, word, place) do |name|
            out.add_field(name, visible) unless word == "attr_writer"
            out.add_writer(name, visible) if word == "attr_accessor" || word == "attr_writer"
          end
        end
        nil
      end

      # Yields each name of an attr_ line.
      def self.each_name(parts, word, place)
        parts.each do |part|
          next if part == ""

          name = ModelCallbackScan.literal_name(part)
          if name == ""
            raise ArgumentError, "#{place}: gen cannot read the names of #{word} #{part}: write them in the line, or in a " \
                                 "constant of the class (KEYS = %i[one two])"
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
          out.note(name)
        end
        nil
      end

      def self.hide_names(out, text)
        ModelCallbackScan.split_arguments(text.delete_suffix(")"), text.delete_suffix(")")).each do |part|
          m = part.match(/\A:"?([A-Za-z_]\w*[?!=]?)"?\z/)
          if m.nil?
            ModelCallbackScan.literal_list(part.delete_prefix("*")).each { |name| out.hide(name) }
          else
            out.hide(m[1].to_s)
          end
        end
        nil
      end
    end
  end
end
