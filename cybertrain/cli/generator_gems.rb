# `cybertrain generate NAME` for a generator an installed gem holds, or one
# of the command's own that only Ruby runs (CLI::RUBY_GENERATORS), and
# `cybertrain generate --help` (docs/design.md D226). CRuby only, like
# dev_server.rb: exe/cybertrain loads this file when NAME is in none of
# CLI::GENERATOR_NAMES, and the CLI that spin builds never does.
#
# A gem registers a generator by holding, under its require path,
# cybertrain/generators/NAME_generator.rb. RubyGems' index of installed gems
# (under Bundler, the bundle's) is searched for that path, so finding and
# listing load no gem's code; only the gem that has the requested name is
# activated and loaded. A gem's dependency on `cybertrain` in its gemspec
# says which releases it works with.
require "rubygems"
require "cybertrain/cli/generator_base"

module Cybertrain
  module CLI
    module GeneratorGems
      GLOB = "cybertrain/generators/*_generator.rb"

      # A generator file: the generator's name, the file, and the gem (nil
      # for the command's own).
      Found = Struct.new(:name, :file, :spec) do
        # @return [String] "my-gem 1.0.0"
        def gem_name
          spec.nil? ? "cybertrain #{Cybertrain::VERSION}" : "#{spec.name} #{spec.version}"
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
      # code of the gem is loaded, and runs the generator.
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
          puts "error: the generator #{found.name} of the gem #{found.gem_name} failed; " \
               "files it had written are left as they are"
          puts e.full_message(highlight: false, order: :top)
          1
        end
      end

      # The command's own generator called name, else the one usable one of
      # the installed gems; raises InvalidArgument when there is none, or
      # more than one.
      # @return [Found]
      def self.find(name)
        return Found.new(name, "cybertrain/cli/#{name}", nil) if CLI::RUBY_GENERATORS.include?(name)

        named = all.select { |found| found.name == name }
        usable = named.select(&:usable?)
        return usable[0] if usable.size == 1

        if usable.size > 1
          raise InvalidArgument, "more than one gem has a generator #{name}: #{usable.map(&:gem_name).join(", ")}. " \
                                 "Uninstall all but one, or run the command under a Gemfile that has one (bundle exec cybertrain)"
        end
        if named.empty?
          raise InvalidArgument, "no generator #{name}: neither cybertrain nor an installed gem has one " \
                                 "(cybertrain generate --help lists them)"
        end
        raise InvalidArgument, "the generator #{name} of the gem #{named[0].gem_name} is for cybertrain " \
                               "#{named[0].requirement}, and this command is #{Cybertrain::VERSION}"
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

      # Activates the gem and loads the generator's file.
      # @return [Class]
      def self.load_class(found)
        activate(found.spec) unless found.spec.nil?
        require found.file
        name = "#{Inflector.camelize(found.name)}Generator"
        klass = Generators.const_get(name, false) if Generators.const_defined?(name, false)
        return klass if klass.is_a?(Class) && klass < Generators::Base

        raise InvalidArgument, "#{found.file} (#{found.gem_name}) does not define " \
                               "class Cybertrain::Generators::#{name} < Cybertrain::Generators::Base"
      end

      # Run from a checkout, no cybertrain gem is active, and activating a
      # gem that depends on it would look for an installed one (another
      # release, or none): this command is the cybertrain it gets.
      def self.activate(spec)
        Gem.loaded_specs["cybertrain"] ||= Gem::Specification.new("cybertrain", Cybertrain::VERSION)
        spec.activate
      end

      # The gems' part of `cybertrain generate --help`, from their
      # gemspecs: no gem's code is loaded.
      # @return [String]
      def self.listing
        found = all
        return "No installed gem has a generator." if found.empty?

        lines = found.map do |one|
          same = found.select { |other| other.name == one.name && other.usable? }
          note = if CLI::GENERATOR_NAMES.include?(one.name) || CLI::RUBY_GENERATORS.include?(one.name)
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
