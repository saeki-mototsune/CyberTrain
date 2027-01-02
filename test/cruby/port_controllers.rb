require "cybertrain/preview"
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require "cybertrain/middleware/session_store"
require "tmpdir"
require "fileutils"
require "prism"
require "cybertrain/cli/port/scan/controllers"
require "cybertrain/generator/answer_scan"

# The routes and controllers part of the report on a Rails application
# (cybertrain/cli/port/scan/controllers.rb), on a small application written
# here. A line ending in `#= a b` must be found by the rules routes.a and
# routes.b (config/) or controllers.a and controllers.b (app/) and by no
# other; a line without `#=` by none. Not preview code: the scan parses with
# Prism, which Spinel does not have.

FILES = {
  "Gemfile" => %(gem "stripe"\ngem "paper_trail"\n),
  "Gemfile.lock" => "GEM\n  specs:\n    i18n (1.14.7)\n    paper_trail (16.0.0)\n    stripe (13.0.0)\n",

  "app/helpers/tags_helper.rb" => "module TagsHelper\nend\n",
  "app/helpers/admin/badges_helper.rb" => "module Admin\n  module BadgesHelper\n  end\nend\n",
  "config/routes.rb" => <<~'RUBY',
    Rails.application.routes.draw do
      root "posts#index"
      root to: "posts#index"
      get "up", to: "rails/health#show", as: :rails_health_check
      get "manifest", to: "rails/pwa#manifest" #= pwa
      resources :posts do |posts|
        posts.resources :comments, only: [:index, :create]
      end
      resources :tags, only: :index
      resources :tags, only: ["show"]
      resources :tags, except: %i[new create edit update destroy show]
      resources :news, only: [:index] do
        collection do
          get :latest
        end
        get :preview, on: :member
        get :fresh, on: :new
        scope module: :news do
          resource :pin, only: [:create]
        end
        namespace :admin do
          resources :tags, only: [:index]
        end
        nested do
          resources :tags, only: [:edit]
        end
      end
      get "a" => "tags#index"
      get "b", to: "tags#index", as: :b
      get "c", to: "tags#index", as: "c"
      resources :tags, :news, only: [:show]
      get "tags/index"
      get "d", controller: "tags", action: "index"
      match "e", to: "tags#index", via: [:get, :post]
      get "f", to: "tags#index", format: "json"
      get "g", to: "tags#index", format: false
      resources :photos, only: [:index], module: "admin"
      resources :tags, only: [:index], path: "labels"
      resources :tags, only: [:index], path: "labels2", as: "labels"
      get "h", to: "tags#index", defaults: { format: "json" }
      resources :news, only: [], shallow: true
      controller :tags do
        get "i", action: :index
      end
      get "j(/:page)", to: "tags#index"
      get "k/@:id", to: "tags#show"
      get "l/:id.png", to: "tags#show"
      get "m/:id/*rest", to: "tags#show"
      get "n", to: "tags#index", constraints: ->(request) { request.get? }
      get "o/:id", to: "tags#show", id: /\d+/
      get "o2/:id", to: "tags#show", constraints: { id: /\d+/ }
      get "p", to: "tags#index", constraints: { user_agent: /curl/ }
      get "p2", to: "tags#index", constraints: { subdomain: "api" }
      get "q", to: redirect("/tags")
      get "r", to: redirect { |params, _| "/tags" }
      direct(:help) { "https://example.com/help" }
      direct(:post_file) { |post| route_for(:post, post) }
      resolve("Post") { |post| [:tag, post] } #= resolve
      draw :admin
      mount Sidekiq::Web, at: "/sidekiq" #= mount
      get "s", to: ->(env) { [200, {}, []] } #= rack_app
      devise_for :users #= devise
      authenticate :user do #= signed_in_scope
        get "t", to: "tags#index"
      end
      if Rails.env.development?
        get "u", to: "tags#index"
      end
      if Tenant.many? #= condition
        get "u2", to: "tags#index"
      end
      %w[u3 u4].each { |name| get name, to: "tags#index" } #= unread
      tenant_routes "x" #= unread
      get "z1" => "tags#index", "z2" => "tags#index" #= hash_rocket
      get "z3", to: "tags#index", defaults: { kinds: ["a"] } #= defaults
      get "z4", to: "tags#index", constraints: method(:open?) #= constraint_lambda
      constraints(proc { |request| request.ssl? }) { get "z5", to: "tags#index" } #= constraint_lambda
      get "z6", to: "tags#index", constraints: Tenant.method(:ours?)
      constraints(Strict.new(1)) { get "z7", to: "tags#index" } #= constraint_class
      get "z8/:id", to: redirect(Mover.new) #= constraint_class
      hosts = %w[a b]
      get "z9", to: "tags#index", constraints: ->(request) { hosts.include?(request.host) } #= closure
      get "z10", to: redirect { |params, request, more: 1| "/tags" } #= closure
      get "z11/:id", to: redirect { |params, _| %w[a].map { |word| word + params[:id] }.first }
      get "z12/*rest", to: "tags#index", constraints: { rest: /%40.*/ } #= encoded_pattern
      get "/%40me", to: "tags#index" #= encoded_pattern
      get "z13", to: "tags#index", constraints: { session: true } #= constraint_request
      get "z14", to: "tags#index", constraints: { subdomain: ->(name) { name == "a" } } #= constraint_request
      get "z15", to: "tags#index", anchor: false #= anchor
      constraints(Strict.new(ENV["LEVEL"])) { get "z16", to: "tags#index" } #= constraint_object
      get "z17", to: redirect(subdomain: "old") #= redirect_option
      get "z18", to: "tags#merged?" #= name
      get "z19/:action", controller: "tags" #= computed_action
      get "z20/:tagId", to: "tags#index" #= segment_name
      resources :tags, only: [:latest] #= only
      concern :taggable, Strict.new #= concern
      direct(:away, host: "example.com") { "https://example.com/" } #= direct
      direct(:near) { |post| [post, post.id] } #= direct
      resolve("Note") { |note, options| polymorphic_url(note.owner, options) } #= resolve
      resolve("Basket") { |basket, options| route_for(:post, basket, options) }
      get "v", to: "tags#print" #= template_only_action
      get "w", to: "tags#gone" #= undefined_action
      resources :pins, only: [:index, :show, :edit] #= undefined_action
      get "x", to: "lost#index" #= missing_controller
      get "y", to: "gem_backed#anything"
    end
  RUBY
  "config/routes/admin.rb" => <<~'RUBY',
    namespace :admin do |admin|
      admin.resources :tags, only: [:index]
      admin.get "nothing", to: "tags#nothing" #= undefined_action
    end
  RUBY

  "app/controllers/application_controller.rb" => <<~'RUBY',
    class ApplicationController < ActionController::Base
      include Shared
      include ActionController::Live #= live
      include ActionController::HttpAuthentication::Basic::ControllerMethods #= http_auth_module
      include ActionView::Helpers::TextHelper #= framework_module

      allow_browser versions: :modern
      allow_browser versions: { ie: false }, block: :gone
      allow_browser versions: { ie: false }, block: -> { head :ok }
      stale_when_importmap_changes #= importmap_etag
      etag { current_user }
      etag { it } #= callback_block
      add_flash_types :success
      protect_from_forgery with: :exception, prepend: true
      protect_from_forgery with: :null_session, if: -> { request.format == :json }
      protect_from_forgery with: SignInAgain #= csrf
      protect_from_forgery store: :cookie #= csrf
      protect_from_forgery using: :header_only #= csrf
      self.allow_forgery_protection = false #= allow_forgery_protection
      attr_reader :striped
      alias_method :spotted, :sign_in
      wrap_parameters false
      wrap_parameters format: [:json] #= wrap_parameters
      content_security_policy { |policy| policy.default_src :self }
      content_security_policy(only: :show) { |policy| policy.default_src :self } #= csp_condition
      permissions_policy { |policy| policy.camera :none } #= policy_macro
      helper :posts
      helper do #= helper_macro
        def now = Time.now
      end
      helper_method :current_user, :elsewhere #= helper_method_target

      before_action :sign_in
      around_action :in_zone
      around_action { |_, action| action.call }
      prepend_before_action :sign_in_first
      with_options only: :show do
        before_action :sign_in_first
      end

      rescue_from Post::Gone, with: :gone
      rescue_from(Post::Gone) { |controller, error| controller.head :gone }
      rescue_from(Post::Gone) { head :gone }
      rescue_from(Post::Gone) { render plain: _1.message } #= callback_block
      rescue_from Post::Gone, Post::Closed, with: :gone
      rescue_from Post::Gone, &:gone #= callback_object

      def self.members_only(**options)
        before_action :sign_in, **options
      end

      def self.roles(role, *names, **options)
        before_action(**options) { head :forbidden unless role } #= callback_block
        before_action(-> { [1].each { |n| head n if role } }) #= callback_block
        before_action(*names) #= callback_object
        before_action :sign_in, if: -> { [1].any? { |n| n == params[:n] } }
      end

      def default_url_options = {} #= url_options

      private

      def current_user = @current_user
      def sign_in = nil
      def sign_in_first = nil
      def in_zone = yield
      def gone = head(:gone)
      def handle_unverified_request = head(:gone) #= forgery_method
    end
  RUBY
  "app/controllers/concerns/shared.rb" => <<~'RUBY',
    module Shared
      extend ActiveSupport::Concern

      included do
        before_action :count_visit
      end

      def count_visit = nil
    end
  RUBY
  "app/controllers/concerns/old.rb" => <<~'RUBY',
    module Old
      def self.included(base) #= concern_shape
        base.extend(ClassMethods)
      end

      module ClassMethods #= concern_shape
      end
    end
  RUBY
  "app/constraints/strict.rb" => "class Strict\nend\n",
  "lib/mover.rb" => "class Mover\nend\n",
  "app/models/tenant.rb" => "class Tenant\nend\n",
  "app/controllers/api_controller.rb" => "class ApiController < ActionController::API\nend\n",
  "app/controllers/metal_controller.rb" => "class MetalController < ActionController::Metal #= api_base\nend\n",
  "app/controllers/gem_backed_controller.rb" => <<~'RUBY',
    class GemBackedController < Doorkeeper::TokensController #= foreign_base
    end
  RUBY
  "app/controllers/news_controller.rb" => <<~'RUBY',
    class NewsController < ApplicationController
      %i[index show edit latest preview fresh].each { |name| define_method(name) { head :ok } }
    end
  RUBY
  "app/controllers/news/pins_controller.rb" => <<~'RUBY',
    class News::PinsController < ApplicationController
      def create = head(:ok)
    end
  RUBY
  "app/controllers/pins_controller.rb" => <<~'RUBY',
    class PinsController < ApplicationController
      helper_method :pin_name, :pin_size
      helper_method :pin_text #= helper_method_parameters
      helper_method :pin_link #= helper_method_parameters

      def index = head(:ok)

      private

      def pin_name(pin, short: false) = "a"
      def pin_size = 1
      def pin_text(*pins) = "a"
      def pin_link(pin, **options) = "a"
    end
  RUBY
  "app/controllers/admin/photos_controller.rb" => <<~'RUBY',
    module Admin
      class PhotosController < ApplicationController
        def index = head(:ok)
      end
    end
  RUBY
  "app/controllers/admin/tags_controller.rb" => <<~'RUBY',
    class Admin::TagsController < TagsController
    end
  RUBY
  "app/controllers/comments_controller.rb" => <<~'RUBY',
    class CommentsController < ApplicationController
      def index = render(json: { ok: true })
      def create = head(:created, location: "/comments")
    end
  RUBY

  "app/controllers/tags_controller.rb" => <<~'RUBY',
    class TagsController < ApplicationController
      members_only only: :edit
      before_action :find, only: [:show]
      before_action :find, only: "show"
      before_action :load, :check
      before_action :load, "check" #= callback_object
      before_action :load_one, if: :signed_in?, unless: [:check, -> { signed_in? }]
      before_action :load_one, if: "signed_in?" #= callback_condition
      before_action :load_one, unless: [:check, SIGNED_IN] #= callback_condition
      before_action { |controller| controller.head :ok }
      before_action { head :ok }
      before_action { it.head :ok } #= callback_block
      before_action -> { head :ok }
      before_action proc { |c| c.head :ok }, only: :show
      before_action Checker.new #= callback_object
      before_action(&CHECK) #= callback_object
      before_action :load_two, raise: false, prepend: true
      before_action :load_two, on: :show #= callback_option
      before_action :sign_in
      before_action :count_visit, only: [:show]
      before_action :authenticate_user! #= unknown_callback
      skip_before_action :sign_in, only: [:index]
      skip_before_action :authenticate_user! #= unknown_callback
      skip_before_action :authenticate_user!, raise: false
      skip_before_action :verify_authenticity_token
      prepend_before_action :verify_authenticity_token
      after_action :load_three
      after_action :load_four
      layout "plain", only: :show
      layout -> { "plain" }
      layout nil
      layout :zebra #= layout_method
      layout :striped
      layout :spotted
      layout :action_name
      layout :sign_in
      layout PLAIN #= layout_value
      layout "plain", if: :signed_in? #= layout_value
      layout "plain", only: %w[show] #= layout_value
      http_basic_authenticate_with name: "a", password: "b", only: :show
      rate_limit to: 10, within: 60, by: :current_user
      rate_limit to: 10, within: 60, by: -> { request.client_ip }, scope: "tags"
      rate_limit to: 10, within: 60, store: :memory
      rate_limit to: 10, within: 60, store: STORE #= rate_limit_option
      rate_limit to: 10, within: 60, by: nil, if: :signed_in?, unless: proc { true }
      rate_limit to: 10, within: 60, by: "ip" #= rate_limit_method
      rate_limit to: 10, within: 60, with: "ip" #= rate_limit_method
      rate_limit to: 10, within: 60, if: ENV["X"] #= rate_limit_method
      rate_limit to: 10, within: 60, unless: [:signed_in?] #= rate_limit_method
      with_options(only: :index) { before_action :load_two } #= with_options
      with_options only: :index do |on| on.before_action :load_two #= with_options
      end
      with_options only: :index do
        before_action :load_two
      end
      helper Webpacker::Helper #= helper_module
      helper :all
      helper "tags", TagsHelper, BadgesHelper

      def merged? = head(:ok)
      def index
        @tags = Tag.order(:name) #= relation_ivar
        @unseen = Tag.order(:name)
        @count = Tag.count
      end

      def show = super #= super

      def edit
        send_file "a.png"
      end

      def update
      end

      private

      def find = nil
      def load = nil
      def load_one = nil
      def load_two = nil
      def load_three = nil
      def load_four = nil
      def check = nil
      def signed_in? = true
    end
  RUBY

  "app/controllers/posts_controller.rb" => <<~'RUBY',
    class PostsController < ApplicationController
      def new
      end

      def index
        fresh_when @posts
        fresh_when etag: [@post, @user]
        fresh_when etag: @post, template: false
        fresh_when etag: @post, public: true
        expires_in 60, public: true
        expires_in 60, stale_while_revalidate: 60
        no_store
      end

      def create
        respond_to do |format|
          format.html { redirect_to post_path(@post) }
          format.json { head :created }
          format.pdf { head :ok }
          format.any(:xml, :csv) { head :ok }
          format.html.phone { head :ok } #= variant
          format.js { head :ok }
          format.all { head :ok }
          format.api_v1 { head :ok } #= format
        end
        respond_to :html, :json
        respond_to do |format| #= write_in_respond_to
          if @post.save
            format.html { redirect_to post_path(@post) }
          end
        end
      end

      def show
        redirect_to post_path(@post), notice: "Saved"
        redirect_to post_path(@post), status: :see_other
        redirect_to @post
        redirect_to @post.author
        redirect_to action: :index
        redirect_to "https://example.com", allow_other_host: true
        redirect_to params[:back]
        redirect_to post_path(params[:id])
        redirect_to post_url(@post)
        redirect_to checkout_url
        redirect_back fallback_location: posts_path, allow_other_host: false
        redirect_to @post, alert: "No", success: "Yes", flash: { error: "No" }
        redirect_to @post, error: "No" #= redirect_option
        redirect_to [:edit, @post]
        redirect_to Post #= polymorphic
        redirect_to [:admin, Post] #= polymorphic
        redirect_to ["admin", @post] #= polymorphic
        link = post_url(@post)
        main_app.root_path #= main_app
        polymorphic_path(@post)
        url_for(@post)
        url_for(action: :index)
        polymorphic_url([:edit, @post])
        polymorphic_path([@post, Comment]) #= polymorphic
        post_url(@post, host: "a.example", only_path: false)
        post_url(@post, script_name: nil, trailing_slash: false)
        post_url(@post, subdomain: "a") #= url_option
        link
      end

      def update
        render :show, status: :ok
        render :show, location: post_path(@post)
        render action: "edit"
        render "tags/show"
        render template: "tags/show"
        render "/srv/page" #= render_file
        render file: "/srv/page" #= render_file
        render inline: "<%= 1 %>" #= render_inline
        render :show, variants: :phone #= variant
        render :show, handlers: :erb #= render_option
        render :show, formats: :json
        render xml: @post.to_xml
        render layout: false
        render @post
        render PostComponent.new(@post) #= render_object
        render :show, notice: "Saved" #= render_option
        render json: @post, only: [:id], root: true
        render json: @post, serializer: PostSerializer #= render_option
        render json: @post.errors
        render json: @post
        render json: { id: @post.id }
        render_to_string(:show)
        render_to_body(:show) #= render_to_body
        self.response_body = ""
        self.status = 404
        head :ok, x_total: "3"
      end

      def edit
        response.headers["X-A"] = "1"
        headers["X-A"] = "1"
        response.set_header("X-A", "1")
        response.media_type
        response.headers.merge!("X-A" => "1")
        response.headers.reverse_merge!("X-A" => "1") #= response_method
        headers.update("X-A" => "1") #= response_method
        response.request #= response_method
        response.content_type = "text/csv"
        response.content_type = :csv #= response_type
        self.content_type = :csv
        response.cache_control.replace(no_store: true)
        response.status = 201
        turbo_stream.highlight("x") #= turbo_stream_action
        turbo_stream.replace("post", partial: "posts/post")
        @post.broadcast_append_to :posts #= broadcast
      end

      def destroy
        params.expect(:id)
        params.expect(post: [:title, tags: []])
        params.expect(:id, post: [:title])
        params.expect(post: [[:title]])
        params.require(:post).permit(:title)
        params.require(:id)
        params.require([:id, :page])
        params.permit!
        params.require(:post).permit(settings: {})
        post_params[:title]
        post_params["title"]
        params.fetch(:page, 1)
        params.dig(:post, :title)
        params.slice(:a, :b)
        params.to_unsafe_h
        params.key?(:a)
        params.values #= params_method
        params.to_unsafe_hash #= params_method
        params[:post][:title]
        params[:page].to_i
        params[:ids].map(&:to_i)
        params[:file].original_filename
        params[:file].read #= params_upload
        params[:post][:file].tempfile #= params_upload
        params.require(:post)[:file].content_type #= params_upload
        params.fetch(:file).read #= params_upload
        params.dig(:post, :file).content_type #= params_upload
        params.each { |params| params[:post][:title] }
      end

      def requests
        request.url
        request.path
        request.user_agent
        request.remote_ip
        request.referer
        request.headers["Accept"]
        request.headers["X-Token"]
        request.headers["HTTP_X_TOKEN"]
        request.headers["omniauth.auth"] #= request_env
        request.env["HTTP_X_TOKEN"]
        request.env["REMOTE_ADDR"]
        request.env.fetch("PATH_INFO")
        request.env[name]
        request.env["omniauth.auth"] #= request_env
        request.env["warden"] #= request_env
        request.env["Accept"] #= request_env
        request.env["exception"] = error #= request_env
        call(request.env) #= request_env
        request.xhr?
        request.body
        request.raw_post
        request.body.read #= request_body
        request.body_stream #= request_body
        request.format.json?
        request.format.to_sym
        request.format.api_v1? #= request_format
        request.format == :json
        request.query_parameters
        request.params
        request.session
        request.uuid
        request.request_id
        request.media_type
        request.variant = :phone #= variant
        request.session_options #= request_method
      end

      def jars
        cookies[:theme] = "dark"
        cookies.permanent.signed[:theme] = "dark"
        cookies.signed.permanent[:theme] = "dark"
        cookies.each { |name, value| name }
        cookies.any?
        cookies.clear #= cookie_method
        cookies.signed[:token] #= rails_cookie
        cookies.signed[:user_id] = 5 #= cookie_value
        cookies.permanent.encrypted[:user_id] = @user.id #= cookie_value
        cookies.signed.permanent[:cart] = { value: [1, 2], expires: 1.day } #= cookie_value
        cookies.encrypted[:card] = { value: "4242" }
        cookies.encrypted[:card] = card
        cookies.encrypted[:card] = { expires: 1.day }
        cookies[:page] = 5
        session.destroy #= session_method
        session[:user_id] = @user.id
        session.dig(:a, :b)
        session.enabled? #= session_method
        session = Session.find(1)
        session.enabled?
        flash.now[:notice] = "Hi"
        flash.keep if flash.any?
        flash.replace(notice: "Hi") #= flash_method
        reset_session
      end

      def errors
        @post.destroy!
        @post.save!
        @post.archive!
      rescue ActiveRecord::RecordNotFound
        head :not_found
      rescue ActiveRecord::RecordNotUnique
        head :conflict
      rescue ActiveRecord::RecordInvalid => error
        @post = error.record
      end

      def more_errors
        yield
      rescue ActiveRecord::RecordInvalid => error
        error.message
      rescue ActionController::ParameterMissing
        head :bad_request
      rescue ActionController::BadRequest, ActionController::UnknownFormat
        head :bad_request
      rescue ActionController::UnfilteredParameters, ActiveModel::ForbiddenAttributesError
        head :bad_request
      rescue ActionController::MissingFile, ActionController::Redirecting::UnsafeRedirectError
        head :bad_request
      rescue ActionController::UrlGenerationError #= http_error
        head :bad_request
      rescue ActiveRecord::StatementInvalid
        head :conflict
      rescue ActiveRecord::QueryCanceled #= database_error
        head :conflict
      end

      def rails
        ActiveRecord::Base.transaction { @post.save }
        ActiveSupport::TimeZone["Tokyo"] #= time_zone
        ActiveModel::Type::Boolean.new
        ActiveRecord::Base.connection.select_value("SELECT 1")
        ActiveRecord::Base.descendants #= rails_constant
        Stripe::Charge.create #= gem_constant
        PaperTrail.request #= gem_constant
        Post::Gone.new
        I18n.locale
        JSON.generate({})
        logger.info "Hi"
        Rails.logger.info "Hi"
        Rails.cache.read("a") #= cache
        Rails.env.production?
        Rails.root.join("a") #= rails_object
        helpers.dom_id(@post) #= helpers_proxy
        controller_name #= controller_name
        Timeout.timeout(3) { nil } #= timeout
        @posts = pagy(Post.all) #= pagination
        Post.page(1).per(10) #= pagination
        rate.per(10)
      end

      private

      def post_params = params.expect(post: [:title])
      def other_params = { title: "a" }
      def checkout_url = "/checkout"
    end
  RUBY

  "app/controllers/gates_controller.rb" => <<~'RUBY',
    class GatesController < ActionController::Base
      include Opening
      allow_unauthenticated_access
      protect_from_forgery with: :null_session, if: :json? #= forgery_place

      def json? = true
    end
  RUBY
  "app/controllers/concerns/opening.rb" => <<~'RUBY',
    module Opening
      extend ActiveSupport::Concern

      included do
        before_action :require_authentication
      end

      class_methods do
        def allow_unauthenticated_access(**options)
          skip_before_action :require_authentication, **options
        end
      end

      def require_authentication = nil
    end
  RUBY
  "app/controllers/inner_gates_controller.rb" => <<~'RUBY',
    class InnerGatesController < GatesController
      allow_unauthenticated_access only: :new #= repeated_skip
      before_action :require_authentication
      skip_before_action :require_authentication, if: nil
      skip_before_action :require_authentication
      skip_before_action :require_authentication, raise: false
      skip_before_action :require_authentication #= repeated_skip
      before_action :require_authentication, only: :edit if ENV["EDIT"]
      skip_before_action :require_authentication
    end
  RUBY
  "app/controllers/quiet_gates_controller.rb" => <<~'RUBY',
    class QuietGatesController < ActionController::Base
      protect_from_forgery with: :null_session, if: :json?
      before_action :json?
      with_options only: :new do
        before_action :json?
      end

      def json? = true
    end
  RUBY
  "app/controllers/strict_gates_controller.rb" => <<~'RUBY',
    class StrictGatesController < ActionController::Base
      before_action :json?
      protect_from_forgery with: :exception, if: :json?
      protect_from_forgery with: :null_session, if: nil
      protect_from_forgery with: :null_session, if: :json?, prepend: true

      def json? = true
    end
  RUBY
  "app/controllers/weak_gates_controller.rb" => <<~'RUBY',
    class WeakGatesController < ActionController::Base
      protect_from_forgery with: :reset_session
      rate_limit to: 1, within: 2

      def json? = true
    end
  RUBY
  "app/controllers/weaker_gates_controller.rb" => <<~'RUBY',
    class WeakerGatesController < WeakGatesController
      protect_from_forgery unless: :json? #= forgery_place
    end
  RUBY

  "app/models/post.rb" => "class Post\n  class Gone < StandardError; end\n  def archive! = nil\nend\n",
  "app/views/tags/index.html.erb" => "<% @tags.each do |tag| %><% end %><%= @count %>\n",
  "app/views/tags/print.html.erb" => "Tags\n"
}

def scan_application(files)
  Dir.mktmpdir do |dir|
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
      File.write(File.join(dir, path), text)
    end
    source = Cybertrain::CLI::Port::Source.new(dir)
    scan = Cybertrain::CLI::Port::ControllerScan.new(source)
    [scan.run, scan.facts, source.unread]
  end
end

def expected_findings(files)
  files.select { |path, _| path.end_with?(".rb") }.flat_map do |path, text|
    area = path.start_with?("config/") ? "routes" : "controllers"
    text.lines.each_with_index.flat_map do |line, i|
      line[/#= (.*)$/, 1].to_s.split.map { |name| "#{path}:#{i + 1} #{area}.#{name}" }
    end
  end
end

FINDINGS, FACTS, UNREAD = scan_application(FILES)

test "finds each marked line and no other" do
  found = FINDINGS.map { |f| "#{f.path}:#{f.line} #{f.rule.id}" }.uniq
  expected = expected_findings(FILES)
  assert_equal [], expected - found
  assert_equal [], found - expected
  assert_equal({}, UNREAD)
end

test "a line that draws several undefined actions has one finding, which names them" do
  found = FINDINGS.select { |f| f.rule.id == "routes.undefined_action" }.map(&:text)
  assert_equal ["admin/tags#nothing", "pins#edit, show", "tags#gone"], found.sort
end

test "every rule of the two areas has a line above" do
  rules = Cybertrain::CLI::Port::Rules::ALL.keys.grep(/\A(routes|controllers)\./)
  assert_equal [], rules - FINDINGS.map { |f| f.rule.id }
end

test "every rule names a file of this repository" do
  root = File.expand_path("../..", __dir__)
  missing = Cybertrain::CLI::Port::Rules::ALL.values.reject { |rule| File.exist?(File.join(root, rule.doc)) }
  assert_equal [], missing.map(&:id)
end

test "expands the routes" do
  FACTS[:routes].each do |route|
    puts "#{route[:verb]} #{route[:path]} #{route[:controller]}##{route[:action]}#{" (undefined)" unless route[:defined]}"
  end
  puts "unread: #{FACTS[:unread_routes]}"
end

test "answers the same twice" do
  again, facts = scan_application(FILES)
  assert_equal FINDINGS.map(&:to_a).inspect, again.map(&:to_a).inspect
  assert_equal FACTS, facts
end

def rules_in(files)
  findings, facts, unread = scan_application(files)
  assert_equal({}, unread)
  [findings.map { |f| "#{f.line} #{f.rule.id}" }, facts]
end

def draw(lines) = { "config/routes.rb" => "Rails.application.routes.draw do\n#{lines}\nend\n" }

test "both sides of a ternary are addresses" do
  found, = rules_in("app/controllers/a_controller.rb" => <<~'RUBY')
    class AController < ApplicationController
      def a = redirect_to(@x ? [:admin, Post] : params[:back])
      def b = redirect_to(@x ? "/" : (@y ? "/b" : Post))
      def c = redirect_to(("/" if @x))
      def d = session.[]=()
    end
  RUBY
  assert_equal ["2 controllers.polymorphic", "3 controllers.polymorphic"], found.drop(1)
end

test "a concern that uses itself, or others twice at every level, ends" do
  found, facts = rules_in(draw("concern(:a) { get :x, to: \"a#b\"\nconcerns :a }\nconcerns :a"))
  assert_equal [1, 1], [facts[:routes].size, facts[:unread_routes]]
  assert_includes found, "3 routes.unread"
  doubling = (1..40).map { |n| "concern(:a#{n}) { concerns :a#{n - 1}, :a#{n - 1} }" }.join("\n")
  _, facts = rules_in(draw("concern(:a0) { get :x, to: \"a#b\" }\n#{doubling}\nconcerns :a40"))
  assert facts[:unread_routes].positive?
  assert facts[:routes].size <= 10_000
end

test "a condition on Rails.env alone is asked by the server" do
  { "Rails.env.production? && !Rails.env.test?" => [], "(::Rails.env == \"staging\")" => [], "X" => ["2 routes.condition"],
    "Rails.env.test? || X" => ["2 routes.condition"], "Rails.env" => ["2 routes.condition"] }.each do |given, found|
    lines = rules_in(draw("resources :a, only: [:index] if #{given}\nresources :a, only: [:index]")).first
    assert_equal [given, found], [given, lines.grep_v(/missing/)]
  end
end

test "names that are not UTF-8" do
  _, facts, unread = scan_application(draw(<<~'RUBY').merge("app/controllers/a_controller.rb" => <<~'CONTROLLER'))
    get "\xff", to: "a\xff#b"
    get "\xff/a"
    get "\xff" => "a#b"
    get :x, to: "\xff", controller: "a"
    resources "\xff", only: "\xff"
    resources :y, only: ["\xff"]
    namespace("\xff") { root "a#b" }
  RUBY
    class AController < ApplicationController
      before_action :"\xff"
      helper_method :"\xff"
    end
  CONTROLLER
  # Prism 1.0 and later refuse such a Symbol, as Ruby does.
  assert_equal [], unread.values.grep_v(/invalid symbol\z/)
  assert facts[:routes].all? { |route| route.values.grep(String).all?(&:valid_encoding?) }
  assert_includes facts[:routes].map { |route| route[:controller] }, "a\uFFFD"
end

test "an application without routes or controllers" do
  findings, facts = scan_application("Gemfile" => "")
  assert_equal [], findings
  assert_equal({ routes: [], unread_routes: 0 }, facts)
end

test "the methods the scan knows are those the framework's objects have" do
  scan = Cybertrain::CLI::Port::ControllerScan
  { REQUEST_HAS: Cybertrain::Request, SESSION_HAS: Cybertrain::Session, FLASH_HAS: Cybertrain::Flash,
    COOKIES_HAVE: Cybertrain::CookieJar, PARAMS_HAS: Cybertrain::Params, FORMATS_HAVE: Cybertrain::MimeType,
    ENV_HAS: Cybertrain::RequestEnv, RESPONSE_HAS: Cybertrain::Response,
    RESPONSE_HEADERS_HAVE: Cybertrain::ResponseHeaders }.each do |list, type|
    known = scan.const_get(list)
    assert_equal [list, []], [list, known - type.public_instance_methods]
    # A method added to one of them goes into its list, unless it is the
    # framework's own: the snapshot shows it here.
    puts "#{type} also has #{(type.public_instance_methods(false) - known - scan::OBJECT).sort.join(" ")}"
  end
  assert_equal [], Cybertrain::RequestEnv::SERVER_KEYS - scan::ENV_KEYS
  formats = Cybertrain::Gen::AnswerScan::FORMAT_METHODS.map(&:to_sym)
  assert_equal %i[matched_format matched_without_block], formats - scan::FORMATS
  assert_equal [], scan::FORMATS - formats
end

Cybertrain::Test.run!
