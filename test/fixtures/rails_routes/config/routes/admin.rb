# frozen_string_literal: true

# Part of gen as config/routes.rb is, so any Ruby is good here (docs/design.md D272).
namespace :office do
  root "desks#index"
  resources :desks, only: [:index, :show] do # a comment, with "quotes"
    resources :drawers, only: %i[index show], controller: 'desks/drawers'
    member do
      post :clean
      get "photo", format: false
    end
    collection { get :free }
    get :map, on: :new
  end

  with_options only: [:index], module: :annex do
    resources :chairs
    resources :lamps,
              path: "lights",
              constraints: { id: %r{[^/]+} }
  end

  %w(east west).each do |wing|
    get "wings/#{wing}", to: "wings##{wing}", as: "#{wing}_wing"
  end
  sides = [:north, "south"]
  sides.each { |side| resources side, only: :index }

  concern :stampable do |options|
    resources :stamps, only: options[:only]
  end
  concern(:filed) { resources :folders, **{ only: :index } }
  resources :letters, only: [], concerns: :filed do
    concerns :stampable, only: [:index]
    get :envelope
  end

  if Rails.env.production?
    get "vault", to: "vaults#show"
  elsif Rails.env == "test"
    get "test_vault", to: "vaults#show"
  else
    get "open_vault", to: "vaults#show"
  end
  get("bell", to: "bells#ring", :as => :ring) unless Rails.env.local?

  scope constraints: SeenConstraint.new do
    get 'seen', to: 'seen#index', defaults: { depth: 3, admin: false, kind: :short }
  end
  constraints VersionConstraint.new(version: 2) do
    get "seen", to: "seen#second", as: "second_seen"
  end
  floors = { up: "ascend", down: "descend" }.map { |word, action| [word, action] }
  floors.each do |word, action|
    get word, to: "stairs##{action}", constraints: { step: /x/ }.reject { |key, _| key == :step }
  end
  (1..2).each { |year| get "years/#{year + 2024}", to: "years#show", as: "year_#{year + 2024}" }
  resource :badge, only: [:show], path_names: { edit: "alter" }, shallow: true
  nothing = nil
  scope as: "x", path: "why", controller: nothing do
    get :zed, to: "zeds#show", constraints: { id: /z/i } if false
    shallow { resources(:yaks, only: :show) { resources :horns, only: [:index, :show] } }
  end
end
