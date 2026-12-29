Cybertrain::Routes.draw do
  get "/plain", to: "plain#index"
  get "/plain/show", to: "plain#show"
  get "/plain/raise", to: "plain#broken"
  get "/plain/denied", to: "plain#denied"
  get "/closures", to: "closures#index"
  get "/closures/show", to: "closures#show"
  get "/closures/edit", to: "closures#edit"
  get "/grouped", to: "grouped#index"
  get "/grouped/show", to: "grouped#show"
  get "/skips", to: "skips#index"
  get "/skips/open", to: "skips#open"
  get "/limited", to: "limited#index"
  get "/roles", to: "roles#index"
  get "/roles/show", to: "roles#show"
  get "/roles/edit", to: "roles#edit"
  get "/roles/keyed", to: "roles#keyed"
  get "/roles/locked", to: "roles#locked"
  get "/kids", to: "role_kids#index"
  get "/kids/show", to: "role_kids#show"
  get "/kids/edit", to: "role_kids#edit"
  get "/kids/keyed", to: "role_kids#keyed"
  get "/kids/locked", to: "role_kids#locked"
  get "/kids/kept", to: "role_kids#kept"
  get "/nested", to: "nested#index"
  get "/nested/show", to: "nested#show"
  resources :forms, only: [:index, :new, :create]
  get "/forms/missing", to: "forms#missing"
  get "/forms/keyed", to: "forms#keyed"
  get "/forms/beyond", to: "forms#beyond"
  post "/forms/open", to: "forms#open"
  resources :form_kids, only: [:new, :create]
  resources :old_forms, only: [:new]
  resources :hooks, only: [:create]
  get "/etags", to: "etags#index"
  get "/etags/bare", to: "etags#bare"
  get "/etag_kids", to: "etag_kids#index"
  %w[opened opened_every opened_some opened_else opened_none].each do |name|
    get "/#{name}", to: "#{name}#index"
    get "/#{name}/show", to: "#{name}#show"
  end
  namespace :admin do |admin|
    admin.get "/closures", to: "closures#index"
  end
end
