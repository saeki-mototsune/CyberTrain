# What `cybertrain update` adds to an application that moves to a release
# in which a part of the framework is in a package of its own (MOVES: the
# Turbo Streams in cybertrain-hotwire, the access of agents in
# cybertrain-agent, receiving mail in cybertrain-mailbox), which `require
# "cybertrain"` does not load:
# - the package in spin.toml, for an application that requires a file of it,
#   has one in the directory the package reads, uses it with the whole
#   framework loaded, or opens a route with its option;
# - for a use with the whole framework loaded also its line, `require
#   "cybertrain/streams"`, in each file that loads the whole framework:
#   bin/NAME.rb and bin/db.rb, another program, or the file that has their
#   requires. A route alone needs none, since gen/app.rb requires what the
#   routes need;
# - its line in bin/gen.rb, when `spin run gen` needs one.
# What is there already is kept, so a second run adds nothing.
#
# A use is found by its words, in the application's Ruby and templates
# without the Ruby lines that are a comment (0.6's `new` wrote one that names the
# streams into every application). In a string or behind code a word counts
# although nothing calls it: a line too many costs a longer build, a missing
# one stops it. For receiving mail a word in any comment is none (code_lines).
# An application whose programs load cybertrain/core without
# the subsystem's line has no use: its build did not have it before either.
# The route option is the exception, since gen/app.rb brings what it needs, and
# so is receiving mail: `require "cybertrain"` never loaded it, and gen/app.rb
# requires it for a mailbox and for a job's retry_on that names an error of it.
#
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel.
require "cybertrain/feature_catalog"
require "cybertrain/generator/dialect"
require "cybertrain/cli/framework_version"
require "cybertrain/cli/packages"
require "cybertrain/cli/templates"

module Cybertrain
  module CLI
    module PackageMigration
      # One row per package: the subsystem it holds (FeatureCatalog::ROWS),
      # the first release without it, what to call it, what the package's
      # files are called besides the subsystem's line, the words of a use
      # besides the view helpers the catalog lists, the option of a route
      # that is one, and the directory whose .rb files are uses by themselves,
      # "" for none. Lists are space-separated.
      #
      # A package with a directory is one gen/app.rb requires, for its files
      # and its words alike: the words count whatever the programs load, and no
      # program gets its line. Without the package's line in bin/gen.rb,
      # Gen::Extensions.missing refuses the files and an error's name in a
      # job's policy; a require by hand is a use here alone.
      MOVES = [
        ["streams", "0.7.0", "the Turbo Streams",
         "cybertrain/stream cybertrain/turbo cybertrain/turbo_stream_renderer " \
         "cybertrain/template/stream_helpers cybertrain/template/turbo_stream_builder " \
         "cybertrain/test/broadcasts cybertrain/test_help/streams",
         "Stream.broadcast Cybertrain::Stream Cybertrain::Turbo Cybertrain::TurboStreams " \
         "assert_broadcasts assert_no_broadcasts assert_turbo_stream", "", ""],
        ["agent", "0.7.0", "the access of agents and other programs",
         "cybertrain/agent cybertrain/generator/agent cybertrain/generator/agent_emitter " \
         "cybertrain/generator/permit_scan",
         "Cybertrain::Agent", "agent", ""],
        ["mailbox", "0.7.0", "receiving mail",
         "cybertrain/inbound_mail cybertrain/generator/mailbox cybertrain/generator/mailbox_scan",
         "Cybertrain::InboundMail::TooLarge Cybertrain::Mailbox::RoutingError", "", "app/mailboxes"]
      ].freeze

      # Where an application's code is; test/ for its assertions.
      DIRS = %w[bin config app lib test].freeze

      # The program gen is, and the routes: config/routes.rb and what it draws.
      GEN = "bin/gen.rb"
      ROUTES = "config/routes"

      # A helper that is a format's name too: `format.turbo_stream`, `render
      # turbo_stream:` and create.turbo_stream.erb are the framework's.
      FORMAT = "turbo_stream"

      # A file's text after the migration.
      class Edit
        # What was added and why, one line for each addition; for a file that
        # is not there, what to add to it.
        # @return [Array<String>]
        attr_reader :additions
        attr_reader :path
        attr_accessor :new_text

        def initialize(path, new_text)
          @path = path
          @new_text = new_text
          @additions = Array.new(0) { "" }
        end
      end

      # Edits the application in root. Everything is read, and every edit
      # worked out, before the first file is written.
      # @param root [String]
      # @param _from [String] the release it is on: any, since an older
      #   command may have moved it without this
      # @param target [String] the release it moves to
      # @param notes [Array<Array<String>>] gets [path, what was added and why]
      #   for each addition, and [path, what to add] for a file that is not there
      # @return [Array<String>] the paths it changed, relative to root
      def self.run(root, _from, target, notes = Array.new(0) { ["", ""] })
        changed = Array.new(0) { "" }
        edits(root, target).each do |edit|
          Update.rewrite("#{root}/#{edit.path}", edit.new_text)
          changed << edit.path if File.exist?("#{root}/#{edit.path}")
          edit.additions.each { |text| notes << [edit.path, text] }
        end
        changed
      end

      # @return [Array<Edit>] one for each file, spin.toml's first
      def self.edits(root, target)
        out = Array.new(0) { Edit.new("", "") }
        moves = MOVES.select { |move| FrameworkVersion.compare(target, move[1]) >= 0 }
        return out if moves.empty?

        files = sources(root)
        # Not the tests: gen/tests.rb has the lines of bin/NAME.rb.
        whole = files.select do |path|
          path.end_with?(".rb") && !path.start_with?("test/") && whole_at(requires(file_bytes(root, path))) >= 0
        end
        moves.each { |move| add_move(root, move, files, whole, out) }
        out
      end

      # The edits of one row of MOVES, when the application uses the package.
      # @return [nil]
      def self.add_move(root, move, files, whole, out)
        by_gen = move[6] != ""
        used = whole.empty? && !by_gen ? "" : first_use(root, files, move)
        reason = first_require(root, files, move)
        reason = first_file(files, move[6]) if reason == ""
        reason = used if reason == ""
        reason = first_route(root, files, move[5]) if reason == ""
        return nil if reason == ""

        add_dependency(root, move, reason, out)
        whole.each { |path| add_require(root, move, path, out) } unless used == "" || by_gen
        add_gen_line(root, move, out)
      end

      # The edit of the file at path, begun with `text` when there is none.
      # @return [Edit]
      def self.edit_of(path, text, out)
        out.each { |edit| return edit if edit.path == path }
        made = Edit.new(path, text)
        out << made
        made
      end

      # The file's text, with what an earlier row of MOVES added.
      # @return [String]
      def self.edited_text(root, path, out)
        out.each { |edit| return edit.new_text if edit.path == path }
        file_bytes(root, path)
      end

      # The file's bytes: the words looked for are ASCII, and a file in
      # another encoding than UTF-8 has them too.
      # @return [String]
      def self.file_bytes(root, path)
        File.binread("#{root}/#{path}")
      end

      # Adds the package to [dependencies], below the framework's line and
      # those of the other packages there.
      # @return [nil]
      def self.add_dependency(root, move, reason, out)
        name = FeatureCatalog.package_of(move[0])
        text = edited_text(root, "spin.toml", out)
        # spin reads a quoted name too, and no [dependencies.NAME] table.
        dependencies = Packages.table(text, "dependencies")
        return nil if [name, "\"#{name}\"", "'#{name}'"].any? { |key| dependencies.key?(key) }

        lines = text.lines
        at = Update.dependency_at(lines)
        return nil if at < 0

        at += 1 while at + 1 < lines.size && package_line?(lines[at + 1])
        lines[at] = "#{lines[at].chomp}\n#{name} = #{source_of(name)}\n"
        edit = edit_of("spin.toml", text, out)
        edit.new_text = lines.join
        edit.additions << "added #{name}, the package that holds #{move[2]} since #{move[1]}: #{reason}"
        nil
      end

      # Whether a line of [dependencies] is that of a package of MOVES.
      # @return [Boolean]
      def self.package_line?(line)
        MOVES.any? do |move|
          name = FeatureCatalog.package_of(move[0])
          line.start_with?(name) && line[name.size, line.size - name.size].to_s.lstrip.start_with?("=")
        end
      end

      # The package's value in spin.toml.
      # @return [String]
      def self.source_of(name)
        value = ""
        FeatureCatalog::PACKAGES.each { |row| value = "{ git = \"#{row[1]}\", ref = \"#{row[2]}\" }" if row[0] == name }
        value
      end

      # Adds the subsystem's line to a file that loads the whole framework,
      # below the line that does and those of the other packages there:
      # uncommented where `new` wrote it, else a new line indented as the
      # framework's.
      # @return [nil]
      def self.add_require(root, move, path, out)
        spec = FeatureCatalog.require_line(move[0])
        text = edited_text(root, path, out)
        specs = requires(text)
        return nil if specs.include?(spec)

        whole = whole_at(specs)
        others = MOVES.map { |other| FeatureCatalog.require_line(other[0]) }
        at = whole
        at += 1 while at + 1 < specs.size && others.include?(specs[at + 1])
        line = "require \"#{spec}\""
        lines = text.split("\n", -1)
        commented = Templates.commented_require(lines, spec)
        after = Array.new(0) { "" }
        lines.each_with_index do |raw, i|
          after << (commented > at && i == commented ? raw[2, raw.size - 2].to_s : raw)
          after << "#{raw[0, raw.size - raw.lstrip.size]}#{line}" if i == at && commented <= at
        end
        edit = edit_of(path, text, out)
        edit.new_text = after.join("\n")
        edit.additions << "added #{line}, which require \"#{specs[whole]}\" no longer loads"
        nil
      end

      # Adds the package's line to bin/gen.rb, when gen has one for it;
      # without the file, only the note of what to add.
      # @return [nil]
      def self.add_gen_line(root, move, out)
        spec = FeatureCatalog.gen_line(move[0])
        return nil if spec == ""

        unless File.exist?("#{root}/#{GEN}")
          edit_of(GEN, "", out).additions << Templates.missing_gen_program(spec)
          return nil
        end
        text = edited_text(root, GEN, out)
        changed = Templates.with_gen_extension(text, spec)
        return nil if changed == text

        edit = edit_of(GEN, text, out)
        edit.new_text = changed
        edit.additions << "added require \"#{spec}\", gen's part of #{move[2]}"
        nil
      end

      # The index among a file's requires of the first that loads the whole
      # framework ("cybertrain" or "cybertrain/mysql"), -1 for none.
      # @return [Integer]
      def self.whole_at(specs)
        i = 0
        while i < specs.size
          return i if specs[i] == FeatureCatalog::EVERYTHING || specs[i] == FeatureCatalog::EVERYTHING_MYSQL

          i += 1
        end
        -1
      end

      # What the lines of text that require a file of the framework name, ""
      # for each other line, one in a comment block or a heredoc among them.
      # @return [Array<String>]
      def self.requires(text)
        out = Array.new(0) { "" }
        code = Gen::Dialect.framework_lines(text)
        text.split("\n").each_with_index do |line, i|
          out << (code.include?(i + 1) ? Gen::Dialect.required_spec(line.strip) : "")
        end
        out
      end

      # The first require of a file of the package, as `bin/blog.rb:2 requires
      # cybertrain/streams`; "" for none.
      # @return [String]
      def self.first_require(root, files, move)
        files.each do |path|
          requires(file_bytes(root, path)).each_with_index do |spec, i|
            return "#{path}:#{i + 1} requires #{spec}" if package_file?(move, spec)
          end
        end
        ""
      end

      # @return [Boolean]
      def self.package_file?(move, spec)
        return true if spec == FeatureCatalog.require_line(move[0])

        move[3].split(" ").any? { |file| spec == file || spec.start_with?("#{file}/") }
      end

      # The first Ruby file below the directory `dir`, as `app/mailboxes has
      # application_mailbox.rb`; "" for none, and for no directory.
      # @return [String]
      def self.first_file(files, dir)
        return "" if dir == ""

        files.each do |path|
          return "#{dir} has #{path.delete_prefix("#{dir}/")}" if path.start_with?("#{dir}/") && path.end_with?(".rb")
        end
        ""
      end

      # The first use of the subsystem by its words, as `app/models/post.rb:3 uses
      # Stream.broadcast`; "" for none.
      # @return [String]
      def self.first_use(root, files, move)
        words = Array.new(0) { "" }
        FeatureCatalog.view_helpers.each { |word| words << word if FeatureCatalog.helper_subsystem(word) == move[0] }
        move[4].split(" ").each { |word| words << word }
        files.each do |path|
          lines = file_bytes(root, path).split("\n")
          ruby = !path.end_with?(".erb")
          lines = ruby ? code_lines(lines) : uncommented_erb(lines) if move[6] != ""
          lines.each_with_index do |line, i|
            next if ruby && comment?(line)

            words.each { |word| return "#{path}:#{i + 1} uses #{word}" if uses?(lines, i, word) }
          end
        end
        ""
      end

      # A Ruby file's lines without their comments, those of a =begin block
      # empty.
      # @return [Array<String>]
      def self.code_lines(lines)
        out = Array.new(0) { "" }
        in_doc = false
        lines.each do |line|
          in_doc = true if line.start_with?("=begin")
          out << (in_doc ? "" : uncommented(line))
          in_doc = false if line.start_with?("=end")
        end
        out
      end

      # A template's lines without its comments: `<%# ... %>`, over several
      # lines too, and a tag whose code begins with a comment (`<% # ...`), to
      # the tag's end or the line's.
      # @return [Array<String>]
      def self.uncommented_erb(lines)
        out = Array.new(0) { "" }
        in_comment = false
        lines.each do |line|
          kept = +""
          rest = line
          while rest != ""
            if in_comment
              stop = rest.index("%>")
              break if stop.nil?

              in_comment = false
              rest = rest[stop, rest.size - stop].to_s
            end
            at = rest.index(/<%-?\s*#/)
            if at.nil?
              kept << rest
              break
            end
            kept << rest[0, at].to_s
            rest = rest[at, rest.size - at].to_s
            in_comment = rest.start_with?("<%#")
            next if in_comment

            stop = rest.index("%>")
            break if stop.nil?

            rest = rest[stop, rest.size - stop].to_s
          end
          out << kept
        end
        out
      end

      # The first route with the option `name`, as `config/routes.rb:3 uses
      # agent:`; "" for none, and for no option. Only the routes are read:
      # elsewhere the word is a key like any other.
      # @return [String]
      def self.first_route(root, files, name)
        return "" if name == ""

        files.each do |path|
          next unless path.start_with?(ROUTES) && path.end_with?(".rb")

          in_doc = false
          lines = file_bytes(root, path).split("\n")
          lines.each_with_index do |line, i|
            in_doc = true if line.start_with?("=begin")
            return "#{path}:#{i + 1} uses #{name}:" if !in_doc && option?(lines, i, name)

            in_doc = false if line.start_with?("=end")
          end
        end
        ""
      end

      # Whether lines[number] gives the option `name`, as `name:` or `:name =>`,
      # a value that may open a route: not nil, false or an empty Array, nor
      # what the option never is (`defaults: { agent: "x" }`).
      # @return [Boolean]
      def self.option?(lines, number, name)
        code = uncommented(lines[number])
        from = 0
        while from < code.size
          at = code.index(name, from)
          return false if at.nil?

          from = at + name.size
          before = at > 0 ? code[at - 1].to_s : " "
          rest = code[from, code.size - from].to_s
          if before == ":"
            next unless rest.lstrip.start_with?("=>")

            value = rest.lstrip[2, rest.size].to_s
          else
            next if before.match?(/[\w"'@$.]/) || !rest.start_with?(":") || rest.start_with?("::")

            value = rest[1, rest.size].to_s
          end
          value = value.strip
          value = continuation(lines, number + 1) if value == ""
          return true unless value.match?(/\A(["'\/:\d]|(nil|false)\b|\[\s*\])/)
        end
        false
      end

      # The line without the comment behind its code. A `#` with no space
      # before it is kept: it may be a Regexp's, which code_of does not read.
      # @return [String]
      def self.uncommented(line)
        code = Gen::Dialect.code_of(line)
        code == "" || code.end_with?(" ") || code.end_with?("\t") ? code : line
      end

      # Whether the whole line is a Ruby comment (`#{` opens an interpolation).
      # @return [Boolean]
      def self.comment?(line)
        text = line.strip
        text.start_with?("#") && !text.start_with?("\#{")
      end

      # Whether lines[number] has word, and not as a part of a longer name.
      # @return [Boolean]
      def self.uses?(lines, number, word)
        line = lines[number]
        from = 0
        while from < line.size
          at = line.index(word, from)
          return false if at.nil?

          from = at + word.size
          next if at > 0 && line[at - 1].to_s.match?(/\w/)
          # `Stream.broadcast` begins broadcast_append_to and the others.
          return true if word.end_with?(".broadcast")
          next if from < line.size && line[from].to_s.match?(/\w/)
          return true unless word == FORMAT && format?(lines, number, at, from)
        end
        false
      end

      # Whether FORMAT at lines[number][at...stop] is the format's name: a
      # Symbol, a key, or behind a dot with no call on it.
      # @return [Boolean]
      def self.format?(lines, number, at, stop)
        line = lines[number]
        before = at > 0 ? line[at - 1].to_s : " "
        rest = line[stop, line.size - stop].to_s
        return true if before == ":" || rest.start_with?(":")
        return false unless before == "."
        return true if rest.start_with?(".erb")

        rest = rest.strip
        rest = continuation(lines, number + 1) if rest == "" || rest.start_with?("#")
        !rest.start_with?(".") && !rest.start_with?("&.")
      end

      # The first line from `number` on that is neither blank nor a comment,
      # where a call on what ended the line before goes on.
      # @return [String]
      def self.continuation(lines, number)
        while number < lines.size
          text = lines[number].strip
          return text unless text == "" || text.start_with?("#")

          number += 1
        end
        ""
      end

      # The application's Ruby and templates, relative to root.
      # @return [Array<String>]
      def self.sources(root)
        out = Array.new(0) { "" }
        DIRS.each { |dir| add_sources(root, dir, out) if File.directory?("#{root}/#{dir}") }
        out
      end

      # @return [nil]
      def self.add_sources(root, dir, out)
        Dir.children("#{root}/#{dir}").sort.each do |entry|
          path = "#{dir}/#{entry}"
          if File.directory?("#{root}/#{path}")
            add_sources(root, path, out) unless File.symlink?("#{root}/#{path}")
          elsif entry.end_with?(".rb") || entry.end_with?(".rake") || entry.end_with?(".erb")
            # An editor's lock may be a link to nothing.
            out << path if File.file?("#{root}/#{path}")
          end
        end
        nil
      end
    end
  end
end
