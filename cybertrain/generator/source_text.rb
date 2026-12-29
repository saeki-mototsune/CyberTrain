module Cybertrain
  module Gen
    # What the generator's lexical scanners and emitters share, whatever
    # they scan: the Ruby files of a tree, creating a directory, and the
    # shape of one source line, and writing a class inside its enclosing
    # modules.
    module SourceText
      # A Ruby file's text, without the byte order mark that some editors put
      # first and Ruby passes over.
      def self.ruby_text(path)
        text = File.read(path)
        return text unless text.getbyte(0) == 0xEF && text.getbyte(1) == 0xBB && text.getbyte(2) == 0xBF

        text.byteslice(3, text.bytesize - 3).to_s
      end

      # Sorted "<dir>/<rel>.rb" paths under dir ([] when dir is missing). An
      # editor's lock (Emacs's `.#post.rb`, a link to nothing) is none; any
      # other link to nothing is listed, for its reader to stop at.
      def self.ruby_files(dir)
        files = []
        return files unless File.directory?(dir)

        Dir.children(dir).sort.each do |entry|
          path = "#{dir}/#{entry}"
          if File.directory?(path)
            ruby_files(path).each { |f| files << f }
          elsif entry.end_with?(".rb")
            files << path if !entry.start_with?(".#") || File.file?(path)
          end
        end
        files.sort
      end

      # `to` written relative to the directory `from` (both under root).
      def self.relative_path(from, to)
        a = from.split("/")
        b = to.split("/")
        n = 0
        n += 1 while n < a.size && n < b.size - 1 && a[n] == b[n]
        parts = Array.new(0) { "" }
        (a.size - n).times { parts << ".." }
        b[n, b.size - n].to_a.each { |p| parts << p }
        parts.join("/")
      end

      # "test/../config/app" -> "config/app": "." parts dropped, each ".."
      # taking off the part before it (a leading ".." stays).
      def self.normalize_path(path)
        parts = Array.new(0) { "" }
        path.split("/").each do |part|
          next if part.empty? || part == "."

          if part == ".." && !parts.empty? && parts.last != ".."
            parts.pop
          else
            parts << part
          end
        end
        parts.join("/")
      end

      # Creates dir and any missing parent.
      def self.make_dirs(dir)
        return nil if File.directory?(dir)

        make_dirs(File.dirname(dir))
        Dir.mkdir(dir)
        nil
      end

      # Leading spaces of a raw line (a tab counts as one column).
      def self.indent_of(raw)
        src = raw.to_s # a fresh String for the byte scan (NOTES rule 62)
        n = 0
        while n < src.bytesize
          b = src.getbyte(n).to_i
          break unless b == 32 || b == 9

          n += 1
        end
        n
      end

      # "end", "end # comment", "end;" or an "end." chain: a block closer.
      def self.closing_end?(line)
        return false unless line.start_with?("end")
        return true if line == "end"

        nxt = line[3, 1]
        nxt == " " || nxt == "#" || nxt == ";" || nxt == "."
      end

      # A nested `class << self`, `class X` or `module X`.
      def self.opens_block?(line)
        line.start_with?("class ") || line.start_with?("class<<") || line.start_with?("module ")
      end

      # `class << self; def x = 1; end` or `class Error < StandardError; end`.
      def self.one_line_block?(line)
        !line.index(";").nil? && (line.end_with?(" end") || line.end_with?(";end"))
      end

      # The identifier (word characters) of `text` from index `from`.
      def self.word_at(text, from)
        name = +""
        i = from
        while i < text.size
          ch = text[i, 1]
          break unless word_char?(ch)

          name << ch
          i += 1
        end
        name
      end

      # A `def` line whose body runs to an `end` at its indent: not an
      # endless `def x = ...` / `def x(a) = ...`, nor `def x; ...; end`.
      def self.def_opens_body?(line)
        return false unless line.start_with?("def ")
        return false if one_line_block?(line)

        rest = line[4, line.size - 4].lstrip
        i = 0
        # The name: up to a space or "(" (an operator name such as `==`
        # starts with "=", so "=" ends a name only after its first char).
        while i < rest.size
          ch = rest[i, 1]
          break if ch == " " || ch == "(" || (ch == "=" && i > 0 && word_char?(rest[i - 1, 1]))
          i += 1
        end
        tail = rest[i, rest.size - i].lstrip
        if tail.start_with?("(")
          close = matching_close(tail, "(", ")")
          return true if close < 0

          tail = tail[close + 1, tail.size - close - 1].lstrip
        end
        !(tail.start_with?("=") && !tail.start_with?("=="))
      end

      # "class Post < ApplicationRecord" -> "Post"; "" for any other line.
      def self.class_name_in(line)
        return "" unless line.start_with?("class ")

        name = +""
        line[6, line.size - 6].lstrip.each_char do |ch|
          break unless word_char?(ch) || ch == ":"
          name << ch
        end
        name
      end

      # The offset after the `}` that ends the code begun before offset i
      # (a `#{`, a block's `{`), its Strings and their own `#{ }` stepped
      # over; past the end when there is none.
      def self.code_end(text, i)
        depth = 1
        while i < text.size
          ch = text[i, 1].to_s
          if ch == "\"" || ch == "'"
            i = string_end(text, i + 1, ch)
            next
          end
          depth += 1 if ch == "{"
          depth -= 1 if ch == "}"
          i += 1
          return i if depth.zero?
        end
        text.size + 1
      end

      def self.string_end(text, i, quote)
        while i < text.size
          ch = text[i, 1].to_s
          return i + 1 if ch == quote

          if ch == "\\"
            i += 2
          elsif quote == "\"" && text[i, 2] == "\#{"
            i = code_end(text, i + 2)
          else
            i += 1
          end
        end
        i
      end

      # The index of the `close` that balances the `open` at text[0], with
      # String literals ("...", '...', backslash escapes) skipped; -1 when
      # there is none.
      def self.matching_close(text, open, close)
        depth = 0
        quote = ""
        escaped = false
        i = 0
        while i < text.size
          ch = text[i, 1]
          if quote != ""
            if escaped
              escaped = false
            elsif ch == "\\"
              escaped = true
            elsif ch == quote
              quote = ""
            end
          elsif ch == "\"" || ch == "'"
            quote = ch
          elsif ch == open
            depth += 1
          elsif ch == close
            depth -= 1
            return i if depth == 0
          end
          i += 1
        end
        -1
      end

      def self.word_char?(ch)
        (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || (ch >= "0" && ch <= "9") || ch == "_"
      end

      # text without a trailing `# comment` (a `#` outside string literals).
      def self.strip_comment(text)
        quote = ""
        i = 0
        while i < text.size
          ch = text[i].to_s
          if quote != "" && ch == "\\"
            i += 1 # an escaped character inside a String ("a\"#b")
          elsif quote != ""
            quote = "" if ch == quote
          elsif ch == "\"" || ch == "'"
            quote = ch
          elsif ch == "#"
            return text[0, i].to_s.rstrip
          end
          i += 1
        end
        text
      end

      # `text` with the inside of each quoted String ("..." or '...')
      # blanked to spaces, the quotes kept, so an option's name inside a
      # String is not read as the option. A backslash escapes the next
      # byte.
      def self.blank_quoted(text)
        src = text.to_s # a fresh String for the byte scan (NOTES rule 62)
        out = +""
        quote = 0
        escaped = false
        i = 0
        n = src.bytesize
        while i < n
          b = src.getbyte(i).to_i
          if quote == 0
            quote = b if b == 34 || b == 39
            out << src.byteslice(i, 1).to_s
          elsif escaped
            escaped = false
            out << " "
          elsif b == 92
            escaped = true
            out << " "
          elsif b == quote
            quote = 0
            out << src.byteslice(i, 1).to_s
          else
            out << " "
          end
          i += 1
        end
        out
      end

      # The constant path at the start of text ("Cybertrain::Mailer::TimeoutError").
      def self.constant_path_at(text)
        out = +""
        text.each_char do |ch|
          break unless word_char?(ch) || ch == ":"

          out << ch
        end
        out
      end

      # `body` (the source of `class X` or `module X`, X the last part of
      # full_name) inside the parts before it, indented: part i is opened
      # with keywords[i] ("module" or "class"), with "module" when keywords
      # is shorter (callers whose enclosing parts are all modules pass an
      # empty Array; JobInfo#scope_keywords has one keyword per part).
      def self.wrap_in_scopes(full_name, keywords, body)
        parts = full_name.split("::")
        out = +""
        depth = 0
        parts.each_with_index do |mod, i|
          next if i == parts.size - 1

          out << ("  " * depth) << (i < keywords.size ? keywords[i] : "module") << " #{mod}\n"
          depth += 1
        end
        body.each_line do |line|
          out << ("  " * depth) unless line == "\n"
          out << line
        end
        while depth > 0
          depth -= 1
          out << ("  " * depth) << "end\n"
        end
        out
      end
    end
  end
end
