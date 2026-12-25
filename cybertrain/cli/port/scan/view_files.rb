require "yaml"
require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/views"

module Cybertrain
  module CLI
    module Port
      # The files of app/views, app/components and config/locales by what
      # they are: only `name.format.erb` templates, component classes and
      # YAML dictionaries are read.
      class ViewFileScan < Scan
        BY_EXTENSION = { "jbuilder" => "views.jbuilder", "haml" => "views.haml", "slim" => "views.slim",
                         "builder" => "views.xml_builder" }.freeze
        # The formats Request.mime_type (cybertrain/request_format.rb) writes
        # a content type of their own for.
        FORMATS = %w[html text turbo_stream json csv xml js css].freeze
        CSRF = /\bcsrf_meta_tags?\b/
        PWA = %r{\Aapp/views/pwa/(manifest|service[-_]?worker)\.}
        FRAME_LAYOUT = %r{\Aapp/views/layouts/turbo_rails/frame\.}

        # Rails' own templates that an application replaces by their name, and
        # those of gems with views.
        RICH_TEXT_LAYOUT = %r{\Aapp/views/(layouts/)?action_text/contents/}
        ATTACHMENTS = %r{\Aapp/views/(action_text|active_storage)/}
        OF_A_GEM = %r{\Aapp/views/(kaminari|will_paginate|pagy|devise|doorkeeper|simple_form|action_mailbox|rails)/}

        def initialize(source, names)
          super(source)
          @names = names
        end

        private

        def scan
          @pwa = pwa_routed? ? "views.pwa" : "views.pwa_unrouted"
          @source.each_file("app/views/**/*") { |path| path.end_with?(".rb") ? ruby_view(path) : view(path) }
          @source.each_file("app/components/**/*") { |path| component(path) }
          csrf_meta_tags
          @source.each_file("config/locales/**/*") { |path| dictionary(path) }
        end

        def pwa_routed?
          tree = @source.exist?("config/routes.rb") ? @source.ruby("config/routes.rb") : nil
          Ast.each(tree).grep(Prism::StringNode).any? { |node| Ast.literal(node).match?(/\bpwa#/) }
        end

        def view(path)
          base = File.basename(path)
          _name, *formats, handler = base.split(".")
          replaced(path, base)
          if path.match?(PWA) then hit(@pwa, path, 1, base)
          elsif path.match?(FRAME_LAYOUT) then hit("views.frame_layout", path, 1, base)
          elsif handler != "erb" then hit(BY_EXTENSION.fetch(handler, "views.not_erb"), path, 1, base)
          elsif formats.size != 1 || formats.first.include?("+") then hit("views.file_name", path, 1, base)
          elsif base.start_with?("_") && !%w[html text].include?(formats.first)
            hit("views.partial_format", path, 1, base)
          elsif !FORMATS.include?(formats.first) then hit("views.file_format", path, 1, base)
          end
        end

        def replaced(path, base)
          own = path[OF_A_GEM, 1]
          if path.match?(RICH_TEXT_LAYOUT) then hit("views.rich_text_layout", path, 1, base)
          elsif path.match?(ATTACHMENTS) || @names.attachment_partials.include?(ViewFileScan.partial(path))
            hit("views.attachment", path, 1, base)
          elsif own && @source.files("app/controllers/#{own}/**/*.rb").empty?
            hit("views.gem_template", path, 1, base)
          end
        end

        # The name `render` has for a partial: "users/mention".
        def self.partial(path) = path.delete_prefix("app/views/").sub(%r{(\A|/)_([^/.]+)[^/]*\z}, '\1\2')

        def ruby_view(path)
          each_class(path) { |node, parent| hit("views.phlex", path, node, class_line(node)) if phlex?(node, parent) }
        end

        def phlex?(node, parent) = parent.match?(/\bPhlex\b/) || method?(node, "view_template")

        def component(path)
          return hit(BY_EXTENSION[path[/\w+\z/]], path, 1, File.basename(path)) if BY_EXTENSION.key?(path[/\w+\z/])
          return unless path.end_with?(".rb")

          each_class(path) do |node, parent|
            next hit("views.phlex", path, node, class_line(node)) if phlex?(node, parent)

            hit("views.view_component", path, node, class_line(node)) if parent.match?(/\bViewComponent::Base\z/)
            component_parts(path, node)
          end
        end

        def component_parts(path, node)
          Ast.calls(node.body).each do |call|
            next unless call.receiver.nil?

            hit("views.component_slots", path, call) if %i[renders_one renders_many].include?(call.name)
            hit("views.component_inline", path, call) if call.name == :erb_template
          end
          Ast.each(node.body).grep(Prism::DefNode).each do |defined|
            hit("views.component_inline", path, defined) if %i[call render?].include?(defined.name)
          end
        end

        def each_class(path)
          Ast.each(@source.ruby(path)).grep(Prism::ClassNode).each { |node| yield node, node.superclass&.slice.to_s }
        end

        def class_line(node) = node.slice.lines.first.strip

        def method?(node, name) = Ast.each(node.body).grep(Prism::DefNode).any? { |d| d.name.to_s == name }

        # Rails' forgery protection may check Sec-Fetch-Site alone, so an
        # application can do without the tags; here the token is what counts.
        def csrf_meta_tags
          return if @source.files("app/{views,helpers,components}/**/*.{erb,haml,slim,rb}")
                           .any? { |path| csrf_call?(path) }

          @source.each_file("app/views/layouts/**/*.html.erb") do |path|
            next if path.match?(FRAME_LAYOUT) || @names.mail_layouts.include?(File.basename(path).split(".").first)

            head = @source.lines_of(path).index { |line| line.match?(/<head\b/) }
            hit("views.csrf_meta_tags", path, head + 1, "<head>") if head
          end
        end

        # Haml and Slim are searched as text.
        def csrf_call?(path)
          return false unless @source.text(path).match?(CSRF)

          tree = { ".erb" => :erb, ".rb" => :ruby }[File.extname(path)]&.then { |reader| @source.send(reader, path) }
          tree.nil? || Ast.calls(tree).any? { |call| call.name.match?(CSRF) }
        end

        def dictionary(path)
          return hit("views.locale_ruby", path, 1, File.basename(path)) unless path.end_with?(".yml")

          node = refused_yaml(YAML.parse_stream(@source.text(path)))
          hit("views.locale_yaml", path, node.start_line + 1, yaml_line(path, node)) if node
        rescue Psych::SyntaxError => e
          @source.unread[path] ||= "line #{e.line}: #{e.problem}"
        end

        def yaml_line(path, node) = @source.lines_of(path)[node.start_line].to_s.strip[0, 90]

        # The first node that cybertrain/generator/locale_yaml.rb refuses.
        def refused_yaml(stream)
          return stream.children[1] if stream.children.size > 1

          stream.each do |node|
            case node
            when Psych::Nodes::Alias then return node
            when Psych::Nodes::Scalar then return node if marked?(node) || folded?(node)
            when Psych::Nodes::Sequence
              return node if marked?(node) || node.children.any? { |child| !child.is_a?(Psych::Nodes::Scalar) }
              return node if node.style == Psych::Nodes::Sequence::FLOW && node.end_line > node.start_line
            when Psych::Nodes::Mapping
              return node if marked?(node) || node.style == Psych::Nodes::Mapping::FLOW

              keys = node.children.each_slice(2).map(&:first)
              return node if keys.any? { |key| !key.is_a?(Psych::Nodes::Scalar) }

              times = keys.map(&:value).tally
              bad = keys.find { |key| quoted?(key) || times[key.value] > 1 }
              return bad if bad
            end
          end
          nil
        end

        def marked?(node) = !node.anchor.nil? || !node.tag.nil?

        def quoted?(node)
          [Psych::Nodes::Scalar::SINGLE_QUOTED, Psych::Nodes::Scalar::DOUBLE_QUOTED].include?(node.style)
        end

        # A plain or quoted text that goes on to the next line.
        def folded?(node)
          block = [Psych::Nodes::Scalar::LITERAL, Psych::Nodes::Scalar::FOLDED].include?(node.style)
          !block && node.end_line > node.start_line
        end
      end
    end
  end
end
