# A controller concern. The fixture app has no Current.user, so
# the admin check reads the x-admin header. The after_action block is a
# method of the module in gen/concerns/** (ClosureLift): it runs as the
# controller, as in Rails, so self.class is the including class, where
# ApplicationController.gate_header and the class_methods forwarder answer.
module AdminGate
  extend ActiveSupport::Concern

  included do
    before_action :require_admin
    helper_method :admin?
    after_action { |c| c.response.set_header(self.class.gate_header("Per-Page"), self.class.per_page.to_s) }
  end

  class_methods do
    def per_page = 50

    # Each of these is also the name of an instance method a
    # GatedController has: AdminGate's own (below), GatedController's,
    # ApplicationController's, Stamped's (ApplicationController's concern)
    # and Auditing's (GatedController's other concern).
    def gate_limit = 51
    def class_limit = 52
    def parent_limit = 53
    def stamp_limit = 54
    def audit_limit = 55
  end

  def admin? = request.header("x-admin") == "1"
  def require_admin = (render plain: "Not Found", status: :not_found unless admin?)
  def gate_limit = 1
end
