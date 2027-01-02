# Cybertrain::Template::HelperOwner -- an object other than the controller
# whose `helper_method`s its views call (docs/design.md D292): the mailer
# whose mail is rendered. Template::Helpers#helper_call asks it after the
# controller.

module Cybertrain
  module Template
    # @api private
    class HelperOwner
      # Whether `name` is one of its helper methods: gen/mailers.rb overrides
      # it with a `case` over the names.
      def helper_method?(name) = false

      # Calls the helper method `name`, as Controller#call_helper_method.
      def call_helper_method(name, args, kwargs) = nil
    end

    # The owner of views without one.
    NO_HELPER_OWNER = HelperOwner.new
  end
end
