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
# without the lines that are a comment (0.6's `new` wrote one that names the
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
      FILES = %w[cybertrain/stream cybertrain/turbo cybertrain/template/stream_helpers
                 cybertrain/template/turbo_stream_builder cybertrain/test/broadcasts
                 cybertrain/test_help/streams].freeze

      # The words of a use, besides the view helpers the catalog lists.
      WORDS = %w[Stream.broadcast Cybertrain::Stream Cybertrain::Turbo Cybertrain::TurboStreams
                 assert_broadcasts assert_no_broadcasts assert_turbo_stream].freeze

      # A helper that is a format's name too: `format.turbo_stream`, `render
      # turbo_stream:` and create.turbo_stream.erb are the framework's.
      FORMAT = "turbo_stream"

      # Edits the application in root.
      # @param root [String]
      # @param from [String] the release it is on, "" when not known
      # @param target [String] the release it moves to
      # @param notes [Array<Array<String>>] gets [path, what was added and why]
      #   for each addition
      # @return [Array<String>] the paths it changed, relative to root
      def self.run(root, from, target, notes = Array.new(0) { ["", ""] })
        changed = Array.new(0) { "" }
        return changed if FrameworkVersion.compare(target, SINCE) < 0
        return changed unless from == "" || FrameworkVersion.compare(from, SINCE) < 0

        files = sources(root)
        # Not the tests: gen/tests.rb has the lines of bin/NAME.rb.
        whole = files.select { |path| !path.start_with?("test/") && whole_line(root, path) != "" }
        reason = first_require(root, files)
        used = whole.empty? ? "" : first_use(root, files)
        reason = used if reason == ""
        return changed if reason == ""

        add_dependency(root, reason, changed, notes)
        whole.each { |path| add_require(root, path, changed, notes) } unless used == ""
        changed
      end

      # Adds the package to [dependencies], below the framework's line.
      # @return [nil]
      def self.add_dependency(root, reason, changed, notes)
        name = FeatureCatalog.package_of(SUBSYSTEM)
        text = File.read("#{root}/spin.toml")
        return nil if Packages.table(text, "dependencies").key?(name)

        lines = text.lines
        at = Update.dependency_at(lines)
        return nil if at < 0

        lines[at] = "#{lines[at].chomp}\n#{name} = #{source_of(name)}\n"
        Update.rewrite("#{root}/spin.toml", lines.join)
        changed << "spin.toml"
        notes << ["spin.toml", "added #{name}, the package that holds the Turbo Streams since #{SINCE}: #{reason}"]
        nil
      end

      # The package's value in spin.toml.
      # @return [String]
      def self.source_of(name)
        value = ""
        FeatureCatalog::PACKAGES.each { |row| value = "{ git = \"#{row[1]}\", ref = \"#{row[2]}\" }" if row[0] == name }
        value
      end

      # Adds the streams' line to a file that loads the whole framework.
      # @return [nil]
      def self.add_require(root, path, changed, notes)
        line = "require \"#{FeatureCatalog.require_line(SUBSYSTEM)}\""
        text = File.read("#{root}/#{path}")
        return nil if requires(text).include?(FeatureCatalog.require_line(SUBSYSTEM))

        Update.rewrite("#{root}/#{path}", Templates.insert_require(text.split("\n", -1), line))
        changed << path
        notes << [path, "added #{line}, which require \"#{whole_line(root, path)}\" no longer loads"]
        nil
      end

      # What the file requires to load the whole framework: "cybertrain" or
      # "cybertrain/mysql", "" when it does not.
      # @return [String]
      def self.whole_line(root, path)
        return "" unless path.end_with?(".rb")

        found = requires(File.read("#{root}/#{path}"))
        return FeatureCatalog::EVERYTHING if found.include?(FeatureCatalog::EVERYTHING)

        found.include?(FeatureCatalog::EVERYTHING_MYSQL) ? FeatureCatalog::EVERYTHING_MYSQL : ""
      end

      # What the require lines of text name, "" for each other line.
      # @return [Array<String>]
      def self.requires(text)
        out = Array.new(0) { "" }
        text.split("\n").each { |line| out << Gen::Dialect.required_spec(line.strip) }
        out
      end

      # The first require of a file of the package, as `bin/blog.rb:2 requires
      # cybertrain/streams`; "" for none.
      # @return [String]
      def self.first_require(root, files)
        files.each do |path|
          requires(File.read("#{root}/#{path}")).each_with_index do |spec, i|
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
          File.read("#{root}/#{path}").split("\n").each_with_index do |line, i|
            next if comment?(line)

            words.each { |word| return "#{path}:#{i + 1} uses #{word}" if uses?(line, word) }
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

      # Whether line has word, and not as a part of a longer name.
      # @return [Boolean]
      def self.uses?(line, word)
        from = 0
        while from < line.size
          at = line.index(word, from)
          return false if at.nil?

          from = at + word.size
          next if at > 0 && line[at - 1].to_s.match?(/\w/)
          # `Stream.broadcast` begins broadcast_append_to and the others.
          return true if word.end_with?(".broadcast")
          next if from < line.size && line[from].to_s.match?(/\w/)
          return true unless word == FORMAT && format?(line, at, from)
        end
        false
      end

      # Whether FORMAT at line[at...stop] is the format's name: a Symbol, a
      # key, or behind a dot with no call on it.
      # @return [Boolean]
      def self.format?(line, at, stop)
        before = at > 0 ? line[at - 1].to_s : " "
        rest = line[stop, line.size - stop].to_s
        return true if before == ":" || rest.start_with?(":")

        before == "." && (!rest.start_with?(".") || rest.start_with?(".erb"))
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
