namespace :v1 do
  resources :widgets, only: [:index, :show], param: :key
  draw :shared
end
