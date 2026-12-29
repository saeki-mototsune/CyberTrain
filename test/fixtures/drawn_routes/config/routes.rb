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

class Mover
  def initialize(place) = (@place = place)
  def call(params, _request) = "/#{@place}/#{params[:id]}.#{params[:format]}"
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
  get "/kind/:id", to: "drawn#even", defaults: { kind: "a" },
                   constraints: ->(params, _request) { params[:kind] == "a" && params[:format] == "json" }
  get "/keyed/:id", to: "drawn#even", constraints: ->(request) { request.params["key"] == request.params[:id] }
  constraints(->(request) { !request.session[:user_id].nil? }) { get "/signed_in", to: "drawn#beta" }
  match "/verb", to: "drawn#some", via: :all, constraints: { request_method: "GET" }
  get "/pair/*path/x/*rest/y", to: "drawn#file"

  # --- redirects
  get "/posts/:id", to: redirect("/articles/%{id}")
  get "/gone/*rest", to: redirect("/files/%{rest}", status: 302)
  get "/wide", to: redirect(path: "/list", status: 307)
  get "/by/:name", to: redirect { |params, request| "/@#{params[:name].downcase}?from=#{request.path.length}" }

  get "/typed/:id", to: redirect("/x/%{id}.%{format}")
  get "/told/:id", to: redirect { |params| "/#{params[:page]}/#{params[:id]}.#{params[:format]}" }, defaults: { page: 1 }
  get "/moved/:id", to: redirect(Mover.new("m"), status: 302)
  get "/secure", to: redirect(protocol: "https")
  get "/hosted", to: redirect(host: "new.example")
  get "/raw/*to", to: redirect { |params, _request| "/#{params[:to]}" }
  get "/whole/:name", to: redirect { |params, _request| "https://#{params[:name]}.example.com/" }
  get "(/:locale)/old/:page", to: redirect("/%{locale}/%{page}")

  # --- a part of the path that the request's own page fills
  scope "(:locale)", locale: /en|ja/ do
    resources :drawn_articles, only: [:index, :show, :edit]
  end

  # --- helpers of blocks
  direct(:homepage) { "https://example.com/" }
  direct(:profile) { |nick, options| nick_path(nick, options) }

  get "/up" => "rails/health#show", as: :rails_health_check
end
