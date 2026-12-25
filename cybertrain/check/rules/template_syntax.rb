module Cybertrain
  module Check
    module Rules
      # A template the framework's parser refuses. An error for one that
      # nothing renders too: a production binary parses every template when it
      # starts, and does not start (Template::Engine.embedded). So no comment
      # switches it off either.
      module TemplateSyntax
        RULES = [Rule.new("template-syntax", "error", "a template that does not parse", disableable: false)].freeze

        def self.run(app, findings)
          app.templates.each do |source|
            unless source.text.valid_encoding?
              findings.add("template-syntax", Check.encoding_span(source.file, source.text), NOT_UTF8)
              next
            end
            error = source.error
            next if error.nil?

            message = error.message.sub(/\A#{Regexp.escape(source.key)}:\d+: /, "")
            findings.add("template-syntax", source.span(error.src_at), message)
          end
        end
      end
    end
  end
end
