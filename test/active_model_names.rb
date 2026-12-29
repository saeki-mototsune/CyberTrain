# The names of cybertrain/active_model in an application that names nothing of
# ActiveRecord::, so that gen/app.rb requires that file alone
# (test/rails_error_names.rb has both).
require "cybertrain/test"
require "cybertrain/core"
require "cybertrain/active_model"

class FormsController < Cybertrain::Controller
  rescue_from "ActiveModel::StrictValidationFailed", with: :refused
  rescue_from "ActiveModel::UnknownAttributeError", with: :refused

  def refused = render(plain: "refused", status: 409)

  # What gen/controllers.rb emits for this class.
  def run_callback(name)
    case name
    when :refused then refused
    else super
    end
  end
end

def answer
  request = Cybertrain::Request.new("GET", "/", { "host" => "example.test" }, "")
  controller = FormsController.new(Cybertrain::Context.new(request))
  controller.process(:fail) { |_| yield }
  "#{controller.response.status} #{controller.response.body}"
rescue StandardError => e
  "raised #{e.class.name}"
end

test "a String of rescue_from is one of the names" do
  assert_equal "409 refused", answer { raise Cybertrain::StrictValidationFailed, "m" }
  assert_equal "409 refused", answer { raise ActiveModel::UnknownAttributeError.new(nil, "titel") }
  assert_equal "raised ArgumentError", answer { raise ArgumentError, "m" }
end

Cybertrain::Test.run!
