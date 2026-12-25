module Cybertrain
  module Check
    # The Ruby a check does not read: the framework, the packages on the load
    # path besides it, and the application's files outside App::RUBY_DIRS.
    # Before a rule says that nothing defines a name it asks here whether
    # the word stands in any of them. Read as text, and only then.
    #
    # A package spin.toml names that is not on the load path may define
    # anything.
    class Elsewhere
      FRAMEWORK = File.expand_path("../..", __dir__)
      # The application's directories that hold no source of its own.
      NOT_SOURCE = %w[gen build dist tmp log storage public test node_modules].freeze

      # The names of the framework's methods, of any class.
      def self.framework_methods
        @framework_methods ||= Dir.glob("#{FRAMEWORK}/cybertrain/**/*.rb").flat_map do |file|
          text = File.read(file, encoding: "UTF-8")
          text.scan(/\bdef (?:self\.)?([a-zA-Z_]\w*[?!=]?)/).flatten +
            text.scan(/^\s*attr_\w+ ([^#\n]*)/).flat_map { |(names)| names.scan(/:(\w+)/).flatten }
        end.to_set
      end

      # @param root [String] the application's directory
      def initialize(root)
        @root = root
      end

      # Whether a method of the framework, of any class, is named name.
      def framework_method?(name) = Elsewhere.framework_methods.include?(name)

      # Whether one of them may answer name: the word stands there, or a
      # package or a file of the application's answers names by code.
      def answers?(name)
        mention?(name) || own_texts.any? { |text| text.match?(/method_missing|define_method|feature_helper\?/) }
      end

      # Whether name is a word of one of them.
      def mention?(name)
        return true if missing_package?

        word = /(?<!\w)#{Regexp.escape(name)}(?!\w)/
        texts.any? { |text| text.match?(word) }
      end

      # Whether one of them may add a method of this name to one of the
      # constants: some file has the name in a `def` or as a Symbol or a
      # String, and some file's code names a constant.
      def adds?(name, constants)
        return true if missing_package?

        constant = /(?<!\w)(?:#{Regexp.union(constants).source})(?!\w)/
        defined = /(?:\bdef (?:self\.)?|[:"'])#{Regexp.escape(name)}(?!\w)/
        codes.any? { |text| text.match?(constant) } && texts.any? { |text| text.match?(defined) }
      end

      private

      def texts = @texts ||= (package_files + other_files).uniq.map { |file| text(file) }

      def text(file)
        (@read ||= {})[file] ||= File.read(file, encoding: "BINARY").gsub(/^[ \t]*#.*$/, "")
      end

      # Those of the packages spin.toml names, not of what the framework
      # itself needs, and of the application's other files.
      def own_texts
        named = package_dirs.select { |dir| dependencies.any? { |name| package?(dir, name) } }
        (package_files(named) + other_files).uniq.map { |file| text(file) }
      end

      def missing_package?
        return @missing_package unless @missing_package.nil?

        @missing_package = dependencies.any? { |name| package_dirs.none? { |dir| package?(dir, name) } }
      end

      # Whether dir is the package's: "links", or "links-SHA".
      def package?(dir, name) = File.basename(dir).match?(/\A#{Regexp.escape(name)}(-|\z)/)

      # The packages of spin.toml's [dependencies], the framework aside; of a
      # table each (`[dependencies.x]`) too.
      def dependencies
        @dependencies ||= begin
          file = File.join(@root, "spin.toml")
          inside = false
          found = (File.file?(file) ? File.readlines(file, encoding: "UTF-8") : []).filter_map do |line|
            if line =~ /^\s*\[\s*dependencies\s*(?:\.\s*"?([\w-]+)"?\s*)?\]/
              inside = $1.nil?
              next $1
            end
            inside = false if line.match?(/^\s*\[/)
            inside ? line[/^\s*"?([\w-]+)"?\s*[.=]/, 1] : nil
          end
          found - ["cybertrain"]
        end
      end

      # The texts without what their Strings say: an example in a message
      # names no class.
      def codes
        @codes ||= texts.map { |text| text.gsub(/"[^"\n]*"|'[^'\n]*'| # .*$/, "") }
      end

      def package_dirs
        ruby = RbConfig::CONFIG.values_at("rubylibdir", "sitedir", "vendordir").compact.map { |dir| "#{dir}/" }
        @package_dirs ||= $LOAD_PATH.map { |dir| File.expand_path(dir) }.uniq.reject do |dir|
          [FRAMEWORK, @root].include?(dir) || "#{dir}/".start_with?(*ruby, "#{@root}/") ||
            dir.match?(%r{/(?:gems/[^/]+/lib|extensions/.+)\z})
        end
      end

      def package_files(dirs = package_dirs)
        dirs.flat_map do |dir|
          Dir.glob("#{dir}/**/*.rb").select { |file| File.file?(file) && !file.start_with?("#{dir}/test/") }
        end
      end

      def other_files
        dirs = Dir.children(@root).select { |name| File.directory?(File.join(@root, name)) && !name.start_with?(".") }
        found = (dirs - App::RUBY_DIRS - NOT_SOURCE).flat_map { |dir| Dir.glob("#{@root}/#{dir}/**/*.rb") }
        (found + Dir.glob("#{@root}/*.rb")).select { |file| File.file?(file) }
      end
    end
  end
end
