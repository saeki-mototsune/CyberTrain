require "cybertrain/cli/port/scan/services/class_bodies"

module Cybertrain
  module CLI
    module Port
      # Mailers, their previews, and mailboxes.
      class MailScan < ClassScan
        MAILER_BASE = "ActionMailer::Base"
        MAILBOX_BASE = "ActionMailbox::Base"
        MACROS = {
          default: :default_rule, layout: :layout_rule,
          helper: "mailers.helper", helper_method: "mailers.helper",
          before_action: "mailers.callbacks", after_action: "mailers.callbacks", around_action: "mailers.callbacks",
          before_deliver: "mailers.callbacks", after_deliver: "mailers.callbacks", around_deliver: "mailers.callbacks",
          rescue_from: "mailers.callbacks", append_view_path: "mailers.setting", prepend_view_path: "mailers.setting",
          "default_url_options=": "mailers.setting", "smtp_settings=": "mailers.setting",
          "delivery_method=": "mailers.setting", "delivery_job=": "mailers.setting", "asset_host=": "mailers.setting"
        }.freeze
        MAIL_OPTIONS = %w[to subject from body template_name template_path cc bcc reply_to].freeze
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
          bases = []
          subclasses = 0
          each_class("app/mailers/**/*.rb") do |path, body|
            body.superclass == MAILER_BASE ? bases << [path, body] : subclasses += 1
            scan_mailer(path, body)
          end
          bases.each do |path, body|
            unused = subclasses.zero? && body.name == "ApplicationMailer"
            hit(unused ? "mailers.base_unused" : "mailers.base", path, body.node)
          end
        end

        def scan_mailer(path, body)
          hit("mailers.nested_name", path, body.node) if inside_model?(body)
          scan_calls(path, body.macros, MACROS)
          body.methods.each { |method| scan_method(path, body, method) }
        end

        def scan_method(path, body, method)
          if body.public.include?(method.name) && open_parameters?(method.parameters)
            hit("mailers.parameters", path, method, "def #{method.name}(#{method.parameters.slice})")
          end
          Ast.calls(method.body).each do |call|
            rule = body_rule(call) or next
            line = call.location.start_line
            rule == "mailers.headers" ? hit(rule, path, line, source_line(path, line)) : hit(rule, path, call)
          end
        end

        def open_parameters?(parameters)
          parameters && (parameters.rest || parameters.keyword_rest || parameters.block)
        end

        def body_rule(call)
          return unless call.receiver.nil?
          return "mailers.headers" if call.name == :headers
          return "mailers.mail_options" if call.name == :mail && !plain_mail?(call)

          "mailers.url" if call.name == :url_for
        end

        def plain_mail?(call)
          options = Ast.keywords(call)
          call.block.nil? && Ast.positional(call).empty? &&
            options.all? { |name, value| MAIL_OPTIONS.include?(name) && !value.is_a?(Prism::ArrayNode) }
        end

        def default_rule(call)
          one_line = call.location.start_line == call.location.end_line
          "mailers.macro" unless one_line && Ast.keywords(call).keys == ["from"]
        end

        def layout_rule(call)
          name = Ast.positional(call).first
          literal = name.is_a?(Prism::StringNode) || name.is_a?(Prism::FalseNode)
          "mailers.layout" unless literal && Ast.keywords(call).empty?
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
