# The forms of a Rails application's routes that CyberTrain draws, written as
# Rails takes them. test/gen_rails_routes.rb compares the table with
# rails_table.txt, which is Rails 8.1.1's own:
#
#   script/compare-routes --gems DIR --table test/fixtures/rails_routes
class SeenConstraint
  def matches?(request) = request.header("x-seen") == "1"
end

class InsideOnly
  def self.matches?(request) = request.header("x-inside") == "1"
end

class VersionConstraint
  def initialize(version:)
    @version = version
  end

  def matches?(request) = request.header("x-version") == @version.to_s
end

def draw_extras(mapper)
  mapper.resources :extras, only: :show
end

Rails.application.routes.draw do
  # --- blocks
  resources :posts do
    resources :comments, only: [:index, :create] do
      member { post :flag }
      collection do
        get :recent
        get "top-rated"
      end
    end
    member do
      get :preview
      patch "publish"
    end
    collection { get :search }
    get :history
    get "archive", on: :member
    post :import, on: :collection
    get :template, on: :new
    new do
      get :blank
    end
  end
  resources :photos do
    resources :tags do
      get :cloud, on: :collection
    end
    member { get :raw }
  end

  # --- several names, only: and except:
  resources :cats, :dogs, only: :show
  resources :birds, only: "index"
  resources :fish, except: %w[destroy update]
  resources :horses, except: :destroy, only: %i[index show destroy]
  resources :empties, only: [] do
    get :full
    resources :halves, only: [:index]
  end
  resource :session, :cart, only: [:show, :destroy]

  # --- the options of resources
  resources :stories, module: :press, only: [:index, :show]
  resources :entries, controller: "blog/posts", as: :articles, path: "blog" do
    get :print, on: :member
    resources :notes, only: [:index, :show]
  end
  resources :pages, param: :slug, path: "p" do
    resources :blocks, only: :index
    get :source, on: :member
  end
  resources :invoices, path_names: { new: "nuovo", edit: "modifica" } do
    resources :lines, only: [:new, :edit]
  end
  resources :feeds, defaults: { format: "json", version: 2 }, only: :index
  resources :readings, constraints: { id: /\d+/ }, only: [:show] do
    resources :marks, only: [:show]
  end
  resources :tokens, id: /[a-f0-9]+/, only: [:show]
  resources :reports, format: "html", only: [:index, :show] do
    get :chart, format: /svg|png/
  end
  resources :news, :sheep, only: [:index, :show, :new]
  resources "well_known", only: [:index]

  # --- resource, and resources in it
  resource :profile do
    get :card
    get :badge, on: :member
    get :all, on: :collection
    resources :links, only: [:index, :show]
    resource :avatar, only: [:show, :update], module: "profiles"
    collection { post :sync }
    member { delete :wipe }
    new { get :wizard }
  end
  resource :account, controller: "users/accounts", as: "me", path: "my/account", only: [:show, :edit]
  resource :basket, module: "shop" do
    scope module: :baskets do
      resource :checkout, only: [:new, :create]
      resources :items, only: [:index, :destroy]
    end
  end

  # --- scopes and namespaces
  namespace :admin do
    root "dashboard#index"
    get :stats, to: "stats#index"
    get "/", to: "dashboard#index", as: :home
    get "reports/daily", to: "reports#daily"
    resources :users, only: [:index, :show] do
      namespace :audit do
        resources :events, only: :index
        get "last", to: "events#last"
      end
      scope module: "users" do
        resource :role, only: :update
        resources :logins, only: [:index]
      end
      scope :archive, as: :archived do
        resources :files, only: :index
      end
    end
    namespace :deep, path: "d", as: "low", module: "far" do
      resources :things, only: [:index]
    end
    namespace :plain, as: nil, path: nil do
      resources :bits, only: [:show]
    end
  end
  scope "/:locale", as: :localized do
    resources :guides, only: [:index, :show]
    get :about, to: "pages#about"
  end
  scope path: "shop", module: :store, as: "store", shallow_path: "s", shallow_prefix: "st" do
    resources :products, shallow: true, only: [:index, :show] do
      resources :reviews
    end
  end
  scope :a, :b do
    get "c", to: "abc#c"
  end
  scope only: [:index, :new], path_names: { new: "make" } do
    resources :makers
    resources :shapers, only: :show
  end
  scope controller: "tools" do
    get :hammer
    get "saw", action: "cut"
    post "nails/:id", action: :hit
  end
  scope "/one", controller: :tools, action: :one do
    get "way", as: "one_way"
  end
  controller :help do
    get :faq
    get "contact", to: "contacts#show"
  end

  # --- shallow
  resources :boards, shallow: true, only: [:index, :show] do
    resources :lists do
      get :sort, on: :collection
      get :lock, on: :member
      resources :cards, only: [:index, :show, :destroy]
    end
  end
  shallow do
    resources :owners, only: :index do
      resources :pets
    end
  end
  namespace :zoo do
    resources :cages, shallow: true, only: :show do
      resources :animals
      resource :keeper, only: :show
    end
  end

  # --- nested do, routes in member and collection blocks
  resources :rooms, only: [:show] do
    nested do
      scope path: "bot", as: :bot, defaults: { format: "json" } do
        resources :messages, only: %i[index create]
      end
    end
    scope defaults: { user_id: "me" } do
      resource :involvement, only: [:show]
    end
    collection do
      resource :policy, only: :show
      scope :direct, as: "straight" do
        get :mine
      end
    end
    member do
      resources :guests, only: :index
    end
  end
  resources :drafts, only: [] do
    delete :destroy, on: :collection
    collection { get :index }
    member { put :update }
  end

  # --- defaults and formats
  defaults format: :json do
    get "ping", to: "status#ping"
    scope defaults: { user_id: 1 } do
      get "pong/:user_id", to: "status#pong"
    end
  end
  namespace :api, format: false do
    resources :keys, only: [:index]
    get "status", to: "status#show"
    draw "api/v1"
  end

  # --- constraints
  constraints subdomain: "beta" do
    get "beta", to: "beta#index"
  end
  constraints(SeenConstraint.new) { resources :secrets, only: :index }
  scope constraints: { id: /\d{2}/ } do
    resources :pairs, only: :show
    get "pair/:id", to: "pairs#show", as: "a_pair"
  end

  # --- concerns
  concern :commentable do
    resources :remarks, only: [:index]
  end
  concern :listable do |options|
    resources :listings, only: options[:only]
    resources :images, **options
  end
  concern(:rated) { get :rating }
  concern :called, ->(mapper, options) { mapper.resources :calls, only: options[:only] || [:create] }
  resources :albums, only: :show, concerns: :commentable
  resources :songs, only: [], concerns: [:commentable, :rated] do
    concerns :listable, only: [:index]
    concerns :called
  end
  namespace :mobile do
    concerns :unknown if false
    resources :clips, only: [] do
      concerns :called, only: :index
    end
  end

  # --- with_options, loops, helpers of the file
  with_options only: [:index] do
    resources :links
    resources :buttons, only: [:show]
    namespace :group do
      resources :members
    end
    with_options module: :inner do
      resources :parts
    end
  end
  with_options controller: "legal" do
    get :terms
    get :privacy, path: "privacy-policy"
  end
  %w[red green].each do |color|
    get color, to: "colors##{color}"
  end
  %i[left right].each { |side| resources side, only: :index }
  draw_extras(self)

  # --- names two routes ask for, and names of dashes and words
  get "signin", to: "sessions#new"
  post "signin", to: "sessions#create"
  resources :posts, only: [:index]
  get "terms-of-use", to: "legal#terms_of_use"
  get "unnamed", to: "legal#unnamed", as: nil
  resources :stops, only: [] do
    get "a/b", to: "stops#ab"
    get ":kind/list", to: "stops#list"
  end

  # --- paths of nothing, slashes around one, root in a resource
  scope "flat", as: "flat" do
    resources :tiles, path: "", only: [:index, :show] do
      resources :grouts, path: "/", only: :index
    end
    resource :floor, path: "", only: :update
  end
  scope "/lead/" do
    get "/trail/", to: "trails#show", as: "trail"
  end
  resources :forums, only: [:index, :show] do
    root "forums#home"
    member { root "forums#inner" }
  end
  resource :lobby, only: :show do
    root "lobbies#home"
  end

  # --- a constraint inside another of its name
  constraints id: /\d+/, subdomain: "a" do
    resources :knots, only: [:show] do
      resources :loops, only: :show
    end
    constraints(id: /[a-c]/) { resources :bows, only: :show }
    constraints(subdomain: "b") { get "ribbon/:id", to: "ribbons#show", as: "ribbon" }
  end
  resources :sheets, constraints: { format: /json|csv/ }, only: :show

  # --- the argument of a block beside the blocks around it
  with_options only: :index do |listed|
    listed.resources :wheels
    resources :spokes, only: :show
    listed.namespace(:rim) { resources :bolts, only: :edit }
  end
  concern :labelled do |options|
    resources :labels, only: options.fetch(:only, :show), path: options[:path] || "labels"
  end
  resources :jars, only: [] do
    concerns :labelled, path: "tags"
  end

  # --- single routes
  get :preview, to: "previews#show"
  get "posts/export"
  get "exports/csv", to: "table", controller: "exports"
  get "by_options", controller: "exports", action: "pdf"
  get "sym", to: "syms#show", as: :symbolic
  get "bare", to: "syms#bare", as: nil
  get "/arrow" => "arrows#show", as: :shot
  match "any", to: "matches#any", via: :all
  match "some", to: "matches#some", via: [:get, :post]
  match "single" => "matches#single", via: :put
  get "greeting", to: "greetings#show", tone: "warm"
  namespace :shop do
    root "stalls#index"
    get "stock", action: :count, controller: "stores"
    match "search", to: "searches#show", via: %i[get post]
  end
  root to: "home#second", as: :second_root

  # --- parts of a segment
  get "/@:nick", to: "nicks#show", as: :nick
  get "/pictures/:id.png", to: "pictures#show", as: :png
  get "/archive/:year-:month", to: "archives#show", as: :archive, year: /\d{4}/, month: /\d\d/
  get "/v:major.:minor/notes", to: "notes#index", as: :version_notes, constraints: { major: /\d+/, minor: /\d+/ }
  get "/users/@:nick/likes", to: "likes#index", as: :nick_likes, nick: /[a-z]+/

  # --- optional parts
  get "/list(/:page)", to: "lists#index", as: :paged_list
  get "/calendar(/:year(/:month(/:day)))", to: "calendars#show", as: :calendar
  get "(/:locale)/about", to: "pages#about", as: :about_in, locale: /en|ja/
  get "/feed(.:format)", to: "feeds#show", as: :feed
  get "/tags/:tag(/sorted-:order)", to: "tags#show", as: :sorted_tag, order: "new"
  scope "(:lang)", lang: /de|fr/ do
    resources :words, only: [:index, :show]
  end

  # --- globs
  get "/files/*path/edit", to: "files#edit", as: :edit_file
  get "/docs/*path", to: "docs#show", as: :page_doc
  get "/raw/*path", to: "raws#show", as: :raw, format: false
  get "/mirror/*from/to/*where", to: "mirrors#show", as: :mirror

  # --- the extension
  get "/always", to: "formats#always", format: true
  get "/never", to: "formats#never", format: false
  get "/json_only", to: "formats#json", format: :json
  get "/either", to: "formats#either", format: /json|xml/
  scope format: false do
    get "/plain", to: "formats#plain"
    get "/again", to: "formats#again", format: /csv/
  end

  # --- what is asked of the request
  constraints(ip: /\A10\./) { get "inside", to: "insides#show" }
  get "secure", to: "secures#show", constraints: { protocol: "https://" }
  get "ported", to: "ports#show", constraints: { port: 8080 }
  constraints(InsideOnly) { get "by_class", to: "classes#show" }

  # --- redirects of segments
  get "/old/:id", to: redirect("/new/%{id}")
  get "/moved", to: redirect("/there", status: 302)
  get "/parts/:id", to: redirect(path: "/wholes/%{id}", status: 307)
  match "/anyold", to: redirect("/anynew"), via: [:get, :post]

  # --- environments
  if Rails.env.development? || Rails.env.test?
    get "sandbox", to: "sandbox#index"
  end
  resources :mails, only: :index unless Rails.env.production?

  draw :admin
  root "home#index"
end
