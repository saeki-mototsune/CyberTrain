# Cybertrain::Mailer::MailFormats -- what `mail`'s block is given
# (docs/design.md D292).

module Cybertrain
  class Mailer
    # Collects the parts of a mail from {Base#mail}'s block: `format.html` and
    # `format.text`, each the text of its block, or the action's view without
    # one. The text part is written first, whatever the order.
    # @api public
    class MailFormats
      attr_reader :html_part, :text_part

      def initialize(mailer, views)
        @mailer = mailer
        @views = views
        @html_part = ""
        @text_part = ""
      end

      # @return [nil]
      # @api public
      def html
        @mailer.mail_format = "html"
        @html_part = block_given? ? yield.to_s : view_of("html")
        nil
      end

      # @return [nil]
      # @api public
      def text
        @mailer.mail_format = "text"
        @text_part = block_given? ? yield.to_s : view_of("text")
        nil
      end

      def view_of(format)
        file = @mailer.find_view(@views, format)
        raise Template::MissingTemplate, @mailer.missing_view("#{@views[0]}.#{format}.erb") if file.empty?

        @mailer.render_view(file, format, @mailer.mailer_layout)
      end
    end
  end
end
