require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/gems"

module Cybertrain
  module CLI
    module Port
      # The Gemfile, read and not run, with the versions of Gemfile.lock.
      class GemScan < Scan
        LOCAL_GROUPS = %w[development test].freeze
        # Gems whose class depends on the application: name => [a question of
        # the scan, what is said when the answer is no and the gem is `as_is`].
        DEPENDS = {
          "image_processing" => [:variants?, "not used"],
          "ruby-vips" => [:variants?, "not used"],
          "jbuilder" => [:jbuilder?, "not used"],
          "sqlite3" => [:tuned_sqlite?, "built in"],
          "puma" => [:tuned_puma?, "the server is built in"],
          "thruster" => [:sendfile?, "not needed; let the front proxy compress responses"]
        }.freeze

        attr_reader :gems, :rails, :ruby

        # +found+: the ids of the rules that the configuration met.
        def initialize(source, found)
          super(source)
          @found = found
        end

        private

        def scan
          @gems = []
          gemfile = %w[Gemfile gems.rb].find { |name| @source.exist?(name) }
          @source.guard(gemfile) { walk(gemfile, @source.ruby(gemfile), [], nil) } if gemfile
          @rails = version_of("rails") || version_of("railties") || ""
          @ruby = ruby_version(gemfile)
        end

        # +groups+ and +local+ (a `path "..." do`) come from the blocks around.
        def walk(path, node, groups, local)
          case node
          when nil then nil
          when Prism::CallNode then call(path, node, groups, local)
          else node.compact_child_nodes.each { |child| walk(path, child, groups, local) }
          end
        end

        def call(path, call, groups, local)
          arguments = Ast.positional(call)
          case call.receiver ? nil : call.name
          when :gem then add(path, call, groups, local)
          when :group then walk(path, call.block, groups + arguments.map { |arg| Ast.literal(arg).to_s }, local)
          when :path then walk(path, call.block, groups, true)
          when :gemspec, :eval_gemfile then hit(Rules::COMPUTED_GEM, path, call)
          else call.compact_child_nodes.each { |child| walk(path, child, groups, local) }
          end
        end

        def add(path, call, groups, local)
          name = Ast.literal(Ast.positional(call).first)
          return hit(Rules::COMPUTED_GEM, path, call) if name.nil? || name == "gem"

          options = Ast.keywords(call)
          groups += option_groups(options["group"] || options["groups"])
          local ||= options.key?("path")
          group = groups.any? && (groups - LOCAL_GROUPS).empty? ? "development" : "production"
          rule = local ? Rules::LOCAL_GEM : "gems.#{name}"
          entry = Rules::GEMS[name]
          kind, after = classify(name, entry, local)
          @gems << { name: name, group: group, kind: kind, after: after } unless @gems.any? { |gem| gem[:name] == name }
          return if group == "development" || kind == :as_is

          hit(entry || local ? rule : Rules::UNKNOWN_GEM, path, call, name)
        end

        def option_groups(node)
          node.nil? ? [] : Ast.each(node).filter_map { |inner| Ast.literal(inner) }
        end

        def classify(name, entry, local)
          return [:check, Rules[Rules::LOCAL_GEM].write] if local
          return [:check, Rules[Rules::UNKNOWN_GEM].write] if entry.nil?

          question, answer = DEPENDS[name]
          return [:as_is, answer] if question && !send(question)

          [entry.kind, entry.after]
        end

        def jbuilder? = @source.files("app/**/*.jbuilder").any?

        def tuned_puma? = @found.include?("config.puma")

        def sendfile? = @found.include?("config.sendfile")

        def tuned_sqlite?
          yaml = "config/database.yml"
          return true if @source.exist?(yaml) &&
                         @source.text(yaml).match?(/^\s+(pragmas|extensions|default_transaction_mode):/)

          @source.files("config/initializers/**/*.rb", "lib/**/*.rb").any? do |path|
            @source.text(path).match?(/\bcreate_(function|aggregate)\b/)
          end
        end

        def variants?
          places = ["app/**/*.{rb,erb,haml,slim,jbuilder}", "lib/**/*.rb", "config/initializers/**/*.rb"]
          @source.files(*places).any? do |path|
            @source.text(path).match?(/\.(variant|representation)\b|\b(ImageProcessing|Vips|MiniMagick)\b/)
          end
        end

        def version_of(name)
          lock = %w[Gemfile.lock gems.locked].find { |path| @source.exist?(path) } or return
          @source.text(lock)[/^    #{Regexp.escape(name)} \(([^)]+)\)$/, 1]
        end

        def ruby_version(gemfile)
          places = { ".ruby-version" => /\A\s*(\S+)/, ".tool-versions" => /^ruby\s+(\S+)/,
                     "Gemfile.lock" => /^RUBY VERSION\n\s+ruby (\S+)/, gemfile.to_s => /^\s*ruby\s+["']([^"']+)/ }
          written = places.filter_map { |path, pattern| @source.exist?(path) && @source.text(path)[pattern, 1] }.first
          written.to_s.delete_prefix("ruby-").sub(/p\d+\z/, "")
        end
      end
    end
  end
end
