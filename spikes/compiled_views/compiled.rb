# Pages through the methods emit.rb wrote (docs/design.md D225).
require_relative "hook"
require_relative "compiled_views"

module Cybertrain
  class Controller
    def page_text(name, locals, layout, format)
      env = view_env(Rendering.stringify_locals(locals))
      helpers = Views.helpers_builder.call(self)
      engine = Views.configured_engine
      interp = Template::CompiledInterpreter.new(helpers)
      return interp.render(engine.template(Rendering.format_template(controller_path, name, format)), env) unless format == :html

      page = interp.render(engine.template("#{controller_path}/#{name}"), env)
      return page if layout.empty?

      env["__content"] = SafeString.of(page)
      interp.render(engine.template(layout), env)
    end
  end
end
