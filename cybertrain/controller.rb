require "json"
require "cybertrain/context"
require "cybertrain/request_format"
require "cybertrain/request_cookies"
require "cybertrain/html"
require "cybertrain/http/client_error"
require "cybertrain/http/uploaded_file"
require "cybertrain/logger"
require "cybertrain/db/error"
require "cybertrain/exception_lineage"
require "cybertrain/callback"
require "cybertrain/notifications"
require "cybertrain/feature"
require "cybertrain/views"
require "cybertrain/key"
require "cybertrain/blob_store"
require "cybertrain/file_url"
require "cybertrain/rendering"
require "cybertrain/render_options"
require "cybertrain/render_json"
require "cybertrain/redirect_target"
require "cybertrain/response_headers"
require "cybertrain/etag_key"
require "cybertrain/http_cache"
require "cybertrain/file_response"
require "cybertrain/http_token"
require "cybertrain/http_basic"
require "cybertrain/allow_browser"
require "cybertrain/format_collector"
require "cybertrain/template/helpers"
require "cybertrain/generator/inflector"
require "cybertrain/active_support"
require "cybertrain/http/cookies"
require "cybertrain/session"
require "cybertrain/flash"
require "cybertrain/cookie_jar"
require "cybertrain/i18n"
require "cybertrain/middleware/csrf_protection"

module Cybertrain
  class UnknownCallback < StandardError
  end

  # Rails' `ActionController::RoutingError`. Nothing in the framework raises
  # it (a request no route takes answers 404 by itself); an action that does,
  # to answer as if it did not exist, answers 404.
  # @example
  #   raise ActionController::RoutingError, "Not Found"
  # @api public
  class RoutingError < StandardError
  end

  # Rails' `ActionController::UnknownFormat`: the action does not answer in
  # the format asked for. It is raised where a `rescue_from` names it; the
  # framework answers `406 Not Acceptable` itself elsewhere, and for one
  # that an action raises.
  # @api public
  class UnknownFormat < StandardError
  end

  # Rails' `ActionController::InvalidAuthenticityToken`: the request's CSRF
  # token is missing or wrong. It is raised where a `rescue_from` names it;
  # the framework answers 403 itself elsewhere, and for one that an action
  # raises.
  # @api public
  class InvalidAuthenticityToken < StandardError
  end

  # Raised by the second `render`, `redirect_to`, `head`, `send_data` or
  # `stream` of one action, as in Rails, where it is
  # `AbstractController::DoubleRenderError` (that name works here too). None
  # of them ends the action: write `return` after the first. The answer is a
  # 500.
  # @api public
  class DoubleRenderError < StandardError
    # @param message [String, nil] nil for Rails' text
    def initialize(message = nil)
      super(message.nil? ? DoubleRenderError.default_text : message.to_s)
    end

    # @api private
    def self.default_text
      "Render and/or redirect were called multiple times in this action. Please note that you may only call render " \
        "OR redirect, and at most once per action. Also note that neither redirect nor render terminate execution of " \
        "the action, so if you want to exit an action after redirecting, you need to do something like " \
        "\"redirect_to(...); return\"."
    end
  end

  # Raised by {Controller#send_file} for a path that is no file or cannot be
  # read, as in Rails, where it is `ActionController::MissingFile` (that name
  # works too).
  # @api public
  class MissingFile < StandardError
  end

  # Rails' `ActionController::TooManyRequests`: a `rate_limit` was reached.
  # It is raised where a `rescue_from` names it; the framework answers 429
  # itself elsewhere, and for one that an action raises.
  # @api public
  class TooManyRequests < StandardError
  end

  # Base class of every application controller, through the app's
  # `ApplicationController`. One instance handles one request: the router
  # builds it, runs the before callbacks, the action, the implicit render and
  # the after callbacks.
  #
  #     class ArticlesController < ApplicationController
  #       before_action :set_article, only: [:show, :edit, :update, :destroy]
  #
  #       def index
  #         @articles = Article.all.to_a
  #       end
  #
  #       def new
  #         @article = Article.new
  #       end
  #
  #       def create
  #         @article = Article.new(article_params)
  #         if @article.save
  #           flash[:notice] = "Article was successfully created."
  #           redirect_to article_path(@article), status: :see_other
  #         else
  #           render :new, status: :unprocessable_entity
  #         end
  #       end
  #
  #       private
  #
  #       def set_article
  #         @article = Article.find(params[:id])
  #       end
  #
  #       def article_params
  #         params.require(:article).permit(:title, :body)
  #       end
  #     end
  #
  # Rules that differ from Rails, all because Spinel compiles ahead of time
  # with no `send` or `instance_exec`:
  #
  # - The `new` action is `def new`, as in Rails, or `def new_action`, not
  #   both in one class (its view is `new.html.erb`, its action name `"new"`).
  # - Templates see the instance variables assigned (`@x = ...`) in the
  #   controller's file or its parents' files, found by `spin run gen`; re-run
  #   it after adding one (`cybertrain server` does).
  # - `spin run gen` makes a private method of each block and lambda that a
  #   callback, its `if:` or a `rescue_from` is given: it runs as the
  #   controller, as in Rails, but reads no local variable around it. In a
  #   class that gen has not read (a test's own), a block gets the controller
  #   as its argument and calls its public methods only, and a lambda is not
  #   taken.
  # - `render` and `redirect_to` do not end the action, and a second one
  #   raises {DoubleRenderError}; `return` after them when more code follows.
  # - Every controller also has the route helpers (`article_path(...)`,
  #   see {Gen::UrlHelpers}).
  #
  # Implementation: the router calls
  # `process(:show) { |c| c.show }`, so the action name and
  # the action body both arrive as literals (no send).
  #
  # Callback and rescue declarations are runtime data keyed by class name;
  # symbol callbacks are dispatched through run_callback(name), which
  # gen/controllers.rb overrides in each controller with a case table.
  # @api public
  class Controller
    # class name => Array<CallbackLine>: every declaration and every skip, of
    # all kinds, in the order written.
    CALLBACKS = {}
    RESCUES = {}     # class name => Array<RescueHandler>
    # class name => the methods its etag lines name.
    ETAGGERS = { "" => Array.new(0) { :a } }
    ETAGGERS.delete("")
    # class name => the names its add_flash_types lines give.
    FLASH_TYPES = { "" => Array.new(0) { "" } }
    FLASH_TYPES.delete("")
    # class name => its content_security_policy (a typed seed, emptied:
    # NOTES rule 9).
    CSP_POLICIES = { "" => ContentSecurityPolicy.new }
    CSP_POLICIES.delete("")
    # The names of the base classes whose controllers have no forgery check
    # unless they declare one: ActionController::API (cybertrain/rails_names).
    WITHOUT_FORGERY_CHECK = Array.new(0) { "" }
    # While gen/concerns.rb splices a concern's `included` body into a
    # class: class name => the index its next callback line / rescue goes to.
    CONCERN_CALLBACK_AT = {}
    CONCERN_RESCUE_AT = {}

    # The Symbols `status:` accepts in {#render}, {#head} and
    # {#redirect_to}: the Rails names of the codes in
    # `Response::STATUS_TEXT`, one Symbol per code there (Rack 3's names,
    # `:content_too_large` and `:unprocessable_content` among them), plus the
    # older names `:payload_too_large`, `:request_entity_too_large`,
    # `:unprocessable_entity`, `:request_uri_too_long` and
    # `:requested_range_not_satisfiable`. Any other status must be given as
    # an Integer.
    # @api public
    STATUS_SYMBOLS = {
      continue: 100, switching_protocols: 101, processing: 102, early_hints: 103, ok: 200,
      created: 201, accepted: 202, non_authoritative_information: 203, no_content: 204,
      reset_content: 205, partial_content: 206, multi_status: 207, already_reported: 208,
      im_used: 226, multiple_choices: 300, moved_permanently: 301, found: 302, see_other: 303,
      not_modified: 304, use_proxy: 305, temporary_redirect: 307, permanent_redirect: 308,
      bad_request: 400, unauthorized: 401, payment_required: 402, forbidden: 403,
      not_found: 404, method_not_allowed: 405, not_acceptable: 406,
      proxy_authentication_required: 407, request_timeout: 408, conflict: 409, gone: 410,
      length_required: 411, precondition_failed: 412, content_too_large: 413, uri_too_long: 414,
      unsupported_media_type: 415, range_not_satisfiable: 416, expectation_failed: 417,
      misdirected_request: 421, unprocessable_content: 422, locked: 423, failed_dependency: 424,
      too_early: 425, upgrade_required: 426, precondition_required: 428, too_many_requests: 429,
      request_header_fields_too_large: 431, unavailable_for_legal_reasons: 451,
      internal_server_error: 500, not_implemented: 501, bad_gateway: 502,
      service_unavailable: 503, gateway_timeout: 504, http_version_not_supported: 505,
      variant_also_negotiates: 506, insufficient_storage: 507, loop_detected: 508,
      not_extended: 510, network_authentication_required: 511, payload_too_large: 413,
      request_entity_too_large: 413, unprocessable_entity: 422, request_uri_too_long: 414,
      requested_range_not_satisfiable: 416
    }

    # Default statuses for render/head and redirect_to. They are 200 and 302
    # under CRuby, but Spinel types them as polymorphic values (an element
    # of a mixed Integer/Symbol Array), and that is the point: Spinel types a
    # parameter from its direct call sites and its default only, never from
    # calls made inside stored blocks. With a plain `status: 200` default, an
    # app whose only symbolic call is `before_action { |c| c.head :forbidden }`
    # or `rescue_from(X) { |c, e| c.head :not_found }` gets an sp_int
    # parameter and the Symbol's internal id arrives as the status. A
    # polymorphic default keeps the parameter boxed whatever the call-site
    # mix is. (test/controller_status.rb)
    DEFAULT_STATUS = [200, :ok][0]
    DEFAULT_REDIRECT_STATUS = [302, :found][0]
    # The default of what {#fresh_when} and {#stale?} take, nil, boxed like
    # DEFAULT_STATUS: the validators are a String, a record, a list or a
    # Time, and one call site passing a Model and another a String must both
    # reach a parameter that can hold either. The seed Model is never read.
    DEFAULT_VALIDATOR = [nil, "", Model.new, Time.at(0), [""], false][0]
    # The `cache_control:` of {#fresh_when} and the options of {#expires_in}
    # when there are none, seeded as NO_HEADERS is.
    NO_DIRECTIVES = { "" => [nil, 0, true, "", [""]][0], public: true }
    NO_DIRECTIVES.clear
    # The `last_modified:` of {#http_cache_forever}, as in Rails.
    FOREVER_SINCE = Time.at(1_293_840_000).utc
    # 100 years, as Rails counts them.
    FOREVER = 3_155_695_200
    # The status of {#render} when none is given, boxed like DEFAULT_STATUS:
    # the response keeps the one it has (`self.status = 404`), else 200.
    SAME_STATUS = [nil, 200, :ok][0]

    # The `disposition:` of {#send_file} and {#send_data}, boxed like
    # DEFAULT_STATUS: `:inline` and `"inline"` are both written.
    DEFAULT_DISPOSITION = ["attachment", :attachment, nil][0]

    # {#head}'s options when it gets none, seeded with the kinds of keys and
    # values they have (NOTES rule 9).
    NO_HEADERS = { "" => [nil, "", 0][0], location: "" }
    NO_HEADERS.clear

    HTML_CONTENT_TYPE = "text/html; charset=utf-8"
    # The `if:` and `unless:` default of the callback declarations, which
    # tells one not given from an `if: nil`; boxed like DEFAULT_STATUS. A
    # Symbol no method has, so that nothing an application writes equals it:
    # an `if: false` read as not given would make a skip hold always.
    NO_CONDITION = [:"no condition", nil, [:x]][0]

    # Runs methods or a block before the action. The callbacks of a
    # controller are one chain, the parent classes' first, then each
    # class's in the order written; it stops at the first before callback
    # that renders, redirects or calls {#head}: the action, the implicit
    # render and the after callbacks are then skipped.
    #
    # The methods are called without a receiver, so they may be private;
    # name them on the same line as `before_action` for `spin run gen` to
    # find them.
    #
    # A name declared again, in the class or in a subclass, replaces the
    # earlier declaration, its options and its place included, as in Rails.
    # `only:` and `if:` together must both hold.
    #
    # @example
    #   before_action :set_article, only: [:show, :edit, :update, :destroy]
    #   before_action :require_login, :load_account, unless: :public_page?
    #   before_action(except: [:index, :show]) { |c| c.head :forbidden unless c.session[:user_id] }
    # @param names [Array<Symbol>] methods of this controller; a block runs
    #   after them
    # @param only [Symbol, String, Array, nil] run for these actions only
    #   (`:new` for `new_action`); nil or an empty Array for every action
    # @param except [Symbol, String, Array, nil] run for every action but these
    # @param if [Symbol, Array<Symbol>] methods that must all answer true
    # @param unless [Symbol, Array<Symbol>] methods that must all answer false
    # @param raise [Boolean] taken as Rails takes it, without effect here
    # @param prepend [Boolean] put it first in the chain
    # @yieldparam controller [Controller] the controller (no implicit self)
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.before_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                           raise: true, prepend: false, &block)
      declare_callbacks(:before, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), prepend)
    end

    # Runs methods or a block after the action and its implicit render, the
    # last declared first (the reverse of {.before_action}'s order, as in
    # Rails). Skipped when a before callback halted or anything raised.
    # Takes {.before_action}'s parameters.
    # @example
    #   after_action :log_visit, only: :show
    #   after_action { |c| c.response.set_header("Cache-Control", "no-store") }
    # @yieldparam controller [Controller]
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.after_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                          raise: true, prepend: false, &block)
      declare_callbacks(:after, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), prepend)
    end

    # Runs methods around the action: what a method does before its `yield`
    # runs in the chain's order, `yield` runs the later callbacks, the
    # action and its implicit render, and what follows it runs after them.
    # The part after `yield` also runs when a later before callback halted;
    # when something raised, only an `ensure` (or a `rescue`) does. A method
    # that does not yield leaves out all that comes after it in the chain,
    # the action included.
    #
    # Takes {.before_action}'s parameters. A block takes the controller and
    # the rest of the chain, to be called.
    # @example
    #   around_action :use_locale
    #   around_action { |controller, action| action.call }
    #
    #   private
    #
    #   def use_locale(&block)
    #     I18n.with_locale(current_user.locale, &block)
    #   end
    # @yieldparam controller [Controller]
    # @yieldparam action [Proc]
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.around_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                           raise: true, prepend: false, &block)
      declare_callbacks(:around, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), prepend)
    end

    # {.before_action}, put first in the chain: before the parent classes'
    # callbacks too. Of several names the last ends up first, as in Rails.
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.prepend_before_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                   raise: true, &block)
      declare_callbacks(:before, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), true)
    end

    # Another name of {.before_action}, as in Rails.
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.append_before_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                  raise: true, prepend: false, &block)
      declare_callbacks(:before, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), prepend)
    end

    # {.after_action}, put first in the chain: before the parent classes'
    # callbacks too. Of several names the last ends up first, as in Rails.
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.prepend_after_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                  raise: true, &block)
      declare_callbacks(:after, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), true)
    end

    # Another name of {.after_action}, as in Rails.
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.append_after_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                 raise: true, prepend: false, &block)
      declare_callbacks(:after, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), prepend)
    end

    # {.around_action}, put first in the chain: before the parent classes'
    # callbacks too. Of several names the last ends up first, as in Rails.
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.prepend_around_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                   raise: true, &block)
      declare_callbacks(:around, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), true)
    end

    # Another name of {.around_action}, as in Rails.
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.append_around_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                  raise: true, prepend: false, &block)
      declare_callbacks(:around, names, block, only, except, binding.local_variable_get(:if),
                        binding.local_variable_get(:unless), prepend)
    end

    # Requires HTTP Basic credentials for every action (or `only:` /
    # `except:` some), as Rails' `http_basic_authenticate_with`: a before
    # callback that compares the request's name and password with these
    # and answers 401 when they differ or are missing. Give the password
    # from the environment, not the source (`password:
    # ENV.fetch("ADMIN_PASSWORD")`).
    # @example
    #   class AdminController < ApplicationController
    #     http_basic_authenticate_with name: "admin", password: ENV.fetch("ADMIN_PASSWORD"), except: :index
    # @param name [String]
    # @param password [String]
    # @param realm [String, nil] the `WWW-Authenticate` realm ("Application")
    # @param message [String, nil] the 401's body; nil for Rails' text
    # @param only [Array<Symbol>, Symbol, nil]
    # @param except [Array<Symbol>, Symbol, nil]
    # @return [nil]
    # @api public
    def self.http_basic_authenticate_with(name:, password:, realm: nil, message: nil, only: nil, except: nil)
      id = HttpBasic::ALL.size
      HttpBasic::ALL << HttpBasic::Credential.new(name, password, realm.nil? ? "Application" : realm, message)
      add_callback(Callback.new(:before, nil, nil, Controller.action_list(only), Controller.action_list(except), -1,
                                id))
    end

    # Refuses browsers older than the application is made for, as Rails'
    # `allow_browser`: a before callback that reads the User-Agent. Only
    # the browsers `versions:` names are refused; any other one, a bot and
    # a client without a User-Agent are let in. `:modern` is Safari 17.2,
    # Chrome 120, Firefox 121 and Opera 106 or later, and no Internet
    # Explorer.
    #
    # A refused browser gets public/406-unsupported-browser.html with
    # `406 Not Acceptable`, or what the method named by `block:` answers.
    # @example
    #   class ApplicationController < Cybertrain::Controller
    #     allow_browser versions: :modern
    #
    #   allow_browser versions: { safari: 16.4, firefox: 121, ie: false }, block: :old_browser
    # @param versions [Symbol, Hash{Symbol => Numeric, String, false}]
    #   `:modern`, or the least version of each browser (`:safari`,
    #   `:chrome`, `:firefox`, `:opera`, `:edge`, `:ie`); `false` refuses
    #   every version
    # @param block [Symbol, nil] a method of the controller (`spin run gen`
    #   makes one of a lambda)
    # @param only [Array<Symbol>, Symbol, nil]
    # @param except [Array<Symbol>, Symbol, nil]
    # @param if [Symbol, Array<Symbol>] check only when these methods answer
    #   true
    # @param unless [Symbol, Array<Symbol>] check only when these methods
    #   answer false
    # @return [nil]
    # @raise [ArgumentError] for another `versions:`
    # @api public
    def self.allow_browser(versions:, block: nil, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION)
      id = AllowBrowser::ALL.size
      AllowBrowser::ALL << AllowBrowser::Rule.new(AllowBrowser.least_versions_of(versions), block)
      cb = Callback.new(:before, nil, nil, Controller.action_list(only), Controller.action_list(except), -1, -1, id)
      cb.add_conditions(Controller.condition_list(binding.local_variable_get(:if)),
                        Controller.condition_list(binding.local_variable_get(:unless)), true)
      add_callback(cb)
    end

    # only: / except: as an Array of Symbols; a Symbol or a String is a list
    # of one, nil an empty one, which lists every action, as an explicit `[]`
    # does: a callback given no action runs for all, the side that protects
    # ({.skip_actions__callbacks} is for a skip). Anything else raises: a
    # skip whose list went unread would open every action.
    # @api private
    def self.action_list(value)
      out = Array.new(0) { :x }
      case value
      when nil then return out
      when Array then value.each { |v| out << Controller.action_symbol(v) }
      else out << Controller.action_symbol(value)
      end
      out
    end

    # The `only:` of a skip: `[]` lists no action, as in Rails, so nothing is
    # skipped (it may come from a list that turned out empty); nil every one.
    # @api private
    def self.skip_actions__callbacks(only)
      out = Controller.action_list(only)
      out << Callback::NO_ACTION if out.empty? && !only.nil?
      out
    end

    # @api private
    def self.action_symbol(value)
      case value
      when Symbol then value
      when String then value.to_sym
      else
        msg = "only: and except: take action names, a Symbol, a String or an Array of them (got #{value.inspect})"
        raise ArgumentError, msg
      end
    end

    # An if: / unless: as an Array of method names.
    # @api private
    def self.condition_list(value)
      out = Array.new(0) { :x }
      case value
      when nil, NO_CONDITION then return out
      when Array then value.each { |v| out << Controller.condition_symbol(v) }
      else out << Controller.condition_symbol(value)
      end
      out
    end

    # @api private
    def self.condition_symbol(value)
      case value
      when Symbol then value
      when String
        msg = "Passing string to be evaluated in :if and :unless conditional options is not supported. " \
              "Pass a symbol for an instance method, or a lambda, proc or block, instead."
        raise ArgumentError, msg
      else
        msg = "if: and unless: take method names when the program runs; " \
              "`spin run gen` makes a method of a lambda (run it)"
        raise ArgumentError, msg
      end
    end

    # The method names of a callback or skip line, each a Symbol
    # (ControllerScan.callback_names answers Strings, hence another name:
    # NOTES rule 34).
    # @api private
    def self.name_symbols__callbacks(names)
      out = Array.new(0) { :x }
      names.each do |value|
        case value
        when Symbol then out << value
        when String
          msg = "Passing string to define a callback is not supported (got #{value.inspect}); pass a Symbol"
          raise ArgumentError, msg
        else
          msg = "a callback is a method name when the program runs; " \
                "`spin run gen` makes a method of a lambda (run it)"
          raise ArgumentError, msg
        end
      end
      out
    end

    # The line of a before_action, after_action or around_action, the
    # names' callbacks first and then the block's.
    # @api private
    def self.declare_callbacks(kind, names, block, only, except, if_value, unless_value, prepend)
      callbacks = Array.new(0) { Callback.new(kind, nil, nil, [:x], [:x]) }
      only_list = Controller.action_list(only)
      except_list = Controller.action_list(except)
      if_names = Controller.condition_list(if_value)
      unless_names = Controller.condition_list(unless_value)
      Controller.name_symbols__callbacks(names).each do |name|
        cb = Callback.new(kind, name, nil, only_list, except_list)
        cb.note_name
        cb.add_conditions(if_names, unless_names, true)
        CsrfProtection.defer! if cb.forgery_check?
        callbacks << cb
      end
      unless block.nil?
        cb = Callback.new(kind, nil, block, only_list, except_list)
        cb.add_conditions(if_names, unless_names, true)
        callbacks << cb
      end
      add_callback_line(CallbackLine.new(prepend ? :prepend : :append, callbacks, false))
    end

    # The line of a skip_before_action, skip_after_action or
    # skip_around_action. Whether the callbacks exist shows only once every
    # line is in ({.chain_for}): gen/concerns.rb adds a concern's after the
    # classes are loaded.
    # @api private
    def self.declare_skips(kind, names, only, except, if_value, unless_value, required)
      skips = Array.new(0) { Callback.new(kind, nil, nil, [:x], [:x]) }
      only_list = Controller.skip_actions__callbacks(only)
      except_list = Controller.action_list(except)
      if_names = Controller.condition_list(if_value)
      unless_names = Controller.condition_list(unless_value)
      given = if_value != NO_CONDITION || unless_value != NO_CONDITION
      Controller.name_symbols__callbacks(names).each do |name|
        skip = Callback.new(kind, name, nil, only_list, except_list)
        skip.add_conditions(if_names, unless_names, given)
        CsrfProtection.defer! if skip.forgery_check?
        skips << skip
      end
      add_callback_line(CallbackLine.new(:skip, skips, required))
    end

    # A line of one callback (rate_limit, http_basic_authenticate_with,
    # allow_browser).
    def self.add_callback(callback)
      add_callback_line(CallbackLine.new(:append, [callback], false))
    end

    # @api private
    def self.add_callback_line(line)
      list = (CALLBACKS[self.name] ||= [])
      list.insert(Controller.take_insert_index(CONCERN_CALLBACK_AT, self.name, list.size), line)
      nil
    end

    # Where the next declaration of the class `name` goes in its list of
    # `size` entries: the end, or during a {.concern_insert_at} splice the
    # position recorded in `positions` (the end when it is past it), which
    # then moves on by one.
    # @param positions [Hash{String => Integer}] CONCERN_CALLBACK_AT or CONCERN_RESCUE_AT
    # @param name [String]
    # @param size [Integer]
    # @return [Integer]
    # @api private
    def self.take_insert_index(positions, name, size)
      return size unless positions.key?(name)

      at = positions[name]
      at = size if at > size
      positions[name] = at + 1
      at
    end

    # Written by gen/concerns.rb (`spin run gen`) around the `included`
    # body of a concern it splices into this class: until
    # {.concern_insert_done}, the callback lines and `rescue_from` handlers
    # the body declares go to these positions of the class's own lists, not
    # to the end, so they run where the `include` was written. The
    # positions are the counts of declarations above the `include` line,
    # those of concerns spliced before it included. A callback line counts
    # one, however many names it has and whatever a later line does to
    # them. The skips above the `include` are counted apart; without that
    # count the body goes before the skips written next to the `include`.
    # Not for application code.
    # @param callbacks_index [Integer]
    # @param rescues_index [Integer]
    # @param skips_index [Integer]
    # @return [nil]
    # @api public
    def self.concern_insert_at(callbacks_index, rescues_index, skips_index = 0)
      list = CALLBACKS[self.name]
      at = 0
      unless list.nil?
        lines = 0
        skips = 0
        while at < list.size && (lines < callbacks_index || skips < skips_index)
          if list[at].line_op == :skip
            skips += 1
          else
            lines += 1
          end
          at += 1
        end
      end
      CONCERN_CALLBACK_AT[self.name] = at
      CONCERN_RESCUE_AT[self.name] = rescues_index
      nil
    end

    # Ends a {.concern_insert_at} splice: declarations append again.
    # @return [nil]
    # @api public
    def self.concern_insert_done
      CONCERN_CALLBACK_AT.delete(self.name)
      CONCERN_RESCUE_AT.delete(self.name)
      nil
    end

    # Makes controller methods callable from this controller's templates.
    # A declaration only: `spin run gen` reads the names.
    # @example
    #   helper_method :current_user, :admin?
    # @param names [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.helper_method(*names)
      nil
    end

    # Names this controller's layout. A declaration only: `spin run gen`
    # reads it.
    # @example
    #   layout "admin"
    #   layout false
    # @param name [String, Symbol, false, nil] a layout name, `false` for
    #   none, or a method choosing one
    # @param only [Array<Symbol>]
    # @param except [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.layout(name = nil, only: [], except: [])
      nil
    end

    # This controller's own Content Security Policy: a copy of
    # the nearest ancestor's, or of the application's
    # (Config#content_security_policy, declared in config/app.rb, which
    # loads first), yielded at once to the block and kept for this class
    # and its subclasses. The block runs here, once; nothing stores it
    # (NOTES rule 88). Its actions' responses carry this policy instead of
    # the application's. The copy is taken when the class body runs, so
    # config/app.rb must load before the controllers (bin/<app>.rb
    # requires config/app before gen/app); a later change to the
    # application's policy does not reach it.
    # @example
    #   class EmbedController < ApplicationController
    #     content_security_policy do |p|
    #       p.frame_ancestors "https://partner.example"
    #     end
    #   end
    # @yieldparam policy [ContentSecurityPolicy]
    # @return [nil]
    # @api public
    def self.content_security_policy(&block)
      inherited = Controller.policy_for(self)
      inherited = Cybertrain.config.content_security_policy_value if inherited.nil?
      policy = inherited.nil? ? ContentSecurityPolicy.new : inherited.dup_policy
      block.call(policy)
      CSP_POLICIES[self.name] = policy
      ContentSecurityPolicy.controller_policy_declared!
      nil
    end

    # The policy content_security_policy declared for klass or its nearest
    # ancestor, nil when none did (the class is passed in, as for
    # lineage).
    # @param klass [Class]
    # @return [ContentSecurityPolicy, nil]
    # @api private
    def self.policy_for(klass)
      return nil if CSP_POLICIES.empty?

      names = Controller.lineage(klass)
      i = 0
      while i < names.size
        found = CSP_POLICIES[names[i]]
        return found unless found.nil?

        i += 1
      end
      nil
    end

    # Puts the policy for an action of klass in ctx.csp_policy, before
    # the action renders (its templates' csp_meta_tag reads it): klass's
    # own, or else the application's when the context has none yet
    # (ContentSecurityPolicyHeader sets that one first).
    # @api private
    def self.assign_csp_policy(ctx, klass)
      own = Controller.policy_for(klass)
      if own.nil?
        ctx.csp_policy = Cybertrain.config.content_security_policy_value if ctx.csp_policy.nil?
      else
        ctx.csp_policy = own
      end
      nil
    end

    # Leaves out named before callbacks that a parent class, a concern or
    # an earlier line of this class declared, for every action or in some
    # cases only. The usual shape is an `ApplicationController` that
    # requires a signed-in user everywhere and a controller that opens its
    # sign-in actions:
    #
    #     class SessionsController < ApplicationController
    #       skip_before_action :require_authentication, only: [:new, :create]
    #
    # A skip holds for the class and its subclasses, until one declares the
    # callback again. Block callbacks have no name and cannot be skipped.
    # {.allow_unauthenticated_access} is this for `:require_authentication`.
    #
    # As in Rails, `if:` and `unless:` each widen the skip rather than
    # limit an `only:`: `only: :show, if: :admin?` skips the callback for
    # `show`, and for every action when `admin?` answers true. An `only:`
    # that is an empty Array skips it for no action.
    #
    # Skipping a callback nothing declared raises an ArgumentError at the
    # controller's first request, or whenever its chain is first built.
    # @param names [Array<Symbol>] the callbacks' method names
    # @param only [Symbol, String, Array, nil] skip for these actions only
    # @param except [Symbol, String, Array, nil] skip for every action but these
    # @param if [Symbol, Array<Symbol>] skip when one of these methods
    #   answers true
    # @param unless [Symbol, Array<Symbol>] skip when one of these methods
    #   answers false
    # @param raise [Boolean] `false` lets a callback be missing
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.skip_before_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                raise: true)
      declare_skips(:before, names, only, except, binding.local_variable_get(:if),
                    binding.local_variable_get(:unless), raise)
    end

    # {.skip_before_action} for after callbacks (Rails' skip_after_action,
    # D149).
    # @example
    #   skip_after_action :log_response, only: [:health]
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.skip_after_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                               raise: true)
      declare_skips(:after, names, only, except, binding.local_variable_get(:if),
                    binding.local_variable_get(:unless), raise)
    end

    # {.skip_before_action} for around callbacks.
    # @example
    #   skip_around_action :use_time_zone, only: :health
    # @return [nil]
    # @raise [ArgumentError] for a name or a condition that is not a Symbol
    # @api public
    def self.skip_around_action(*names, only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION,
                                raise: true)
      declare_skips(:around, names, only, except, binding.local_variable_get(:if),
                    binding.local_variable_get(:unless), raise)
    end

    # Opens actions to visitors who are not signed in, as Rails 8's
    # authentication concern does: `skip_before_action
    # :require_authentication` for every action, or for `only:` / `except:`
    # some. `cybertrain generate authentication` writes the
    # `require_authentication` callback this skips.
    #
    #     class PasswordsController < ApplicationController
    #       allow_unauthenticated_access only: [:new, :create]
    #
    # (An application whose ApplicationController defines its own
    # `self.allow_unauthenticated_access`, as 0.4's generator wrote it,
    # keeps using that one; gen reads its `[]` defaults as nil.)
    # @param only [Symbol, String, Array, nil] open these actions only (`[]`:
    #   none)
    # @param except [Symbol, String, Array, nil] open every action but these
    # @param if [Symbol, Array<Symbol>] as for {.skip_before_action}
    # @param unless [Symbol, Array<Symbol>]
    # @return [nil]
    # @api public
    def self.allow_unauthenticated_access(only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION)
      declare_skips(:before, [:require_authentication], only, except, binding.local_variable_get(:if),
                    binding.local_variable_get(:unless), true)
    end

    # How a request whose CSRF token is missing or wrong is answered, for
    # this controller and its subclasses. Every controller is protected
    # without it: the check is the first callback of the chain, named
    # `verify_authenticity_token` as in Rails, and a failed one answers 403.
    # This line gives the check its `with:`, its actions and its conditions.
    #
    # Without a condition the check stays the first callback wherever the
    # line is written; only a `prepend_before_action` below the line, or in a
    # subclass, goes before it. (In Rails it moves to the line, so callbacks
    # above it may take the user from the session of a forged request.) With
    # an `if:` or `unless:` it runs at the line's place, as in Rails, so the
    # condition can read what a callback above the line sets; `prepend: true`
    # puts it first. gen refuses such a line with `:null_session` or
    # `:reset_session` below another callback, which would read the session
    # before the check takes it away.
    #
    #     class ApplicationController < ActionController::Base
    #       protect_from_forgery with: :exception, prepend: true
    #
    # - `with: :exception`: the action does not run. A
    #   `rescue_from ActionController::InvalidAuthenticityToken` answers;
    #   without one, 403.
    # - `with: :null_session`: the action runs, with an empty session, flash
    #   and cookies that are not written back. For an API that checks a
    #   credential of its own.
    # - `with: :reset_session`: the visitor's session is emptied and the
    #   action runs.
    #
    # Without `with:`, the parent's way stays, which is `:exception` unless a
    # parent says otherwise. (Rails' default is `:null_session` there, and its
    # own `default_protect_from_forgery` is `:exception`; a line that does not
    # name a weaker way is not given one here.) A protection class and a
    # `store:` other than the session are not supported.
    # @param with [Symbol, nil] `:exception`, `:null_session` or
    #   `:reset_session`
    # @param store [Symbol] `:session`
    # @param only [Symbol, String, Array, nil] check these actions only
    # @param except [Symbol, String, Array, nil] check every action but these
    # @param if [Symbol, Array<Symbol>] check when these methods answer true
    # @param unless [Symbol, Array<Symbol>] check when these methods answer
    #   false
    # @param prepend [Boolean] put a check with a condition first too
    # @return [nil]
    # @raise [ArgumentError] for another `with:` or `store:`
    # @api public
    def self.protect_from_forgery(with: nil, store: :session, only: nil, except: nil, if: NO_CONDITION,
                                  unless: NO_CONDITION, prepend: false)
      unless store == :session
        msg = "protect_from_forgery store: takes :session, where the token is kept (got #{store.inspect})"
        raise ArgumentError, msg
      end
      strategy = :none
      case with
      when nil then strategy = :none
      when :exception, :null_session, :reset_session then strategy = with
      else
        msg = "protect_from_forgery with: takes :exception, :null_session or :reset_session (got #{with.inspect})"
        raise ArgumentError, msg
      end
      if_names = Controller.condition_list(binding.local_variable_get(:if))
      unless_names = Controller.condition_list(binding.local_variable_get(:unless))
      cb = Callback.new(:before, Callback::FORGERY_CHECK, nil, Controller.action_list(only),
                        Controller.action_list(except))
      cb.note_name
      cb.note_forgery_with(strategy)
      cb.add_conditions(if_names, unless_names, true)
      # The protection every controller has: CsrfProtection answers itself.
      plain = strategy != :null_session && strategy != :reset_session && if_names.empty? && unless_names.empty?
      CsrfProtection.defer! unless plain && !cb.lists_actions?
      # {.chain_for} puts a check without a condition first anyway.
      add_callback_line(CallbackLine.new(prepend ? :prepend : :append, [cb], false))
    end

    # Leaves out the CSRF token check for this controller and its
    # subclasses, for every action or in some cases, as in Rails: an API
    # whose clients send a credential of their own instead of a session's
    # token. It is `skip_before_action :verify_authenticity_token,
    # raise: false`.
    #
    #     class Api::MessagesController < ApplicationController
    #       skip_forgery_protection
    #
    # CsrfProtection still reads the token first; once any controller
    # declares this, a request whose token fails goes on to the router,
    # and an action this does not cover answers 403
    # (docs/design.md D127). `c.csrf_exempt_prefixes` exempts paths
    # instead, before the session is read.
    #
    # The skip's condition is asked where the check runs, as in Rails: before
    # the other callbacks, unless the check's own line has a condition
    # ({.protect_from_forgery}).
    # @param only [Symbol, String, Array, nil] skip the check for these
    #   actions only (`[]`: none)
    # @param except [Symbol, String, Array, nil] skip it for every action but
    #   these
    # @param if [Symbol, Array<Symbol>] as for {.skip_before_action}
    # @param unless [Symbol, Array<Symbol>]
    # @param raise [Boolean] nothing: the check is always there to skip
    # @return [nil]
    # @api public
    def self.skip_forgery_protection(only: nil, except: nil, if: NO_CONDITION, unless: NO_CONDITION, raise: false)
      declare_skips(:before, [Callback::FORGERY_CHECK], only, except, binding.local_variable_get(:if),
                    binding.local_variable_get(:unless), false)
    end

    # Rails' `helper`: names helper modules for this controller's views.
    # Every module of app/helpers is available in every view already, so
    # `helper :all`, `helper :posts` and `helper PostsHelper` change nothing.
    # A block is not supported: write its methods in a module of app/helpers
    # (or name the controller's own with {.helper_method}).
    # @param names [Array<Symbol, String, Module>]
    # @return [nil]
    # @raise [ArgumentError] for a block
    # @api public
    def self.helper(*names, &block)
      return nil if block.nil?

      raise ArgumentError, "helper takes no block: write its methods in a module of app/helpers"
    end

    # Rails' `wrap_parameters`: `false` says that a JSON body is not nested
    # again under the controller's name, which it never is here. Anything
    # else asks for the nesting and is refused: read the keys from params.
    # @param options [Object] `false`
    # @return [nil]
    # @raise [ArgumentError] for anything but `false`
    # @api public
    def self.wrap_parameters(options)
      return nil if options == false

      raise ArgumentError, "wrap_parameters takes false: a JSON body is not nested under the controller's name"
    end

    # Handles an exception raised by a callback, the action or its render:
    # `rescue_from NotFound, with: :not_found` or
    # `rescue_from(NotFound) { |c, e| c.head :not_found }`.
    #
    # A handler takes its class and every subclass of it, as a `rescue`
    # clause does: `rescue_from StandardError` also takes a
    # {Cybertrain::DB::Error} or an application's own exception. The handler
    # of the nearest class wins: the exception's own class, then its
    # parent, and so on up to Exception; among handlers of one class, the
    # first declared in this class, then in its parents. So
    #
    #   rescue_from StandardError, with: :internal_error
    #   rescue_from Cybertrain::DB::Error, with: :database_error
    #
    # sends a {Cybertrain::DB::UniqueViolation} to :database_error in either
    # order, where Rails, which tries the last declaration first, would
    # send it to :internal_error in this one. `exact: true` limits a handler
    # to its class itself, as every handler was in earlier releases.
    #
    # A `with:` method reads the exception from {#rescued_exception}; keep
    # `with:` on the same line as `rescue_from`. A handler that renders
    # nothing leaves an empty 200.
    #
    # Unhandled, these answer as in Rails, in plain text or with
    # public/<status>.html: {Params::ParameterMissing} and a malformed query
    # 400, {RecordNotFound} and {RoutingError} 404, {UnknownFormat} 406,
    # {StaleObjectError} 409, {RecordInvalid} 422,
    # {InvalidAuthenticityToken} 403 (Rails: 422), {TooManyRequests} 429.
    # Anything else is a 500.
    # @example
    #   rescue_from Cybertrain::RecordNotFound, with: :record_not_found
    #   rescue_from Billing::Declined, "Billing::Expired" do |error|
    #     render plain: error.message, status: :payment_required
    #   end
    #
    #   private
    #
    #   def record_not_found
    #     render plain: "Not Found", status: :not_found
    #   end
    # @param klasses [Array<Class, String>] exception classes, or their names
    # @param with [Symbol, nil] a method of this controller, or nil with a block
    # @param exact [Boolean] take only `klasses` themselves, not their
    #   subclasses
    # @yieldparam controller [Controller]
    # @yieldparam exception [StandardError]
    # @return [nil]
    # @raise [ArgumentError] without a handler, or for anything but classes and
    #   Strings
    # @api public
    def self.rescue_from(*klasses, with: nil, exact: false, &block)
      if with.nil? && block.nil?
        msg = "Need a handler. Pass the with: keyword argument or provide a block."
        raise ArgumentError, msg
      end
      unless with.nil? || Controller.symbol__callbacks?(with)
        msg = "rescue_from with: takes a method's name when the program runs; " \
              "`spin run gen` makes a method of a lambda (run it)"
        raise ArgumentError, msg
      end
      scoped = Array.new(0) { "" }
      names = Controller.rescue_names__callbacks(klasses, scoped)
      list = (RESCUES[self.name] ||= [])
      handler = RescueHandler.new(names, scoped, with, block, exact)
      list.insert(Controller.take_insert_index(CONCERN_RESCUE_AT, self.name, list.size), handler)
      # CsrfProtection would answer before the handler is asked.
      CsrfProtection.defer! if names.include?("Cybertrain::InvalidAuthenticityToken")
      nil
    end

    # @api private
    def self.symbol__callbacks?(value)
      case value
      when Symbol then true
      else false
      end
    end

    # The names a rescue_from line compares. A String may be one of
    # spinel-http's under the name cybertrain/http gives it, or one of
    # {RESCUE_NAMES}: an alias's class answers with its own name. One without
    # a leading "::" goes into `scoped` too: it may be the name the class has
    # inside the running controller or a parent of its (`"Gone"` of
    # `PostsController::Gone`), as in Rails.
    # @param klasses [Array<Class, String>]
    # @param scoped [Array<String>]
    # @return [Array<String>]
    # @api private
    def self.rescue_names__callbacks(klasses, scoped)
      out = Array.new(0) { "" }
      raise ArgumentError, "rescue_from takes at least one exception class" if klasses.empty?

      klasses.each do |klass|
        case klass
        when String
          name = klass.delete_prefix("::")
          out << RESCUE_NAMES.fetch(name, name)
          out << "SpinelHttp::#{name.delete_prefix("Cybertrain::")}" if name.start_with?("Cybertrain::")
          scoped << name unless klass.start_with?("::")
        when Class then out << klass.name.to_s
        else
          msg = "#{klass.inspect} must be an Exception class or a String referencing an Exception class"
          raise ArgumentError, msg
        end
      end
      out
    end

    # The names cybertrain/rails_names gives exceptions, with the names their
    # classes answer.
    # @api private
    RESCUE_NAMES = {
      "ActionController::BadRequest" => QueryInvalid.name.to_s,
      "ActionController::InvalidAuthenticityToken" => "Cybertrain::InvalidAuthenticityToken",
      "ActionController::MissingFile" => "Cybertrain::MissingFile",
      "ActionController::ParameterMissing" => Params::ParameterMissing.name.to_s,
      "ActionController::RoutingError" => "Cybertrain::RoutingError",
      "ActionController::TooManyRequests" => "Cybertrain::TooManyRequests",
      "ActionController::UnfilteredParameters" => Params::UnfilteredParameters.name.to_s,
      "ActionController::UnknownFormat" => "Cybertrain::UnknownFormat",
      "ActionController::Redirecting::UnsafeRedirectError" => "Cybertrain::UnsafeRedirectError",
      "AbstractController::DoubleRenderError" => "Cybertrain::DoubleRenderError",
      "ActiveModel::ForbiddenAttributesError" => "Cybertrain::ForbiddenAttributesError"
    }

    # The names of klass and its ancestors up to Controller, nearest
    # first. The class is passed in rather than read from self: an
    # inherited class method called as self.class.lineage binds self to
    # the base class under Spinel.
    # @param klass [Class]
    # @return [Array<String>]
    # @api private
    def self.lineage(klass)
      names = Array.new(0) { "" }
      k = klass
      while k
        names << k.name
        break if k == Controller

        k = k.superclass
      end
      names
    end

    # The callback lines of klass and its parents, the parents' first (the
    # class is passed in, as for lineage).
    # @param klass [Class]
    # @return [Array<CallbackLine>]
    # @api private
    def self.callback_lines(klass)
      names = Controller.lineage(klass)
      lines = Array.new(0) { CallbackLine.new(:append, [], false) }
      i = names.size - 1
      while i >= 0
        list = CALLBACKS[names[i]]
        unless list.nil?
          j = 0
          while j < list.size
            lines << list[j]
            j += 1
          end
        end
        i -= 1
      end
      lines
    end

    # The callbacks that apply to klass in the order of the chain:
    # {.callback_lines} played back as ActiveSupport's CallbackChain does,
    # after the forgery check, which every controller starts with
    # (ActionController::API's do not). Declared again, it stays first, or
    # with a condition takes the line's place.
    # @param klass [Class]
    # @return [Array<Callback>]
    # @raise [ArgumentError] for a skip of a callback that nothing declared
    # @api private
    def self.chain_for(klass)
      chain = Array.new(0) { Callback.new(:before, nil, nil, [:x], [:x]) }
      chain << FORGERY_CHECKS[0] if Controller.forgery_check__callbacks?(klass)
      lines = Controller.callback_lines(klass)
      i = 0
      while i < lines.size
        line = lines[i]
        callbacks = line.line_callbacks
        j = 0
        while j < callbacks.size
          if line.line_op == :skip
            Controller.skip_in_chain(chain, callbacks[j], line.line_required?)
          else
            Controller.drop_duplicate(chain, callbacks[j])
            # A callback before the forgery check would read the session of a
            # request that failed it. Its condition may need one to have run:
            # gen refuses what that opens (CallbackScan.check_forgery_place).
            first = callbacks[j].forgery_check? && !callbacks[j].asks_condition?
            if line.line_op == :prepend || first
              chain.insert(0, callbacks[j])
            else
              chain << callbacks[j]
            end
          end
          j += 1
        end
        i += 1
      end
      chain
    end

    # The forgery check every chain starts with, one object for them all: a
    # chain never changes it, a skip or a later line takes its place.
    FORGERY_CHECKS = [Callback.new(:before, Callback::FORGERY_CHECK, nil, [], [])]

    # What a failed forgery check does in klass: the `with:` of the last
    # protect_from_forgery that has one, the parents' first, whatever later
    # lines skip or declare again (a class attribute in Rails too).
    # @param klass [Class]
    # @return [Symbol] `:exception`, `:null_session` or `:reset_session`
    # @api private
    def self.forgery_strategy__callbacks(klass)
      found = :exception
      lines = Controller.callback_lines(klass)
      i = 0
      while i < lines.size
        lines[i].line_callbacks.each { |cb| found = cb.forgery_with unless cb.forgery_with == :none }
        i += 1
      end
      found
    end

    # @api private
    def self.forgery_check__callbacks?(klass)
      return true if WITHOUT_FORGERY_CHECK.empty?

      names = Controller.lineage(klass)
      i = 0
      while i < names.size
        return false if WITHOUT_FORGERY_CHECK.include?(names[i])

        i += 1
      end
      true
    end

    # The index in chain of the callback with this kind and name, -1 for
    # none.
    # @api private
    def self.chain_index(chain, kind, name)
      i = 0
      while i < chain.size
        return i if chain[i].kind == kind && chain[i].name == name

        i += 1
      end
      -1
    end

    # Takes out the callback that `callback` declares again. One without a
    # name (a block, a rate_limit) repeats nothing, nor does a closure gen
    # made a method of: a class method that declares one adds a callback at
    # each call.
    # @api private
    def self.drop_duplicate(chain, callback)
      return nil unless callback.replaces_earlier?

      at = Controller.chain_index(chain, callback.kind, callback.name)
      chain.delete_at(at) if at >= 0
      nil
    end

    # @api private
    def self.skip_in_chain(chain, skip, required)
      at = Controller.chain_index(chain, skip.kind, skip.name)
      if at < 0
        return nil if !required || skip.forgery_check?

        msg = "#{skip.kind.to_s.capitalize} process_action callback #{skip.name.inspect} has not been defined"
        raise ArgumentError, msg
      end
      if skip.skips_always?
        chain.delete_at(at)
      else
        chain[at] = chain[at].narrowed(skip)
      end
      nil
    end

    def self.rescues_for(klass)
      handlers = []
      names = Controller.lineage(klass)
      i = 0
      while i < names.size
        list = RESCUES[names[i]]
        unless list.nil?
          j = 0
          while j < list.size
            handlers << list[j]
            j += 1
          end
        end
        i += 1
      end
      handlers
    end

    # Whether a rescue_from of klass or its parents names the class `name`
    # itself. The framework then raises that exception where it answers by
    # itself otherwise; a handler of a parent class (StandardError) does not
    # take what was never an exception here.
    # @param klass [Class]
    # @param name [String]
    # @return [Boolean]
    # @api private
    def self.rescues_named__callbacks?(klass, name)
      handlers = Controller.rescues_for(klass)
      i = 0
      while i < handlers.size
        return true if handlers[i].class_names.include?(name)

        i += 1
      end
      false
    end

    # The index in `handlers` (rescues_for's order) of the handler for an
    # exception whose class and ancestors are `names` (nearest first,
    # {Controller.exception_lineage}), -1 for none. The nearest class
    # decides before the order of declaration, so a handler of the very
    # class wins over one of its parent wherever each was declared, and an
    # `exact:` handler is a candidate for the first name only. Among
    # handlers of one class the first in `handlers` wins.
    # `owners`: the running controller and its parents ({.lineage}), where
    # the Strings of a rescue_from are looked up.
    def self.rescue_index(handlers, names, owners)
      d = 0
      while d < names.size
        name = names[d]
        i = 0
        while i < handlers.size
          h = handlers[i]
          return i if (d == 0 || !h.exact) && h.takes__callbacks?(name, owners)

          i += 1
        end
        d += 1
      end
      -1
    end

    # The names {.rescue_index} compares for a `rescue StandardError` that
    # caught an exception of class `klass`: its chain by name
    # ({ExceptionLineage.chain_names}, which reads `superclass` and never
    # `is_a?`: spikes/NOTES.md rules 47, 54 and 104), ending with
    # StandardError and Exception, which a chain it could not read to the
    # end lacks (a built-in class outside ExceptionLineage's table).
    # @param klass [Class]
    # @return [Array<String>]
    def self.exception_lineage(klass)
      names = ExceptionLineage.chain_names(klass)
      names << "StandardError" unless names.include?("StandardError")
      names << "Exception" unless names.include?("Exception")
      names
    end

    # The status of an exception no rescue_from took, by its class's own
    # name (Rails' `rescue_responses`, which has no subclasses either); 0 for
    # one that is an error of the application.
    # @param name [String]
    # @return [Integer]
    # @api private
    def self.rescue_status__callbacks(name)
      RESCUE_STATUSES.fetch(name, 0)
    end

    # The models' by name: the model layer need not be loaded.
    # @api private
    RESCUE_STATUSES = {
      "Cybertrain::RecordNotFound" => 404, "Cybertrain::RoutingError" => 404, "Cybertrain::UnknownFormat" => 406,
      "Cybertrain::InvalidAuthenticityToken" => 403, "Cybertrain::TooManyRequests" => 429,
      "Cybertrain::RecordInvalid" => 422, "Cybertrain::StaleObjectError" => 409
    }

    # Always returns a plain Integer: the result lands in Response#status,
    # which must stay an unboxed Integer for the rest of the stack.
    def self.status_code(value)
      code = -1
      case value
      when Integer then code = value.to_i
      when String then code = value.to_i if value.match?(/\A[1-5]\d\d\z/)
      else code = STATUS_SYMBOLS.fetch(value, -1).to_i
      end
      raise ArgumentError, "unknown status #{value.inspect}" if code < 0

      code
    end

    # The Content-Type that `type:` or `content_type:` gives: a Symbol names
    # a MIME type, as in Rails, anything else is its text. HTML and plain
    # text get their charset, or a browser would guess one; not from
    # {#send_data} (`charset` false).
    # @raise [ArgumentError] for a Symbol that names none
    # @api private
    def self.mime_text(value, charset = true)
      case value
      when Symbol
        return Request.mime_type(value) if charset && (value == :html || value == :text)

        found = MimeType.string_of(value)
        raise ArgumentError, "unknown MIME type #{value.inspect}" if found.empty?

        "#{found}"
      else "#{value}"
      end
    end

    attr_reader :ctx

    # The request: method, path, headers, raw body.
    # @return [Request]
    # @api public
    attr_reader :request

    # The response being built. {#render}, {#redirect_to} and {#head} fill
    # it; set headers and cookies on it directly.
    # @example
    #   response.set_header("Cache-Control", "no-store")
    # @return [Response]
    # @api public
    attr_reader :response

    # {Cybertrain.logger}, as in Rails.
    # @example
    #   logger.info("imported #{count} rows")
    # @return [Cybertrain::Logger]
    # @api public
    def logger = Cybertrain.logger

    # {Cybertrain.logger}, for the class body and a class method.
    # @return [Cybertrain::Logger]
    # @api public
    def self.logger = Cybertrain.logger

    # The request parameters: the query string, a urlencoded form, multipart
    # or JSON body and the route's `:id`-style segments (in that order, later
    # ones winning).
    #
    # A JSON body that does not parse (or nests too deep, or holds too many
    # values) raises its {QueryInvalid} here, on each read, as Rails raises
    # its ParseError from params: a `rescue_from Cybertrain::QueryInvalid`
    # answers it, and without one the request answers 400. An action that
    # never reads params is not stopped by such a body (docs/design.md D162).
    # @example
    #   params[:id]
    #   params.require(:article).permit(:title, :body)
    # @return [Params]
    # @raise [QueryInvalid] for a JSON body the router could not take
    # @api public
    def params
      unless @ctx.params_error_class.empty?
        Controller.raise_params_error(@ctx.params_error_class, @ctx.params_error_message)
      end
      @params
    end

    # Raises the JSON body's error the Router kept (Context#params_error_class),
    # as its own class: one `when` a class (NOTES rules 47 and 54).
    def self.raise_params_error(class_name, message)
      case class_name
      when "Cybertrain::QueryMalformed" then raise QueryMalformed, message
      when "Cybertrain::QueryTooDeep" then raise QueryTooDeep, message
      when "Cybertrain::QueryTooMany" then raise QueryTooMany, message
      when "Cybertrain::QueryLimitExceeded" then raise QueryLimitExceeded, message
      else raise QueryInvalid, message
      end
    end

    # The action being run, by its route name: `"show"`, and `"new"` for
    # `new_action`.
    # @return [String]
    # @api public
    attr_reader :action_name

    # The exception a {.rescue_from} `with:` method is handling.
    # @return [StandardError, nil]
    # @api public
    attr_reader :rescued_exception

    # This visitor's session, kept in an encrypted cookie (AES-256-GCM).
    #
    # The session and flash installed by SessionStore (nil when the
    # middleware is not in the stack, e.g. in bare unit tests).
    # @return [Session]
    # @api public
    def session
      @ctx.session
    end

    # Starts another session: everything in this one is dropped, the flash
    # too, and what is stored next goes into a session with its own
    # {Session#id} and CSRF token. Call it at sign-in, before the user's id is
    # stored, and at sign-out.
    # @example
    #   reset_session
    #   session[:user_id] = user.id
    # @return [nil]
    # @api public
    def reset_session
      current = @ctx.session
      current.reset__session unless current.nil?
      @ctx.flash = Flash.new unless @ctx.flash.nil?
      nil
    end

    # Messages for the next request (`flash[:notice] = "Saved."` before a
    # redirect) or, through `flash.now`, for this one.
    # @return [Flash]
    # @api public
    def flash
      @ctx.flash
    end

    # The messages that arrived with this request, `flash[:notice]` and
    # `flash[:alert]`; a template reads them by the same names.
    # @return [String, nil]
    # @api public
    def notice = flash_text__flash("notice")
    def alert = flash_text__flash("alert")

    # nil too without a flash (no SessionStore).
    def flash_text__flash(key)
      messages = @ctx.flash
      messages.nil? ? nil : messages[key]
    end

    # The request's cookies: plain, `permanent`, `signed` and `encrypted`
    # (see {CookieJar}). SessionStore builds the jar; without it in the
    # stack, a jar over the request's Cookie header is built on first use,
    # whose `signed` and `encrypted` raise (there is no key).
    # @example
    #   cookies[:theme] = "dark"
    #   cookies.encrypted[:card] = "4242"
    #   cookies.signed[:user_id]   # => "5" or nil
    # @return [CookieJar]
    # @api public
    def cookies
      jar = @ctx.cookie_jar
      return jar unless jar.nil?

      @ctx.request.cookie_jar
    end

    def initialize(ctx)
      @ctx = ctx
      @request = ctx.request
      @response = ctx.response
      @params = ctx.params
      @action_name = ""
      @rescued_exception = nil
      @controller_path = ""
      # The format a respond_to declaration matched (:none outside one):
      # what a `render :x` in its block and the implicit render use.
      @respond_format = :none
      @respond_typed = false
      @lasting_urls = false
    end

    # Runs the before callbacks (stopping as soon as one renders or
    # redirects), the action body (the block), the implicit render, then the
    # after callbacks, the around callbacks nested among them. An exception
    # is handed to the first matching rescue_from handler, or re-raised when
    # there is none.
    #
    # The work happens in run_action, which takes the block as a plain Proc:
    # Spinel inlines a method that yields at every call site with self typed
    # as the subclass, and both `yield self` and a `rescue => e` inside such
    # an inlined body produce C that does not compile.
    #
    # With a subscriber to `process_action.action_controller` (D157), the
    # action publishes that event: controller, action, method, path and
    # status, as Rails' payload names them.
    def process(action, &body)
      return run_action(action, body) unless Notifications.notifying?(Controller::PROCESS_ACTION_EVENT)

      start = Notifications.clock_ms
      run_action(action, body)
      payload = { controller: self.class.name.to_s, action: Key.string_of(action), method: @request.method.to_s,
                  path: @request.path.to_s, status: @response.status }
      Notifications.publish(Controller::PROCESS_ACTION_EVENT, payload, start, Notifications.clock_ms)
      nil
    end

    # The event every action publishes, under Rails' name (D157).
    PROCESS_ACTION_EVENT = "process_action.action_controller"

    def run_callback(name)
      raise UnknownCallback, "unknown callback :#{name} in #{self.class.name} (run `spin run gen`)"
    end

    # Runs the around_action method `name`, whose `yield` is the block:
    # gen/controllers.rb overrides it with a `case` over the controller's
    # around_action names (`when :use_time_zone then use_time_zone(&block)`),
    # then `super`.
    # @param name [Symbol]
    # @yield the rest of the chain and the action
    # @raise [UnknownCallback] for a name no table has
    # @api private
    def run_around(name, &block)
      raise UnknownCallback, "unknown around callback :#{name} in #{self.class.name} (run `spin run gen`)"
    end

    # Whether the `if:` / `unless:` method `name` of a callback or a skip
    # answers true: gen/controllers.rb overrides it with a `case` over
    # those names (`when :admin? then !!admin?`), then `super`.
    # @param name [Symbol]
    # @return [Boolean]
    # @raise [UnknownCallback] for a name no table has
    # @api private
    def callback_condition?(name)
      msg = "unknown callback condition :#{name} in #{self.class.name} (run `spin run gen`)"
      raise UnknownCallback, msg
    end

    # The key a `rate_limit by: :name` declaration counts this request
    # under: gen/controllers.rb overrides it with a `case` over the `by:`
    # names of the controller's rate_limit lines and its concerns'
    # (`when :user_key then user_key.to_s`), then `super`. Called on self,
    # never through a stored block.
    # @param name [Symbol]
    # @return [String]
    # @raise [UnknownCallback] for a name no table has
    # @api private
    def rate_limit_key(name)
      msg = "unknown rate_limit by: :#{name} in #{self.class.name} (run `spin run gen`)"
      raise UnknownCallback, msg
    end

    # Whether the `if:` / `unless:` method `name` of a rate_limit
    # declaration answers true: gen/controllers.rb overrides it with a
    # `case` over those names (`when :admin? then !!admin?`), then `super`.
    # @param name [Symbol]
    # @return [Boolean]
    # @raise [UnknownCallback] for a name no table has
    # @api private
    def rate_limit_condition?(name)
      msg = "unknown rate_limit condition :#{name} in #{self.class.name} (run `spin run gen`)"
      raise UnknownCallback, msg
    end

    # Whether `name` is one of this controller's helper methods:
    # gen/controllers.rb overrides it with a `case` over the names of the
    # controller's `helper_method` lines and its concerns', then `super`.
    # Called on self, never through a stored block.
    # @param name [String]
    # @return [Boolean]
    # @api private
    def helper_method?(name)
      false
    end

    # Calls the helper method `name` with a template's arguments (args by
    # position, kwargs by keyword name); gen/controllers.rb overrides it.
    # Template::Helpers#helper_call asks {#helper_method?} first.
    # @param name [String]
    # @param args [Array]
    # @param kwargs [Hash{String => Object}]
    # @return [Object]
    # @api private
    def call_helper_method(name, args, kwargs)
      nil
    end

    # The implicit render after an action that rendered nothing, by the
    # request's format ({Request#format}): for `:html`,
    # app/views/<controller_path>/<action>.html.erb inside the layout; for
    # any other format, <action>.<format>.erb (`create.turbo_stream.erb`,
    # `index.csv.erb`) without a layout when it exists, else `406 Not
    # Acceptable` (a `:json` request with no template and no `render`
    # included). A request whose Accept also lists HTML (Turbo's, or
    # `application/json, text/plain, */*`) gets the html template when
    # there is none for its own format (`Rendering.accepts_html?`); a
    # `text/html;q=0` there refuses it, also beside `*/*`. After a
    # {#respond_to} whose matching declaration's block rendered nothing,
    # the format it matched decides instead of the request's.
    def default_render(action)
      name = Key.string_of(action)
      wanted = @respond_format == :none ? @request.format_symbol__request : @respond_format
      chosen = Rendering.implicit_format(self.class.name, controller_path, name, wanted, @request)
      if chosen == :none
        head_not_acceptable
      else
        render_template(name, format: chosen)
      end
    end

    # The instance variables templates can read, as { "post" => @post };
    # gen/controllers.rb overrides it in every controller.
    def view_assigns
      {}
    end

    # What a template sees: view_assigns, then the locals (extra, keyed by
    # String), then flash (a Hash of the current messages), params and the
    # directory partials are looked up in.
    def view_env(extra)
      Rendering.page_env(view_assigns, extra, flash, @params, controller_path)
    end

    # I18n.t from an action: a key starting with "." is looked up under
    # the controller path and the action, as Rails' controller `t` does
    # (`t(".created")` in Admin::PostsController#create reads
    # `admin.posts.create.created`). A key ending in `_html` or `.html`
    # has its interpolated values escaped; the answer is a String all the
    # same (wrap it in a SafeString to render it as HTML).
    # @example
    #   flash[:notice] = t(".created", title: @post.title)
    #   redirect_to posts_path, status: :see_other
    # @param key [String, Symbol]
    # @param options [Hash{Symbol => Object}] as for I18n.t
    # @return [String]
    # @api public
    def t(key, options = {})
      k = Key.string_of(key)
      k = "#{controller_path.tr("/", ".")}.#{@action_name}#{k}" if k.start_with?(".")
      return I18n.t(k, Template::Helpers.escaped_interpolations(options)) if I18n.html_key?(k)

      I18n.t(k, options)
    end

    # The same as {#t}.
    # @param key [String, Symbol]
    # @param options [Hash{Symbol => Object}]
    # @return [String]
    # @api public
    def translate(key, options = {}) = t(key, options)

    # "posts" for PostsController: the directory under `app/views/` its
    # templates come from.
    # @return [String]
    # @api public
    def controller_path
      known = @controller_path
      return known unless known.empty?

      # Asked for several times in a render (the environment, the template's
      # path), each an underscore of the class name: remembered.
      name = Inflector.underscore(self.class.name)
      path = name.end_with?("_controller") ? name[0, name.length - 11] : name
      @controller_path = path
      path
    end

    # The layout an action's HTML renders in: `"layouts/application"` (the
    # configured `Cybertrain::Views.layout_name`) here, and in a controller
    # with `layout` lines the one they choose for the action. gen/controllers.rb
    # writes the override from the last of them, as in Rails, and calls
    # `super` for an action its `only:` / `except:` leave out:
    #
    #     layout "admin", only: [:index]   # "layouts/admin" for index
    #     layout false                     # "" (no layout)
    #     layout :choose_layout            # its value: a name, false, or nil (inherited)
    #
    # A concern's `included` block may declare one too; it counts at its
    # `include` line.
    # @param action [String] the action's name
    # @return [String] the layout's name, `""` for none
    # @api public
    def controller_layout(action)
      Views.layout_name
    end

    # Renders <controller_path>/<name> with the process-wide Views engine.
    #
    # For `format: :html` (the default) the template is <name>.html.erb,
    # inside `layout` (a layout name such as `"layouts/application"`; `""`
    # for none). The default layout ({Views.layout_name}) is used only when
    # it exists; any other layout that does not exist is a
    # {MissingTemplate}. For any other format it is
    # <name>.<format>.erb (`create.turbo_stream.erb`), never in a layout
    # (layouts are HTML), sent as {Request.mime_type}(format).
    # @param name [String] the template's name in this controller's directory
    # @param locals [Hash{Symbol => Object}] extra template variables
    # @param layout [String] the layout's name, `""` for none; by default
    #   the action's ({#controller_layout})
    # @param format [Symbol] the template's format
    # @return [nil]
    # @raise [Template::MissingTemplate] when the template does not exist
    # @raise [MissingTemplate] when `layout` names a layout other than the
    #   default that does not exist
    # @api private
    def render_template(name, locals = {}, layout: controller_layout(@action_name), format: :html)
      # A program reads the page's content, not the menus around it. Asked of
      # the context: an application may have an agent_request? of its own.
      layout = "" unless @ctx.agent_call.nil?
      env = view_env(Rendering.stringify_locals(locals))
      helpers = Views.helpers_builder.call(self)
      body = Rendering.page_body(self.class.name, controller_path, name, env, helpers, layout, format)
      answer__render(body, format == :html ? HTML_CONTENT_TYPE : Request.mime_type(format))
    end

    # Answers by the request's format ({Request#format}): the block gets a
    # {FormatCollector}, and the first of its declarations that matches the
    # format runs its block at once (the blocks see the action's instance
    # variables and call {#render} as the action would). A matching
    # declaration without a block renders the action's template for that
    # format (`show.html.erb` in the layout, `show.turbo_stream.erb`
    # without one). When no declaration matches, the answer is `406 Not
    # Acceptable` (`text/plain`, body `Not Acceptable`).
    #
    # Turbo submits a form asking for `text/vnd.turbo-stream.html,
    # text/html`: its format is `:turbo_stream`, and an action with no
    # `format.turbo_stream` answers through its `format.html` declaration,
    # as in Rails (a `.turbo_stream` extension asks for that format only).
    # The same holds for any format that came from an Accept header that
    # also lists `text/html` or `*/*` (axios sends `application/json,
    # text/plain, */*`): with no declaration for it, `format.html` answers.
    # A `q=0` refuses its type: `application/json, text/html;q=0` gets no
    # HTML and so the 406, with or without `*/*` beside it.
    #
    # Inside the matching declaration's block, `render :x` renders the
    # template of the format that matched (`x.json.erb` in `format.json`),
    # and when the block renders nothing the implicit render does too.
    #
    # A `render plain:`, `json:` or the like in the block of `format.pdf`,
    # `format.json` and the others is sent with the type of that format, as in
    # Rails, but for `format.html` and `format.turbo_stream`: there the text
    # keeps its own type, so that plain text never becomes HTML. For the same
    # reason, and other than in Rails, `render plain:` stays `text/plain` in
    # `format.xml`, `format.svg`, `format.rss` and `format.atom`, whose text a
    # browser may run a script of: write `render xml:` or `render body:` there
    # for text that is such a document.
    #
    # `respond_to :html, :json` is the same as declaring each without a block.
    #
    # That HTML fallback runs the whole block a second time, now for
    # `:html`: no declaration's block ran in the first pass, but any other
    # statement in the block (outside a `format.x`) runs twice, so keep
    # the block to declarations. (Rails replays stored declarations; this
    # framework stores no blocks.)
    # @example
    #   def show
    #     @article = Article.find(params[:id])
    #     respond_to do |format|
    #       format.html
    #       format.json { render json: @article.as_json }
    #       format.turbo_stream
    #     end
    #   end
    # @param mimes [Array<Symbol>] the formats, instead of a block
    # @yieldparam format [FormatCollector]
    # @return [Boolean] whether it answered
    # @raise [ArgumentError] for formats and a block both, or a format that
    #   is not registered
    # @raise [Template::MissingTemplate] when a declaration without a block
    #   matches and the action has no template for that format
    # @api public
    def respond_to(*mimes, &block)
      raise ArgumentError, "respond_to takes either types or a block, never both" if !mimes.empty? && !block.nil?
      raise ArgumentError, "respond_to takes types or a block" if mimes.empty? && block.nil?

      # Set before the block runs: a matching declaration's block runs
      # inside block.call, and its `render :x` reads it.
      @respond_format = @request.format_symbol__request
      @respond_typed = @response.content_type.nil?
      collector = FormatCollector.new(@respond_format, @response)
      block.nil? ? collector.any(*mimes) : block.call(collector)
      if collector.matched_format == :none && Rendering.accepts_html?(@request)
        # Nothing ran in the first pass, so running the block again for
        # :html runs at most one declaration's block.
        @respond_format = :html
        collector = FormatCollector.new(:html, @response)
        block.nil? ? collector.any(*mimes) : block.call(collector)
      end
      matched = collector.matched_format
      @respond_format = matched
      if matched == :none
        head_not_acceptable
      elsif collector.matched_without_block?
        once_only__render!
        render_template(@action_name, format: matched)
      end
      @response.performed?
    end

    # The `respond_to :json` of the responders gem in a class body, which
    # Rails has not either.
    # @raise [ArgumentError] always
    # @api public
    def self.respond_to(*mimes)
      raise ArgumentError, "respond_to #{mimes.map(&:inspect).join(", ")} belongs in the action: " \
                           "respond_to { |format| format.#{mimes.empty? ? "json" : mimes[0]} { render json: ... } }"
    end

    # Renders the response: a template, a partial, text, HTML, JSON or Turbo
    # Stream elements, one of them. With none, the action's own template.
    #
    # An action that renders nothing renders its own template too
    # (`app/views/<controller_path>/<action>.html.erb`) in the layout, or
    # for another request format `<action>.<format>.erb` without one
    # (`create.turbo_stream.erb`), else answers `406 Not Acceptable`; see
    # {#respond_to} to answer each format differently.
    #
    # - `name`, `action:`, `template:`: `app/views/<controller_path>/<name>.html.erb`,
    #   or the template of another directory when the name has a `/`
    #   (`"sessions/new"`), inside the controller's layout
    #   ({#controller_layout}: `app/views/layouts/application.html.erb`
    #   unless a `layout` line chooses another), when it exists. `layout:
    #   "admin"` (or `"layouts/admin"`) uses
    #   `app/views/layouts/admin.html.erb` instead, and raises
    #   `Cybertrain::MissingTemplate` when that layout does not exist;
    #   `layout: false` (or nil) none. `formats: :json` renders
    #   `<name>.json.erb`, never in a layout; so does a {#respond_to}
    #   declaration for that format, and a request for it when the template
    #   exists.
    # - a record, or a list or a relation of them: the partial of each
    #   (`posts/_post.html.erb`), with `locals:`, `as:` and
    #   `spacer_template:` too.
    # - `partial:` `_<name>.html.erb` (`"form"` in this controller's
    #   directory, `"comments/comment"` in another), never in a layout. With
    #   `collection:` once for each item, as the local named by `as:` (the
    #   partial's name by default), with `spacer_template:` between them;
    #   with `object:` once, for that object. A partial has a format as a
    #   template has: `formats: :json` renders `_<name>.json.erb`.
    # - `plain:` the String, or another value's `to_s`, as `text/plain`;
    #   `body:` the same.
    # - `html:` as `text/html`; a {SafeString} is sent as it is, the text of
    #   anything else is escaped. With `layout:` it goes into that layout.
    # - `json:` as `application/json`; a String is sent as it is (taken to be
    #   JSON already). A record is its {Model#as_json}, a relation or a list
    #   the JSON of each, a record's errors `{"title": ["can't be blank"]}`,
    #   also inside a Hash. `only:`, `except:`, `methods:` and `include:` are
    #   as_json's, `root:` puts each record under a key.
    # - `xml:` and `js:` a String, as `application/xml` and `text/javascript`.
    # - `turbo_stream:` a `<turbo-stream>` element (`turbo_stream`, of the
    #   package cybertrain-hotwire, builds them) or an Array of them, joined, as
    #   `text/vnd.turbo-stream.html`, never in a layout. A plain String is
    #   refused: build the elements with `turbo_stream`.
    #
    # A content type set before (`response.content_type = "text/csv"`) stays,
    # but for `html:`; so does a status when `status:` is not given.
    #
    # It does not end the action: `return` after it (or `and return`) when
    # more code follows. A later `render`, `redirect_to` or {#head} raises
    # {DoubleRenderError}.
    #
    # When the request's format came from its Accept header (no extension),
    # it adds `Vary: Accept`, as Rails' `render` does; code that runs after
    # it, such as an after_action, can drop it with
    # `response.drop_header("Vary")`. {#head} and {#redirect_to} add none.
    # @example
    #   render :new, status: :unprocessable_entity
    #   render plain: "Not Found", status: :not_found
    #   render :show, layout: "print"
    #   render @comments
    #   render json: @article, only: [:id, :title], status: :created, location: @article
    #   render json: { errors: @article.errors }, status: :unprocessable_entity
    #   render turbo_stream: [turbo_stream.remove(@comment), turbo_stream.update("count", html: "3")]
    #   render "sessions/new", status: :unauthorized
    # @param name [Symbol, String, Model, Relation, Array<Model>, nil] a
    #   template, `:new` or `"sessions/new"`, or the records whose partials to
    #   render
    # @param action [Symbol, String] a template of this controller
    # @param template [String] a template by its path below app/views
    # @param plain [Object]
    # @param html [String, SafeString]
    # @param json [Object]
    # @param partial [String, Model, Relation]
    # @param xml [String]
    # @param js [String]
    # @param body [String]
    # @param turbo_stream [SafeString, Array<SafeString>]
    # @param status [Integer, Symbol, nil] see {STATUS_SYMBOLS}; the
    #   response's own by default, 200 unless it was set
    # @param content_type [String, Symbol, nil] replaces the content type;
    #   `:csv` is `text/csv`
    # @param location [String, Model, Array, nil] the Location header: a URL
    #   or a path as it is, a record's own URL
    # @param locals [Hash{Symbol => Object}] extra template variables
    # @param layout [Boolean, String, nil] `true` (the default): the
    #   controller's layout; `false` or nil: none; `"x"`: `layouts/x`
    # @param formats [Symbol, Array<Symbol>, nil] the first that has the
    #   template
    # @param collection [Array, Relation, nil]
    # @param as [Symbol, String, nil]
    # @param object [Object]
    # @param spacer_template [String, nil]
    # @param only [Array<Symbol>, Symbol, nil]
    # @param except [Array<Symbol>, Symbol, nil]
    # @param methods [Array<Symbol>, Symbol, nil]
    # @param include [Symbol, Array, Hash, nil]
    # @param root [Boolean, String, Symbol, nil] `true`: the model's name
    # @param inline [Object] refused, as are `file:`, `variants:`,
    #   `callback:` and `nothing:`; the message says what to write
    # @return [true] so that `render ... and return` returns
    # @raise [DoubleRenderError] when the action has answered already
    # @raise [ArgumentError] when more than one thing to render is given, or
    #   the status or a format is unknown
    # @raise [Template::MissingTemplate] when the template does not exist
    # @api public
    def render(name = nil, action: RenderOptions::NONE, template: RenderOptions::NONE, plain: RenderOptions::NONE,
               html: RenderOptions::NONE, json: RenderOptions::NONE, partial: RenderOptions::NONE,
               xml: RenderOptions::NONE, js: RenderOptions::NONE, body: RenderOptions::NONE,
               turbo_stream: RenderOptions::NONE, status: SAME_STATUS, content_type: nil,
               location: RenderOptions::UNSET, locals: {}, layout: RenderOptions::NONE,
               formats: RenderOptions::UNSET, collection: RenderOptions::NONE, as: RenderOptions::UNSET,
               object: RenderOptions::NONE, spacer_template: RenderOptions::UNSET, only: RenderOptions::UNSET,
               except: RenderOptions::UNSET, methods: RenderOptions::UNSET, include: RenderOptions::UNSET,
               root: RenderOptions::UNSET, inline: RenderOptions::NONE, file: RenderOptions::NONE,
               variants: RenderOptions::NONE, callback: RenderOptions::NONE, nothing: RenderOptions::NONE)
      once_only__render!
      RenderOptions.refuse("inline", inline)
      RenderOptions.refuse("file", file)
      RenderOptions.refuse("variants", variants)
      RenderOptions.refuse("callback", callback)
      RenderOptions.refuse("nothing", nothing)
      chosen = RenderOptions.new
      chosen.first_argument(name)
      chosen.option(:template, action, "action")
      chosen.option(:path, template, "template")
      chosen.option(:partial, partial, "partial")
      chosen.option(:plain, plain, "plain")
      chosen.option(:html, html, "html")
      chosen.option(:json, json, "json")
      chosen.option(:xml, xml, "xml")
      chosen.option(:js, js, "js")
      chosen.option(:body, body, "body")
      chosen.option(:turbo_stream, turbo_stream, "turbo_stream")
      chosen.one_only!
      chosen.formats = formats
      code = status.nil? ? @response.status : Controller.status_code(status)
      where = location.nil? ? "" : location_text__render(location)
      @response.location = where unless where.empty?
      @response.status = code
      type = content_type.nil? ? "" : Controller.mime_text(content_type)
      value = chosen.render_value
      case chosen.render_kind
      when :json
        options = nil
        unless only.nil? && except.nil? && methods.nil? && include.nil? && root.nil?
          options = JsonOptions.new(only, except, methods, include, root)
        end
        answer__render(RenderJson.json_text(value, options), "application/json; charset=utf-8")
      when :plain, :body
        chosen.no_layout!(layout)
        # Plain text is no XML, whatever format.xml set (#respond_to).
        plain = chosen.render_kind == :plain && @respond_typed && FormatCollector.scripted__respond?(@respond_format)
        typed = plain ? FormatCollector.type_of__respond(@respond_format) : ""
        @response.drop_header("Content-Type") if plain && @response.content_type == typed
        answer__render("#{value}", "text/plain; charset=utf-8")
      when :html
        text = html_in_layout__render(value, layout)
        # `html:` is HTML whatever type was set before, as in Rails.
        @response.content_type = HTML_CONTENT_TYPE
        answer__render(text, HTML_CONTENT_TYPE)
      when :partial
        chosen.no_layout!(layout)
        chosen.collection = collection
        chosen.object = object
        chosen.local_name = as
        chosen.spacer = spacer_template
        chosen.partial_given!
        partial_answer__render(chosen, locals)
      when :turbo_stream
        answer__render(Rendering.turbo_stream_text(value), Request.mime_type(:turbo_stream))
      when :xml then answer__render(RenderOptions.text_only("xml", value), "application/xml; charset=utf-8")
      when :js then answer__render(RenderOptions.text_only("js", value), "text/javascript; charset=utf-8")
      else
        named = chosen.template_name(@action_name)
        format = Rendering.named_format(controller_path, named, false, chosen.render_formats, @respond_format, @request)
        render_template(named, locals, layout: layout_for__render(layout), format: format)
      end
      # After the body, so that a render that failed leaves no type behind.
      @response.content_type = type unless type.empty?
      true
    end

    # What {#render} would send, as a String, for the same arguments. Nothing
    # is sent and the response stays as it is, so the action may still render.
    # @example
    #   html = render_to_string(partial: "messages/message", locals: { message: @message })
    # @param name [Symbol, String, Model, Relation, Array<Model>, nil]
    # @param options [Hash{Symbol => Object}] {#render}'s
    # @return [String]
    # @api public
    def render_to_string(name = nil, **options)
      kept = @response
      text = ""
      begin
        @response = Response.new
        render(name, **options)
        text = @response.body.to_s
      ensure
        @response = kept
      end
      text
    end

    # The partial `name` rendered as `render partial:` renders it (found in
    # this controller's directory, or another's for "comments/comment";
    # strict locals checked; the controller's helpers and instance
    # variables), as HTML. What `render partial:` sends and the
    # `turbo_stream` builder wraps.
    # @param name [String]
    # @param locals [Hash{Symbol => Object}]
    # @param format [Symbol] `:json` for `_<name>.json.erb`
    # @return [String]
    # @raise [MissingTemplate] when no views are configured
    # @api private
    def partial_body(name, locals, format = :html)
      given = Rendering.stringify_locals(locals)
      helpers = Views.helpers_builder.call(self)
      Rendering.partial_html(self.class.name, controller_path, name, given, view_env(given), helpers, format)
    end

    # The layout `render layout: name` names (`Rendering.layout_named`);
    # gen/controllers.rb calls it for a `layout :method` line's value.
    # @param name [String]
    # @return [String]
    # @api private
    def self.layout_path(name)
      Rendering.layout_named(name)
    end

    # Answers with a redirect (302 by default) and an empty body. After a form
    # submission use `status: :see_other` (303), as the scaffold does, so
    # that the browser follows with a GET. It does not end the action:
    # `return` after it (or `and return`) when more code follows.
    #
    # `location` is where to go:
    #
    # - a path or a URL, as the route helpers write them;
    # - a record, or a list as {#url_for} takes it: `@post`, `[:admin, @post]`;
    # - an action: `action: :show, id: 1`, `{ controller: "posts" }`; when
    #   options follow it, write its braces;
    # - a Proc written in the action, which answers one of these.
    #
    # Only this application's own host is taken: a URL on another one raises
    # {UnsafeRedirectError} unless `allow_other_host: true` says that it is
    # meant, so `redirect_to params[:return_to]` leads nobody away. Never
    # write that option for an address the client gave; {#url_from} and
    # {#safe_redirect_path} choose a fallback instead of raising. Text that is
    # neither a path (`/...`), a query (`?...`) nor a URL raises too. The port
    # is not compared, as in Rails; the host of a {Cybertrain.url_root} the
    # application set counts as its own.
    # @example
    #   redirect_to @article, notice: "Article was successfully created.", status: :see_other
    #   redirect_to articles_path, flash: { error: "Not found" }
    #   redirect_to({ action: :index }, alert: "Try again")
    #   redirect_to "https://pay.example/#{@order.token}", allow_other_host: true
    # @param location [String, Model, Array, Hash, Symbol, Proc]
    # @param options [Hash{Symbol => Object}] `status:` (see {STATUS_SYMBOLS}),
    #   `allow_other_host:`, `notice:`, `alert:`, `flash:` a Hash of messages,
    #   and the names {.add_flash_types} added
    # @return [true] so that `redirect_to ... and return` returns
    # @raise [DoubleRenderError] when the action has answered already
    # @raise [UnsafeRedirectError] for another host, or no address at all
    # @raise [ArgumentError] when the location is nil, a list or a level of
    #   the request's parameters, or an option is unknown
    # @api public
    def redirect_to(location = RenderOptions::UNSET, options = RedirectOptions::NONE)
      once_only__render!
      given = RedirectOptions.new(options, Controller.flash_types__redirect(self.class))
      status = Controller.status_of_action__redirect(location)
      status = given.redirect_status_given if status.nil?
      code = Controller.status_code(status.nil? ? DEFAULT_REDIRECT_STATUS : status)
      where = RedirectTarget.location_for(redirect_text__redirect(location), @request.host, given.allows_other_host)
      given.write_flash(flash)
      @response.redirect(where, code)
      true
    end

    # Names of messages that {#redirect_to} takes as options, beside `notice:`
    # and `alert:`, in this controller and those below it. A view reads one by
    # its name (`<%= warning %>`) or as `flash[:warning]`, an action as
    # `flash[:warning]`.
    # @example
    #   class ApplicationController < Cybertrain::Controller
    #     add_flash_types :warning
    #   end
    #
    #   redirect_to articles_path, warning: "The article is empty"
    # @param types [Array<Symbol>]
    # @return [nil]
    # @api public
    def self.add_flash_types(*types)
      own = (FLASH_TYPES[self.name] ||= Array.new(0) { "" })
      types.each do |type|
        name = Key.string_of(type)
        own << name unless own.include?(name)
      end
      nil
    end

    # The names of klass and of its parents.
    # @api private
    def self.flash_types__redirect(klass)
      names = Array.new(0) { "" }
      return names if FLASH_TYPES.empty?

      Controller.lineage(klass).each { |name| (FLASH_TYPES[name] || []).each { |type| names << type } }
      names
    end

    # Whether add_flash_types added the name here, for the view's helpers.
    # @api private
    def flash_type__redirect?(name)
      Controller.flash_types__redirect(self.class).include?(name)
    end

    # `redirect_to action: :index, status: 303`: the status of a call that has
    # one Hash alone, as in Rails.
    # @api private
    def self.status_of_action__redirect(location)
      case location
      when Hash then location[:status]
      end
    end

    # The address of an action, a record or a route, as Rails' `url_for` in a
    # controller: the scheme and the host included, {Cybertrain.url_root} when
    # the application set it, else the request's own.
    #
    # A Hash names an action by `action:` and `controller:`, each the
    # request's own when left out, and its segments; one left out is that of
    # the request's path. What is no segment goes into the query. It takes
    # `only_path: true`, `host:`, `protocol:`, `port:`, `anchor:`, `format:`
    # and `params:` too, by Symbols alone: a text key may be the request's,
    # which chooses no host, so `"host"` is a parameter like any other (Rails
    # takes it for the host).
    # @example
    #   url_for(@article)                             # => "https://example.com/articles/3"
    #   url_for(action: :index, page: 2)              # => "https://example.com/articles?page=2"
    #   url_for(action: :edit, only_path: true)       # => "/articles/3/edit"
    # @param target [Hash, Model, Array, Symbol, String, nil] text is taken
    #   for an address already; nil is the page itself
    # @return [String]
    # @raise [ArgumentError] when no route goes there
    # @api public
    def url_for(target = RenderOptions::UNSET)
      case target
      when String, SafeString then "#{target}"
      when Hash then Cybertrain::Gen.full_url__routes(url_base__routes, action_path__redirect(target, ""), target)
      else Cybertrain::Gen.full_url__routes(url_base__routes, address_path__redirect(target), RedirectOptions::NONE)
      end
    end

    # The path of a record, of a list of records and namespaces, or of the
    # route a Symbol names, as Rails' `polymorphic_path`.
    # `action: :edit`, or {#edit_polymorphic_path}, is the route with that
    # word in front.
    # @example
    #   polymorphic_path([:admin, @article], format: :json)   # => "/admin/articles/3.json"
    # @param target [Model, Array, Symbol]
    # @param options [Hash{Symbol => Object}] a path helper's
    # @return [String]
    # @api public
    def polymorphic_path(target, options = RedirectOptions::NONE)
      Views.helpers_builder.call(self).polymorphic_path__render(target, options)
    end

    # {#polymorphic_path} with the scheme and the host.
    # @return [String]
    # @api public
    def polymorphic_url(target, options = RedirectOptions::NONE)
      Cybertrain::Gen.full_url__routes(url_base__routes, polymorphic_path(target, options), options)
    end

    # The path of the page to edit a record, as Rails' `edit_polymorphic_path`.
    # @example
    #   edit_polymorphic_path([:admin, @article])   # => "/admin/articles/3/edit"
    # @return [String]
    # @api public
    def edit_polymorphic_path(target, options = RedirectOptions::NONE)
      Views.helpers_builder.call(self).polymorphic_action__render(target, "edit", options)
    end

    # {#edit_polymorphic_path} with the scheme and the host.
    # @return [String]
    # @api public
    def edit_polymorphic_url(target, options = RedirectOptions::NONE)
      Cybertrain::Gen.full_url__routes(url_base__routes, edit_polymorphic_path(target, options), options)
    end

    # The path of the page for a new record, as Rails' `new_polymorphic_path`.
    # @example
    #   new_polymorphic_path([@article, :comment])   # => "/articles/3/comments/new"
    # @return [String]
    # @api public
    def new_polymorphic_path(target, options = RedirectOptions::NONE)
      Views.helpers_builder.call(self).polymorphic_action__render(target, "new", options)
    end

    # {#new_polymorphic_path} with the scheme and the host.
    # @return [String]
    # @api public
    def new_polymorphic_url(target, options = RedirectOptions::NONE)
      Cybertrain::Gen.full_url__routes(url_base__routes, new_polymorphic_path(target, options), options)
    end

    # `location` when {#redirect_to} would take it, nil otherwise: a path of
    # this site, or a URL on the request's host.
    # @example
    #   redirect_to url_from(params[:return_to]) || root_path
    # @param location [String, nil] anything else, such as a list the client
    #   sent, is nil
    # @return [String, nil]
    # @api public
    def url_from(location)
      return nil unless location.is_a?(String)

      text = "#{location}"
      return nil if text.empty? || !RedirectTarget.internal?(text, @request.host)

      text
    end

    # What a `*_url` of this request starts with. A Host header that is no
    # plain name (`example.com/@other`) is not taken.
    # @api private
    def url_base__routes
      host = @request.host
      return Cybertrain.url_root if @lasting_urls || !RedirectTarget.plain_host?(host)

      Cybertrain.url_root_or__routes("#{@request.protocol}#{@request.host_with_port}")
    end

    # What a path helper takes over from the path of this request.
    # @api private
    def recall__routes = Cybertrain::Gen.recall_of__routes(@ctx.recalled_segments)

    # Turns the request's host off for what outlives the request (the fragment
    # of a `cache` block); answers how it was before.
    # @api private
    def lasting_urls__routes(on)
      before = @lasting_urls
      @lasting_urls = on
      before
    end

    # The longest path {#local_path?} accepts, in bytes.
    # @return [Integer]
    # @api public
    MAX_LOCAL_PATH_BYTES = 2048

    # Whether `text` is a path on this site that is safe to redirect to: it
    # starts with `/` but not `//` or `/\` (which browsers read as another
    # host), holds printable ASCII only (no space, control character,
    # backslash or byte above 126: browsers strip or reinterpret those; a
    # path the browser sent is percent-encoded already) and is at most
    # 2048 bytes ({MAX_LOCAL_PATH_BYTES}). Use it on any destination that
    # came from the request (a `return_to` parameter, a remembered page).
    # @example
    #   local_path?("/articles?page=2")   # => true
    #   local_path?("//evil.example/")    # => false
    # @param text [String, nil]
    # @return [Boolean]
    # @api public
    def local_path?(text)
      Controller.local_path_text?(text)
    end

    # `text` when it is a {#local_path?}, otherwise `fallback`: the
    # destination to give {#redirect_to} for a path that came from the
    # request.
    # @example
    #   redirect_to safe_redirect_path(params[:return_to], root_path), status: :see_other
    # @param text [String, nil]
    # @param fallback [String] where to go instead, such as `"/"`
    # @return [String]
    # @api public
    def safe_redirect_path(text, fallback)
      return fallback unless Controller.local_path_text?(text)

      text.to_s
    end

    # local_path?'s check, a byte scan through a fresh local (NOTES rule 62).
    def self.local_path_text?(text)
      return false if text.nil?

      s = text.to_s
      n = s.bytesize
      return false if n < 1 || n > MAX_LOCAL_PATH_BYTES
      return false unless s.getbyte(0) == 47 # "/"

      i = 1
      while i < n
        b = s.getbyte(i)
        return false if b <= 32 || b >= 127 || b == 92 # control, space, DEL, non-ASCII, "\"
        return false if i == 1 && b == 47 # "//"

        i += 1
      end
      true
    end

    # Answers with a status and an empty body, and the headers given:
    # `location:` a URL, or a record for its own URL (D135), `content_type:`,
    # and any other by its name (`"X-Total" => 5`, or `x_total: 5`).
    #
    # status defaults to :ok only so that Spinel boxes the parameter (see
    # DEFAULT_STATUS); callers are expected to pass one.
    # @example
    #   head :forbidden
    #   head 401
    #   head :created, location: @message
    #   head :ok, "X-Total" => @messages.size
    # @param status [Integer, Symbol] see {STATUS_SYMBOLS}
    # @param options [Hash{Symbol, String => Object}, nil] the headers; a nil
    #   or empty location sends none
    # @return [true] so that `head ... and return` returns
    # @raise [DoubleRenderError] when the action has answered already
    # @raise [ArgumentError] when a header holds a CR or LF
    # @api public
    def head(status = DEFAULT_STATUS, options = NO_HEADERS)
      once_only__render!
      code = status.nil? ? 200 : Controller.status_code(status)
      type = ""
      given = options.nil? ? NO_HEADERS : options
      given.each do |key, value|
        name = Key.string_of(key)
        case name
        when "location"
          where = value.nil? ? "" : location_text__render(value)
          @response.location = where unless where.empty?
        when "content_type" then type = Controller.mime_text(value) unless value.nil?
        else @response.headers[Controller.header_name__render(name)] = value
        end
      end
      @response.status = code
      if code < 200 || code == 204 || code == 205 || code == 304
        # No body has no type, whatever a respond_to block set.
        @response.drop_header("Content-Type")
      else
        type_empty__render(type)
      end
      @response.body = ""
      @response.performed!
      true
    end

    # The name of the header an option of {#head} sets, as Rails spells it:
    # `x_total` is `X-Total`.
    # @api private
    def self.header_name__render(name)
      name.tr("_", "-").split("-").map { |part| "#{part[0, 1].to_s.upcase}#{part[1, part.size]}" }.join("-")
    end

    # Answers with a streaming response (Rails' ActionController::Live,
    # without the module): the block runs after the action has returned, on
    # the connection's thread, once the head is sent, and receives the
    # {Sink} to write to. The connection closes when the block returns, or
    # when the client goes away ({Sink#closed?}: end the loop then). The
    # block must not touch the session, flash or response any more: they
    # were sent with the head. Marks the response performed, like {#render}.
    # @example Server-Sent Events
    #   def events
    #     stream do |out|
    #       5.times do |i|
    #         out.write(Cybertrain::SSE.event("tick #{i}"))
    #         break if out.wait_closed(1)
    #       end
    #     end
    #   end
    # @param content_type [String]
    # @param status [Integer, Symbol] see {STATUS_SYMBOLS}
    # @yieldparam out [Sink]
    # @return [true] so that `stream ... and return` returns
    # @api public
    def stream(content_type: "text/event-stream", status: DEFAULT_STATUS, &block)
      once_only__render!
      r = @response
      r.status = Controller.status_code(status)
      r.content_type = content_type
      r.set_header("Cache-Control", "no-store")
      # Stored and called later from BlockWriter#write_body, a plain method
      # (spikes/NOTES.md rules 2, 69).
      r.body_writer = BlockWriter.new(block)
      r.performed!
      true
    end

    # Serves stored bytes that came from a user (an upload), safely. This is
    # the only supported way to send an upload back: never put uploads under
    # `public/`, because the static file middleware serves them with
    # whatever type their extension implies.
    #
    # The bytes are untrusted, so the response never lets a browser run them:
    #
    # - only PNG, JPEG, GIF and WebP ({UploadedFile::INLINE_SAFE_TYPES}) are
    #   sent `inline` under their own type; every other type (SVG and HTML
    #   included) is an `attachment` typed `application/octet-stream`;
    # - `filename` is sanitized again ({UploadedFile.sanitize_filename}, in
    #   case the stored value was tampered with) and the Content-Disposition
    #   header is ASCII only;
    # - `X-Content-Type-Options: nosniff`, `Content-Security-Policy:
    #   default-src 'none'; sandbox` and `Cache-Control: private,
    #   max-age=3600` are always set. (nosniff and `X-Frame-Options:
    #   SAMEORIGIN` are also the defaults of every response; the header
    #   set here is the one sent, not a second copy.)
    #
    # The response has an ETag made from the bytes, the type and the name
    # (unless the action set one, with {#stale?}) and `Accept-Ranges:
    # bytes`: an `If-None-Match` that lists it is answered 304, and a GET's
    # `Range` of one byte range 206 with that part (416 when it lies past
    # the end), so a browser can seek and a download can resume.
    #
    # HEAD works as for any action: the Server leaves the body out.
    # @example
    #   def show
    #     avatar = Avatar.find(params[:id])
    #     send_blob avatar.read, filename: avatar.filename, content_type: avatar.content_type
    #   end
    # @param data [String] the bytes, binary
    # @param filename [String] the display name, as stored
    # @param content_type [String] the type detected on the server when the
    #   file was stored ({UploadedFile#detected_content_type}), never the
    #   client's claim
    # @return [true] so that `send_blob ... and return` returns
    # @api public
    def send_blob(data, filename:, content_type:)
      once_only__render!
      r = @response
      inline_type = UploadedFile.inline_safe?(content_type) ? content_type : ""
      # An ETag the action set (stale?) stays; it is what the action's own
      # check compares the next request with.
      etag = r.header("ETag").to_s
      if etag.empty?
        shown = FileResponse.file_disposition(inline_type, filename)
        etag = FileResponse.strong_etag("#{Digest::SHA256.hexdigest(data)}\0#{inline_type}\0#{shown}")
      end
      FileResponse.send_file_bytes(@request, r, data, inline_type: inline_type, filename: filename, etag: etag)
      r.performed!
      true
    end

    # Answers with the {BlobStore} file `key`: a 302 to a signed URL on
    # {Config#files_origin}, good for five minutes, when one is set, else the
    # file itself, as {#send_blob} sends it. Check who may see the file
    # before calling it, as for `send_blob`: the URL then opens the file
    # for whoever holds it until it expires. The files origin decides the
    # type again from the bytes, and shows inline only what `send_blob`
    # would. A key with no file is a 404 either way.
    # @example
    #   def show
    #     avatar = Avatar.find(params[:id])
    #     redirect_to_blob avatar.key, filename: avatar.filename, content_type: avatar.content_type
    #   end
    # @param key [String] the {BlobStore} key
    # @param filename [String] the display name, as stored
    # @param content_type [String] as {#send_blob}'s
    # @return [true] so that `redirect_to_blob ... and return` returns
    # @api public
    def redirect_to_blob(key, filename:, content_type:)
      return head(404) unless BlobStore.exist?(key)

      disposition = UploadedFile.inline_safe?(content_type) ? "inline" : "attachment"
      url = FileUrl.signed_url(FileUrl::BLOB_STORE, key, disposition, filename)
      return send_blob(BlobStore.read(key), filename: filename, content_type: content_type) if url.empty?

      once_only__render!
      @response.set_header("Cache-Control", FileUrl::REDIRECT_CACHE_CONTROL)
      @response.redirect(url, 302)
      true
    end

    # Sends a file of the disk (Rails' `send_file`), as a download under its
    # own name unless told otherwise. The path is read as it is: **never pass
    # one that the client chose**, `send_file(params[:path])` hands out every
    # file the process can read. Look the path up, by a record's id for
    # instance. Files that users uploaded go through {#send_blob}.
    #
    # A large file is read while it is sent, not held in memory. A GET's
    # `Range` of one byte range is answered 206 with that part, or 416, and an
    # `If-None-Match` or `If-Modified-Since` that names this file 304: the
    # ETag (unless the action set one) and the Last-Modified are made from the
    # file's time and size. With a `status:` other than 200 there is neither.
    # @example
    #   send_file "reports/2026.pdf"
    #   send_file @export.path, filename: "export.csv", type: "text/csv; charset=utf-8"
    #   send_file "public/logo.png", type: :png, disposition: :inline
    # @param path [String, Pathname, File]
    # @param filename [String, nil] the name the browser saves it under; the
    #   file's own when not given
    # @param type [String, Symbol] the Content-Type, or the name of one; not
    #   given, the one of the filename's extension. An `inline` file whose
    #   extension is that of HTML, SVG, XML or a script needs a `type:`, else
    #   it is an `application/octet-stream`: the name may be a client's
    # @param disposition [String, Symbol, nil] `attachment` or `inline`; nil
    #   for no Content-Disposition
    # @param status [Integer, Symbol] see {STATUS_SYMBOLS}
    # @param url_based_filename [Boolean] leaves the name to the browser, which
    #   takes the address's; `filename:` wins over it
    # @param content_type [String, Symbol, nil] another name of `type:`
    # @return [true] so that `send_file ... and return` returns
    # @raise [MissingFile] for a path that is no file or cannot be read
    # @api public
    def send_file(path, filename: RenderOptions::UNSET, type: RenderOptions::NONE, disposition: DEFAULT_DISPOSITION,
                  status: DEFAULT_STATUS, url_based_filename: false, content_type: RenderOptions::UNSET)
      once_only__render!
      where = FileResponse.path_text(path)
      raise MissingFile, "Cannot read file #{where}" unless FileResponse.readable_file?(where)

      name = filename.nil? ? "" : "#{filename}"
      named = !name.empty?
      name = File.basename(where) unless named || url_based_filename
      shown = file_disposition__file(disposition, name, named)
      sent_type = file_type__file(type, content_type, name, shown)
      code = status.nil? ? 200 : Controller.status_code(status)
      FileResponse.send_path(@request, @response, where, sent_type, shown, code)
      @response.performed!
      true
    end

    # Sends `data` as a download (Rails' `send_data`): the body is `data`,
    # the Content-Type is `type`, and the Content-Disposition is
    # `attachment` (or `inline`) with the file name in both the quoted
    # fallback form and RFC 5987's `filename*`
    # ({UploadedFile.content_disposition_utf8}), so a name with accents or a
    # quote survives. With no `filename:` the header is the bare disposition.
    # Marks the response performed.
    #
    # The bytes are served under whatever `type` says, so this is for data
    # the application made (a CSV export, a generated PDF); bytes a user
    # uploaded go through {#send_blob}, which never lets a browser run them.
    # {Csv.generate} builds a CSV and marks text a spreadsheet would run.
    # @example
    #   csv = Cybertrain::Csv.generate do |out|
    #     out << ["Page", "Visitors"]
    #     rows.each { |row| out << [row.path, row.visitors] }
    #   end
    #   send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
    # @param data [String] the bytes
    # @param filename [String, nil] the name the browser saves it under; none
    #   when empty
    # @param type [String, Symbol] the Content-Type, or the name of one:
    #   `:csv` is `text/csv`; not given, that of the filename's extension, as
    #   {#send_file} finds it, else `application/octet-stream`
    # @param disposition [String, Symbol, nil] `attachment` or `inline`; nil
    #   for no Content-Disposition
    # @param status [Integer, Symbol] see {STATUS_SYMBOLS}
    # @param content_type [String, Symbol, nil] another name of `type:`
    # @return [true] so that `send_data ... and return` returns
    # @api public
    def send_data(data, filename: RenderOptions::UNSET, type: RenderOptions::NONE, disposition: DEFAULT_DISPOSITION,
                  status: DEFAULT_STATUS, content_type: RenderOptions::UNSET)
      once_only__render!
      r = @response
      name = filename.nil? ? "" : "#{filename}"
      shown = file_disposition__file(disposition, name, !name.empty?)
      sent_type = file_type__file(type, content_type, name, shown)
      r.status = status.nil? ? 200 : Controller.status_code(status)
      r.content_type = sent_type
      r.set_header("Content-Disposition", shown) unless shown.empty?
      r.body = data.to_s
      r.performed!
      true
    end

    # Sets the response's validators and answers `304 Not Modified` (no
    # body) when the request's `If-None-Match` / `If-Modified-Since` show
    # the client already has the current version; otherwise the action goes
    # on and renders as usual. Rails' `fresh_when`.
    #
    # A record or a list of them given alone is the ETag, and its newest
    # `updated_at` the `Last-Modified`. What an `etag:` may be: a String as it
    # is; a record, by {Model#cache_key_with_version}, so it changes when the
    # record is saved; a relation, by its statement, count and newest
    # `updated_at`, for which its rows are not loaded; a number, a Symbol, a
    # Time, true or false; an object with a `cache_key`; a list or a Hash of
    # any of these. Anything else is an ArgumentError.
    #
    # The key is hashed together with the values of the controller's {.etag}
    # lines; with the request's format ({Request#format}), so the HTML and
    # the JSON or Turbo Stream of one URL never share an ETag; with whether
    # the request may be answered in HTML instead of its own format (an
    # `Accept` of `application/json, text/html`, see {#respond_to}), so the
    # ETag of a page sent to such a request is never the ETag of a request for
    # JSON alone, which gets JSON or `406`; and, but for `template: false`,
    # with {Assets.build_digest}, so a deploy that changes the assets (or, in a
    # `cybertrain build` binary, the views) changes every ETag. The key
    # names the record, not the visitor: a page that differs per user
    # needs the user in its key (`etag: [@post, current_user]`, or an {.etag}
    # line for all of them).
    #
    # The header is a weak ETag, `W/"<first 32 hex digits of the SHA-256>"`,
    # with `strong_etag:` one without `W/`; `If-None-Match` matches it
    # in a list, in weak or strong form; `If-None-Match: *` matches whatever
    # was validated, also a response with only `Last-Modified` (RFC 9110
    # 13.1.2). An unparseable `If-Modified-Since` is ignored. When the
    # request sends an `If-None-Match`, it alone decides and
    # `If-Modified-Since` is ignored (RFC 9110 13.1.3). Only GET and HEAD are
    # answered `304`.
    #
    # Cache-Control is `max-age=0, private, must-revalidate` (`public` when
    # `public: true`) unless {#expires_in} or `cache_control:` says how long
    # the answer keeps. Do not make a
    # page public when it carries a CSP nonce (`content_security_policy`
    # with nonces, `javascript_importmap_tags`): a shared cache hands the
    # same page, and so the same nonce, to every visitor, and a nonce
    # everyone knows protects nothing.
    # @example
    #   def show
    #     @post = Post.find(params[:id])
    #     fresh_when @post
    #   end
    #
    #   fresh_when etag: [@post, current_user], last_modified: @post.updated_at
    #   fresh_when @posts, cache_control: { max_age: 5.minutes }
    # @param object [Model, Relation, Array, String, nil]
    # @param etag [Object, nil]
    # @param weak_etag [Object, nil] `etag:` by its long name
    # @param strong_etag [Object, nil] for an answer that is the same byte for
    #   byte; it wins over the others
    # @param last_modified [Time, Date, nil]
    # @param public [Boolean] let shared caches store it
    # @param cache_control [Hash{Symbol => Object}] directives, as
    #   {CacheControl} names them
    # @param template [String, false, nil] false for an answer that no
    #   template makes: the build digest stays out. A name changes nothing:
    #   that digest covers every view
    # @return [Boolean] whether it answered `304`
    # @api public
    def fresh_when(object = DEFAULT_VALIDATOR, etag: DEFAULT_VALIDATOR, weak_etag: DEFAULT_VALIDATOR,
                   strong_etag: DEFAULT_VALIDATOR, last_modified: DEFAULT_VALIDATOR, public: false,
                   cache_control: NO_DIRECTIVES, template: DEFAULT_VALIDATOR)
      validate__cache(object, etag, weak_etag, strong_etag, last_modified, public, cache_control, template)
    end

    # {#fresh_when}, for an action that renders only when the client's copy
    # is out of date: sets the validators, answers `304` and returns false
    # when the request is fresh, returns true otherwise. Rails' `stale?`.
    # @example
    #   def show
    #     @post = Post.find(params[:id])
    #     render json: @post if stale?(@post)
    #   end
    # @param object [Model, Relation, Array, String, nil] this and the options
    #   are {#fresh_when}'s
    # @return [Boolean] true when the action should render
    # @api public
    def stale?(object = DEFAULT_VALIDATOR, etag: DEFAULT_VALIDATOR, weak_etag: DEFAULT_VALIDATOR,
               strong_etag: DEFAULT_VALIDATOR, last_modified: DEFAULT_VALIDATOR, public: false,
               cache_control: NO_DIRECTIVES, template: DEFAULT_VALIDATOR)
      !validate__cache(object, etag, weak_etag, strong_etag, last_modified, public, cache_control, template)
    end

    # Lets the browser reuse the response for `seconds` without asking:
    # `Cache-Control: max-age=<seconds>, private` (`public` with
    # `public: true`). Rails' `expires_in`; a later {#fresh_when} keeps this
    # header.
    # @example
    #   expires_in 300
    #   expires_in 1.hour, public: true, stale_while_revalidate: 60
    #   expires_in 1.hour, public: true, "s-maxage": 3.hours
    # @param seconds [Integer]
    # @param options [Hash{Symbol => Object}] `public: true` lets shared
    #   caches store it; never for a page with a CSP nonce, which a shared
    #   cache would give every visitor (see {#fresh_when}).
    #   `must_revalidate:`, `immutable:`, `stale_while_revalidate:` and
    #   `stale_if_error:` (seconds); any other name is sent as `name=value`
    # @return [nil]
    # @api public
    def expires_in(seconds, options = NO_DIRECTIVES)
      HttpCache.lifetime(@response, seconds, options)
    end

    # `Cache-Control: no-cache`: a copy is asked for again each time.
    # @return [nil]
    # @api public
    def expires_now
      @response.cache_control.replace({ no_cache: true })
      nil
    end

    # `Cache-Control: no-store`: no cache, the browser's included, may keep the
    # answer.
    # @return [nil]
    # @api public
    def no_store
      @response.cache_control.replace({ no_store: true })
      nil
    end

    # `Cache-Control: must-understand, no-store`: only a cache that knows the
    # answer's status may keep it.
    # @return [nil]
    # @api public
    def must_understand
      @response.cache_control.merge!({ must_understand: true, no_store: true })
      nil
    end

    # For an answer that never changes at its address: it is kept for 100
    # years, and the block runs only for a client that has no copy.
    # @example
    #   http_cache_forever(public: true) { render :show }
    # @param public [Boolean] let shared caches store it
    # @yield when there is an answer to render
    # @return [Object, nil] the block's value, nil after a `304`
    # @api public
    def http_cache_forever(public: false)
      expires_in FOREVER, public: public, immutable: true
      yield if stale?(etag: @request.fullpath, last_modified: FOREVER_SINCE, public: public)
    end

    # One more thing that every ETag of this controller and those below it
    # stands for ({#fresh_when}), such as who is signed in. gen makes a method
    # of the block, which runs as the controller.
    # @example
    #   class ApplicationController < Cybertrain::Controller
    #     etag { current_user&.id }
    #   end
    # @param names [Array<Symbol>] methods to call, instead of a block
    # @return [nil]
    # @api public
    def self.etag(*names, &block)
      unless block.nil?
        message = "etag: gen has not read this class, so its block cannot run: name a method, etag :user_id"
        raise ArgumentError, message
      end
      own = (ETAGGERS[self.name] ||= Array.new(0) { :a })
      names.each { |name| own << name unless own.include?(name) }
      nil
    end

    # The names of klass and of its parents.
    # @api private
    def self.etaggers__cache(klass)
      names = Array.new(0) { :a }
      return names if ETAGGERS.empty?

      Controller.lineage(klass).each { |name| (ETAGGERS[name] || []).each { |own| names << own } }
      names
    end

    # The key text of what an {.etag} method answers. gen/controllers.rb
    # overrides it with a case over the names.
    # @return [String]
    # @api private
    def etag_text__cache(name)
      message = "etag :#{name} in #{self.class.name}: run `spin run gen`, or define etag_text__cache in a class that " \
                "gen does not read"
      raise ArgumentError, message
    end

    # Yields the request's `Authorization: Bearer` (or `Token`) token and
    # its other parameters ({HttpToken}) and answers what the block
    # answers; nil, without calling the block, when there is no token.
    # Rails' `authenticate_with_http_token`.
    # @example
    #   def current_bot
    #     authenticate_with_http_token { |token, _options| User.find_by_bot_token(token) }
    #   end
    # @yieldparam token [String]
    # @yieldparam options [Hash{String => String}]
    # @return [Object, nil] the block's value
    # @api public
    def authenticate_with_http_token
      header = @request.header("authorization").to_s
      token = HttpToken.token(header)
      return nil if token.empty?

      yield(token, HttpToken.options(header))
    end

    # Like {#authenticate_with_http_token}, and when there is no token or
    # the block answers nil or false, answers 401 through
    # {#request_http_token_authentication}, which stops a before_action
    # chain. Rails' `authenticate_or_request_with_http_token`.
    # @example
    #   before_action :authenticate_bot
    #
    #   def authenticate_bot
    #     authenticate_or_request_with_http_token { |token, _options| @bot = User.find_by_bot_token(token) }
    #   end
    # @param realm [String] the `WWW-Authenticate` realm
    # @param message [String, nil] the 401's body; nil for Rails' text
    # @yieldparam token [String]
    # @yieldparam options [Hash{String => String}]
    # @return [Object, nil] the block's value, or nil after the 401
    # @api public
    def authenticate_or_request_with_http_token(realm = "Application", message = nil)
      header = @request.header("authorization").to_s
      token = HttpToken.token(header)
      found = token.empty? ? nil : yield(token, HttpToken.options(header))
      request_http_token_authentication(realm, message) unless found
      found
    end

    # Answers 401 with `WWW-Authenticate: Token realm="<realm>"` and
    # `message` (Rails' "HTTP Token: Access denied." when nil) as plain
    # text. Rails' `request_http_token_authentication`.
    # @param realm [String] `"` is dropped from it
    # @param message [String, nil]
    # @return [true] so that `request_http_token_authentication ... and return` returns
    # @api public
    def request_http_token_authentication(realm = "Application", message = nil)
      @response.set_header("WWW-Authenticate", %(Token realm="#{realm.to_s.delete('"')}"))
      deny__render(message.nil? ? HttpToken::DENIED : message.to_s)
      true
    end

    # Yields the request's HTTP Basic name and password and answers what
    # the block answers; nil, without calling the block, when the request
    # has no Basic credentials. Rails' `authenticate_with_http_basic`.
    # @example
    #   authenticate_with_http_basic { |name, password| User.authenticate_by(email_address: name, password: password) }
    # @yieldparam name [String]
    # @yieldparam password [String]
    # @return [Object, nil] the block's value
    # @api public
    def authenticate_with_http_basic
      header = @request.header("authorization").to_s
      return nil unless HttpBasic.present?(header)

      yield(HttpBasic.user_name(header), HttpBasic.password(header))
    end

    # Like {#authenticate_with_http_basic}, and when there are no
    # credentials or the block answers nil or false, answers 401 through
    # {#request_http_basic_authentication}, which stops a before_action
    # chain. Rails' `authenticate_or_request_with_http_basic`.
    # @param realm [String]
    # @param message [String, nil]
    # @yieldparam name [String]
    # @yieldparam password [String]
    # @return [Object, nil] the block's value, or nil after the 401
    # @api public
    def authenticate_or_request_with_http_basic(realm = "Application", message = nil)
      header = @request.header("authorization").to_s
      found = HttpBasic.present?(header) ? yield(HttpBasic.user_name(header), HttpBasic.password(header)) : nil
      request_http_basic_authentication(realm, message) unless found
      found
    end

    # Answers 401 with `WWW-Authenticate: Basic realm="<realm>"` and
    # `message` (Rails' "HTTP Basic: Access denied." when nil) as plain
    # text. Rails' `request_http_basic_authentication`.
    # @param realm [String] `"` is dropped from it
    # @param message [String, nil]
    # @return [true] so that `request_http_basic_authentication ... and return` returns
    # @api public
    def request_http_basic_authentication(realm = "Application", message = nil)
      @response.set_header("WWW-Authenticate", HttpBasic.challenge(realm))
      deny__render(message.nil? ? HttpBasic::DENIED : message.to_s)
      true
    end

    # The check {.http_basic_authenticate_with} runs: 401 unless the name
    # and the password both match (each compared in constant time, both
    # always). Rails' `http_basic_authenticate_or_request_with`.
    # @return [Boolean] whether they matched
    # @api public
    def http_basic_authenticate_or_request_with(name:, password:, realm: "Application", message: nil)
      header = @request.header("authorization").to_s
      ok = false
      if HttpBasic.present?(header)
        name_ok = HttpBasic.matches?(HttpBasic.user_name(header), name)
        password_ok = HttpBasic.matches?(HttpBasic.password(header), password)
        ok = name_ok && password_ok
      end
      request_http_basic_authentication(realm, message) unless ok
      ok
    end

    # Redirects to the request's Referer, or to `fallback_location` when it
    # has none or (unless `allow_other_host: true`) it names another host
    # (D149). The fallback takes what {#redirect_to} takes, and is held to the
    # same rule whatever `allow_other_host:` says, as in Rails.
    # @example
    #   redirect_back(fallback_location: root_path, alert: "Not allowed")
    # @param fallback_location [String, Model, Array, Hash, Symbol]
    # @param options [Hash{Symbol => Object}] {#redirect_to}'s
    # @return [true] as {#redirect_to}
    # @api public
    def redirect_back(fallback_location:, **options)
      redirect_back_or_to(fallback_location, options)
    end

    # Rails 7's name for {#redirect_back}.
    # @example
    #   redirect_back_or_to @article, notice: "Saved"
    # @param fallback_location [String, Model, Array, Hash, Symbol]
    # @param options [Hash{Symbol => Object}] {#redirect_to}'s
    # @return [true] as {#redirect_to}
    # @api public
    def redirect_back_or_to(fallback_location = RenderOptions::UNSET, options = RedirectOptions::NONE)
      referer = @request.header("referer").to_s
      allow = false
      rest = Cast.empty_hash
      options.each do |key, value|
        name = Key.string_of(key)
        if name == "allow_other_host"
          allow = value ? true : false
        else
          rest[name] = value
        end
      end
      if !referer.empty? && (allow || RedirectTarget.internal?(referer, @request.host))
        rest["allow_other_host"] = allow
        return redirect_to(referer, rest)
      end

      redirect_to(fallback_location, rest)
    end

    # @return [Boolean] true once this request has been rendered,
    #   redirected or answered with {#head}
    # @api public
    def performed?
      @response.performed?
    end

    # The response's headers, read and written in any case.
    # @example
    #   headers["X-Total-Count"] = @posts.size
    # @return [ResponseHeaders]
    # @api public
    def headers = @response.headers

    # The response's status, content type and Location, which {#render} and
    # the others set too ({Response}).
    # @example
    #   self.status = :accepted
    #   self.content_type = "text/csv"
    # @return [Integer]
    # @api public
    def status = @response.status

    # @param value [Integer, Symbol, String]
    # @api public
    def status=(value)
      @response.status = value
    end

    # @return [String, nil]
    # @api public
    def content_type = @response.content_type

    # @param value [String, Symbol] a Symbol names a MIME type, `:json`
    # @raise [ArgumentError] for a Symbol that names none
    # @api public
    def content_type=(value)
      @response.content_type = Controller.mime_text(value) unless value.nil?
      # The action's own word, no format's (#respond_to).
      @respond_typed = false
    end

    # The content type without its charset.
    # @return [String, nil]
    # @api public
    def media_type = @response.media_type

    # @return [String, nil]
    # @api public
    def location = @response.location

    # @param url [String]
    # @api public
    def location=(url)
      @response.location = url
    end

    # The body, nil until the action has answered.
    # @return [String, nil]
    # @api public
    def response_body = @response.performed? ? @response.body : nil

    # Answers with this body, whatever the action answered before; the status
    # and the headers stay. nil takes the answer back with its content type,
    # so that the action may render again (Rails raises there); the status and
    # the other headers stay, so after a {#redirect_to} give `status:` and
    # remove the Location (`headers.delete("Location")`).
    # @example
    #   self.content_type = "application/json"
    #   self.response_body = JSON.generate({ "ok" => true })
    # @param value [String, Array<String>, nil]
    # @api public
    def response_body=(value)
      case value
      when nil then @response.unperformed__render!
      when String, SafeString
        @response.body = "#{value}"
        @response.performed!
      when Array
        @response.body = value.join
        @response.performed!
      else raise ArgumentError, "self.response_body = takes text, a list of texts or nil, not #{value.class.name}"
      end
    end

    # Whether a program makes this request for a user, with a token of that
    # user's instead of a session. {#agent_user_id} has the user.
    # @return [Boolean]
    # @api public
    def agent_request?
      !@ctx.agent_call.nil?
    end

    # The id of the user a program makes this request for; 0 when the
    # request is a browser's ({#agent_request?}).
    #
    # Reading it marks the call resumed: the application's `resume_session`
    # reads it to set the current user, so that the before callbacks judge
    # that user. When the before callbacks finish and none has read it, the
    # action does not run and the answer is 403, since they judged a
    # visitor who is not signed in.
    # @example
    #   def resume_session
    #     @current_user = nil
    #     if agent_request?
    #       @current_user = User.find_by(id: agent_user_id)
    #       return nil
    #     end
    #     # ... the session's user
    #   end
    # @return [Integer]
    # @api public
    def agent_user_id
      agent = @ctx.agent_call
      return 0 if agent.nil?

      agent.agent_resume!
      agent.agent_user_id
    end

    private

    def run_action(action, body)
      @action_name = Key.string_of(action)
      # The request's `where` (docs/design.md D88): the controller and action,
      # on the Context and on the thread's log Scope, which a RequestId
      # made for this request; nothing is written to the shared empty
      # Scope (a controller run without one: a test, a nested call).
      where = "#{self.class.name}##{@action_name}"
      @ctx.controller_action = where
      scope = Logger.current_scope
      scope.scope_where = where unless scope.equal?(Logger::NO_SCOPE)
      # Every action starts at the default locale: a keep-alive connection
      # serves its requests on one thread, and I18n.locale is that
      # thread's (Thread.current), so a locale a before_action set for one
      # request must not reach the next. nil means the default locale
      # (Application#call and ContextHandler#call clear it per request too;
      # this covers a controller run without them).
      I18n.locale = nil
      # Rails' params[:controller] and params[:action], over whatever a client
      # sent under those names.
      @params.set_value("controller", controller_path)
      @params.set_value("action", @action_name)
      Controller.assign_csp_policy(@ctx, self.class)
      # Built once per request.
      run = CallbackRun.new(Controller.chain_for(self.class), action)
      agent = @ctx.agent_call
      begin
        run_chain__callbacks(run, 0, body)
        write_as_text__callbacks
        unless agent.nil?
          record_outcome__callbacks(agent, run)
          agent.keep_assigns(view_assigns) unless agent.agent_outcome == :refused
        end
      rescue StandardError => e
        limited = !agent.nil? && agent.agent_outcome == :limited
        # Before the handler, which may raise again.
        unless agent.nil?
          # An around callback can raise after the refusal it saw.
          refused = agent.agent_outcome == :refused
          agent.agent_finish(:raised)
          agent.keep_assigns(view_assigns) unless refused
        end
        # An action's bad JSON.parse goes through rescue_with_handler
        # like any other exception: a `rescue_from JSON::ParserError`
        # handler is found by the class's name, and with none the
        # exception goes on to the error pages. No test in test/ registers
        # such a handler; spikes/rechecks/differing/rescue_from_json_error.rb
        # does, compiled (NOTES status 48).
        rescue_with_handler(e)
        write_as_text__callbacks
        # A rate limit's with: method may raise for a rescue_from handler to
        # answer: that answer is the limit's.
        if !agent.nil? && limited && !@rescued_exception.nil?
          agent.agent_limited(agent.agent_retry_after)
        end
      end
      nil
    end

    # Makes text of a body, a header or a cookie that the action gave
    # another value, such as a list the client sent (`response.headers["X-Q"] = params[:q]`).
    # Here and not when the Server writes the answer: an error there reaches
    # no rescue_from and no error page. A stream's body is its writer, which
    # Response#body= would drop.
    def write_as_text__callbacks
      @response.body = @response.body.to_s unless @response.streaming? || @response.body.is_a?(String)
      names = Array.new(0) { "" }
      @response.headers.each { |name, value| names << name unless value.is_a?(String) }
      i = 0
      while i < names.size
        @response.set_header(names[i], @response.headers[names[i]].to_s)
        i += 1
      end
      sent = @response.cookies
      i = 0
      while i < sent.size
        sent[i] = sent[i].to_s unless sent[i].is_a?(String)
        i += 1
      end
      nil
    end

    # Runs the chain from index `from` on, and inside it the action. The
    # before callbacks run on the way in and the after callbacks on the way
    # out, last declared first; an around callback runs the rest of the
    # chain as its block, so an after callback declared before it runs once
    # it has returned. As in Rails, only a before callback halts: past an
    # around callback that did not yield, the after callbacks declared
    # before it still run.
    #
    # A while loop, not `each` with a `return` inside the block: under
    # Spinel a return out of a block costs a setjmp and a Proc on every
    # call.
    def run_chain__callbacks(run, from, body)
      chain = run.run_chain
      nested = false
      i = from
      while i < chain.size && !nested && !run.run_halted?
        cb = chain[i]
        if cb.kind == :before
          run_before__callbacks(cb, run) if applies__callbacks?(cb, run.run_action_name)
        elsif cb.kind == :around && applies__callbacks?(cb, run.run_action_name)
          run_around__callbacks(cb, run, i + 1, body)
          nested = true
        end
        i += 1
      end
      run_body__callbacks(run, body) unless nested || run.run_halted?
      # Up to the around callback, if one ran the rest.
      while i > from && !run.run_halted?
        i -= 1
        cb = chain[i]
        run_one(cb) if cb.kind == :after && applies__callbacks?(cb, run.run_action_name)
      end
      nil
    end

    def run_before__callbacks(cb, run)
      run_one(cb)
      return nil unless performed?

      run.run_halt!
      agent = @ctx.agent_call
      # A rate limit that was reached has recorded itself.
      agent.agent_finish(:halted) unless agent.nil? || agent.agent_outcome == :limited
      nil
    end

    def run_around__callbacks(cb, run, from, body)
      name = cb.name
      if name.nil?
        cb.block.call(self, proc { run_chain__callbacks(run, from, body) })
      else
        run_around(name) { run_chain__callbacks(run, from, body) }
      end
      nil
    end

    # The action and its implicit render, once every before callback let
    # the request pass.
    def run_body__callbacks(run, body)
      agent = @ctx.agent_call
      # The callbacks let a visitor pass, not the agent's user
      # (#agent_user_id): refused even where anyone may run the action.
      if !agent.nil? && !agent.resumed?
        agent.agent_finish(:refused)
        # Not #head: an around callback may have rendered already.
        @response.status = 403
        @response.body = ""
        @response.performed!
        run.run_halt!
        return nil
      end
      run.run_stage!(:started)
      body.call(self)
      default_render(run.run_action_name) unless performed?
      run.run_stage!(:finished)
      nil
    end

    # What became of an agent's call when nothing raised out of the chain. A
    # halt, a refusal and a rate limit have recorded themselves; an around
    # callback may have answered instead of the action, or taken its
    # exception.
    def record_outcome__callbacks(agent, run)
      return nil if run.run_halted? || agent.agent_outcome == :limited

      case run.run_stage
      when :finished then agent.agent_finish(:done)
      when :started then agent.agent_finish(:raised)
      else agent.agent_finish(:halted)
      end
      nil
    end

    # Whether the callback runs for this action and request: its `only:`,
    # `except:`, `if:` and `unless:` all hold and no skip covers it.
    def applies__callbacks?(cb, action)
      return false unless cb.applies?(action) && conditions_hold__callbacks?(cb)

      skips = cb.narrowed_by
      i = 0
      while i < skips.size
        return false if skip_covers__callbacks?(skips[i], action)

        i += 1
      end
      true
    end

    def conditions_hold__callbacks?(cb)
      names = cb.if_names
      i = 0
      while i < names.size
        return false unless callback_condition?(names[i])

        i += 1
      end
      names = cb.unless_names
      i = 0
      while i < names.size
        return false if callback_condition?(names[i])

        i += 1
      end
      true
    end

    # Whether a skip with options leaves the callback out here: each option
    # is enough by itself (ActiveSupport's merge_conditional_options turns
    # a skip's `if:` into the callback's `unless:` and the other way
    # round). `only:` and `except:` together count as one, both to hold.
    def skip_covers__callbacks?(skip, action)
      return true if skip.lists_actions? && skip.applies?(action)

      names = skip.if_names
      i = 0
      while i < names.size
        return true if callback_condition?(names[i])

        i += 1
      end
      names = skip.unless_names
      i = 0
      while i < names.size
        return true unless callback_condition?(names[i])

        i += 1
      end
      false
    end

    def run_one(cb)
      limit_id = cb.limit_id
      if limit_id >= 0
        # A rate_limit declaration's callback (cybertrain/rate_limit,
        # through Feature#run_controller_limit).
        Features.run_controller_limit(self, limit_id)
        return nil
      end
      basic_id = cb.basic_id
      if basic_id >= 0
        c = HttpBasic::ALL[basic_id]
        http_basic_authenticate_or_request_with(name: c.name, password: c.password, realm: c.realm, message: c.message)
        return nil
      end
      browser_id = cb.browser_id
      if browser_id >= 0
        check_browser(AllowBrowser::ALL[browser_id])
        return nil
      end
      name = cb.name
      if name.nil?
        cb.block.call(self)
      elsif cb.forgery_check?
        verify_token__callbacks
      else
        run_callback(name)
      end
    end

    # The forgery check ({.protect_from_forgery}): what
    # becomes of a request whose CSRF token failed and that CsrfProtection
    # passed on (docs/design.md D127). Nothing for any other request.
    # Under a name no application has: its own `verify_authenticity_token`
    # is not run in the check's place.
    def verify_token__callbacks
      return nil unless @ctx.forgery_failed

      case Controller.forgery_strategy__callbacks(self.class)
      when :null_session then null_session__forgery
      when :reset_session then reset_session
      else
        if Controller.rescues_named__callbacks?(self.class, "Cybertrain::InvalidAuthenticityToken")
          raise InvalidAuthenticityToken, "Can't verify CSRF token authenticity."
        end

        CsrfProtection.reject(@response)
      end
      nil
    end

    # Rails' name of the check, for a method of the application that calls it
    # where the callback is skipped.
    def verify_authenticity_token = verify_token__callbacks

    # `protect_from_forgery with: :null_session`, for a request whose CSRF
    # token failed: an empty session, flash and cookie jar from here on.
    # SessionStore does not write the session, and what goes into the jar
    # is not sent, as in Rails.
    def null_session__forgery
      @ctx.session = Session.detached unless @ctx.session.nil?
      @ctx.flash = Flash.new unless @ctx.flash.nil?
      jar = @ctx.cookie_jar
      @ctx.cookie_jar = (jar.nil? ? CookieJar.new({ "" => "" }, Response.new) : jar).emptied
      nil
    end

    # An allow_browser line's check. `no-store`: a cache in front would
    # serve the refusal to browsers that are let in.
    def check_browser(rule)
      return nil unless AllowBrowser.refused?(@request.header("user-agent"), rule.least_versions)

      answer_with = rule.block_method
      unless answer_with.nil?
        run_callback(answer_with)
        return nil
      end
      page = AllowBrowser.page_html(Cybertrain.config.public_root)
      @response.status = 406
      @response.content_type = page.empty? ? "text/plain; charset=utf-8" : HTML_CONTENT_TYPE
      @response.body = page.empty? ? AllowBrowser::FALLBACK : page
      @response.set_header("Cache-Control", "no-store")
      @response.performed!
      nil
    end

    # The rescue_from handler of e's class or of an ancestor of it, by name.
    # Without one, and for what the handler raises itself, the framework's
    # answer (#answer_error__callbacks).
    def rescue_with_handler(e)
      handlers = Controller.rescues_for(self.class)
      names = Controller.exception_lineage(e.class)
      index = handlers.empty? ? -1 : Controller.rescue_index(handlers, names, Controller.lineage(self.class))
      return answer_error__callbacks(e) if index < 0

      @rescued_exception = e
      # The handler's answer has its own type, not that of the format whose
      # block raised.
      asked = FormatCollector.type_of__respond(@respond_format)
      @response.drop_header("Content-Type") if !asked.empty? && @response.content_type == asked
      begin
        run_rescue__callbacks(handlers[index], e)
      rescue StandardError => again
        log_replaced__callbacks(e, again)
        answer_error__callbacks(again)
      end
      nil
    end

    # The handler's own exception takes the place of the one it was given, as
    # in Rails, and nothing below reads its cause: a handler that renders
    # after a render would hide the failure behind a DoubleRenderError.
    def log_replaced__callbacks(first, again)
      return nil if first.class.name == again.class.name && first.message == again.message

      lines = first.backtrace
      place = lines.nil? || lines.empty? ? "" : ", raised at #{lines.first}"
      Cybertrain.logger.error("#{first.class.name}: #{first.message} (its rescue_from handler raised " \
                              "#{again.class.name}#{place})")
      nil
    end

    def run_rescue__callbacks(handler, e)
      with = handler.with
      if with.nil?
        handler.block.call(self, e)
      else
        run_callback(with)
      end
      nil
    end

    # Answers an exception that has a status of its own; raises any other
    # again.
    def answer_error__callbacks(e)
      # A client fault raised inside an action (a missing required parameter;
      # a Query.parse of its own past Query's limits) answers 400 with its
      # message in plain text, like Rails' bad-request page, instead of
      # surfacing as a 500. The decision is ClientError's, the same one the
      # error pages use, by full class name (ClientError::CLIENT_FAULTS
      # against `e.class.name`; NOTES rules 47 and 54 are why it is a list
      # of names and not an `is_a?`). Which headers survive is
      # Response#client_error!'s policy; then performed! so the chain
      # stops. classify also logs the "rejected request" info
      # line, which the error pages write for the same fault one layer up
      # (Cybertrain.logger, as Dev::ErrorPage does), so an answer given here
      # is as visible as one given there. It is called only once status_for
      # has said 400: for anything else classify would log an error line, and
      # this method re-raises that exception to ErrorPages, which classifies
      # (and logs) it again, once, as the 500.
      if ClientError.status_for(e) == 400
        ClientError.classify(e, Cybertrain.logger)
        replace_answer__callbacks(400, e.message)
        return nil
      end
      status = Controller.rescue_status__callbacks(e.class.name.to_s)
      raise e if status == 0

      # ClientError's log line, for a status of its own. The message may name
      # a model and an id, so the body is the status alone, a 404's as an
      # unmatched route's (Router#not_found).
      text = Response.status_text(status)
      Cybertrain.logger.info("rejected request (#{status} #{text}): #{e.message}")
      replace_answer__callbacks(status, text)
      nil
    end

    # Response#client_error!, without the headers that speak of the body it
    # replaces: a file's, or those of stale?.
    def replace_answer__callbacks(status, text)
      ["ETag", "Last-Modified", "Accept-Ranges", "Content-Range"].each { |name| @response.drop_header(name) }
      @response.client_error!(status, text)
      @response.performed!
      nil
    end

    # The Content-Type of {#send_file} and {#send_data}.
    # `shown` is the Content-Disposition that is sent: a browser shows what
    # comes without one, too.
    def file_type__file(type, content_type, name, shown)
      return Controller.mime_text(content_type, false) unless content_type.nil?
      unless RenderOptions.given?(type)
        return FileResponse.type_of_name(name, !shown.start_with?("attachment"))
      end
      raise ArgumentError, ":type option required" if type.nil?

      Controller.mime_text(type, false)
    end

    # Their Content-Disposition, "" for none. `named`: whether the action
    # gave the name.
    def file_disposition__file(disposition, name, named)
      case disposition
      when nil, false then ""
      else FileResponse.disposition_of("#{disposition}", name, named)
      end
    end

    # {#fresh_when}: true when it answered 304.
    def validate__cache(object, etag, weak, strong, last_modified, is_public, directives, template)
      control = @response.cache_control
      control.delete(:no_store)
      is_strong = EtagKey.given?(strong)
      value = is_strong ? strong : weak
      value = etag unless EtagKey.given?(value)
      # One count for the ETag, the date and the same relation in `etag:`.
      version = ""
      known = ""
      case object
      when Relation
        version = EtagKey.relation_version(object)
        known = EtagKey.relation_key(object, version)
      end
      key = ""
      if EtagKey.given?(value)
        key = EtagKey.etag_key(known.empty? ? value : EtagKey.with_known(value, object, known))
      elsif !known.empty?
        key = known
      elsif EtagKey.given?(object)
        key = EtagKey.etag_key(object)
      elsif EtagKey.given?(template)
        key = EtagKey.etag_key(template)
      end
      unless key.empty?
        names = Controller.etaggers__cache(self.class)
        unless names.empty?
          parts = [key]
          names.each { |name| parts << etag_text__cache(name) }
          key = EtagKey.list_key(parts)
        end
      end
      stamp = EtagKey.modified_stamp(last_modified)
      stamp = version.empty? ? EtagKey.object_stamp(object) : EtagKey.version_stamp(version) if stamp < 0
      build = template == false ? "" : Assets.build_digest
      HttpCache.set_validators(@request, @response, key, is_strong, build, stamp, Rendering.accepts_html?(@request))
      control[:public] = true if EtagKey.given?(is_public)
      control.merge!(directives) unless directives.empty?
      control.revalidate__cache(EtagKey.given?(is_public))
      return false unless HttpCache.validators_fresh?(@request, @response)

      head :not_modified
      HttpCache.add_vary_accept(@request, @response)
      true
    end

    # One answer an action.
    def once_only__render!
      raise DoubleRenderError, DoubleRenderError.default_text if @response.performed?

      nil
    end

    # {#render}'s `layout:` as {#render_template} takes it.
    def layout_for__render(layout)
      return controller_layout(@action_name) unless RenderOptions.given?(layout)

      case layout
      when true then controller_layout(@action_name)
      when false, nil then ""
      else Rendering.layout_named(Key.string_of(layout))
      end
    end

    def html_in_layout__render(value, layout)
      text = Html.out(value)
      return text unless RenderOptions.given?(layout) && @ctx.agent_call.nil?

      name = layout_for__render(layout)
      return text if name.empty?

      Rendering.framed_html(self.class.name, text, name, view_env({}), Views.helpers_builder.call(self))
    end

    # `render partial:` and `render @post`, each in the format its partial
    # is found in.
    def partial_answer__render(chosen, locals)
      value = chosen.render_value
      helpers = Views.helpers_builder.call(self)
      records = Array.new(0) { [nil, 0, ""][0] }
      name = ""
      case value
      when String, Symbol, SafeString then name = Key.string_of(value)
      when Model
        records = [value]
        name = helpers.record_name__render(value)
      else
        records = RenderOptions.records_of(value)
        name = helpers.record_name__render(records[0]) unless records.empty?
      end
      format = partial_format__render(chosen, name)
      extension = format == :html ? "" : ".#{format}.erb"
      given = Rendering.stringify_locals(locals)
      if chosen.list?
        text = helper_render__render(helpers, chosen.collection_call(name, given, extension))
      elsif chosen.records?
        engine = Rendering.engine_for(self.class.name)
        one = value.is_a?(Model)
        text = helpers.records_html__render(records, one, given, chosen.render_as, chosen.render_spacer, extension,
                                            engine.interpreter(helpers), view_env({}))
      else
        text = partial_body(name, chosen.object_locals(name, given), format)
      end
      answer__render(text, format == :html ? HTML_CONTENT_TYPE : Request.mime_type(format))
    end

    # An empty list has no partial to look for: HTML, unless `formats:` says.
    def partial_format__render(chosen, name)
      wanted = chosen.render_formats
      return wanted.empty? ? :html : wanted[0] if name.empty?

      Rendering.named_format(controller_path, name, true, wanted, @respond_format, @request)
    end

    # A template's own `render partial:, collection:`, called from here.
    def helper_render__render(helpers, kwargs)
      Rendering.helper_render(self.class.name, helpers, [], kwargs, view_env({}))
    end

    # The Location that `render` and `head` are given: text as it is, anything
    # else its full URL ({#url_for}), as in Rails.
    def location_text__render(target)
      case target
      when String, SafeString, Model, Array, Hash, Symbol then url_for(target)
      else raise ArgumentError, "location: takes a URL, a record or an action, not #{target.class.name}"
      end
    end

    # Where {#redirect_to} was told to go, as text: a path, so that nothing of
    # the request's own headers gets into it, unless the caller wrote a URL.
    def redirect_text__redirect(target)
      case target
      when String, SafeString then return "#{target}"
      when Model, Symbol
        if target == :back
          raise ArgumentError, "redirect_to :back is gone from Rails: write redirect_back_or_to(root_path)"
        end

        return address_path__redirect(target)
      when Array
        # A list the client sent (?to[]=x) holds text or levels: no route.
        routed = !target.empty? && target.all? { |item| item.is_a?(Model) || item.is_a?(Symbol) }
        return address_path__redirect(target) if routed
      when Proc then return redirect_text__redirect(target.call)
      when Hash
        path = action_path__redirect(target, "status")
        return path unless target.key?(:host) || target.key?(:protocol) || target.key?(:port)

        return Cybertrain::Gen.full_url__routes(url_base__routes, path, target)
      end
      message = "redirect_to takes a path or a URL as a String, a record or an action, got #{target.class.name}"
      raise ArgumentError, message
    end

    # The path of an action (a Hash; nil is the page itself), a record, a list
    # or a route's name.
    def address_path__redirect(target)
      case target
      when nil
        Cybertrain::Gen.action_path__routes(Cybertrain::Gen::NO_SEGMENTS, controller_path, @action_name,
                                            @ctx.recalled_segments)
      when Hash then action_path__redirect(target, "")
      when Model, Array, Symbol then Views.helpers_builder.call(self).record_path__render(target)
      else raise ArgumentError, "url_for cannot build a URL from #{target.class.name}"
      end
    end

    # `skipped`: `redirect_to`'s own `status:`, which is no parameter there.
    def action_path__redirect(target, skipped)
      Cybertrain::Gen.action_path__routes(target, controller_path, @action_name, @ctx.recalled_segments, skipped)
    end

    # The Content-Type of an answer without a body: the one given or set, else
    # the request's format, as in Rails.
    def type_empty__render(type)
      if !type.empty?
        @response.content_type = type
      elsif @response.content_type.nil?
        wanted = @respond_format == :none ? @request.format_symbol__request : @respond_format
        @response.content_type = Request.mime_type(wanted) unless wanted == :html || wanted == :unknown
      end
      nil
    end

    # The 401 of the HTTP credentials' check, which replaces what was
    # rendered, as in Rails.
    def deny__render(text)
      @response.status = 401
      @response.content_type = "text/plain; charset=utf-8"
      @response.body = text
      HttpCache.add_vary_accept(@request, @response)
      @response.performed!
      nil
    end

    # The render adds `Vary: Accept` when the request's format came from its
    # Accept header (HttpCache.add_vary_accept decides), as Rails' `render`
    # does (`_set_vary_header`): here (the implicit render, a template),
    # and any other `render`, in the 406 and in fresh_when's and stale?'s
    # 304 (the Vary the 200 would have had, RFC 9110 15.4.5); `head`,
    # `redirect_to`, `send_data` and `stream` add none. Code that runs
    # later (the rest of the action, an after_action) can drop or change
    # it (docs/design.md D159). Called in place, not through a helper of
    # its own: a private method's name is one an application's controller
    # could not use (script/check-reserved-names).
    #
    # A content type set before stays, as in Rails.
    def answer__render(body, content_type)
      @response.body = body
      @response.content_type = content_type if @response.content_type.nil?
      HttpCache.add_vary_accept(@request, @response)
      @response.performed!
      nil
    end

    # 406 for a format the action does not answer (respond_to with no
    # matching declaration, or an implicit render with no template), or the
    # UnknownFormat a rescue_from is waiting for.
    def head_not_acceptable
      # Not for an agent, whose action has run and maybe saved: the 406 as
      # such is what Agent::Dispatcher tells that from.
      if @ctx.agent_call.nil? && Controller.rescues_named__callbacks?(self.class, "Cybertrain::UnknownFormat")
        raise UnknownFormat, "#{self.class.name}##{@action_name} does not answer in the format asked for"
      end

      r = @response
      r.status = 406
      r.content_type = "text/plain; charset=utf-8"
      r.body = "Not Acceptable"
      HttpCache.add_vary_accept(@request, @response)
      r.performed!
      nil
    end
  end

  class Response
    # The status code, as `render status:` takes it: a number, its text or a
    # name ({Controller::STATUS_SYMBOLS}). Here and not beside the class:
    # the names are the controller's.
    # @raise [ArgumentError] for anything else
    # @api public
    def status=(value)
      @status = Controller.status_code(value)
    end

    # The Content-Type header; nil changes nothing. For a Symbol use
    # {Controller#content_type=}: gen refuses one here (docs/design.md D271).
    # @api public
    def content_type=(value)
      set_header("Content-Type", Controller.mime_text(value)) unless value.nil?
    end
  end
end
