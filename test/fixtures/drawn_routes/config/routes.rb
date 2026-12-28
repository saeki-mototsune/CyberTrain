# Single routes, patterns and blocks that a server runs, not only draws:
# gen/routes.rb beside this is what gen writes under CRuby (a compiled gen
# cannot read a block), test/cruby/route_blocks.rb holds it to that, and
# test/drawn_routes.rb asks the routes.
class LevelConstraint
  def initialize(name, low:)
    @name = name
    @low = low
  end

  def matches?(request) = request.header(@name).to_i >= @low
end

module Openings
  def self.open?(request) = request.header("x-open") == "yes"
end

Rails.application.routes.draw do
  root "drawn#index"
  get "/@:nick", to: "drawn#nick", as: :nick, nick: /[a-z][a-z0-9_]*/
  get "/@:nick/:id.png", to: "drawn#picture", as: :picture
  get "/archive/:year-:month", to: "drawn#archive", as: :archive, constraints: { year: /\d{4}/, month: /\d\d/ }
  get "/list(/:page)", to: "drawn#list", as: :list, defaults: { page: "1", kind: "all" }
  get "(/:locale)/about", to: "drawn#about", as: :about, locale: /en|ja/
  get "/files/*path/edit", to: "drawn#edit_file", as: :edit_file
  get "/files/*path", to: "drawn#file", as: :file
  get "/always", to: "drawn#always", format: true
  get "/report", to: "drawn#report", format: "json"
  match "/any", to: "drawn#any", via: :all
  match "/some", to: "drawn#some", via: [:get, :post]

  # --- what is asked of the request
  constraints(ip: /\A10\./) { get "/inside", to: "drawn#inside" }
  constraints(LevelConstraint.new("x-level", low: 3)) { get "/level", to: "drawn#level" }
  constraints(Openings.method(:open?)) { get "/open", to: "drawn#open" }
  constraints(->(request) { request.header("x-beta") == "1" }) { get "/beta", to: "drawn#beta" }
  get "/even/:id", to: "drawn#even", constraints: ->(params, _request) { params[:id].to_i.even? }

  # --- redirects
  get "/posts/:id", to: redirect("/articles/%{id}")
  get "/gone/*rest", to: redirect("/files/%{rest}", status: 302)
  get "/wide", to: redirect(path: "/list", status: 307)
  get "/by/:name", to: redirect { |params, request| "/@#{params[:name].downcase}?from=#{request.path.length}" }

  # --- helpers of blocks
  direct(:homepage) { "https://example.com/" }
  direct(:profile) { |nick, options| nick_path(nick, options) }

  get "/up" => "rails/health#show", as: :rails_health_check
end
