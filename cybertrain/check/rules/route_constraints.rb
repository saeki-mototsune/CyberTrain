require "cybertrain/cli/port/scan/encoded_text"

module Cybertrain
  module Check
    module Rules
      # What config/routes.rb asks of a request: the classes that answer it,
      # which the server has to load for itself (gen alone runs
      # config/routes.rb), and patterns of a segment that no request meets.
      module RouteConstraints
        RULES = [
          Rule.new("route-unloaded-class", "error",
                   "a class of config/routes.rb that no file of the server requires"),
          Rule.new("route-encoded-pattern", "warning",
                   "a route that asks for `%XX`, where the path is compared decoded")
        ].freeze
        BLOCK = /\Aroute_block_(\d+)\b/
        # What asks whether a constant is there.
        ASKING = %i[const_defined? const_get const_source_location].freeze

        def self.run(app, findings)
          Run.new(app, findings).run
        end

        # One run over an application.
        class Run
          def initialize(app, findings)
            @app = app
            @findings = findings
            @routes = app.routes
            @known = {}
          end

          def run
            unloaded if @findings.enabled?("route-unloaded-class")
            encoded if @findings.enabled?("route-encoded-pattern")
          end

          private

          def route(spec) = "#{spec.verb} #{spec.pattern}"
          def place(spec) = Span.line(*(@app.route_places[spec] || ["config/routes.rb", 1]))

          # --- classes ------------------------------------------------------------

          def unloaded
            seen = Set.new
            @routes.specs.each do |spec|
              [spec.request_check_source, spec.own_handler].reject(&:empty?).each do |source|
                constants(source).each { |name| judge(name, place(spec), route(spec)) if seen.add?(name) }
              end
            end
            @routes.helper_blocks.each do |helper, block|
              file, line = block.block_place.match(/\A(.+):(\d+)\z/)&.captures
              span = Span.line(file || "config/routes.rb", line.to_i.clamp(1..))
              constants(block.block_source).each { |name| judge(name, span, "#{helper}_path") if seen.add?(name) }
            end
          end

          # The constants a condition names, those of the blocks it calls
          # included; none where the code may do without them.
          def constants(source)
            tree = Prism.parse(source)
            return [] if tree.failure?

            names = []
            pending = [tree.value]
            until pending.empty?
              node = pending.pop
              case node
              when Prism::DefinedNode, Prism::RescueNode, Prism::RescueModifierNode then return []
              when Prism::ConstantReadNode then names << node.name.to_s
              when Prism::ConstantPathNode
                next names << node.full_name.delete_prefix("::") if literal?(node)
              when Prism::CallNode
                return [] if ASKING.include?(node.name)

                number = [nil, "Gen::Routes"].include?(node.receiver&.slice) && node.name.to_s[BLOCK, 1]
                body = number && @routes.closures[number.to_i - 1]
                names.concat(constants(body.closure_body)) if body
              end
              pending.concat(node.compact_child_nodes)
            end
            names.uniq
          end

          def literal?(node)
            node = node.parent while node.is_a?(Prism::ConstantPathNode)
            node.nil? || node.is_a?(Prism::ConstantReadNode)
          end

          def judge(name, span, what)
            word = name.split("::").last
            places = defined_in(word)
            return if places.empty? || beyond?(name)

            loaded = @app.server_files.any?(places)
            return if loaded
            return @findings.leave_unjudged if loaded.nil? || computed? || @app.elsewhere.mention?(word)

            own = places.find { |file| !routes_file?(file) }
            where = own ? "#{own} defines and no file of the server requires" : "#{places.first} defines, which gen alone runs"
            hint = if own then "require_relative \"../#{own.delete_suffix(".rb")}\" in config/app.rb"
                   else "define #{name} in a file of lib/ and require it in config/routes.rb and config/app.rb"
                   end
            @findings.add("route-unloaded-class", span, "#{what} needs #{name}, which #{where}: it is answered 500",
                          fixes: [Fix.hint(hint)])
          end

          def routes_file?(file) = file == "config/routes.rb" || file.start_with?("#{Gen::RouteFiles::DIR}/")

          # The application's files that define a constant of this name, on
          # any level.
          def defined_in(word)
            @known[word] ||= begin
              written = /^[^#\n]*(?:\b(?:class|module)\s+(?:::)?(?:\w+::)*#{word}\b|(?<![\w:.])#{word}\s*(?:\|\|)?=(?![=~>]))/
              files.select { |file| text(file).match?(written) }
            end
          end

          def files = @files ||= @app.ruby_files.reject { |file| file.start_with?("test/") }

          def text(file) = File.read(file, encoding: "BINARY")

          # Whether some file defines constants by names it computes.
          def computed?
            return @computed unless @computed.nil?

            @computed = files.any? { |file| text(file).match?(/\bconst_(?:set|missing)\b/) }
          end

          # Whether Ruby or the framework has the constant itself.
          def beyond?(name)
            return true if name.start_with?("Cybertrain", "Gen::")

            place = Object.const_source_location(name)
            !place.nil? && (place.empty? || !place[0].to_s.start_with?("#{File.expand_path(".")}/"))
          rescue NameError
            false
          end

          # --- patterns -----------------------------------------------------------------

          def encoded
            seen = Set.new
            @routes.specs.each do |spec|
              asked(spec.constraint_source).each do |name, source|
                found = CLI::Port::EncodedText.in_regexp(source)
                report(spec, "asks :#{name} for #{found[0]}", found) if found && seen.add?([place(spec), name, source])
              end
              found = CLI::Port::EncodedText.in_text(spec.pattern)
              report(spec, "has #{found[0]} in its path", found) if found && seen.add?([place(spec), spec.pattern])
            end
          end

          def report(spec, what, found)
            written, text = found
            meant = text.empty? ? "" : ", in which that is #{text}"
            fix = text.empty? ? "write the characters themselves" : "write #{text} in place of #{written}"
            @findings.add("route-encoded-pattern", place(spec),
                          "#{route(spec)} #{what}, and is compared with the decoded path#{meant}: it answers no such request",
                          fixes: [Fix.hint(fix)])
          end

          # The segments' own Regexps, as [name, source].
          def asked(source)
            return [] if source.empty?

            found = []
            call = Prism.parse("it#{source}").value.statements.body.first
            while call.is_a?(Prism::CallNode) && call.name == :constrain
              name, pattern = call.arguments.arguments
              unless pattern.extended?
                found << [name.unescaped, pattern.unescaped.delete_prefix("\\A(?:").delete_suffix(")\\z")]
              end
              call = call.receiver
            end
            found.reverse
          end
        end
      end
    end
  end
end
