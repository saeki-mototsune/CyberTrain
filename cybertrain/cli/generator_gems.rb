# `cybertrain generate NAME` for a generator that a spin package of the
# application (docs/design.md D255) or an installed gem (D226) holds, and
# `cybertrain generate --help`. CRuby only, like
# dev_server.rb: exe/cybertrain loads this file when NAME is none of the
# command's own generators, and the CLI that spin builds never does.
#
# A spin package registers a generator by holding
# cybertrain/generators/NAME_generator.rb, and an application has the
# generators of the packages spin.lock pins, its packages' own packages
# included. They come before the gems': the application names its packages,
# while a gem is only installed on this machine.
#
# A gem registers a generator by holding, under its require path,
# cybertrain/generators/NAME_generator.rb. RubyGems' index of installed gems
# (under Bundler, the bundle's) is searched for that path, so finding and
# listing load no gem's code; only the gem that has the requested name is
# activated and loaded. A gem's dependency on `cybertrain` in its gemspec
# says which releases it works with.
require "rubygems"
require "cybertrain/cli/generator_base"
require "cybertrain/cli/packages"

module Cybertrain
  module CLI
    module GeneratorGems
      GLOB = "cybertrain/generators/*_generator.rb"

      # A package's generator file: the generator's name, the file, and the
      # package's name and version ("spinel-my-lib 1.0.0").
      InPackage = Struct.new(:name, :file, :origin) do
        # @return [String] what messages call its holder
        def holder
          "the package #{origin}"
        end

        # Nothing to activate: the file is loaded by its path.
        def activate
          nil
        end
      end

      # A gem's generator file: the generator's name, the file, and the gem.
      Found = Struct.new(:name, :file, :spec) do
        def holder
          "the gem #{gem_name}"
        end

        def origin
          gem_name
        end

        # Run from a checkout, no cybertrain gem is active, and activating a
        # gem that depends on it would look for an installed one (another
        # release, or none): this command is the cybertrain it gets.
        def activate
          Gem.loaded_specs["cybertrain"] ||= Gem::Specification.new("cybertrain", Cybertrain::VERSION)
          spec.activate
          nil
        end

        # @return [String] "my-gem 1.0.0"
        def gem_name
          "#{spec.name} #{spec.version}"
        end

        # What spec requires of cybertrain, nil when it does not say.
        def requirement
          spec.runtime_dependencies.find { |dep| dep.name == "cybertrain" }&.requirement
        end

        def usable?
          requirement.nil? || requirement.satisfied_by?(Gem::Version.new(Cybertrain::VERSION))
        end
      end

      # Returns the process exit code.
      # @param argv [Array<String>] ["generate", NAME, ARGS...]
      def self.run(argv)
        unpinned = argv.include?(FrameworkVersion::UNPINNED_FLAG)
        argv = CLI.without_flag(argv, FrameworkVersion::UNPINNED_FLAG)
        kind = argv[1].to_s
        if ["--help", "-h"].include?(kind)
          puts CLI::GENERATE_HELP
          puts package_listing
          puts listing
          return 0
        end
        raise InvalidArgument, "generate needs a generator's name (cybertrain generate --help lists them)" if kind == ""

        run_found(find(kind), argv.drop(2), unpinned)
      rescue InvalidArgument => e
        puts "error: #{e.message}"
        1
      end

      # Checks the application as the command's own generators do, before any
      # code of the package or gem is loaded, and runs the generator.
      def self.run_found(found, args, unpinned)
        help = args.include?("--help") || args.include?("-h")
        unless help
          CLI.require_framework_version!(unpinned)
          GeneratedFiles.require_app!(".")
        end
        begin
          klass = load_class(found)
          if help
            puts klass.usage
          else
            klass.new(".", CLI.without_flag(args, "--force"), force: args.include?("--force")).generate
          end
          0
        rescue InvalidArgument
          raise
        rescue ScriptError, StandardError => e
          puts "error: the generator #{found.name} of #{found.holder} failed; " \
               "files it had written are left as they are"
          puts e.full_message(highlight: false, order: :top)
          1
        end
      end

      # The generator called name of the application's packages, else the one
      # usable one of the installed gems; raises InvalidArgument when there
      # is none, or more than one.
      # @return [InPackage, Found]
      def self.find(name)
        packages, problem = in_packages(".")
        held = packages.select { |found| found.name == name }
        return held[0] if held.size == 1

        if held.size > 1
          raise InvalidArgument, "more than one package of this application has a generator #{name}: " \
                                 "#{held.map(&:origin).join(", ")}"
        end

        named = all.select { |found| found.name == name }
        usable = named.select(&:usable?)
        return usable[0] if usable.size == 1

        if usable.size > 1
          raise InvalidArgument, "more than one gem has a generator #{name}: #{usable.map(&:gem_name).join(", ")}. " \
                                 "Uninstall all but one, or run the command under a Gemfile that has one (bundle exec cybertrain)"
        end
        if named.empty?
          # A package that is not locked yet may be the one that has it.
          unread = problem == "" ? "" : "; not every package could be read: #{problem}"
          missing = FeatureCatalog.missing_generator_message(name)
          raise InvalidArgument, "#{missing}#{unread}" unless missing.empty?

          raise InvalidArgument, "no generator #{name}: neither cybertrain, a package in this application's " \
                                 "spin.toml nor an installed gem has one " \
                                 "(cybertrain generate --help lists them)#{unread}"
        end
        raise InvalidArgument, "the generator #{name} of the gem #{named[0].gem_name} is for cybertrain " \
                               "#{named[0].requirement}, and this command is #{Cybertrain::VERSION}"
      end

      # Every generator file of the packages of the application in root, by
      # name, and why some package could not be read ("" when all were).
      # Packages finds them without spin, and fetches one that is locked but
      # not on this machine.
      # @return [Array(Array<InPackage>, String)]
      def self.in_packages(root)
        return [[], ""] unless File.file?(File.join(root, "spin.toml"))

        resolution = Packages.resolve(root)
        # The last directory is the application's own.
        found = resolution.dirs[0...-1].flat_map do |dir|
          files = Dir.glob(File.join("cybertrain/generators", "*_generator.rb"), base: dir)
          origin = package_name(dir) unless files.empty?
          files.map { |file| InPackage.new(File.basename(file, "_generator.rb"), File.join(dir, file), origin) }
        end
        [found.sort_by { |one| [one.name, one.origin] }, resolution.problem]
      end

      # "spinel-my-lib 1.0.0", from the package's own spin.toml.
      def self.package_name(dir)
        name = Packages.table(Packages.file_text(File.join(dir, "spin.toml")), "package").unquoted("name")
        "#{name == "" ? File.basename(dir) : name} #{Packages.version_of(dir)}"
      end

      # Every generator file of the installed gems (the bundle's, under
      # Bundler), by name. Of a gem's installed versions, the one already
      # active, else the newest that works with this cybertrain, else the
      # newest.
      # @return [Array<Found>]
      def self.all
        stubs = Gem::Specification.stubs.reject { |stub| stub.matches_for_glob(GLOB).empty? }
        specs = stubs.map(&:to_spec).compact.group_by(&:name).values.map { |versions| choose(versions) }
        found = specs.flat_map do |spec|
          spec.matches_for_glob(GLOB).map { |file| Found.new(File.basename(file, "_generator.rb"), file, spec) }
        end
        found.sort_by { |one| [one.name, one.spec.name] }
      end

      def self.choose(versions)
        active = versions.find(&:activated?)
        return active if active

        versions.max_by do |spec|
          [Found.new("", "", spec).usable? ? 1 : 0, spec.version.prerelease? ? 0 : 1, spec.version]
        end
      end

      # Activates the gem, if it is one, and loads the generator's file.
      # @return [Class]
      def self.load_class(found)
        found.activate
        require found.file
        name = "#{Inflector.camelize(found.name)}Generator"
        klass = Generators.const_get(name, false) if Generators.const_defined?(name, false)
        return klass if klass.is_a?(Class) && klass < Generators::Base

        raise InvalidArgument, "#{found.file} (#{found.origin}) does not define " \
                               "class Cybertrain::Generators::#{name} < Cybertrain::Generators::Base"
      end

      # The packages' part of `cybertrain generate --help`; empty outside an
      # application and when no package has a generator. Loads none of them.
      # @return [Array<String>] lines
      def self.package_listing
        found, problem = in_packages(".")
        lines = found.map do |one|
          note = if CLI::GENERATOR_NAMES.include?(one.name)
                   ": not used: cybertrain's own generator has this name"
                 elsif found.count { |other| other.name == one.name } > 1
                   ": refused: more than one package has this name"
                 else
                   ""
                 end
          "  #{one.name.ljust(16)}#{one.origin}#{note}"
        end
        title = "From this application's packages (cybertrain generate NAME --help shows one's usage):"
        lines.unshift(title) unless lines.empty?
        lines << "Not every package of this application could be read: #{problem}" unless problem == ""
        lines << "" unless lines.empty?
        lines
      end

      # The gems' part of `cybertrain generate --help`, from their
      # gemspecs: no gem's code is loaded.
      # @return [String]
      def self.listing
        found = all
        return "No installed gem has a generator." if found.empty?

        lines = found.map do |one|
          same = found.select { |other| other.name == one.name && other.usable? }
          note = if CLI::GENERATOR_NAMES.include?(one.name)
                   "not used: cybertrain's own generator has this name"
                 elsif !one.usable?
                   "not used: it is for cybertrain #{one.requirement}"
                 elsif same.size > 1
                   "refused: more than one gem has this name"
                 else
                   one.spec.summary
                 end
          "  #{one.name.ljust(16)}#{one.gem_name}: #{note}"
        end
        "From installed gems (cybertrain generate NAME --help shows one's usage):\n#{lines.join("\n")}"
      end
    end
  end
end
