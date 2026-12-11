Cybertrain::Routes.draw do
  resource :session, only: [:new, :create, :destroy]
  resources :passwords, param: :token, only: [:new, :create, :edit, :update]
  resource :account, only: [:edit, :update, :destroy]
  get "/sign_up", to: "registrations#new", as: "sign_up"
  post "/sign_up", to: "registrations#create"

  # The last room visited, or the first one.
  root "rooms#index"

  # Rooms, their messages (older pages, posting, editing) and each
  # member's involvement; boosts hang off a message.
  resources :rooms do |rooms|
    rooms.resources :messages, only: [:index, :create, :edit, :update, :destroy]
    rooms.resource :involvement, only: [:update]
  end
  resources :messages, only: [] do |messages|
    messages.resources :boosts, only: [:create, :destroy]
  end

  # People, and the direct room with one of them.
  resources :users, only: [:index, :show]
  post "/users/:id/direct", to: "directs#create", as: "user_direct"

  get "/search", to: "searches#index", as: "search"

  # The bot API: Authorization: Bearer <bot token>, outside CSRF
  # (skip_forgery_protection in Api::MessagesController).
  get "/api/rooms/:room_id/messages", to: "api/messages#index", as: "api_room_messages"
  post "/api/rooms/:room_id/messages", to: "api/messages#create"

  # Administration: bots and the jobs page.
  namespace :admin do |admin|
    admin.resources :bots, only: [:index, :create, :destroy]
    admin.jobs_page "/jobs", before_action: :require_admin, skip_before_action: :require_authentication
  end
end
