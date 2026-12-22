# Loaded by the measured programs (docs/design.md D225): with
# RENDER_LOOP=N in the environment a page is rendered N times over, in
# batches, and the CPU time of the process per render goes to stderr. The loop
# repeats what Controller#render_template does for a page (its environment,
# its helpers, the page and the layout) on the request's own records. The article
# page reads its comments from the template, so its loop runs that query too,
# as a request does. Without RENDER_LOOP a request does what the
# framework's own render_template does.
module RenderLoop
  TIMES = ENV.fetch("RENDER_LOOP", "0").to_i
  BATCHES = 10

  def self.now = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
end

module Cybertrain
  class Controller
    def render_template(name, locals = {}, layout: controller_layout(@action_name), format: :html)
      body = page_text(name, locals, layout, format)
      if RenderLoop::TIMES > 0
        # Once unmeasured, then the batches.
        batch = -1
        while batch < RenderLoop::BATCHES
          t0 = RenderLoop.now
          i = 0
          while i < RenderLoop::TIMES
            body = page_text(name, locals, layout, format)
            i += 1
          end
          us = (RenderLoop.now - t0) * 1_000_000.0 / RenderLoop::TIMES
          warn "render #{controller_path}/#{name} #{body.bytesize} #{us.round(2)}" if batch >= 0
          batch += 1
        end
      end
      send_rendered(body, format == :html ? HTML_CONTENT_TYPE : Request.mime_type(format))
    end

    # The interpreter, as in the framework. compiled.rb and handwritten.rb
    # replace this.
    def page_text(name, locals, layout, format)
      env = view_env(Rendering.stringify_locals(locals))
      helpers = Views.helpers_builder.call(self)
      Rendering.page_body(self.class.name, controller_path, name, env, helpers, layout, format)
    end
  end
end
