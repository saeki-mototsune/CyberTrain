require "cybertrain/cli/port/scan/services/class_bodies"

module Cybertrain
  module CLI
    module Port
      # config/application.rb, the environments, the initializers, puma.rb,
      # Procfile, cable.yml and storage.yml. What a new application has as
      # generated is not reported: `cybertrain new` writes config/app.rb.
      class ConfigScan < ClassScan
        # The settings of development and test come with the generated application.
        LOCAL = %w[config/environments/development.rb config/environments/test.rb].freeze
        ENVIRONMENTS = (LOCAL + ["config/environments/production.rb"]).freeze

        # config.<name> = ..., or a call on it. A longer name is looked up first.
        SETTINGS = {
          "filter_parameters" => :filter_rule,
          "time_zone" => "config.time_zone",
          "session_store" => "config.session_store",
          "action_dispatch.cookies_rotations" => "config.cookies",
          "content_security_policy" => "config.content_security_policy",
          "permissions_policy" => "config.permissions_policy",
          "cache_store" => :cache_rule,
          "middleware" => :middleware_rule,
          "exceptions_app" => "config.exceptions_app",
          "action_dispatch.x_sendfile_header" => "config.sendfile",
          "action_mailer.smtp_settings" => "config.smtp",
          "hosts" => "config.hosts",
          "log_tags" => :log_tags_rule,
          "i18n.default_locale" => "config.i18n",
          "i18n.available_locales" => "config.i18n",
          "i18n.fallbacks" => :fallbacks_rule,
          "autoload_paths" => "config.load_paths",
          "eager_load_paths" => "config.load_paths",
          "autoload_once_paths" => "config.load_paths",
          "after_initialize" => "config.after_initialize",
          "to_prepare" => "config.to_prepare",
          "active_storage.previewers" => "config.attachments",
          "active_storage.analyzers" => "config.attachments",
          "active_storage.video_preview_arguments" => "config.attachments",
          "active_storage.video_preview_input_arguments" => "config.attachments",
          "active_storage.variable_content_types" => "config.attachments",
          "action_mailbox.ingress" => :ingress_rule,
          "x" => "config.custom"
        }.freeze
        # Other calls of the configuration files, by name.
        CALLS = {
          on_load: "config.patch", prepend: :patch_rule, class_eval: "config.patch", inflections: "config.inflections",
          register: :register_rule, register_alias: :register_rule, subscribe: :subscribe_rule,
          credentials: "config.credentials", "smtp_settings=": :smtp_rule
        }.freeze
        PUMA_LINES = %i[threads port environment pidfile state_path bind worker_timeout prune_bundler
                        preload_app! worker_boot_timeout].freeze
        PUMA_PLUGINS = %w[tmp_restart solid_queue].freeze
        LOCAL_CACHES = %w[solid_cache_store null_store].freeze
        GENERATED_ROOT = %r{join\("(tmp/)?storage"\)|\A"?(tmp/)?storage"?\z}
        STREAM_ADAPTERS = %w[solid_cable async test inline].freeze

        private

        def scan
          @source.each_file("config/application.rb", "config/{environments,initializers}/**/*.rb") do |path|
            next if LOCAL.include?(path)

            custom = path.start_with?("config/environments/") && !ENVIRONMENTS.include?(path)
            hit("config.environment", path, 1, File.basename(path, ".rb")) if custom
            scan_settings(path)
          end
          @source.guard("config.ru") { scan_rackup }
          @source.guard("config/puma.rb") { scan_puma }
          @source.guard("Procfile") { scan_procfile }
          @source.guard("config/cable.yml") { scan_cable }
          @source.guard("config/storage.yml") { scan_storage }
        end

        def scan_settings(path)
          tree = @source.ruby(path) or return
          inner = {}
          seen = {}
          Ast.each(tree).select { |node| config_node?(node) }.each do |call|
            names = config_names(call) or next
            next if inner[call]

            Ast.calls(call.receiver).each { |part| inner[part] = true }
            rule = setting_rule(names, call)
            place = [rule, call.location.start_line]
            hit(rule, path, call) if rule && !seen[place]
            seen[place] = true
          end
          scan_calls(path, Ast.calls(tree), CALLS)
          reopened_classes(tree).each { |node| hit("config.patch", path, node) }
        end

        # `a.b += 1` and `a.b ||= 1` are nodes of their own in Prism.
        def write?(node) = node.is_a?(Prism::CallOperatorWriteNode) || node.is_a?(Prism::CallOrWriteNode)

        def config_node?(node) = node.is_a?(Prism::CallNode) || write?(node)

        # What the call gives to the setting.
        def given(call) = write?(call) ? call.value : call.arguments

        # `config.a.b = 1` as ["a", "b"]; nil for a call that is not on the
        # application's configuration.
        def config_names(call)
          names = []
          if write?(call)
            names << call.read_name.to_s
            call = call.receiver
          end
          while call.is_a?(Prism::CallNode)
            return names.reverse if call.name == :config && !names.empty? && application?(call.receiver)

            names << call.name.to_s.delete_suffix("=")
            call = call.receiver
          end
        end

        def application?(receiver)
          receiver.nil? || receiver.slice == "Rails.application" || receiver.slice.end_with?("::Application")
        end

        def setting_rule(names, call)
          rule = (1..names.size).to_a.reverse.filter_map { |size| SETTINGS[names.first(size).join(".")] }.first
          rule.is_a?(Symbol) ? send(rule, call) : rule
        end

        # `class ActionView::Base`, `module Rails`: opened to be patched.
        def reopened_classes(tree)
          ClassBodies.of(tree).map(&:node).select do |node|
            node.constant_path.slice.match?(/\A(::)?(Rails|Active[A-Z]\w+|Action[A-Z]\w+|Rack|Arel)\b/)
          end
        end

        def filter_rule(call)
          values = Ast.each(given(call)).to_a
          pattern = values.any? { |node| node.is_a?(Prism::RegularExpressionNode) || node.is_a?(Prism::LambdaNode) }
          return "config.filter_pattern" if pattern

          "config.filter_parameters" if values.any? { |node| Ast.literal(node) }
        end

        def cache_rule(call)
          store = Ast.each(given(call)).filter_map { |node| Ast.literal(node) }.first
          "config.cache_store" unless store.nil? || LOCAL_CACHES.include?(store)
        end

        # `delete` takes a Rails middleware out, and there is none.
        def middleware_rule(call) = ("config.middleware" unless call.slice.include?("middleware.delete"))

        def log_tags_rule(call)
          tags = Ast.each(given(call)).filter_map { |node| Ast.literal(node) }
          lambdas = Ast.each(given(call)).any?(Prism::LambdaNode)
          "config.log_tags" if lambdas || !(tags - %w[request_id remote_ip]).empty?
        end

        # Fallbacks change nothing when the application has one locale.
        def fallbacks_rule(_call)
          locales = @source.files("config/locales/**/*.{yml,yaml}").flat_map do |path|
            @source.text(path).scan(/^["']?([a-z]{2,3}(?:-[A-Za-z]+)?)["']?:\s*(?:#.*)?$/).flatten
          end
          "config.i18n_fallbacks" if locales.uniq.size > 1
        end

        def ingress_rule(call) = ("mailboxes.ingress" unless Ast.literal(Ast.positional(call).first) == "relay")

        def patch_rule(call) = ("config.patch" if call.receiver && call.receiver.slice.match?(/\A(::)?[A-Z]/))

        def register_rule(call) = ("config.mime_type" if Ast.receiver(call).to_s.delete_prefix("::") == "Mime::Type")

        def smtp_rule(call) = ("config.smtp" if Ast.receiver(call) == "ActionMailer::Base")

        def subscribe_rule(call) = ("config.notifications" if Ast.receiver(call) == "ActiveSupport::Notifications")

        def scan_rackup
          return unless @source.exist?("config.ru")

          Ast.calls(@source.ruby("config.ru")).each do |call|
            hit("config.middleware", "config.ru", call) if call.name == :use && call.receiver.nil?
          end
        end

        # One finding, at the first line that `rails new` does not write.
        def scan_puma
          path = "config/puma.rb"
          return unless @source.exist?(path)

          found = ClassBodies.each_statement(@source.ruby(path)).flat_map { |node| puma_calls(node) }.first
          hit("config.puma", path, found) if found
        end

        def puma_calls(node)
          case node
          when Prism::CallNode then generated_puma?(node) ? [] : [node]
          when Prism::IfNode, Prism::UnlessNode
            ClassBodies.each_statement(node.statements).flat_map { |inner| puma_calls(inner) }
          else []
          end
        end

        def generated_puma?(call)
          return true if PUMA_LINES.include?(call.name) || %i[require require_relative].include?(call.name)

          call.name == :plugin && PUMA_PLUGINS.include?(Ast.literal(Ast.positional(call).first))
        end

        def scan_procfile
          return unless @source.exist?("Procfile")

          @source.text("Procfile").lines.each_with_index do |line, index|
            name = line[/\A([\w-]+):/, 1]
            hit("config.procfile", "Procfile", index + 1, line.strip[0, 90]) if name && !%w[web release].include?(name)
          end
        end

        def scan_cable
          each_setting("config/cable.yml", "adapter") do |adapter, path, line|
            return hit("config.cable", path, line, "adapter: #{adapter}") unless STREAM_ADAPTERS.include?(adapter)
          end
        end

        def scan_storage
          path = "config/storage.yml"
          return unless @source.exist?(path)
          return hit("config.storage_computed", path, 1) unless @source.text(path).match?(/^\s+service:/)

          each_setting(path, "service") do |service, _, line|
            next if service == "Disk"

            hit(service == "S3" ? "config.storage_s3" : "config.storage_service", path, line, "service: #{service}")
          end
          each_setting(path, "root") do |root, _, line|
            hit("config.storage_root", path, line, root) unless root.match?(GENERATED_ROOT)
          end
        end

        # The lines `key: value` of a YAML file that may hold ERB.
        def each_setting(path, key)
          return unless @source.exist?(path)

          @source.text(path).lines.each_with_index do |line, index|
            value = line[/\A\s+#{key}:\s*(.+?)\s*$/, 1]
            yield value, path, index + 1 if value
          end
        end
      end
    end
  end
end
