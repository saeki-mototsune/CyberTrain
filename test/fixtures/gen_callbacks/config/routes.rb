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
  namespace :admin do |admin|
    admin.get "/closures", to: "closures#index"
  end
end
