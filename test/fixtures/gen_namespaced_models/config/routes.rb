# The application of test/model_places.rb.
Cybertrain::Routes.draw do
  resources :accounts, only: [:show] do
    resources :account_imports, only: [:show]
  end
  resources :account_imports, only: [:new, :create, :show]
end
