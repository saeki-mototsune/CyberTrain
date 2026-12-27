require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"

module Cybertrain
  module Gen
    # One CurrentAttributes class of app/models (D157): its name, the file
    # (for messages) and its attribute names, in order.
    class CurrentInfo
      attr_reader :current_class, :current_file, :current_names

      def initialize(current_class, current_file, current_names)
        @current_class = current_class
        @current_file = current_file
        @current_names = current_names
      end
    end

    # Reads `class X < Cybertrain::CurrentAttributes` classes as text, as
    # gen reads models: their `attribute :a, :b` lines. ModelScan leaves
    # these classes out (they have no table).
    module CurrentScan
      # The superclass that marks a class as CurrentAttributes.
      SUPERCLASS = "Cybertrain::CurrentAttributes"
      # Names an attribute may not take: the class's own methods.
      RESERVED = %w[attribute thread_values read_value write_value clear_values reset reset_all new name class].freeze

      def self.none = Array.new(0) { CurrentInfo.new("", "", Array.new(0) { "" }) }

      # Whether line ("class Current < Cybertrain::CurrentAttributes")
      # opens a CurrentAttributes class.
      def self.current_class_line?(line)
        return false unless line.start_with?("class ")

        parent = line.split("<", 2)[1].to_s.strip
        parent == SUPERCLASS || parent == "::#{SUPERCLASS}"
      end

      # The CurrentAttributes classes of dir (app/models), by file name.
      # @return [Array<CurrentInfo>]
      def self.scan_dir(dir)
        out = CurrentScan.none
        Dir.glob(dir + "/*.rb").sort.each do |path|
          info = CurrentScan.scan_source(path, SourceText.ruby_text(path))
          out << info unless info.current_class.empty?
        end
        out
      end

      # The class source declares, or an empty CurrentInfo.
      # @raise [ModelScan::Error] for an `attribute` gen cannot read
      def self.scan_source(file, source)
        klass = ""
        names = Array.new(0) { "" }
        lineno = 0
        view = ModelScan.model_view(file, source)
        view.lines.each do |raw|
          lineno += 1
          line = raw.strip
          if klass.empty?
            next unless CurrentScan.current_class_line?(line)

            klass = line[6, line.size - 6].to_s.split("<", 2)[0].to_s.strip
          elsif line.start_with?("attribute ") || line.start_with?("attribute(")
            whole = view.text_of(lineno - 1, view.statement_end(lineno - 1))
            CurrentScan.attribute_names(file, lineno, whole).each do |name|
              CurrentScan.refuse(file, lineno, "attribute :#{name} is declared twice") if names.include?(name)
              names << name
            end
          end
        end
        CurrentInfo.new(klass, file, names)
      end

      # The names of an `attribute :a, :b` line.
      def self.attribute_names(file, lineno, line)
        args = line.delete_prefix("attribute").strip.delete_prefix("(").delete_suffix(")")
        out = Array.new(0) { "" }
        args.split(",").each do |part|
          arg = part.strip
          if arg.include?(":") && !arg.start_with?(":")
            CurrentScan.refuse(file, lineno, "attribute takes names only (`#{arg}`: a default is not supported; " \
                                             "set it in a before_action)")
          end
          name = arg.delete_prefix(":")
          valid = CurrentScan.lower_name?(name)
          CurrentScan.refuse(file, lineno, "attribute takes Symbols (`#{arg}`)") unless arg.start_with?(":") && valid
          CurrentScan.refuse(file, lineno, "attribute :#{name} is a method of the class") if RESERVED.include?(name)
          out << name
        end
        CurrentScan.refuse(file, lineno, "attribute needs a name") if out.empty?
        out
      end

      # Whether name is a word starting with a lower-case letter or "_".
      def self.lower_name?(name)
        return false if name.empty?

        first = name[0].to_s
        return false unless first == "_" || (first >= "a" && first <= "z")

        name.each_char { |ch| return false unless SourceText.word_char?(ch) }
        true
      end

      def self.refuse(file, lineno, message)
        raise ModelScan::Error, "#{file}:#{lineno}: #{message}"
      end

      # The class methods gen/concerns.rb gives the classes: a reader and a
      # writer per attribute over the thread's values, and `reset`.
      def self.emit(infos)
        out = +""
        infos.each do |info|
          out << "\nclass #{info.current_class} < #{SUPERCLASS}\n"
          keys = Array.new(0) { "" }
          info.current_names.each do |name|
            key = "#{info.current_class}.#{name}".inspect
            keys << key
            out << "  def self.#{name} = Cybertrain::CurrentAttributes.read_value(#{key})\n\n"
            out << "  def self.#{name}=(value)\n"
            out << "    Cybertrain::CurrentAttributes.write_value(#{key}, value)\n"
            out << "  end\n\n"
          end
          out << "  def self.reset\n"
          list = keys.empty? ? "Array.new(0) { \"\" }" : "[#{keys.join(", ")}]"
          out << "    Cybertrain::CurrentAttributes.clear_values(#{list})\n"
          out << "  end\n"
          out << "end\n"
        end
        out
      end
    end
  end
end
