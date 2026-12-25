Cybertrain::Routes.draw do
  get "/articles/:id/cover", to: "articles#cover", as: "article_cover"
  resource :session, only: [:new, :create, :destroy]
  resources :passwords, param: :token, only: [:new, :create, :edit, :update]
  resource :account, only: [:edit, :update, :destroy]
  get "/account/agent_tokens", to: "agent_tokens#index", as: "account_agent_tokens"
  post "/account/agent_tokens", to: "agent_tokens#create"
  delete "/account/agent_tokens/:id", to: "agent_tokens#destroy", as: "account_agent_token"
  get "/setup", to: "setup#new", as: "setup"
  post "/setup", to: "setup#create"
  # The desktop application's "Quit" button; 404 in any other build.
  post "/quit", to: "desktop#quit", as: "quit"
  root "articles#index"

  # Nested blocks take the mapper explicitly: `articles.resources` instead
  # of Rails' bare `resources`.
  #
  # `agent: true` opens the list, one article, create and update to
  # programs with a user's token (/account/agent_tokens), which the
  # controller judges as it judges that user; deleting is not opened.
  resources :articles, agent: true do |articles|
    articles.resources :comments, only: [:create, :destroy]
  end

  # Under /admin, for admins only (User#admin?, set with `./blog user:admin
  # EMAIL`): the article list and its delete buttons
  # (Admin::ArticlesController, gated by the AdminGate concern, whose
  # before_action is the Authentication concern's require_admin) and the
  # jobs page (/admin/jobs). The jobs page names require_admin alone
  # (skip_before_action: :require_authentication), so a visitor gets its
  # 404 rather than a redirect to sign in that shows the page exists.
  # Of these, an admin's token opens the article list (`agent: [:index]`).
  namespace :admin do |admin|
    admin.resources :articles, only: [:index, :destroy], agent: [:index]
    admin.jobs_page "/jobs", before_action: :require_admin, skip_before_action: :require_authentication
  end
end
