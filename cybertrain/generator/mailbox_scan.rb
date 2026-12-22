require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/inflector"

module Cybertrain
  module Gen
    # One `routing` line of ApplicationMailbox (docs/design.md D170):
    # route_kind "regexp" (route_pattern the literal, `/^support@/i`),
    # "string" (route_pattern the address, matched without case) or "all";
    # route_mailbox the mailbox name (`:support` -> "support").
    class MailboxRoute
      attr_reader :route_kind, :route_pattern, :route_mailbox, :route_line

      def initialize(route_kind, route_pattern, route_mailbox, route_line)
        @route_kind = route_kind
        @route_pattern = route_pattern
        @route_mailbox = route_mailbox
        @route_line = route_line
      end
    end

    # One class of app/mailboxes: its name, superclass as written, its
    # routing lines, its before_processing / after_processing method names,
    # whether it defines `process`.
    class MailboxInfo
      attr_reader :file, :class_name, :superclass_name, :routes, :before_names, :after_names, :has_process

      def initialize(file, class_name, superclass_name)
        @file = file
        @class_name = class_name
        @superclass_name = superclass_name
        @routes = Array.new(0) { MailboxRoute.new("", "", "", 0) }
        @before_names = Array.new(0) { "" }
        @after_names = Array.new(0) { "" }
        @has_process = false
      end

      # @api private
      def found_process
        @has_process = true
        nil
      end
    end

    # Reads app/mailboxes (D170). Each top-level `class X < Y` is a
    # mailbox class; `routing`, `before_processing` and `after_processing`
    # lines at the class's own level are read, anything else is left to
    # Ruby. Refused (MailboxScan::Error, with the file and line): a routing
    # line outside ApplicationMailbox, a pattern that is not a Regexp
    # literal, a String or `all:`, a callback that is not a Symbol, one of
    # these at another indentation than the class's two spaces or behind
    # another statement (D190).
    module MailboxScan
      class Error < StandardError
      end

      BASE = "Cybertrain::Mailbox::Base"
      MACROS = ["routing", "before_processing", "after_processing"].freeze

      def self.scan_dir(dir)
        out = Array.new(0) { MailboxInfo.new("", "", "") }
        SourceText.ruby_files(dir).each { |path| scan_file(path, File.read(path), out) }
        out
      end

      def self.scan_file(file, source, out)
        current = MailboxInfo.new("", "", "")
        lineno = 0
        view = mailbox_view(file, source)
        view.lines.each do |raw|
          lineno += 1
          line = raw.strip
          code = view.codes[lineno - 1].to_s.strip
          indent = SourceText.indent_of(raw)
          if indent == 0 && line.start_with?("class ")
            head = line["class ".size, line.size - 6].to_s
            lt = head.index("<")
            name = (lt.nil? ? head : head[0, lt]).strip
            sup = lt.nil? ? "" : head[lt + 1, head.size - lt - 1].to_s.strip
            semi = sup.index(";")
            sup = sup[0, semi].strip unless semi.nil?
            hidden = Unread.hidden_macro(code, MACROS, false)
            raise Error, "#{file}:#{lineno}: " + Unread.hidden_text(hidden) if hidden != ""

            current = MailboxInfo.new(file, name, sup)
            out << current
            next
          end
          macro = Unread.macro_at(code, MACROS)
          if macro == ""
            hidden = Unread.hidden_macro(code, MACROS, true)
            raise Error, "#{file}:#{lineno}: " + Unread.hidden_text(hidden) if hidden != ""
          elsif current.class_name.empty? || indent != 2
            raise Error, "#{file}:#{lineno}: gen reads #{macro} only in the body of a top-level class, indented by two spaces"
          end
          next if current.class_name.empty? || indent != 2

          # `routing(all: :inbox)` as `routing all: :inbox`.
          if macro != "" && line.start_with?("#{macro}(") && line.end_with?(")")
            line = "#{macro} #{line[macro.size + 1, line.size - macro.size - 2]}"
          end
          if line.start_with?("routing ")
            current.routes << MailboxScan.route_on(file, current.class_name, line, lineno)
          elsif line.start_with?("before_processing ")
            current.before_names << MailboxScan.callback_name(file, line, "before_processing", lineno)
          elsif line.start_with?("after_processing ")
            current.after_names << MailboxScan.callback_name(file, line, "after_processing", lineno)
          elsif line == "def process" || line.start_with?("def process ") || line.start_with?("def process(")
            current.found_process
          end
        end
        nil
      end

      # SourceView's refusal as an Error of this scan.
      def self.mailbox_view(file, source)
        SourceView.of(file, source)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # `routing /^support@/i => :support`, `routing "a@b.c" => :x`,
      # `routing all: :inbox`.
      def self.route_on(file, class_name, line, lineno)
        at = "#{file}:#{lineno}"
        unless class_name == "ApplicationMailbox"
          raise Error, "#{at}: routing belongs in ApplicationMailbox, not #{class_name}"
        end
        rest = line["routing ".size, line.size - 8].to_s.strip
        if rest.start_with?("all:")
          name = MailboxScan.symbol_name(rest[4, rest.size - 4].to_s.strip)
          raise Error, "#{at}: routing all: takes a mailbox name, as in routing all: :inbox" if name.empty?

          return MailboxRoute.new("all", "", name, lineno)
        end
        arrow = rest.rindex("=>")
        raise Error, "#{at}: routing takes PATTERN => :mailbox" if arrow.nil?

        pattern = rest[0, arrow].strip
        name = MailboxScan.symbol_name(rest[arrow + 2, rest.size - arrow - 2].to_s.strip)
        raise Error, "#{at}: routing takes PATTERN => :mailbox (a Symbol)" if name.empty?

        if pattern.start_with?("/")
          close = pattern.rindex("/")
          flags = close.nil? || close == 0 ? "?" : pattern[close + 1, pattern.size - close - 1]
          unless flags.delete("imx").empty?
            raise Error, "#{at}: routing takes a Regexp literal (/.../ with i, m or x), a String or all:"
          end

          return MailboxRoute.new("regexp", pattern, name, lineno)
        end
        quoted = pattern.size >= 2 && ((pattern.start_with?("\"") && pattern.end_with?("\"")) ||
                                       (pattern.start_with?("'") && pattern.end_with?("'")))
        if quoted && !pattern[1, pattern.size - 2].include?("\\") && !pattern.include?("\#{")
          return MailboxRoute.new("string", pattern[1, pattern.size - 2].downcase, name, lineno)
        end

        raise Error, "#{at}: routing takes a Regexp literal, a String or all: (a lambda or a method name is not " \
                     "supported yet)"
      end

      # `:support` -> "support"; "" for anything else.
      def self.symbol_name(text)
        return "" unless text.start_with?(":")

        name = text[1, text.size - 1]
        i = 0
        while i < name.size
          return "" unless SourceText.word_char?(name[i])

          i += 1
        end
        name
      end

      def self.callback_name(file, line, macro, lineno)
        name = MailboxScan.symbol_name(line[macro.size, line.size - macro.size].to_s.strip)
        raise Error, "#{file}:#{lineno}: #{macro} takes one method name as a Symbol" if name.empty?

        name
      end

      # The mailbox class of a routing name: "support" -> "SupportMailbox".
      def self.class_of(name) = "#{Inflector.camelize(name)}Mailbox"
    end

    # Writes gen/mailboxes.rb (D170): ApplicationMailbox's routing as a
    # chain of tests, the name-to-class `case`, each mailbox's callbacks
    # around `process`, and the router's registration.
    module MailboxesEmitter
      PATH = "gen/mailboxes.rb"
      HEADER = "# Generated by `spin run gen` from app/mailboxes. Do not edit.\n"

      def self.emit(infos)
        app = infos.select { |i| i.class_name == "ApplicationMailbox" }
        raise MailboxScan::Error, "app/mailboxes has no ApplicationMailbox" if app.empty?

        mailboxes = infos.reject { |i| i.class_name == "ApplicationMailbox" }
        routes = app[0].routes
        names = Array.new(0) { "" }
        routes.each do |r|
          klass = MailboxScan.class_of(r.route_mailbox)
          unless mailboxes.any? { |m| m.class_name == klass }
            raise MailboxScan::Error, "#{app[0].file}:#{r.route_line}: routing names :#{r.route_mailbox}, " \
                                      "but app/mailboxes has no #{klass}"
          end
          names << r.route_mailbox unless names.include?(r.route_mailbox)
        end
        out = +HEADER
        out << "class ApplicationMailbox\n"
        out << "  def self.mailbox_name__mailbox(recipients)\n"
        routes.each do |r|
          case r.route_kind
          when "all" then out << "    return #{r.route_mailbox.inspect}\n"
          when "regexp"
            out << "    return #{r.route_mailbox.inspect} if recipients.any? { |r| r.match?(#{r.route_pattern}) }\n"
          else
            out << "    return #{r.route_mailbox.inspect} if recipients.any? { |r| r.downcase == " \
                   "#{r.route_pattern.inspect} }\n"
          end
        end
        out << "    \"\"\n"
        out << "  end\n"
        out << "\n"
        out << "  def self.route__mailbox(inbound)\n"
        out << "    name = mailbox_name__mailbox(inbound.mail.recipients)\n"
        unless names.empty?
          out << "    case name\n"
          names.each do |n|
            out << "    when #{n.inspect} then #{MailboxScan.class_of(n)}.new(inbound).perform_processing\n"
          end
          out << "    else\n"
          out << "      raise Cybertrain::Mailbox::RoutingError, \"no routing of ApplicationMailbox matches the " \
                 "message's recipients\"\n"
          out << "    end\n"
          out << "    nil\n"
        else
          out << "    raise Cybertrain::Mailbox::RoutingError, \"ApplicationMailbox declares no routing\" " \
                 "if name.empty?\n"
          out << "    nil\n"
        end
        out << "  end\n"
        out << "end\n"
        mailboxes.each do |m|
          next if m.before_names.empty? && m.after_names.empty?

          out << "\n"
          out << "class #{m.class_name}\n"
          out << "  def run_processing__mailbox\n"
          m.before_names.each do |b|
            out << "    #{b}\n"
            out << "    return nil if bounced?\n"
          end
          out << "    process\n"
          m.after_names.each { |a| out << "    #{a}\n" }
          out << "    nil\n"
          out << "  end\n"
          out << "end\n"
        end
        out << "\n"
        out << "Cybertrain::Mailbox.register_router { |inbound| ApplicationMailbox.route__mailbox(inbound) }\n"
        out
      end
    end
  end
end
