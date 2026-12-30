require "tmpdir"
require "cybertrain/cli"
require "cybertrain/test"
require_relative "support/authenticated_app"
require_relative "support/file_tree"

TMP = Dir.mktmpdir("cybertrain-cli-scaffold")
Dir.chdir(TMP)

# Test.run! exits the process, so the temp tree is removed at exit.
at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

ENV["CYBERTRAIN_TIMESTAMP"] = "20260925120000"
Cybertrain::CLI::NewApp.create("blog", "{ path = \"../cybertrain\" }")

def read(path)
  File.read(path)
end

def migration_versions
  Dir.children("blog/db/migrate").select { |f| f.end_with?(".rb") }.map { |f| f.split("_")[0] }.sort
end

def rejected(args)
  status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "tag"] + args) }
  assert(status == 1, "accepted: #{args.join(" ")}")
  refute File.exist?("blog/app/models/tag.rb"), args.join(" ")
  refute File.exist?("blog/app/views/tags"), args.join(" ")
  assert(migration_versions.size == 4, "wrote a migration: #{args.join(" ")}")
end

POST_FILES = [
  "db/migrate/20260925120000_create_posts.rb",
  "app/models/post.rb",
  "test/models/post_test.rb",
  "test/fixtures/posts.yml",
  "app/controllers/posts_controller.rb",
  "app/views/posts/index.html.erb",
  "app/views/posts/show.html.erb",
  "app/views/posts/new.html.erb",
  "app/views/posts/edit.html.erb",
  "app/views/posts/_form.html.erb",
  "test/controllers/posts_controller_test.rb"
]

test "scaffold writes the migration, model, controller and views, with fixtures and tests" do
  created = Cybertrain::CLI::Scaffold.generate("blog", "post", ["title:string", "body:text"])
  assert_equal POST_FILES, created
  POST_FILES.each { |f| assert(File.exist?("blog/#{f}"), "missing #{f}") }
end

test "the migration creates the table with its columns and timestamps" do
  assert_equal <<~RUBY, read("blog/db/migrate/20260925120000_create_posts.rb")
    class CreatePosts < Cybertrain::Migration::Base
      def change
        create_table "posts" do |t|
          t.string "title"
          t.text "body"
          t.timestamps
        end
      end
    end
  RUBY
end

test "scaffold writes fixtures, a model test and a controller test" do
  assert_equal <<~YAML, read("blog/test/fixtures/posts.yml")
    # The rows every test starts with: `cybertrain test` loads every file of
    # test/fixtures/ before each test, and posts(:one) answers the first.

    one:
      title: MyString
      body: MyText

    two:
      title: MyString
      body: MyText
  YAML
  assert_equal <<~RUBY, read("blog/test/models/post_test.rb")
    require "test_helper"

    class PostTest < ActiveSupport::TestCase
      test "the fixture is valid" do
        assert posts(:one).valid?
      end
    end
  RUBY
  # Rails' scaffold test: one request per action (index, new, create,
  # show, edit, update, destroy) on the fixture row one.
  assert_equal <<~RUBY, read("blog/test/controllers/posts_controller_test.rb")
    require "test_helper"

    class PostsControllerTest < ActionDispatch::IntegrationTest
      setup do
        @post = posts(:one)
      end

      test "should get index" do
        get posts_url
        assert_response :success
      end

      test "should get new" do
        get new_post_url
        assert_response :success
      end

      test "should create post" do
        assert_difference(-> { Post.count }, 1) do
          post posts_url, params: { post: { body: @post.body, title: @post.title } }
        end

        assert_redirected_to post_url(Post.last)
      end

      test "should show post" do
        get post_url(@post)
        assert_response :success
      end

      test "should get edit" do
        get edit_post_url(@post)
        assert_response :success
      end

      test "should update post" do
        patch post_url(@post), params: { post: { body: @post.body, title: @post.title } }
        assert_redirected_to post_url(@post)
      end

      test "should destroy post" do
        assert_difference(-> { Post.count }, -1) do
          delete post_url(@post)
        end

        assert_redirected_to posts_url
      end
    end
  RUBY
end

test "no generator writes test/support/app_test.rb" do
  refute File.exist?("blog/test/support/app_test.rb")
end

test "in an application with authentication the controller test signs in" do
  Cybertrain::CLI::NewApp.create("signs", "{ path = \"../cybertrain\" }")
  refute Cybertrain::CLI::Templates.signs_in_tests?("signs")
  Cybertrain::CLI::Scaffold.generate("signs", "product", ["name:string"])
  setup = "  setup do\n    @product = products(:one)\n  end\n"
  assert_includes read("signs/test/controllers/products_controller_test.rb"), setup
  AuthenticatedApp.add("signs", false)
  assert Cybertrain::CLI::Templates.signs_in_tests?("signs")
  Cybertrain::CLI::Scaffold.generate("signs", "order", ["total:integer"])
  assert_includes read("signs/test/controllers/orders_controller_test.rb"),
                  "  setup do\n    sign_in_as users(:one)\n    @order = orders(:one)\n  end\n"
  # The line by which `generate authentication` finds the setup of a test
  # written before it.
  assert Cybertrain::CLI::Templates.scaffold_setup_line?("    @product = products(:one)")
  refute Cybertrain::CLI::Templates.scaffold_setup_line?("    @product = products(:two)")
  refute Cybertrain::CLI::Templates.scaffold_setup_line?("    @a b = products(:one)")
  refute Cybertrain::CLI::Templates.scaffold_setup_line?("    sign_in_as users(:one)")
end

# A model named user does not make an application one with authentication:
# only the authentication's test helper does.
test "a user scaffold without authentication signs nobody in" do
  Cybertrain::CLI::NewApp.create("ownusers", "{ path = \"../cybertrain\" }")
  Cybertrain::CLI::Scaffold.generate("ownusers", "user", ["name:string"])
  assert File.exist?("ownusers/app/models/user.rb")
  refute Cybertrain::CLI::Templates.signs_in_tests?("ownusers")
  assert_includes read("ownusers/test/controllers/users_controller_test.rb"), "  setup do\n    @user = users(:one)\n  end\n"
  Cybertrain::CLI::Scaffold.generate("ownusers", "post", ["title:string"])
  assert read("ownusers/test/controllers/posts_controller_test.rb").index("sign_in_as").nil?
  Cybertrain::CLI::Attachment.generate("ownusers", "post", "cover", false)
  spec = read("ownusers/test/integration/post_cover_attachment_test.rb")
  assert spec.index("sign_in_as").nil?
  assert spec.index("/session").nil?
end

test "the model validates presence of the first string field" do
  model = read("blog/app/models/post.rb")
  assert_includes model, "class Post < ApplicationRecord\n"
  assert_includes model, "  validates :title, presence: true\n"
end

test "the controller follows the Rails scaffold shape" do
  assert_equal <<~RUBY, read("blog/app/controllers/posts_controller.rb")
    class PostsController < ApplicationController
      before_action :set_post, only: [:show, :edit, :update, :destroy]

      # GET /posts
      def index
        @posts = Post.all.to_a
      end

      # GET /posts/1
      def show
      end

      # GET /posts/new
      def new
        @post = Post.new
      end

      # GET /posts/1/edit
      def edit
      end

      # POST /posts
      def create
        @post = Post.new(post_params)
        if @post.save
          redirect_to @post, notice: "Post was successfully created."
        else
          render :new, status: :unprocessable_content
        end
      end

      # PATCH/PUT /posts/1
      def update
        if @post.update(post_params)
          redirect_to @post, notice: "Post was successfully updated.", status: :see_other
        else
          render :edit, status: :unprocessable_content
        end
      end

      # DELETE /posts/1
      def destroy
        @post.destroy
        redirect_to posts_path, notice: "Post was successfully destroyed.", status: :see_other
      end

      private

      def set_post
        @post = Post.find(params.expect(:id))
      end

      def post_params
        params.expect(post: [:title, :body])
      end
    end
  RUBY
end

test "the views use the template subset and the form builder" do
  index = read("blog/app/views/posts/index.html.erb")
  assert_includes index, "<% @posts.each do |post| %>"
  assert_includes index, "<%= post.title %>"
  assert_includes index, "<%= link_to \"Show\", post_path(post) %>"
  assert_includes index, "<%= link_to \"New post\", new_post_path %>"
  show = read("blog/app/views/posts/show.html.erb")
  assert_includes show, "<%= @post.body %>"
  assert_includes show, "<%= link_to \"Edit this post\", edit_post_path(@post) %>"
  assert_includes show, "<%= button_to \"Destroy this post\", post_path(@post), method: :delete %>"
  assert_includes read("blog/app/views/posts/new.html.erb"), "<%= render \"form\", post: @post %>"
  assert_includes read("blog/app/views/posts/edit.html.erb"), "<%= render \"form\", post: @post %>"
  form = read("blog/app/views/posts/_form.html.erb")
  assert form.start_with?("<%# locals: (post:) %>\n"), "form must declare its strict locals"
  assert_includes form, "<%= form_with(model: post) do |f| %>"
  assert_includes form, "<% if post.errors.any? %>"
  assert_includes form, "<% post.errors.full_messages.each do |message| %>"
  assert_includes form, "<%= f.label :title %>"
  assert_includes form, "<%= f.text_field :title %>"
  assert_includes form, "<%= f.text_area :body %>"
  assert_includes form, "<%= f.submit %>"
end

test "a references field becomes t.references, a post_id input and a permitted param" do
  status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "comment", "commenter:string", "body:text", "post:references"]) }
  assert_equal 0, status
  # Same CYBERTRAIN_TIMESTAMP as posts: the version is bumped past the
  # largest one in db/migrate so it stays unique and sorts after posts.
  refute File.exist?("blog/db/migrate/20260925120000_create_comments.rb")
  assert_equal <<~RUBY, read("blog/db/migrate/20260925120001_create_comments.rb")
    class CreateComments < Cybertrain::Migration::Base
      def change
        create_table "comments" do |t|
          t.string "commenter"
          t.text "body"
          t.references :post
          t.timestamps
        end
      end
    end
  RUBY
  controller = read("blog/app/controllers/comments_controller.rb")
  assert_includes controller, "params.expect(comment: [:commenter, :body, :post_id])"
  assert_includes controller, "before_action :set_comment, only: [:show, :edit, :update, :destroy]"
  assert_includes read("blog/app/models/comment.rb"), "validates :commenter, presence: true"
  # Rails' model generator: belongs_to for a references field, which the
  # fixture's `post: one` (the parent's row one) needs.
  assert_includes read("blog/app/models/comment.rb"), "class Comment < ApplicationRecord\n  belongs_to :post\n  validates :commenter, presence: true\n"
  assert_equal "  commenter: MyString\n  body: MyText\n  post: one\n", read("blog/test/fixtures/comments.yml").split("one:\n")[1].split("\ntwo:")[0]
  assert_includes read("blog/test/controllers/comments_controller_test.rb"),
                  "params: { comment: { body: @comment.body, commenter: @comment.commenter, post_id: @comment.post_id } }"
  assert_includes read("blog/app/views/comments/_form.html.erb"), "<%= f.text_field :post_id %>"
  assert_includes read("blog/app/views/comments/show.html.erb"), "<%= @comment.post_id %>"
end

test "other field types map to their form inputs" do
  Cybertrain::CLI::Scaffold.generate("blog", "Product", ["name", "price:float", "stock:integer", "active:boolean", "released_on:date"])
  form = read("blog/app/views/products/_form.html.erb")
  assert_includes form, "<%= f.text_field :name %>"
  assert_includes form, "<%= f.number_field :price %>"
  assert_includes form, "<%= f.number_field :stock %>"
  assert_includes form, "<%= f.check_box :active %>"
  assert_includes form, "<%= f.text_field :released_on %>"
  assert_includes read("blog/db/migrate/20260925120002_create_products.rb"), "      t.boolean \"active\"\n"
  assert_includes read("blog/app/controllers/products_controller.rb"), "class ProductsController < ApplicationController"
  # A typed sample per column, as Rails' scaffold writes them.
  assert_includes read("blog/test/fixtures/products.yml"),
                  "one:\n  name: MyString\n  price: 1.5\n  stock: 1\n  active: false\n  released_on: 2026-11-11\n"
end

test "routes are inserted once, even when the scaffold runs twice" do
  again = Cybertrain::CLI::Scaffold.generate("blog", "post", ["title:string", "body:text"])
  assert_equal [], again
  assert_equal <<~RUBY, read("blog/config/routes.rb")
    Rails.application.routes.draw do
      resources :products
      resources :comments
      resources :posts
      # jobs_page "/admin/jobs", before_action: :require_admin
    end
  RUBY
end

test "an existing file is never overwritten" do
  File.write("blog/app/models/post.rb", "class Post\n  # edited\nend\n")
  Cybertrain::CLI::Scaffold.generate("blog", "post", ["title:string"])
  assert_equal "class Post\n  # edited\nend\n", read("blog/app/models/post.rb")
end

test "a model without string fields gets no validation" do
  Cybertrain::CLI::Scaffold.generate("blog", "counter", ["value:integer"])
  refute read("blog/app/models/counter.rb").include?("validates")
end

test "migration versions stay unique and increasing" do
  assert_equal ["20260925120000", "20260925120001", "20260925120002", "20260925120003"], migration_versions
  # A stamp later than every existing version is used as is.
  assert_equal "20270101000000", Cybertrain::CLI::Scaffold.next_version("blog", "20270101000000")
  # One equal to or earlier than the largest becomes largest + 1.
  assert_equal "20260925120004", Cybertrain::CLI::Scaffold.next_version("blog", "20260925120003")
  assert_equal "20260925120004", Cybertrain::CLI::Scaffold.next_version("blog", "20200101000000")
end

test "bad input is rejected before anything is written" do
  rejected(["name:strang"])
  rejected(["name:string", "name:text"])
  rejected(["post:references", "post_id:integer"])
  rejected(["id:integer"])
  rejected(["created_at:datetime"])
  rejected(["updated_at"])
  rejected(["class:string"])
  rejected(["end"])
  rejected(["self:text"])
  # A keyword as a references name is caught by the reader check (the column
  # would be end_id, which is no keyword); a keyword with a bad type reports
  # the type.
  rejected(["end:references"])
  rejected(["class:bogus"])
  # Names the generated model cannot host (Cybertrain::Ident, the generator's
  # own rule): refused here, not by the later `spin run gen`.
  rejected(["errors:string"])
  rejected(["save:text"])
  rejected(["attributes:string"])
  rejected(["hash:integer"])
  # A references field also defines a reader (def errors), so the same rule
  # applies to the field name, not only to the errors_id column.
  rejected(["errors:references"])
  rejected(["hash:references"])
  rejected(["a:string:index"])
  rejected(["a:string:"])
  rejected(["Title:string"])
  status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "class", "name:string"]) }
  assert_equal 1, status
  refute File.exist?("blog/app/models/class.rb")
  # A resource's singular is the belongs_to reader on the models that
  # reference it (`hash:references` -> Thing#hash would shadow Object#hash),
  # so it answers to the same rules as a column. The plural (the has_many
  # reader) is the generator's business: it renames, never refuses.
  status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "Hash", "post:references"]) }
  assert_equal 1, status
  refute File.exist?("blog/app/models/hash.rb")
  status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "raise", "name:string"]) }
  assert_equal 1, status
  refute File.exist?("blog/app/models/raise.rb")
  # Object methods the generator only notes (`display`, `tap`) are not
  # refused: see "a name that shadows an Object method is accepted with a
  # note" below.
  assert_equal 4, migration_versions.size
  # TMP itself is not an app: it has no config/routes.rb.
  assert_equal 1, Cybertrain::CLI.run(["generate", "scaffold", "tag", "name:string"])
  assert_equal 1, Cybertrain::CLI.run(["generate", "scaffold"])
  assert_equal 1, Cybertrain::CLI.run(["generate", "model", "tag"])
end

test "a routes file without the draw line is rejected before anything is written" do
  Cybertrain::CLI::NewApp.create("broken", "{ path = \"../cybertrain\" }")
  File.write("broken/config/routes.rb", "# routes go here\n")
  status = Dir.chdir("broken") { Cybertrain::CLI.run(["generate", "scaffold", "tag", "name:string"]) }
  assert_equal 1, status
  assert_equal ["db/migrate/.keep"].size, Dir.children("broken/db/migrate").size
  refute File.exist?("broken/app/models/tag.rb")
  refute File.exist?("broken/app/controllers/tags_controller.rb")
  refute File.exist?("broken/app/views/tags")
end

test "a routes file drawn as Rails draws it takes the scaffold's line" do
  Cybertrain::CLI::NewApp.create("railsy", "{ path = \"../cybertrain\" }")
  File.write("railsy/config/routes.rb", "Rails.application.routes.draw do\n  root \"home#index\"\nend\n")
  Cybertrain::CLI::Scaffold.generate("railsy", "tag", ["name:string"])
  assert_equal "Rails.application.routes.draw do\n  resources :tags\n  root \"home#index\"\nend\n",
               read("railsy/config/routes.rb")
end

test "a name that is its own plural links and redirects to <plural>_index_path" do
  Cybertrain::CLI::Scaffold.generate("blog", "sheep", ["name:string"])
  controller = read("blog/app/controllers/sheep_controller.rb")
  assert_includes controller, "class SheepController < ApplicationController"
  assert_includes controller, "redirect_to sheep_index_path, notice: \"Sheep was successfully destroyed.\", status: :see_other"
  assert_includes controller, "redirect_to @sheep, notice: \"Sheep was successfully created.\""
  ["show", "new", "edit"].each do |view|
    assert_includes read("blog/app/views/sheep/#{view}.html.erb"), "sheep_index_path"
  end
  assert_includes read("blog/config/routes.rb"), "resources :sheep"
end

# The policy is the generator's: refuse what it would RENAME (keywords and
# Ident::RESERVED_COLUMN_NAMES, whose renamed reader the scaffold's views and
# controller could not call), accept what it only annotates.
test "the scaffold refuses a keyword or reserved name with its own message" do
  refuse = lambda do |name, what|
    assert_raises("InvalidArgument") { Cybertrain::CLI::Scaffold.refuse_unusable!(name, what) }
  end
  assert_equal "'class' is a Ruby keyword and cannot name a field", refuse.call("class", "field")
  assert_equal "'end' is a Ruby keyword and cannot name a reference", refuse.call("end", "reference")
  assert_equal "'errors' would shadow a method of the generated model (Cybertrain::Model); pick another field", refuse.call("errors", "field")
  assert_equal "'hash' would shadow a method of the generated model (Cybertrain::Model); pick another resource", refuse.call("hash", "resource")
  # Hooks Ruby calls with an argument (dup, `def record.x`) are reserved too.
  assert_equal "'initialize_copy' would shadow a method of the generated model (Cybertrain::Model); pick another field", refuse.call("initialize_copy", "field")
  assert_equal "'singleton_method_added' would shadow a method of the generated model (Cybertrain::Model); pick another field", refuse.call("singleton_method_added", "field")
  # A name framework methods of different types share is not a Model method:
  # its own message names them.
  assert_equal "'handle' names framework methods that answer different types (Cybertrain::ErrorReporter#handle " \
               "(its block's value), Cybertrain::Server#handle (a Response) and the jobs subsystem's handle (nil)), and a " \
               "model reader of that name would be one more; pick another field", refuse.call("handle", "field")
  # Ident answers no "shadowing" reason any more.
  assert_equal "", Cybertrain::Ident.unusable_reason("method")
  assert_equal "", Cybertrain::Ident.unusable_reason("display")
  assert Cybertrain::Ident.shadowing_column?("method")
  assert_nil Cybertrain::CLI::Scaffold.refuse_unusable!("method", "field")
end

test "a name that shadows an Object method is accepted with a note" do
  status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "payment", "method:string", "amount:integer", "tap:references"]) }
  assert_equal 0, status
  assert File.exist?("blog/app/models/payment.rb")
  controller = read("blog/app/controllers/payments_controller.rb")
  assert_includes controller, "params.expect(payment: [:method, :amount, :tap_id])"
  assert_includes read("blog/app/views/payments/_form.html.erb"), "<%= f.text_field :method %>"
  assert_includes read("blog/app/views/payments/show.html.erb"), "<%= @payment.method %>"
  assert_includes read("blog/db/migrate/20260925120005_create_payments.rb"), "      t.string \"method\"\n"
  res = Cybertrain::CLI::Resource.new("payment", [Cybertrain::CLI::Field.parse("method:string"), Cybertrain::CLI::Field.parse("amount:integer"), Cybertrain::CLI::Field.parse("tap:references")])
  assert_equal [
    "note: 'method' shadows Object#method on the generated model; call it as payment.method",
    "note: 'tap' shadows Object#tap on the generated model; call it as payment.tap"
  ], Cybertrain::CLI::Scaffold.shadow_notes(res)
  # The resource singular is the belongs_to reader on the models that
  # reference it.
  status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "displays", "name:string"]) }
  assert_equal 0, status
  assert File.exist?("blog/app/models/display.rb")
  notes = Cybertrain::CLI::Scaffold.shadow_notes(Cybertrain::CLI::Resource.new("displays", [Cybertrain::CLI::Field.parse("name:string")]))
  assert_equal ["note: 'display' shadows Object#display on a model that references displays (belongs_to reader); call it as record.display"], notes
  # No shadowing name, no note.
  assert_equal [], Cybertrain::CLI::Scaffold.shadow_notes(Cybertrain::CLI::Resource.new("post", [Cybertrain::CLI::Field.parse("title")]))
end

test "a datetime field's fixture value, and an attachment field has none" do
  Cybertrain::CLI::Scaffold.generate("blog", "event", ["starts_at:datetime", "poster:attachment"])
  fixtures = read("blog/test/fixtures/events.yml")
  assert_includes fixtures, "one:\n  starts_at: 2026-11-11 12:00:00\n\ntwo:\n  starts_at: 2026-11-11 12:00:00\n"
  refute fixtures.include?("poster"), fixtures
  # The file is never a param: the create test sends the other columns,
  # each as the record's reader answers it (a Time here, which the
  # integration test's request sends in the form the model's cast reads
  # back: Cybertrain::Test.flatten_params, test/test_integration.rb).
  assert_includes read("blog/test/controllers/events_controller_test.rb"), "params: { event: { starts_at: @event.starts_at } }"
  assert File.exist?("blog/test/integration/event_poster_attachment_test.rb")
end

# Rails writes params.fetch(:widget, {}) for a scaffold with no fields: the
# test's params: { widget: {} } sends no widget[...] key, and require would
# answer 400.
test "a scaffold with no fields reads its params with nested, so its tests can create and update" do
  Cybertrain::CLI::Scaffold.generate("blog", "widget", [])
  assert_includes read("blog/app/controllers/widgets_controller.rb"), "    params.nested(:widget).permit()\n"
  test_source = read("blog/test/controllers/widgets_controller_test.rb")
  assert_includes test_source, "post widgets_url, params: { widget: {} }\n"
  assert_includes test_source, "patch widget_url(@widget), params: { widget: {} }\n"
  assert_equal "# The rows every test starts with: `cybertrain test` loads every file of\n" \
               "# test/fixtures/ before each test, and widgets(:one) answers the first.\n\none:\n\ntwo:\n",
               read("blog/test/fixtures/widgets.yml")
end

# Every test is compiled into one program: a scaffold whose test class is
# already another file's (`cybertrain new`'s HealthTest) is refused before
# anything is written, instead of stopping gen afterwards.
test "a scaffold whose test class another test file defines is refused" do
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Scaffold.generate("blog", "health", ["status:string"]) }
  assert_equal "test/integration/health_test.rb already defines HealthTest, the class of test/models/health_test.rb: " \
               "every test runs in one program, so pick another name for the scaffold, or rename that test class", message
  refute File.exist?("blog/app/models/health.rb")
  refute File.exist?("blog/test/models/health_test.rb")
  File.write("blog/test/integration/doors_test.rb", "class DoorsControllerTest < ActionDispatch::IntegrationTest\nend\n")
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Scaffold.generate("blog", "door", ["name:string"]) }
  assert_includes message, "test/integration/doors_test.rb already defines DoorsControllerTest, the class of test/controllers/doors_controller_test.rb"
  File.delete("blog/test/integration/doors_test.rb")
  # Running a scaffold again is not a clash with its own files.
  Cybertrain::CLI::Scaffold.generate("blog", "widget", [])
end

test "an attachment field expands to five columns and is not a column itself" do
  field = Cybertrain::CLI::Field.parse("cover:attachment")
  assert field.attachment?
  assert_equal ["cover_key", "cover_filename", "cover_content_type", "cover_byte_size", "cover_checksum"], field.expanded_columns
  assert_equal "t.string \"cover_key\", null: false, default: \"''\"", field.migration_lines[0]
  assert_equal "t.integer \"cover_byte_size\", null: false, default: \"0\"", field.migration_lines[3]
  assert_equal "file_field", field.form_input
  assert_equal ["title"], Cybertrain::CLI::Field.parse("title:string").expanded_columns
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("cover:blob") }
  assert_includes message, "references, attachment)"
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("update:attachment") }
  assert_includes message, "'update' would shadow a method of the generated model"
end

# A field named like a framework method with one fixed return type
# (Ident::FRAMEWORK_METHOD_TYPES: request_id, release) is refused when its
# reader would answer another type, before anything is written, as gen would
# refuse the schema afterwards; a string or text field of that name is
# accepted. The message names the field, its type, the method and its type.
test "a field named like a framework method must answer that method's type" do
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("request_id:integer") }
  assert_equal "'request_id:integer' would give the model a reader request_id answering Integer or nil, but the " \
               "framework's Cybertrain::Request#request_id answers String, and one method name answers one type " \
               "in the program; pick another field name, or make it a string or text field", message
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("release:boolean") }
  assert_equal "'release:boolean' would give the model a reader release answering true or false or nil, but the " \
               "framework's Cybertrain::Config#release answers String, and one method name answers one type " \
               "in the program; pick another field name, or make it a string or text field", message
  assert_includes assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("release:datetime") }, "answering Time or nil,"
  assert_includes assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("release:date") }, "answering Date or nil,"
  assert_includes assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("request_id:float") }, "answering Float or nil,"
  # A reference whose foreign key column is such a name.
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("request:references") }
  assert_equal "'request:references' adds the column request_id, an Integer, but the framework's " \
               "Cybertrain::Request#request_id answers String, and one method name answers one type in the program; " \
               "name the reference differently: the scaffold cannot point another name at requests, so add an " \
               "integer field such as source_request_id:integer and write the foreign key and belongs_to " \
               ":source_request, class_name: \"Request\", foreign_key: :source_request_id by hand", message
  # Accepted: a string or text field reads as a String (or nil).
  ["request_id:string", "request_id:text", "release:string", "release:text", "request_id", "release"].each do |arg|
    assert_equal arg.split(":")[0], Cybertrain::CLI::Field.parse(arg).column_name
  end
  # The reader position: a reference named release or request_id has the
  # column release_id / request_id_id and the belongs_to reader release /
  # request_id, which answers a record: refused too.
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("release:references") }
  assert_equal "'release:references' would give the model a belongs_to reader release answering a record, " \
               "but the framework's Cybertrain::Config#release answers String, and one method name answers one " \
               "type in the program; name the reference differently", message
  message = assert_raises("InvalidArgument") { Cybertrain::CLI::Field.parse("request_id:references") }
  assert_includes message, "'request_id:references' would give the model a belongs_to reader request_id answering a record"
  # Nothing is written when a field is refused: no files, no route.
  routes = read("blog/config/routes.rb")
  versions = migration_versions.size
  ["request_id:integer", "request:references", "release:boolean"].each do |arg|
    status = Dir.chdir("blog") { Cybertrain::CLI.run(["generate", "scaffold", "audit_entry", "note:string", arg]) }
    assert_equal 1, status
    refute File.exist?("blog/app/models/audit_entry.rb")
    refute File.exist?("blog/app/views/audit_entries")
    assert_equal versions, migration_versions.size
    assert_equal routes, read("blog/config/routes.rb")
  end
  # A compatible field generates as usual.
  created = Cybertrain::CLI::Scaffold.generate("blog", "audit_entry", ["request_id:string", "release:text"])
  assert_includes created, "app/models/audit_entry.rb"
  assert_includes read("blog/" + created[0]), "t.string \"request_id\""
  assert_includes read("blog/" + created[0]), "t.text \"release\""
end

test "the migration timestamp comes from the clock without CYBERTRAIN_TIMESTAMP" do
  assert_equal "20260925120000", Cybertrain::CLI::Scaffold.timestamp
  ENV.delete("CYBERTRAIN_TIMESTAMP")
  stamp = Cybertrain::CLI::Scaffold.timestamp
  assert_equal 14, stamp.size
  refute stamp == "20260925120000"
end

Cybertrain::Test.run!
