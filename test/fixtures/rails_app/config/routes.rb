Cybertrain::Routes.draw do
  resources :ra_notes, only: [:show, :create, :destroy]
  resources :ra_signups, only: [:create]
end
