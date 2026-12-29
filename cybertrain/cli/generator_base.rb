# Cybertrain::Generators::Base -- what a generator in a spin package or a
# gem subclasses (docs/design.md D226, D255, docs/guide/generator-gems.md). CRuby only: Spinel
# never compiles this file, which generator_gems.rb and a generator's own
# tests load.
require "cybertrain/cli"

module Cybertrain
  # The generators packages and installed gems add to `cybertrain generate`.
  # @api public
  module Generators
    # The base class of a package's or gem's generator. A spin package holds
    # `cybertrain/generators/payments_generator.rb`, a gem
    # `lib/cybertrain/generators/payments_generator.rb`, which defines
    # `Cybertrain::Generators::PaymentsGenerator < Base` with a `generate`
    # method, and `cybertrain generate payments ARGS...` runs it in the
    # application's directory.
    #
    # @example cybertrain/generators/payments_generator.rb
    #   class Cybertrain::Generators::PaymentsGenerator < Cybertrain::Generators::Base
    #     usage "usage: cybertrain generate payments MODEL [--force]"
    #
    #     def generate
    #       refuse self.class.usage unless args.size == 1
    #
    #       create_files("app/models/concerns/payable.rb" => "module Payable\nend\n")
    #       add_route "resources :payments, only: [:index]"
    #     end
    #   end
    # @api public
    class Base
      # The text `cybertrain generate NAME --help` prints: set with an
      # argument, read without one.
      # @param text [String, nil]
      # @return [String]
      # @api public
      def self.usage(text = nil)
        @usage = text unless text.nil?
        @usage || "usage: cybertrain generate #{Inflector.underscore(name.split("::").last).delete_suffix("_generator")} " \
                  "[ARGS...] [--force]"
      end

      # The application's directory (`.` when the command runs it).
      # @return [String]
      # @api public
      attr_reader :root

      # The arguments after the generator's name, without `--force`.
      # @return [Array<String>]
      # @api public
      attr_reader :args

      # @param root [String] the application's directory
      # @param args [Array<String>]
      # @param force [Boolean] whether `--force` was given
      # @api public
      def initialize(root, args = [], force: false)
        @root = root
        @args = args
        @force = force
        @migration_version = 0
      end

      # Whether `--force` was given: create_files overwrites.
      # @return [Boolean]
      # @api public
      def force?
        @force
      end

      # What the generator does. A subclass defines it.
      # @return [void]
      # @api public
      def generate
        raise NotImplementedError, "#{self.class.name} does not define generate"
      end

      # Stops the command with `error: message` and exit status 1.
      # @param message [String]
      # @return [void]
      # @api public
      def refuse(message)
        raise CLI::InvalidArgument, message
      end

      # Writes files, given as path => content with paths relative to the
      # application. Every path is checked before any is written: when one
      # exists with other content the command stops, unless `--force`.
      # @param files [Hash{String => String}]
      # @return [Array<String>] the paths created or overwritten
      # @api public
      def create_files(files)
        CLI::GeneratedFiles.write_all(root, files.to_a, force?)
      end

      # The path for the migration `name` ("create_payments"), a key for
      # create_files: the existing `db/migrate/*_create_payments.rb` when
      # the generator already ran, else one with the next version.
      # @param name [String]
      # @return [String]
      # @api public
      def migration_path(name)
        existing = Dir.glob(File.join(root, "db/migrate/*_#{name}.rb")).map { |path| File.basename(path) }
        found = existing.sort.find { |file| file.match?(/\A\d+_#{Regexp.escape(name)}\.rb\z/) }
        return "db/migrate/#{found}" if found

        version = CLI::Scaffold.next_version(root, CLI::Scaffold.timestamp).to_i
        @migration_version = [version, @migration_version + 1].max
        "db/migrate/#{@migration_version}_#{name}.rb"
      end

      # Inserts a route, or a block of several lines, at the top of
      # config/routes.rb's draw block unless its lines are there already.
      # @param source [String] `resources :payments`
      # @return [Boolean] whether it was inserted
      # @api public
      def add_route(source)
        path = File.join(root, "config/routes.rb")
        routes = File.read(path)
        wanted = source.lines.map(&:strip)
        title = wanted.first
        if routes.lines.map(&:strip).each_cons(wanted.size).include?(wanted)
          puts "identical route #{title}"
          return false
        end
        marker = CLI::Scaffold.draw_line(routes)
        refuse "config/routes.rb has no `#{CLI::Scaffold::RAILS_DRAW_LINE}` line" if marker.empty?

        block = CLI::SourceEdit.indent(source.end_with?("\n") ? source : "#{source}\n")
        File.write(path, CLI::SourceEdit.insert_after_line(routes, marker, block))
        puts "route #{title}"
        true
      end

      # Adds `require "FEATURE"` for one of the framework's optional
      # subsystems (`cybertrain/jobs`) to bin/<app>.rb and bin/db.rb,
      # unless they load it already.
      # @param feature [String]
      # @return [nil]
      # @api public
      def add_subsystem(feature)
        CLI::Templates.add_require(root, feature)
      end

      # Adds `require "SPEC"` to bin/gen.rb, after the generator's own line,
      # unless it is there: the file with which a package adds to what
      # `spin run gen` writes. Without bin/gen.rb it prints the line to add.
      # @example
      #   add_gen_extension "cybertrain/generator/payments"
      # @param spec [String]
      # @return [nil]
      # @api public
      def add_gen_extension(spec)
        CLI::Templates.add_gen_extension(root, spec)
      end

      # Adds a spin package to spin.toml's `[dependencies]`; one that is
      # there already is left as it is. `cybertrain spin lock` then locks it.
      # @example
      #   add_package "spinel-payments", git: "https://github.com/me/spinel-payments", ref: "v1.0.0"
      #   add_package "spinel-payments", version: "1.0.0"
      # @param name [String]
      # @param source [Hash{Symbol => String}] `git:` and `ref:`,
      #   `version:` (a release in the spin index) or `path:`
      # @return [Boolean] whether it was added
      # @api public
      def add_package(name, **source)
        path = File.join(root, "spin.toml")
        lines = File.exist?(path) ? File.read(path).lines : []
        table = ""
        last = nil
        lines.each_with_index do |raw, i|
          line = CLI::FrameworkVersion.uncomment(raw.chomp).strip
          table = line[1..-2].strip if line.start_with?("[") && line.end_with?("]")
          next if table != "dependencies" || line.empty?

          last = i
          next unless line.split("=", 2).first.strip == name

          puts "exist spin.toml (#{line})"
          return false
        end
        refuse "spin.toml has no [dependencies] table" if last.nil?

        pairs = source.map { |key, value| "#{key} = #{CLI.toml_string(value)}" }
        entry = "#{name} = { #{pairs.join(", ")} }"
        lines[last] = "#{lines[last].chomp}\n#{entry}\n"
        File.write(path, lines.join)
        puts "insert spin.toml (#{entry})"
        true
      end

      # A name given on the command line as a file path without extension:
      # "Admin::LineItem" and "admin/line_item" are "admin/line_item".
      # Refuses anything that is not made of identifiers.
      # @param name [String]
      # @return [String]
      # @api public
      def file_name(name)
        CLI::GeneratedFiles.name_segments(name, "generator argument").join("/")
      end

      # The same name as a constant: "Admin::LineItem".
      # @param name [String]
      # @return [String]
      # @api public
      def class_name(name)
        file_name(name).split("/").map { |segment| Inflector.camelize(segment) }.join("::")
      end
    end
  end
end
