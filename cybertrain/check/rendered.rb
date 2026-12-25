require "cybertrain/check/template_walk"

module Cybertrain
  module Check
    # Which templates nothing seems to render: a fault in one stops no page,
    # so it is a warning there. Read from names alone, and on the side of the
    # warning: a template counts as rendered when its name, or what renders it
    # by name, stands somewhere in the application.
    class Rendered
      # @param app [App]
      def initialize(app)
        @words = (app.ruby_index.names + app.template_names.names).to_set { |name| name[%r{[^/]*\z}] }
        @constants = app.ruby_index.constants
        # `render @comments`.
        @records = Dir.glob("app/models/**/*.rb").to_set { |file| File.basename(file, ".rb") }
      end

      # @param source [TemplateSource]
      def include?(source)
        return true if source.key.start_with?("layouts/")

        name = File.basename(source.key)[/\A_?([^.]*)/, 1]
        if source.key.start_with?("__components/")
          # Its class names it once, `CardComponent.new` again.
          return @words.include?(name.delete_suffix("_component")) || @constants[Inflector.camelize(name)] > 1
        end

        @words.include?(name) || @words.include?("#{name}_action") ||
          (File.basename(source.key).start_with?("_") && @records.include?(name))
      end

      # The severity of a fault in source that is otherwise an error.
      def severity(source) = include?(source) ? "error" : "warning"
    end
  end
end
