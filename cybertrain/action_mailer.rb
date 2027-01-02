# cybertrain/action_mailer: the class a Rails application's mailers inherit
# from, by Rails' name (docs/design.md D292). gen/app.rb requires it when a
# mailer names it.
require "cybertrain/mailer/base"

# Rails' namespace of the mailers, as far as CyberTrain has it.
# @api public
module ActionMailer
  # Another name of {Cybertrain::Mailer::Base} to inherit from: `class
  # ApplicationMailer < ActionMailer::Base`. A class of its own, not an
  # alias, as ActiveRecord::Base is.
  # @api public
  class Base < Cybertrain::Mailer::Base
  end
end
