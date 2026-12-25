require "tmpdir"
require "fileutils"
require "cybertrain/test"
require "cybertrain/generator/permit_scan"
require_relative "support/file_tree"

# What gen reads of an action's strong parameters (Gen::PermitScan): each
# shape it accepts, each one it refuses with its line, and the controllers of
# the example applications.
PERMITS_TMP = Dir.mktmpdir("cybertrain-gen-permits")

at_exit { FileTree.remove(PERMITS_TMP) }

# An app/controllers directory holding the given files.
def permits_dir(files)
  dir = "#{Dir.mktmpdir("app", PERMITS_TMP)}/app/controllers"
  files.each do |rel, source|
    path = "#{dir}/#{rel}"
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, source)
  end
  dir
end

def permits_shape(fields)
  words = fields.map do |f|
    if f.shape == :scalar
      f.name
    elsif f.shape == :list
      "#{f.name}[]"
    else
      "#{f.name}(#{permits_shape(f.children)})"
    end
  end
  words.join(" ")
end

# "article: title tags[] @app/controllers/x.rb:3" for an action's set.
def permits_read(dir, class_name, action)
  controllers = Cybertrain::Gen::ControllerScan.scan_dir(dir)
  concerns = Cybertrain::Gen::ConcernScan.scan_dir(dir)
  set = Cybertrain::Gen::PermitScan.read(controllers, concerns, class_name, action)
  "#{set.key}: #{permits_shape(set.fields)} @#{set.path}:#{set.line}"
end

def permits_queries(dir, class_name, action, segments = [""])
  controllers = Cybertrain::Gen::ControllerScan.scan_dir(dir)
  concerns = Cybertrain::Gen::ConcernScan.scan_dir(dir)
  Cybertrain::Gen::PermitScan.query_names(controllers, concerns, class_name, action, segments)
end

def permits_refusal(dir, class_name, action)
  msg = ""
  begin
    permits_read(dir, class_name, action)
  rescue ArgumentError => e
    msg = e.message
  end
  msg
end

def posts_dir(body)
  permits_dir({ "posts_controller.rb" => "class PostsController < ApplicationController\n#{body}\nend\n" })
end

# The set of `create` in a controller whose create calls post_params, whose
# body (line 7 on) is `code`; without the file's name.
def params_body(code)
  posts_dir("  def create\n    @post = Post.new(post_params)\n  end\n\n  def post_params\n    #{code}\n  end")
end

def params_of(code) = permits_read(params_body(code), "PostsController", "create").delete_suffix(" @app/controllers/posts_controller.rb:7")

def refusal_of(code)
  permits_refusal(params_body(code), "PostsController", "create").delete_prefix("app/controllers/posts_controller.rb:")
end

# The same for the body (line 3 on) of create itself.
def action_of(code)
  permits_read(posts_dir("  def create\n    #{code}\n  end"), "PostsController", "create")
    .split(" @")[0].to_s
end

def action_refusal(code)
  permits_refusal(posts_dir("  def create\n    #{code}\n  end"), "PostsController", "create")
    .delete_prefix("app/controllers/posts_controller.rb:")
end

test "require, expect and permit alone are read, with lists and nested levels" do
  assert_equal "post: title body", params_of("params.require(:post).permit(:title, :body)")
  assert_equal "post: title body", params_of("params.expect(post: [:title, :body])")
  assert_equal ": title body", params_of("params.permit(:title, :body)")
  assert_equal "post: title tags[] meta(source at[])",
               params_of("params.require(:post).permit(:title, tags: [], meta: [:source, at: []])")
  assert_equal "post: comments_attributes(id _destroy)",
               params_of("params.expect(post: [comments_attributes: [:id, :_destroy]])")
  assert_equal ": post(title)", params_of("params.permit(post: [:title])")
  assert_equal "post: ", params_of("params.require(:post).permit()")
  assert_equal "post: title", params_of("params.require(:post).permit(:title, :title,)")
end

test "expect(key: []) is a list at the top level, as Params#expect answers it" do
  assert_equal ": tags[]", params_of("params.expect(tags: [])")
end

test "a permit may run over several lines, with comments between them" do
  code = "params\n      .require(:post) # the form\n      # .permit(:admin)\n      .permit(\n        :title, # :body\n" \
         "        tags:\n          [],\n      )"
  assert_equal "post: title tags[]", params_of(code)
  assert_equal "post: title", params_of("params.expect(\n      post: [\n        :title,\n      ],\n    )")
end

test "strings, comments and heredocs are not code" do
  code = "logger.info \"params.permit!\" # params.permit!\n    note = <<~TEXT\n      params.permit(:x)\n    TEXT\n    " \
         "params.require(:post).permit(:title)"
  assert_equal "post: title @app/controllers/posts_controller.rb:11", params_of(code)
end

test "every way to write the method's def is read" do
  one = "  def create = @post = Post.new(post_params)\n"
  dir = posts_dir("#{one}  private def post_params =\n    params.expect(\n      post: [:title]\n    )")
  assert_equal "post: title @app/controllers/posts_controller.rb:4", permits_read(dir, "PostsController", "create")
  dir = posts_dir("#{one}  private\n\n    def post_params; params.expect(post: [:title]); end")
  assert_equal "post: title @app/controllers/posts_controller.rb:5", permits_read(dir, "PostsController", "create")
  dir = posts_dir("#{one}  class Form\n    def post_params = params.permit(:x)\n  end\n  def post_params() = params.permit(:y)")
  assert_equal ": y @app/controllers/posts_controller.rb:6", permits_read(dir, "PostsController", "create")
end

test "a permit in the action's own body is read, in a call, a condition or a block" do
  assert_equal "post: body", action_of("@post = Post.new(id: 1, body: params.expect(post: [:body])[\"body\"].to_s)")
  assert_equal "post: title", action_of("if @post.update(params.expect(post: [:title]))\n      head :ok\n    end")
  assert_equal "post: title", action_of("Post.transaction { @post.update(params.expect(post: [:title])) }")
  assert_equal "post: title", action_of("kind = params.expect(post: [:title])[\"title\"] == \"a\" ? 1 : 2")
  assert_equal "post: title", action_of("Post.new(params.expect(post: [:title]).merge(user_id: 1))")
  assert_equal "post: title", action_of("respond_to do |format|\n      format.json do\n        log(end: 1, if: 2)\n" \
                                        "      end\n    end\n    x = 1 if admin?\n    3.times do |i|\n" \
                                        "      Post.new(params.expect(post: [:title]))\n    end")
end

test "the method is found in a parent, a concern and a concern's parent class, nearest first" do
  dir = permits_dir({
    "application_controller.rb" => "class ApplicationController < Cybertrain::Controller\n" \
                                   "  def post_params = params.permit(:far)\nend\n",
    "concerns/posting.rb" => "module Posting\n  extend ActiveSupport::Concern\n\n  def create\n" \
                             "    Post.create(post_params)\n  end\n\n  private\n\n  def post_params\n" \
                             "    params.expect(post: [:near])\n  end\nend\n",
    "admin/posts_controller.rb" => "module Admin\n  class PostsController < ApplicationController\n    include Posting\n" \
                                   "  end\nend\n",
    "posts_controller.rb" => "class PostsController < ApplicationController\n  def create\n    Post.create(self.post_params)\n" \
                             "  end\nend\n",
    "notes_controller.rb" => "class NotesController < PostsController\n  def create = super\nend\n"
  })
  assert_equal "post: near @app/controllers/concerns/posting.rb:11", permits_read(dir, "Admin::PostsController", "create")
  assert_equal ": far @app/controllers/application_controller.rb:2", permits_read(dir, "PostsController", "create")
  assert_equal "app/controllers/application_controller.rb:2: create of NotesController reaches this permit through " \
               "create and post_params; gen reads one in the action or in a method it calls itself",
               permits_refusal(dir, "NotesController", "create")
end

test "no permit gives an empty set at the action; no such action or controller is refused" do
  dir = posts_dir("  def create\n    Post.create(body: request.body)\n  end\n\n  def other = params.permit(:x)")
  assert_equal ":  @app/controllers/posts_controller.rb:2", permits_read(dir, "PostsController", "create")
  assert_equal "app/controllers/posts_controller.rb:1: no def update in PostsController, its parents or its concerns",
               permits_refusal(dir, "PostsController", "update")
  assert_equal "app/controllers: no controller NopeController", permits_refusal(dir, "NopeController", "create")
  dir = posts_dir("  alias post_params other\n  def create = Post.create(post_params)\n  def other = params.permit(:x)")
  assert_equal "app/controllers/posts_controller.rb:3: create calls post_params, and gen finds no def post_params in the " \
               "controller, its parents or its concerns", permits_refusal(dir, "PostsController", "create")
  dir = posts_dir("  def create = 1\n  def create = 2")
  assert_equal "app/controllers/posts_controller.rb:3: create is defined twice here (also on line 2); gen cannot tell " \
               "which one runs", permits_refusal(dir, "PostsController", "create")
end

test "a local variable, a Symbol, a label and another object's method are not calls" do
  dir = posts_dir("  def create\n    post_params = 1\n    list.post_params(post_params, post_params: 2)\n    head :post_params\n" \
                  "  end\n\n  def post_params = params.permit(:x)")
  assert_equal ":  @app/controllers/posts_controller.rb:2", permits_read(dir, "PostsController", "create")
  dir = posts_dir("  def create\n    Post.make(post_params:)\n  end\n\n  def post_params = params.permit(:x)")
  assert_equal ": x @app/controllers/posts_controller.rb:6", permits_read(dir, "PostsController", "create")
end

TAKES = "gen reads literal Symbols, key: [] and key: [...]"

test "an argument that is no literal is refused at its own line" do
  assert_equal "7: permit is given a splat (*NAMES); #{TAKES}", refusal_of("params.require(:post).permit(*NAMES)")
  assert_equal "8: permit is given a constant (NAMES); #{TAKES}", refusal_of("params.require(:post).permit(:title,\n      NAMES)")
  assert_equal "7: permit is given a conditional ((admin? ? :a : :b)); #{TAKES}",
               refusal_of("params.require(:post).permit(:title, (admin? ? :a : :b))")
  assert_equal "7: permit is given a variable or a call (names); #{TAKES}", refusal_of("params.permit(names)")
  assert_equal "7: permit is given a String (\"title\"); #{TAKES}", refusal_of("params.permit(\"title\")")
  assert_equal "7: permit is given a Hash in braces ({ tags: [] }); #{TAKES}", refusal_of("params.permit({ tags: [] })")
  assert_equal "7: permit is given a => pair (:tags => []); #{TAKES}", refusal_of("params.permit(:tags => [])")
  assert_equal "7: expect is given a constant (NAMES); #{TAKES}", refusal_of("params.expect(post: NAMES)")
  assert_equal "7: expect is given another expression ([:a] + [:b]); #{TAKES}", refusal_of("params.expect(post: [:a] + [:b])")
  assert_equal "9: expect is given a splat (*NAMES); #{TAKES}",
               refusal_of("params.expect(post: [\n      meta: [\n        *NAMES]])")
  assert_equal "7: permit names tags twice, in two shapes", refusal_of("params.permit(:tags, tags: [])")
end

test "a list of records is refused: Params raises for it" do
  why = "is given an Array among the names ([:title]), which Params refuses at run time; write key: [:name] for " \
        "nested records too"
  assert_equal "7: expect #{why}", refusal_of("params.expect(post: [[:title]])")
  assert_equal "7: permit #{why}", refusal_of("params.require(:post).permit(comments: [[:title]])")
end

test "another receiver, permit!, expect of anything but one list and a require alone are refused" do
  assert_equal "8: gen reads permit only as params.require(:key).permit(...) or params.permit(...), and this one is " \
               "called on something else", refusal_of("fields = params\n    fields.permit(:title)")
  assert_includes refusal_of("params.nested(:post).permit(:title)"), "7: gen reads permit only as"
  assert_includes refusal_of("other.params.permit(:title)"), "7: gen reads permit only as"
  assert_equal "7: permit! takes whatever is sent; name the attributes: params.require(:key).permit(:name)",
               refusal_of("params.require(:post).permit!")
  assert_equal "7: gen reads expect only as params.expect(key: [...]), and this one is called on something else",
               refusal_of("params.nested(:post).expect(meta: [:a])")
  assert_equal "7: gen reads expect only as params.expect(key: [...]), with one key", refusal_of("params.expect(a: [:b], c: [:d])")
  assert_equal "7: gen reads expect only as params.expect(key: [...]), with one key", refusal_of("params.expect(:id)")
  assert_includes refusal_of("fields = params.require(:post)\n    fields.permit(:title)"), "8: gen reads permit only as"
  assert_equal "7: gen reads require only as params.require(:key).permit(...), with a literal Symbol",
               refusal_of("params.require(:post)[:title]")
  assert_includes refusal_of("params.require(KEY).permit(:title)"), "7: gen reads permit only as"
  assert_equal "7: gen reads permit with its names in parentheses: permit(:name, ...)",
               refusal_of("params.require(:post).permit :title")
  assert_equal "7: except after permit drops some of the names gen would list; permit only what the action takes",
               refusal_of("params.require(:post).permit(:title, :admin).except(\"admin\")")
end

test "a permit that a condition may skip is refused" do
  why = "this permit runs only on a condition; gen cannot tell what the action takes"
  assert_equal "8: #{why}", refusal_of("if admin?\n      params.permit(:a)\n    else\n      params.permit(:b)\n    end")
  assert_equal "7: #{why}", refusal_of("params.permit(:a) if admin?")
  assert_equal "7: #{why}", refusal_of("admin? ? params.permit(:a) : {}")
  assert_equal "7: #{why}", refusal_of("admin? && params.permit(:a)")
  assert_equal "3: #{why}", action_refusal("Post.new(params.permit(:a)) unless params[:a].nil?")
  assert_equal "5: #{why}", action_refusal("case params[:kind]\n    when \"a\"\n      Post.new(params.permit(:a))\n    end")
  assert_equal "6: #{why}", action_refusal("begin\n      go\n    rescue Gone\n      Post.new(params.permit(:a))\n    end")
  assert_equal ": a", action_of("return if params[:x]\n    return head(:no) unless ready? && admin?\n\n" \
                                "    Post.new(params.permit(:a))")
  assert_equal ": a", action_of("(admin? && ready?) ; Post.new(params.permit(:a))")
end

test "two different permits are refused, the same one twice is not" do
  dir = posts_dir("  def create\n    attrs = admin? ? admin_params : post_params\n  end\n\n" \
                  "  def admin_params = params.permit(:title, :admin)\n  def post_params = params.permit(:title)")
  assert_equal "app/controllers/posts_controller.rb:7: create of PostsController has another permit at " \
               "app/controllers/posts_controller.rb:6, and the two differ; gen reads one list an action",
               permits_refusal(dir, "PostsController", "create")
  dir = posts_dir("  def create\n    a(kind)\n    b(post_params)\n  end\n\n  def kind = post_params[\"kind\"]\n" \
                  "  def post_params = params.permit(:title, :kind)\n  def again = params.permit(:kind, :title)")
  assert_equal ": title kind @app/controllers/posts_controller.rb:8", permits_read(dir, "PostsController", "create")
end

test "a permit a before_action reads for the action is refused, unless it is the action's own" do
  tail = "\n\n  def create = Post.create(post_params)\n  def update = head(:ok)\n  def post_params = params.permit(:title)\n" \
         "  def check = params.permit(:password)"
  why = "app/controllers/posts_controller.rb:7: create of PostsController has another permit at " \
        "app/controllers/posts_controller.rb:6, and the two differ; gen reads one list an action"
  assert_equal why, permits_refusal(posts_dir("  before_action :check#{tail}"), "PostsController", "create")
  assert_equal why, permits_refusal(posts_dir("  before_action :check, only: ACTIONS#{tail}"), "PostsController", "create")
  ok = ": title @app/controllers/posts_controller.rb:6"
  assert_equal ok, permits_read(posts_dir("  before_action :check, only: [:update]#{tail}"), "PostsController", "create")
  assert_equal ok, permits_read(posts_dir("  before_action :check, except: %i[create]#{tail}"), "PostsController", "create")
  assert_equal ok, permits_read(posts_dir("  before_action :post_params#{tail}"), "PostsController", "create")
  assert_equal "app/controllers/posts_controller.rb:7: update of PostsController reads this permit in a callback; gen " \
               "reads one in the action or in a method it calls itself",
               permits_refusal(posts_dir("  before_action :check, only: :update#{tail}"), "PostsController", "update")
  assert_equal "app/controllers/posts_controller.rb:2: update of PostsController reads this permit in a callback; gen " \
               "reads one in the action or in a method it calls itself",
               permits_refusal(posts_dir("  before_action { |c| @a = c.id; params.permit(:a) }#{tail}"), "PostsController", "update")
end

test "a callback a parent declares counts, and one the class skips does not" do
  dir = permits_dir({
    "application_controller.rb" => "class ApplicationController < Cybertrain::Controller\n  before_action :check\n\n" \
                                   "  def check = params.permit(:token)\nend\n",
    "posts_controller.rb" => "class PostsController < ApplicationController\n  skip_before_action :check, only: [:create]\n" \
                             "  def create = 1\n  def update = 1\nend\n"
  })
  assert_equal ":  @app/controllers/posts_controller.rb:3", permits_read(dir, "PostsController", "create")
  assert_includes permits_refusal(dir, "PostsController", "update"), "application_controller.rb:4: update of PostsController reads"
end

test "query names are the literal params[:x] of the action, in order, each once" do
  dir = posts_dir("  def index\n    # params[:no]\n    a = params[:from] || params[:to] || \"\#{params[:order]} params[:text]\"\n" \
                  "    b = params[:from]\n    c = page(params.page_number)\n    d = params[key]\n    e = other.params[:no]\n" \
                  "    params[:set] = 1 if params[:post_id] == \"1\"\n    helper\n  end\n\n  def helper = params[:hidden]")
  assert_equal ["from", "to", "order", "page", "post_id"], permits_queries(dir, "PostsController", "index")
  assert_equal ["from", "to", "order", "page"], permits_queries(dir, "PostsController", "index", ["post_id"])
end

test "the example applications' controllers" do
  blog = "examples/blog/app/controllers"
  assert_equal "article: title body @app/controllers/articles_controller.rb:113", permits_read(blog, "ArticlesController", "create")
  assert_equal "article: title body @app/controllers/articles_controller.rb:113", permits_read(blog, "ArticlesController", "update")
  assert_equal ["from", "to", "order"], permits_queries(blog, "ArticlesController", "index")
  assert_equal "comment: commenter body @app/controllers/comments_controller.rb:58", permits_read(blog, "CommentsController", "create")
  assert_equal ":  @app/controllers/comments_controller.rb:39", permits_read(blog, "CommentsController", "destroy")
  msg = permits_refusal(blog, "SetupController", "create")
  assert_includes msg, "app/controllers/setup_controller.rb:40: gen reads permit only as"
  chat = "examples/chat/app/controllers"
  assert_equal "room: name kind user_ids[] @app/controllers/rooms_controller.rb:99", permits_read(chat, "RoomsController", "create")
  assert_equal "room: name kind user_ids[] @app/controllers/rooms_controller.rb:99", permits_read(chat, "RoomsController", "update")
  assert_equal ":  @app/controllers/rooms_controller.rb:81", permits_read(chat, "RoomsController", "destroy")
  assert_equal "message: body @app/controllers/messages_controller.rb:21", permits_read(chat, "MessagesController", "create")
  assert_equal "user: name webhook_url @app/controllers/admin/bots_controller.rb:14",
               permits_read(chat, "Admin::BotsController", "create")
end

Cybertrain::Test.run!
