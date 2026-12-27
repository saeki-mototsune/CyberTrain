# cybertrain/active_record: the class a Rails application's models inherit
# from, by Rails' name (docs/design.md D267). gen/app.rb requires it when a
# file of app/models names it.
require "cybertrain/model"

# Rails' namespace of the models, as far as CyberTrain has it.
# @api public
module ActiveRecord
  # Another name of {Cybertrain::Model} to inherit from:
  # `class ApplicationRecord < ActiveRecord::Base`. A class of its own, not an
  # alias: to Spinel a class opened again with its superclass under another
  # name is a superclass mismatch (spikes/NOTES.md rule 134).
  # @api public
  class Base < Cybertrain::Model
  end
end
