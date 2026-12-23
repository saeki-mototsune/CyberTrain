Cybertrain::Routes.draw do
  namespace :admin do |admin|
    admin.resources :users, only: [:index, :show], param: :login
    admin.resources :reports, only: [:index]
  end
  namespace :public do |pub|
    pub.resources :posts, only: [:index]
  end
end
