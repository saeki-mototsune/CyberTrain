Cybertrain::Routes.draw do
  resources :articles, agent: true do |articles|
    articles.resources :comments, only: [:create, :destroy], agent: [:create]
  end
  resources :events, only: [:index, :create, :update, :destroy], agent: [:create, :update, :destroy]
  resource :profile, only: [:show, :update], agent: true
  namespace :admin do |admin|
    admin.resources :articles, only: [:index, :destroy], agent: true
  end
  resources :notes, only: [:index]
  resources :tickets, only: [:create, :update], agent: true
  resources :memos, only: [:create, :update], agent: true
  resources :visits, only: [:create, :update], agent: true
end
