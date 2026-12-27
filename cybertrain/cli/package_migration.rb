# What `cybertrain update` adds to an application that moves to a release
# whose Turbo Streams are in a package of their own, cybertrain-hotwire,
# which `require "cybertrain"` does not load:
# - the package in spin.toml, for an application that requires a file of it
#   or uses the streams with the whole framework loaded;
# - for the latter also `require "cybertrain/streams"`, in each file that
#   loads the whole framework: bin/NAME.rb and bin/db.rb, another program, or
#   the file that has their requires.
# What is there already is kept, so a second run adds nothing.
#
# A use is found by its words, in the application's Ruby and templates
# without the Ruby lines that are a comment (0.6's `new` wrote one that names the
# streams into every application). In a string or behind code a word counts
# although nothing calls it: a line too many costs a longer build, a missing
# one stops it. An application whose programs load cybertrain/core without
# the streams' line has no use: its build had no streams before either.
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
      # The first release without the streams.
      SINCE = "0.7.0"

      SUBSYSTEM = "streams"

      # Where an application's code is; test/ for its assertions.
      DIRS = %w[bin config app lib test].freeze

      # What the package's files are called, besides {SUBSYSTEM}'s line.
      FILES = %w[cybertrain/stream cybertrain/turbo cybertrain/turbo_stream_renderer
                 cybertrain/template/stream_helpers cybertrain/template/turbo_stream_builder
                 cybertrain/test/broadcasts cybertrain/test_help/streams].freeze

      # The words of a use, besides the view helpers the catalog lists.
      WORDS = %w[Stream.broadcast Cybertrain::Stream Cybertrain::Turbo Cybertrain::TurboStreams
                 assert_broadcasts assert_no_broadcasts assert_turbo_stream].freeze

      # A helper that is a format's name too: `format.turbo_stream`, `render
      # turbo_stream:` and create.turbo_stream.erb are the framework's.
      FORMAT = "turbo_stream"

      # A file's text after the migration.
      class Edit
        # What was added and why.
        attr_reader :note
        attr_reader :path, :new_text

        def initialize(path, new_text, note)
          @path = path
          @new_text = new_text
          @note = note
        end
      end

      # Edits the application in root. Everything is read, and every edit
      # worked out, before the first file is written.
      # @param root [String]
      # @param _from [String] the release it is on: any, since an older
      #   command may have moved it without this
      # @param target [String] the release it moves to
      # @param notes [Array<Array<String>>] gets [path, what was added and why]
      #   for each addition
      # @return [Array<String>] the paths it changed, relative to root
      def self.run(root, _from, target, notes = Array.new(0) { ["", ""] })
        changed = Array.new(0) { "" }
        return changed if FrameworkVersion.compare(target, SINCE) < 0

        edits(root).each do |edit|
          Update.rewrite("#{root}/#{edit.path}", edit.new_text)
          changed << edit.path
          notes << [edit.path, edit.note]
        end
        changed
      end

      # @return [Array<Edit>] spin.toml's first
      def self.edits(root)
        out = Array.new(0) { Edit.new("", "", "") }
        files = sources(root)
        # Not the tests: gen/tests.rb has the lines of bin/NAME.rb.
        whole = files.select do |path|
          path.end_with?(".rb") && !path.start_with?("test/") && whole_at(requires(file_bytes(root, path))) >= 0
        end
        reason = first_require(root, files)
        used = whole.empty? ? "" : first_use(root, files)
        reason = used if reason == ""
        return out if reason == ""

        add_dependency(root, reason, out)
        whole.each { |path| add_require(root, path, out) } unless used == ""
        out
      end

      # The file's bytes: the words looked for are ASCII, and a file in
      # another encoding than UTF-8 has them too.
      # @return [String]
      def self.file_bytes(root, path)
        File.binread("#{root}/#{path}")
      end

      # Adds the package to [dependencies], below the framework's line.
      # @return [nil]
      def self.add_dependency(root, reason, out)
        name = FeatureCatalog.package_of(SUBSYSTEM)
        text = File.read("#{root}/spin.toml")
        return nil if Packages.table(text, "dependencies").key?(name)

        lines = text.lines
        at = Update.dependency_at(lines)
        return nil if at < 0

        lines[at] = "#{lines[at].chomp}\n#{name} = #{source_of(name)}\n"
        out << Edit.new("spin.toml", lines.join,
                        "added #{name}, the package that holds the Turbo Streams since #{SINCE}: #{reason}")
        nil
      end

      # The package's value in spin.toml.
      # @return [String]
      def self.source_of(name)
        value = ""
        FeatureCatalog::PACKAGES.each { |row| value = "{ git = \"#{row[1]}\", ref = \"#{row[2]}\" }" if row[0] == name }
        value
      end

      # Adds the streams' line to a file that loads the whole framework, below
      # the line that does: uncommented where `new` wrote it, else a new line
      # indented as that one.
      # @return [nil]
      def self.add_require(root, path, out)
        spec = FeatureCatalog.require_line(SUBSYSTEM)
        text = file_bytes(root, path)
        specs = requires(text)
        return nil if specs.include?(spec)

        at = whole_at(specs)
        line = "require \"#{spec}\""
        lines = text.split("\n", -1)
        commented = Templates.commented_require(lines, spec)
        after = Array.new(0) { "" }
        lines.each_with_index do |raw, i|
          after << (commented > at && i == commented ? raw[2, raw.size - 2].to_s : raw)
          after << "#{raw[0, raw.size - raw.lstrip.size]}#{line}" if i == at && commented <= at
        end
        out << Edit.new(path, after.join("\n"), "added #{line}, which require \"#{specs[at]}\" no longer loads")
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
      def self.first_require(root, files)
        files.each do |path|
          requires(file_bytes(root, path)).each_with_index do |spec, i|
            return "#{path}:#{i + 1} requires #{spec}" if package_file?(spec)
          end
        end
        ""
      end

      # @return [Boolean]
      def self.package_file?(spec)
        return true if spec == FeatureCatalog.require_line(SUBSYSTEM)

        FILES.any? { |file| spec == file || spec.start_with?("#{file}/") }
      end

      # The first use of the streams, as `app/models/post.rb:3 uses
      # Stream.broadcast`; "" for none.
      # @return [String]
      def self.first_use(root, files)
        words = Array.new(0) { "" }
        FeatureCatalog.view_helpers.each { |word| words << word if FeatureCatalog.helper_subsystem(word) == SUBSYSTEM }
        WORDS.each { |word| words << word }
        files.each do |path|
          lines = file_bytes(root, path).split("\n")
          ruby = !path.end_with?(".erb")
          lines.each_with_index do |line, i|
            next if ruby && comment?(line)

            words.each { |word| return "#{path}:#{i + 1} uses #{word}" if uses?(lines, i, word) }
          end
        end
        ""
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
