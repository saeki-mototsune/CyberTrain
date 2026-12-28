# cybertrain/rails_names: the names a Rails controller uses for what
# CyberTrain has under its own (docs/design.md D265). Controllers may inherit
# ActionController::Base, `rescue_from` and `raise` may name
# ActionController's exceptions, and Rails.env and Rails.logger answer.
#
# Only names whose meaning is the same here are given; another one stays an
# "uninitialized constant" (ActiveRecord's are not here, for one).
require "cybertrain/config"
require "cybertrain/http/query"
require "cybertrain/logger"
require "cybertrain/params"
require "cybertrain/controller"

# Rails' namespace of the controllers, as far as CyberTrain has it.
# @api public
module ActionController
  # Another name of {Cybertrain::Controller} to inherit from:
  # `class ApplicationController < ActionController::Base`. A class of its
  # own, not an alias: a class cannot be reopened through an alias.
  # @api public
  class Base < Cybertrain::Controller
  end

  # The base of a controller without the CSRF check, as in Rails, whose API
  # controllers do not include it: for clients that send a credential of
  # their own. Everything else is {Cybertrain::Controller}'s, the session and
  # views included. `protect_from_forgery` turns the check on.
  # @api public
  class API < Cybertrain::Controller
    Cybertrain::Controller::WITHOUT_FORGERY_CHECK << self.name
  end

  # @api public
  BadRequest = Cybertrain::QueryInvalid
  # @api public
  InvalidAuthenticityToken = Cybertrain::InvalidAuthenticityToken
  # @api public
  MissingFile = Cybertrain::MissingFile
  # @api public
  ParameterMissing = Cybertrain::Params::ParameterMissing
  # @api public
  RoutingError = Cybertrain::RoutingError
  # @api public
  TooManyRequests = Cybertrain::TooManyRequests
  # @api public
  UnfilteredParameters = Cybertrain::Params::UnfilteredParameters
  # @api public
  UnknownFormat = Cybertrain::UnknownFormat

  # Rails' module of {Cybertrain::Controller#redirect_to}, for its exception.
  # @api public
  module Redirecting
    # @api public
    UnsafeRedirectError = Cybertrain::UnsafeRedirectError
  end
end

# Rails' namespace of what every controller shares, for the one name of it an
# application rescues.
# @api public
module AbstractController
  # @api public
  DoubleRenderError = Cybertrain::DoubleRenderError
end

# Rails' namespace of what a model takes, for the one name of it a controller
# rescues.
# @api public
module ActiveModel
  # @api public
  ForbiddenAttributesError = Cybertrain::ForbiddenAttributesError
end

# What Rails' own module answers and CyberTrain has. There is no Rails.root:
# a compiled program finds its files from the directory it is started in.
# @api public
module Rails
  # {Cybertrain.env}: `Rails.env.production?`, `Rails.env == "staging"`.
  # @return [Cybertrain::Environment]
  # @api public
  def self.env = Cybertrain.env

  # {Cybertrain.logger}.
  # @return [Cybertrain::Logger]
  # @api public
  def self.logger = Cybertrain.logger
end
