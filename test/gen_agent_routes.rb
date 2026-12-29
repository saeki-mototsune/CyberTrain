require "cybertrain/test"
require "cybertrain/router"
require "cybertrain/generator"

# `agent:` in config/routes.rb: which routes a program may call, the tool
# name each gets, and the line gen/routes.rb writes for one.

# One "VERB /pattern tool" line per route a program may call.
def tool_lines
  marked = Cybertrain::Routes.specs.reject { |s| s.agent_tool.empty? }
  marked.map { |s| "#{s.verb} #{s.pattern} #{s.agent_tool}" }
end

def emitted
  Cybertrain::Gen::RoutesEmitter.emit(Cybertrain::Routes.specs)
end

# Two lines as gen/routes.rb writes them, compiled here as an application's
# binary compiles them; the emitter test below compares the text.
def build_as_emitted(router)
  router.add_action("GET", "/articles", "articles") { |ctx| ctx.response.body = "list" }.agent_tool = "articles_list"
  router.add_action("GET", "/articles/:id", "article") { |ctx| ctx.response.body = "get" }.constrain("id", /\A(?:\d+)\z/).check_request { |ctx| ctx.request.host == "x" }.agent_tool = "articles_get"
  router
end

test "agent: true marks index, show, create and update, never destroy" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :articles, agent: true }
  expected = [
    "GET /articles articles_list",
    "POST /articles articles_create",
    "GET /articles/:id articles_get",
    "PATCH /articles/:id articles_update",
    "PUT /articles/:id articles_update"
  ]
  assert_equal expected, tool_lines
end

test "agent: true marks only what only: and except: leave" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles, only: [:index], agent: true
    resources :tags, except: [:create, :update], agent: true
  end
  assert_equal ["GET /articles articles_list", "GET /tags tags_list", "GET /tags/:id tags_get"], tool_lines
end

test "an Array marks exactly the actions it names" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles, agent: [:index, :destroy]
    resources :tags, agent: []
  end
  assert_equal ["GET /articles articles_list", "DELETE /articles/:id articles_delete"], tool_lines
end

test "a singular resource's tools" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resource :profile, agent: true
    resource :account, agent: [:destroy]
  end
  expected = [
    "POST /profile profile_create",
    "GET /profile profile_get",
    "PATCH /profile profile_update",
    "PUT /profile profile_update",
    "DELETE /account account_delete"
  ]
  assert_equal expected, tool_lines
end

test "a block's routes do not inherit agent:, and a nested tool does not name the parent" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles, only: [:index], agent: true do |articles|
      articles.member { |m| m.get "preview" }
      articles.resources :comments, only: [:index]
      articles.resource :cover, only: [:show]
    end
    resources :posts, only: [:index] do |posts|
      posts.resources :notes, only: [:index], agent: true
    end
  end
  assert_equal ["GET /articles articles_list", "GET /posts/:post_id/notes notes_list"], tool_lines
end

test "a namespace and scope as: prefix the tool, at any depth of resources" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    namespace :admin do |admin|
      admin.resources :articles, only: [:index], agent: true do |articles|
        articles.resources :comments, only: [:index], agent: true
      end
      admin.namespace(:ops) { |ops| ops.resource :status, only: [:show], agent: true }
    end
    scope("/v1", as: "v1") { |v| v.resources :articles, only: [:index], agent: true }
    scope("/plain") { |s| s.resources :articles, only: [:index], agent: true }
  end
  expected = [
    "GET /admin/articles/:article_id/comments admin_comments_list",
    "GET /admin/articles admin_articles_list",
    "GET /admin/ops/status admin_ops_status_get",
    "GET /v1/articles v1_articles_list",
    "GET /plain/articles articles_list"
  ]
  assert_equal expected, tool_lines
end

test "an action a program cannot call is refused" do
  callable = ":index, :show, :create, :update, :destroy"
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resources :articles, agent: [:index, :new] }
  end
  assert_equal "resources :articles: agent: :new only answers a form for a browser; a program can call #{callable}", message
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resource :profile, agent: [:edit] }
  end
  assert_equal "resource :profile: agent: :edit only answers a form for a browser; a program can call " \
               ":show, :create, :update, :destroy", message
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resources :articles, agent: [:publish] }
  end
  assert_equal "resources :articles: agent: :publish is not an action a program can call (#{callable})", message
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resource :profile, agent: [:index] }
  end
  assert_equal "resource :profile: agent: :index is not an action a program can call " \
               "(:show, :create, :update, :destroy)", message
end

test "an action only: or except: leaves out is refused" do
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resources :articles, only: [:index, :show], agent: [:index, :destroy] }
  end
  assert_equal "resources :articles: agent: :destroy is not drawn (see its only: or except:)", message
  # A nested resource's own action does not count as the parent's.
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw do
      resources :articles, except: [:update], agent: [:update] do |articles|
        articles.resources :comments
      end
    end
  end
  assert_equal "resources :articles: agent: :update is not drawn (see its only: or except:)", message
end

test "agent: takes true, false or an Array" do
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resources :articles, agent: :index }
  end
  assert_equal "resources :articles: agent: must be true, false or an Array of actions (got :index)", message
end

test "two resources giving one tool name are refused" do
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw do
      resources :articles do |articles|
        articles.resources :comments, only: [:index], agent: true
      end
      resources :photos do |photos|
        photos.resources :comments, only: [:index], agent: true
      end
    end
  end
  assert_equal "resources :comments: agent: GET /photos/:photo_id/comments would be the tool comments_list, which " \
               "GET /articles/:article_id/comments already is; leave agent: (or the action) out of one of them", message
  # A nested resource and one of the same name on its own.
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw do
      resources(:articles) { |articles| articles.resources :comments, agent: [:update] }
      resources :comments, agent: [:update]
    end
  end
  assert_equal "resources :comments: agent: PATCH /comments/:id would be the tool comments_update, " \
               "which PATCH /articles/:article_id/comments/:id already is; leave agent: (or the action) out of one of them", message
  # The same names with different actions are different tools.
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles, only: [:index], agent: true
    resources :articles, only: [:show], agent: true
  end
  assert_equal ["GET /articles articles_list", "GET /articles/:id articles_get"], tool_lines
end

test "two names for one segment are refused: OpenAPI has one path for both" do
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw do
      scope("/", as: "public") { |s| s.resources :articles, only: [:show], param: :slug, agent: true }
      resources :articles, only: [:update], agent: true
    end
  end
  assert_equal "resources :articles: agent: PATCH /articles/:id would be the tool articles_update, but " \
               "GET /articles/:slug (public_articles_get) is the same path with another name in it, and the OpenAPI " \
               "document holds one of them; use one param: for both, or leave agent: (or the action) out of one", message
  # A name at any depth, and only between routes a program may call.
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw do
      scope("/articles/:slug", as: "public") { |s| s.resources :comments, only: [:index], agent: true }
      resources(:articles) { |a| a.resources :comments, only: [:create], agent: true }
    end
  end
  assert_includes message, "POST /articles/:article_id/comments would be the tool comments_create, but "
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    scope("/", as: "public") { |s| s.resources :articles, only: [:show], param: :slug }
    resources :articles, only: [:update], agent: true
  end
  assert_equal ["PATCH /articles/:id articles_update", "PUT /articles/:id articles_update"], tool_lines
end

test "agent: true with nothing to open is refused" do
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resources :articles, only: [:destroy], agent: true }
  end
  assert_equal "resources :articles: agent: true opens :index, :show, :create, :update, and none of them is drawn " \
               "(see its only: or except:); name what to open, as in agent: [:destroy]", message
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw { resource :profile, only: [:edit], agent: true }
  end
  assert message.start_with?("resource :profile: agent: true opens :show, :create, :update, and none of them is drawn")
end

test "a route an earlier one hides cannot be opened" do
  Cybertrain::Routes.reset!
  message = assert_raises("ArgumentError") do
    Cybertrain::Routes.draw do
      get "/articles/:slug", to: "pages#show"
      resources :articles, agent: [:index, :show]
    end
  end
  assert_equal "resources :articles: agent: GET /articles/:id would be the tool articles_get, but the earlier " \
               "GET /articles/:slug (pages#show) takes its requests; draw this one first, or leave the action " \
               "out of agent:", message
  ["/*path", "/articles", "/:page"].each do |path|
    Cybertrain::Routes.reset!
    message = assert_raises("ArgumentError") do
      Cybertrain::Routes.draw do |m|
        m.get path, to: "pages#show", as: "earlier"
        m.resources :articles, only: [:index], agent: true
      end
    end
    assert_includes message, "GET /articles would be the tool articles_list, but the earlier GET "
  end
end

test "an earlier route that leaves some requests to a marked one does not hide it" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    get "/articles/search", to: "pages#show"
    get "/:page/about", to: "pages#show"
    get "/*path/edit", to: "pages#show"
    post "/articles/:id", to: "pages#show"
    get "/articles/:id", to: "pages#show", as: "numbered", constraints: { id: /\d+/ }
    constraints(subdomain: "old") { |c| c.get "/articles", to: "pages#show", as: "old" }
    resources :articles, only: [:index, :show], agent: true
  end
  assert_equal ["GET /articles articles_list", "GET /articles/:id articles_get"], tool_lines
end

test "a tool's path is of whole segments; a glob, defaults and constraints are its route's" do
  [["(/:locale)", "(/:locale)/articles"], ["/@:owner", "/@:owner/articles"]].each do |path, drawn|
    Cybertrain::Routes.reset!
    message = assert_raises("ArgumentError") do
      Cybertrain::Routes.draw { scope(path) { |s| s.resources :articles, only: [:index], agent: true } }
    end
    assert_equal "resources :articles: agent: GET #{drawn} would be the tool articles_list, but the path of a tool is of " \
                 "whole segments, none of which may be missing", message
  end
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    scope("/in/*folder/all") { |s| s.resources :articles, only: [:index], agent: true, defaults: { kind: "a" } }
  end
  assert_equal ["GET /in/*folder/all/articles articles_list"], tool_lines
  assert_includes emitted, ".with_param(\"kind\", \"a\").agent_tool = \"articles_list\"\n"
end

test "match and optional parts hide a tool as other routes do" do
  ["/articles(/:id)", "(/:locale)/articles"].each do |path|
    Cybertrain::Routes.reset!
    message = assert_raises("ArgumentError") do
      Cybertrain::Routes.draw do
        match path, to: "pages#show", via: :all, as: "earlier"
        resources :articles, only: [:index], agent: true
      end
    end
    assert_includes message, "GET /articles would be the tool articles_list, but the earlier ANY "
  end
  # A route that takes only some of the paths hides none.
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    get "/@:name", to: "pages#show", as: "handle"
    resources :articles, only: [:index, :show], agent: true
  end
  assert_equal ["GET /articles articles_list", "GET /articles/:id articles_get"], tool_lines
end

test "a concern's routes do not inherit agent:, and may have their own" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    concern(:commentable) { |c| c.resources :comments, only: [:index] }
    concern(:rated) { |c| c.resources :ratings, only: [:index], agent: true }
    resources :articles, only: [:index], concerns: [:commentable, :rated], agent: true
  end
  assert_equal ["GET /articles/:article_id/ratings ratings_list", "GET /articles articles_list"], tool_lines
end

test "a marked route's line sets agent_tool after its constraints" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles, only: [:index, :show, :destroy], agent: true, constraints: { id: /\d+/, host: "x" }
  end
  source = emitted
  assert_includes source, "{ |ctx| ArticlesController.new(ctx).process(:index) { |c| c.index } }" \
                          ".check_request { |ctx| ctx.request.host == \"x\" }.agent_tool = \"articles_list\"\n"
  assert_includes source, "{ |ctx| ArticlesController.new(ctx).process(:show) { |c| c.show } }" \
                          ".constrain(\"id\", /\\A(?:\\d+)\\z/).check_request { |ctx| ctx.request.host == \"x\" }" \
                          ".agent_tool = \"articles_get\"\n"
  assert_equal 2, source.scan("agent_tool").size
end

test "without agent: the emitted text is the same as with agent: false, and names no tool" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles
    resource :profile
  end
  plain = emitted
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles, agent: false
    resource :profile, agent: false
  end
  assert_equal plain, emitted
  assert !plain.include?("agent")
end

test "the emitted form sets the Route's tool" do
  routes = build_as_emitted(Cybertrain::Router.new).routes
  assert_equal ["articles_list", "articles_get"], routes.map { |r| r.agent_tool }
end

Cybertrain::Routes.reset!
Cybertrain::Test.run!
