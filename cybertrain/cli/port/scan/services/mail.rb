require "cybertrain/cli/port/scan/services/class_bodies"
require "cybertrain/cli/mailer"

module Cybertrain
  module CLI
    module Port
      # Mailers, their previews, and mailboxes.
      class MailScan < ClassScan
        MAILER_BASE = "ActionMailer::Base"
        MAILBOX_BASE = "ActionMailbox::Base"
        MACROS = {
          default: :default_rule, layout: :layout_rule, helper: :helper_rule, helper_method: :helper_method_rule,
          before_action: :callback_rule, after_action: :callback_rule, around_action: :callback_rule,
          skip_before_action: :callback_rule, skip_after_action: :callback_rule, skip_around_action: :callback_rule,
          before_deliver: "mailers.callbacks", after_deliver: "mailers.callbacks", around_deliver: "mailers.callbacks",
          append_view_path: :view_path_rule, prepend_view_path: :view_path_rule,
          "default_url_options=": "mailers.setting", "smtp_settings=": "mailers.setting",
          "delivery_method=": "mailers.setting", "delivery_job=": "mailers.setting", "asset_host=": "mailers.setting"
        }.freeze
        # What `mail` refuses (Mailer::Base::UNKNOWN_OPTIONS).
        NO_OPTIONS = %w[delivery_method delivery_method_options parts_order mime_version].freeze
        DELIVER = { deliver_later: :deliver_rule }.freeze
        HOOKS = { register_interceptor: :hook_rule, register_observer: :hook_rule,
                  register_interceptors: :hook_rule, register_observers: :hook_rule }.freeze
        # What `mail` answers in a mailbox: public methods of InboundMail, the
        # package cybertrain-mailbox's, which compares this list with them.
        INBOUND_MAIL = %i[header subject from to cc bcc reply_to recipients message_id in_reply_to date multipart?
                          mime_type text_part html_part attachments decoded].freeze

        private

        def scan
          scan_mailers
          each_class("test/mailers/previews/**/*.rb", "spec/mailers/previews/**/*.rb") do |path, body|
            hit("mailers.preview", path, body.node) if body.superclass == "ActionMailer::Preview"
          end
          scan_files(DELIVER, "app/**/*.rb", "lib/**/*.rb")
          scan_files(HOOKS, "config/**/*.rb")
          each_class("app/mailboxes/**/*.rb") { |path, body| scan_mailbox(path, body) }
        end

        def scan_mailers
          each_class("app/mailers/**/*.rb") do |path, body|
            scan_calls(path, body.macros, MACROS)
            body.macros.each { |call| scan_errors(path, call) if call.name == :rescue_from }
            body.methods.each { |method| scan_method(path, body, method) }
          end
        end

        def scan_method(path, body, method)
          if body.public.include?(method.name)
            text = "def #{method.name}#{method.parameters && "(#{method.parameters.slice})"}"
            hit("mailers.reserved_name", path, method, text) if Mailer::RESERVED.include?(method.name.to_s)
            hit("mailers.parameters", path, method, text) if open_parameters?(method.parameters)
          end
          Ast.calls(method.body).each do |call|
            rule = body_rule(call)
            hit(rule, path, call) if rule
          end
        end

        def open_parameters?(parameters)
          parameters && (parameters.block || parameters.keyword_rest.is_a?(Prism::ForwardingParameterNode))
        end

        def body_rule(call)
          return unless call.receiver.nil?
          return "mailers.mail_options" if call.name == :mail && Ast.keywords(call).keys.intersect?(NO_OPTIONS)

          "mailers.url" if call.name == :url_for
        end

        # `default from: "x", "X-Shop" => "main"`: each header's name written
        # out.
        def default_rule(call)
          lists = call.arguments&.arguments.to_a
          written = lists.all? do |list|
            (list.is_a?(Prism::KeywordHashNode) || list.is_a?(Prism::HashNode)) && list.elements.all? do |pair|
              pair.is_a?(Prism::AssocNode) && (pair.key.is_a?(Prism::SymbolNode) || pair.key.is_a?(Prism::StringNode))
            end
          end
          "mailers.macro" unless written
        end

        def layout_rule(call)
          name = Ast.positional(call).first
          kinds = [Prism::StringNode, Prism::SymbolNode, Prism::LambdaNode, Prism::FalseNode]
          written = kinds.any? { |kind| name.is_a?(kind) }
          "mailers.layout" unless (written || Ast.block?(call)) && Ast.keywords(call).empty?
        end

        def helper_rule(call) = ("mailers.helper" if Ast.block?(call))

        def helper_method_rule(call)
          named = Ast.positional(call).all? { |arg| arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::DefNode) }
          "mailers.helper" unless named
        end

        def callback_rule(call)
          named = Ast.positional(call).all? { |arg| arg.is_a?(Prism::SymbolNode) || arg.is_a?(Prism::LambdaNode) }
          allowed = call.name.start_with?("skip_") ? %w[only except] : %w[only except if unless]
          plain = Ast.keywords(call).all? do |name, value|
            allowed.include?(name) && (value.is_a?(Prism::ArrayNode) ? value.elements : [value]).all? do |part|
              part.is_a?(Prism::SymbolNode) || (part.is_a?(Prism::LambdaNode) && %w[if unless].include?(name))
            end
          end
          "mailers.callbacks" unless named && plain
        end

        def view_path_rule(call)
          text = call.slice[/["']([^"']*)["']\s*\)*\z/, 1].to_s.delete_prefix("/")
          "mailers.setting" unless text.match?(%r{\Aapp/views(/|\z)})
        end

        def deliver_rule(call)
          "mailers.wait_until" unless call.receiver.nil? || (Ast.keywords(call).keys - ["wait"]).empty?
        end

        def hook_rule(call) = ("mailers.hook" if Ast.receiver(call) == MAILER_BASE)

        def scan_mailbox(path, body)
          hit("mailboxes.base", path, body.node) if body.superclass == MAILBOX_BASE
          body.macros.each do |call|
            rule = mailbox_rule(call)
            hit(rule, path, call) if rule
          end
          Ast.calls(body.node).each do |call|
            on_mail = call.receiver.is_a?(Prism::CallNode) && call.receiver.name == :mail && call.receiver.receiver.nil?
            hit("mailboxes.mail", path, call) if on_mail && !INBOUND_MAIL.include?(call.name)
          end
        end

        def mailbox_rule(call)
          case call.name
          when :routing then "mailboxes.routing" unless plain_routing?(call)
          when :before_processing, :after_processing
            "mailboxes.callbacks" unless call.block.nil? && Ast.positional(call).size == 1 && Ast.keywords(call).empty?
          when :around_processing, :rescue_from then "mailboxes.callbacks"
          end
        end

        def plain_routing?(call)
          arguments = call.arguments&.arguments || []
          routes = arguments.flat_map { |arg| arg.respond_to?(:elements) ? arg.elements : [nil] }
          call.opening_loc.nil? && !routes.empty? && routes.all? do |route|
            route.is_a?(Prism::AssocNode) && (Ast.key(route.key) == "all" || route.key.is_a?(Prism::StringNode) ||
              route.key.is_a?(Prism::RegularExpressionNode))
          end
        end
      end
    end
  end
end
