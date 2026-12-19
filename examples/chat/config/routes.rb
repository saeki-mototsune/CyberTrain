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

  # The bot API, at the original's paths (messages, and boosts on them): the bot's key
  # ("<id>-<token>") in the path, outside CSRF
  # (skip_forgery_protection in Messages::ByBotsController).
  get "/rooms/:room_id/:bot_key/messages", to: "messages/by_bots#index", as: "room_bot_messages"
  post "/rooms/:room_id/:bot_key/messages", to: "messages/by_bots#create"
  patch "/rooms/:room_id/:bot_key/messages/:id", to: "messages/by_bots#update", as: "room_bot_message"
  put "/rooms/:room_id/:bot_key/messages/:id", to: "messages/by_bots#update"
  delete "/rooms/:room_id/:bot_key/messages/:id", to: "messages/by_bots#destroy"
  post "/rooms/:room_id/:bot_key/messages/:message_id/boosts", to: "messages/boosts/by_bots#create",
                                                               as: "room_bot_message_boosts"
  delete "/rooms/:room_id/:bot_key/messages/:message_id/boosts/:id", to: "messages/boosts/by_bots#destroy",
                                                                     as: "room_bot_message_boost"

  # Administration: bots and the jobs page.
  namespace :admin do |admin|
    admin.resources :bots, only: [:index, :create, :edit, :update, :destroy] do |bots|
      bots.patch "key", to: "bots#reset_key", on: :member
    end
    admin.jobs_page "/jobs", before_action: :require_admin, skip_before_action: :require_authentication
  end
end
