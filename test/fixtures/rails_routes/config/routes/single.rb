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
