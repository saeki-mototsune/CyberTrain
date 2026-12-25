module Cybertrain
  module Check
    # What code outside the application could define: the framework's own
    # methods, and the packages spin.toml names besides it. Read as text, and
    # only once a rule has a name it knows nothing of.
    module Packages
      # The framework's directory.
      FRAMEWORK = File.expand_path("../..", __dir__)

      # Whether a method of the framework is named name.
      def self.framework_method?(name)
        @framework ||= Dir.glob("#{FRAMEWORK}/cybertrain/**/*.rb").map { |file| File.read(file, encoding: "UTF-8") }
        definition = /^\s*(?:def (?:self\.)?|attr_\w+ [^#\n]*:)#{Regexp.escape(name)}\b/
        @framework.any? { |text| text.match?(definition) }
      end

      # Whether a package of the application may define name, or cannot be
      # read: it stands anywhere in one, or one defines methods by computed
      # names.
      # @param root [String] the application's directory
      def self.may_define?(root, name)
        names = dependencies(File.join(root, "spin.toml"))
        return false if names.empty?

        dirs = directories(root)
        return true unless names.all? do |package|
          dirs.any? { |dir| File.basename(dir).match?(/\A#{Regexp.escape(package)}(-|\z)/) }
        end

        word = /\b#{Regexp.escape(name)}\b|method_missing|define_method|feature_helper\?/
        dirs.any? { |dir| Dir.glob("#{dir}/**/*.rb").any? { |file| File.read(file, encoding: "UTF-8").match?(word) } }
      end

      # The packages of [dependencies], the framework aside; of a table each
      # (`[dependencies.x]`) too.
      def self.dependencies(file)
        return [] unless File.file?(file)

        inside = false
        found = File.readlines(file, encoding: "UTF-8").filter_map do |line|
          if line =~ /^\s*\[\s*dependencies\s*(?:\.\s*"?([\w-]+)"?\s*)?\]/
            inside = $1.nil?
            next $1
          end
          inside = false if line.match?(/^\s*\[/)
          inside ? line[/^\s*"?([\w-]+)"?\s*[.=]/, 1] : nil
        end
        found - ["cybertrain"]
      end

      # The -I directories this program was started with that are neither the
      # application's nor the framework's nor Ruby's.
      def self.directories(root)
        ruby = [RbConfig::CONFIG["prefix"], *Gem.path].map { |dir| "#{dir}/" }
        $LOAD_PATH.map { |dir| File.expand_path(dir) }.uniq.reject do |dir|
          dir == root || dir == FRAMEWORK || dir.start_with?(*ruby)
        end
      end
    end
  end
end
