class Gone < StandardError
end

class Denied < StandardError
end

# The base of the fixture: class methods that declare callbacks, its own and
# Guarding's, and rescue_from closures. Every callback notes its name in the
# X-Trail header.
class ApplicationController < ActionController::Base
  include Guarding

  rescue_from Gone do |error|
    # The block's parameter is the exception, as in Rails.
    mark "gone"
    next render(plain: "gone: #{error.message}", status: :gone) if params[:short].nil?

    head :gone
  end
  rescue_from Denied, with: :denied_with

  # Called for each action it closes, by a class and its child.
  def self.require_role(role = "admin", **options)
    before_action -> { head :forbidden unless params[:admin] == "1" }, **options
    around_action(**options) { |c, action| c.role_step("role+", &action) }
    after_action(**options) { mark "role-" }
  end

  def self.traced(**options) = after_action :note_trace, **options

  def role_step(word)
    mark word
    yield
  end

  private

  def mark(word)
    @trail = @trail.nil? ? word : "#{@trail} #{word}"
    response.set_header("X-Trail", @trail)
  end

  def note_trace = mark("trace")

  def denied_with(error)
    render plain: "denied: #{error.message}", status: :forbidden
  end
end
