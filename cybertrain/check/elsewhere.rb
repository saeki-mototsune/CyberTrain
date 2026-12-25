module Cybertrain
  module Check
    # The Ruby a check does not read: the packages on the load path besides
    # the framework, and the application's files outside App::RUBY_DIRS.
    # Before a rule says that nothing defines a name it asks here whether
    # the word stands in any of them. Read as text, and only then.
    class Elsewhere
      FRAMEWORK = File.expand_path("../..", __dir__)
      # The application's directories that hold no source of its own.
      NOT_SOURCE = %w[gen build dist tmp log storage public test node_modules].freeze

      # @param root [String] the application's directory
      def initialize(root)
        @root = root
      end

      # Whether name is a word of one of them.
      def mention?(name)
        word = /(?<!\w)#{Regexp.escape(name)}(?!\w)/
        texts.any? { |text| text.match?(word) }
      end

      # Whether one of them may add a method of this name to one of the
      # constants: some file has the name in a `def` or as a Symbol or a
      # String, and some file's code names a constant.
      def adds?(name, constants)
        constant = /(?<!\w)(?:#{Regexp.union(constants).source})(?!\w)/
        defined = /(?:\bdef (?:self\.)?|[:"'])#{Regexp.escape(name)}(?!\w)/
        codes.any? { |text| text.match?(constant) } && texts.any? { |text| text.match?(defined) }
      end

      private

      def texts
        @texts ||= (package_files + other_files).uniq.map do |file|
          File.read(file, encoding: "BINARY").gsub(/^[ \t]*#.*$/, "")
        end
      end

      # The texts without what their Strings say: an example in a message
      # names no class.
      def codes
        @codes ||= texts.map { |text| text.gsub(/"[^"\n]*"|'[^'\n]*'| # .*$/, "") }
      end

      def package_files
        ruby = RbConfig::CONFIG.values_at("rubylibdir", "sitedir", "vendordir").compact.map { |dir| "#{dir}/" }
        dirs = $LOAD_PATH.map { |dir| File.expand_path(dir) }.uniq.reject do |dir|
          [FRAMEWORK, @root].include?(dir) || "#{dir}/".start_with?(*ruby, "#{@root}/") ||
            dir.match?(%r{/(?:gems/[^/]+/lib|extensions/.+)\z})
        end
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
