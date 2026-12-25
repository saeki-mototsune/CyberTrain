require "tmpdir"
require "cybertrain/test"
require "cybertrain/schema"
require "cybertrain/router"
require "cybertrain/generator"
require_relative "fixtures/gen_agent/db/schema"

# gen/agent.rb (Gen::AgentEmitter): the whole file against the checked-in one
# of test/fixtures/gen_agent, which test/agent_schema.rb compiles, and what
# gen refuses. Runs on a copy of the fixture. Text only (no database):
# CRuby-portable.

FIXTURE = "test/fixtures/gen_agent"
ROOT = Dir.mktmpdir("cybertrain-gen-agent")
NO_TOKENS = "config/routes.rb: agent: needs access tokens; run cybertrain generate agent_tokens"

def copy_tree(from, to)
  Dir.mkdir(to) unless File.directory?(to)
  Dir.children(from).each do |name|
    if File.directory?("#{from}/#{name}")
      copy_tree("#{from}/#{name}", "#{to}/#{name}")
    else
      File.write("#{to}/#{name}", File.read("#{from}/#{name}"))
    end
  end
  nil
end

def remove_tree(dir)
  Dir.children(dir).each do |name|
    path = "#{dir}/#{name}"
    File.directory?(path) ? remove_tree(path) : File.delete(path)
  end
  Dir.rmdir(dir)
  nil
end

copy_tree("#{FIXTURE}/app", "#{ROOT}/app")
at_exit { remove_tree(ROOT) }

# config/routes.rb of the fixture, restated (require_relative runs it once).
def draw_fixture_routes
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :articles, agent: true do |articles|
      articles.resources :comments, only: [:create, :destroy], agent: [:create]
    end
    resources :events, only: [:index, :create, :update, :destroy], agent: [:create, :update, :destroy]
    resource :profile, only: [:show, :update], agent: true
    namespace :admin do |admin|
      admin.resources :articles, only: [:index, :destroy], agent: true
    end
    resources :notes, only: [:index]
    resources :tickets, only: [:create, :update], agent: true
    resources :memos, only: [:create, :update], agent: true
    resources :visits, only: [:create, :update], agent: true
  end
end

def draw_plain_routes
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :notes, only: [:index] }
end

def run_gen(args = [""])
  Cybertrain::Gen::Runner.run(ROOT, args.reject { |arg| arg == "" })
end

def generated(name) = File.read("#{ROOT}/gen/#{name}")

# gen/agent.rb for the routes drawn and one controller's source.
def emitted_for(source)
  dir = "#{ROOT}/items/app/controllers"
  ["#{ROOT}/items", "#{ROOT}/items/app", dir].each { |d| Dir.mkdir(d) unless File.directory?(d) }
  File.write("#{dir}/items_controller.rb", source)
  models = Array.new(0) { Cybertrain::Gen::ValidatedModel.placeholder }
  Cybertrain::Gen::AgentEmitter.emit(Cybertrain::Routes.specs, Cybertrain::Gen::ControllerScan.scan_dir(dir),
                                     Cybertrain::Gen::ConcernScan.scan_dir(dir), models)
end

test "gen writes gen/agent.rb and lists it in gen/app.rb" do
  draw_fixture_routes
  assert_equal 0, run_gen
  assert_equal File.read("#{FIXTURE}/gen/agent.rb"), generated("agent.rb")
  Dir.children("#{FIXTURE}/gen/models").sort.each do |name|
    assert_equal File.read("#{FIXTURE}/gen/models/#{name}"), generated("models/#{name}")
  end
  app = generated("app.rb")
  assert_includes app, "require \"cybertrain/agent\"\n"
  assert app.end_with?("require_relative \"concerns\"\nrequire_relative \"agent\"\n"), app
end

test "--check passes on the fresh tree and finds an edited gen/agent.rb" do
  draw_fixture_routes
  assert_equal 0, run_gen(["--check"])
  File.write("#{ROOT}/gen/agent.rb", "#{generated("agent.rb")}# edited\n")
  assert_equal 1, run_gen(["--check"])
  assert_equal 0, run_gen
  assert_equal File.read("#{FIXTURE}/gen/agent.rb"), generated("agent.rb")
end

test "without an agent route gen/agent.rb goes, and gen/app.rb has no line of it" do
  draw_plain_routes
  assert_equal 1, run_gen(["--check"])
  assert File.exist?("#{ROOT}/gen/agent.rb")
  assert_equal 0, run_gen
  assert !File.exist?("#{ROOT}/gen/agent.rb")
  assert !generated("app.rb").include?("agent\""), generated("app.rb")
  assert_equal 0, run_gen(["--check"])
end

test "a gen/agent.rb gen did not write stays" do
  draw_plain_routes
  File.write("#{ROOT}/gen/agent.rb", "# mine\n")
  assert_equal 0, run_gen
  assert_equal "# mine\n", generated("agent.rb")
  File.delete("#{ROOT}/gen/agent.rb")
end

test "an agent route without the tokens' models is refused, nothing written" do
  draw_fixture_routes
  before = generated("app.rb")
  ["agent_token.rb", "agent_event.rb"].each do |file|
    path = "#{ROOT}/app/models/#{file}"
    source = File.read(path)
    File.delete(path)
    assert_equal NO_TOKENS, Cybertrain::Gen::AgentEmitter.refusal(ROOT)
    assert_equal 1, run_gen
    assert_equal before, generated("app.rb")
    assert !File.exist?("#{ROOT}/gen/agent.rb")
    File.write(path, source)
  end
  assert_equal "", Cybertrain::Gen::AgentEmitter.refusal(ROOT)
  # Without an agent route the models are not asked for.
  draw_plain_routes
  assert_equal "", Cybertrain::Gen::AgentEmitter.refusal("#{ROOT}/nowhere")
end

test "a permitted name the path has too is refused" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw do
    resources :lists, only: [] do |lists|
      lists.resources :items, only: [:create], agent: true
    end
  end
  source = "class ItemsController < ApplicationController\n" \
           "  def create\n" \
           "    @item = Item.new(params.require(:item).permit(:title, :list_id))\n" \
           "  end\n" \
           "end\n"
  message = assert_raises(ArgumentError) { emitted_for(source) }
  assert_equal "items/app/controllers/items_controller.rb:3: create of ItemsController permits :list_id, which " \
               "/lists/:list_id/items takes from the path; a tool (agent:) has one argument of a name, so leave it " \
               "out of the permit", message
end

test "a permit gen cannot read stops it only where the action is open" do
  source = "class ItemsController < ApplicationController\n" \
           "  def create\n" \
           "    @item = Item.new(params.require(:item).permit(*names))\n" \
           "  end\n" \
           "\n" \
           "  def show\n" \
           "    head 200\n" \
           "  end\n" \
           "end\n"
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :items, only: [:show, :create], agent: [:show] }
  assert_includes emitted_for(source), "\"items_get\""
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :items, only: [:show, :create], agent: true }
  assert_raises(ArgumentError) { emitted_for(source) }
end

# The lines of one tool's method in gen/agent.rb.
def tool_text(name)
  text = generated("agent.rb")
  from = text.index("\"#{name}\"").to_i
  rest = text[from, text.size - from].to_s
  rest[0, rest.index("\n    end\n").to_i].to_s
end

test "ids of a has_many are an argument only where the model has their writer" do
  path = "#{ROOT}/app/models/ticket.rb"
  source = File.read(path)
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :tickets, only: [:create], agent: true }
  assert_equal 0, run_gen
  # gen writes tag_ids=, of a has_many through:, and no parcel_ids=.
  assert_includes tool_text("tickets_create"), "Field.list_field(\"tag_ids\", :integer)"
  assert !tool_text("tickets_create").include?("parcel_ids")
  File.write(path, source.sub("enum :stage,", "def parcel_ids=(ids)\n    @wanted = ids\n  end\n\n  enum :stage,"))
  assert_equal 0, run_gen
  assert_includes tool_text("tickets_create"), "Field.list_field(\"parcel_ids\", :integer)"
  ["attr_writer :parcel_ids", "attr_accessor(:wanted,\n                :parcel_ids) # of the form"].each do |line|
    File.write(path, source.sub("enum :stage,", "#{line}\n\n  enum :stage,"))
    assert_equal 0, run_gen
    assert_includes tool_text("tickets_create"), "Field.list_field(\"parcel_ids\", :integer)"
  end
  File.write(path, source.sub("enum :stage,", "attr_reader :parcel_ids\n\n  enum :stage,"))
  assert_equal 0, run_gen
  assert !tool_text("tickets_create").include?("parcel_ids")
  File.write(path, source)
end

test "an update deletes rows of its associations only with the delete opened too" do
  path = "#{ROOT}/app/models/ticket.rb"
  source = File.read(path)
  File.write(path, source.sub("enum :stage,", "def parcel_ids=(ids)\n    @wanted = ids\n  end\n\n  enum :stage,"))
  destroy = "Field.scalar_field(\"_destroy\", :boolean, false, nil)"
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :tickets, only: [:create, :update, :destroy], agent: [:create, :update, :destroy] }
  assert_equal 0, run_gen
  text = tool_text("tickets_update")
  assert_includes text, destroy
  assert_includes text, "Field.list_field(\"tag_ids\", :integer)"
  assert_includes text, "Field.list_field(\"parcel_ids\", :integer)"
  assert_includes text, "Field.scalar_field(\"id\", :integer, false, nil)"
  assert !tool_text("tickets_create").include?("_destroy")

  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :tickets, only: [:create, :update], agent: true }
  assert_equal 0, run_gen
  text = tool_text("tickets_update")
  assert !text.include?("_destroy")
  # The tags stay; the parcels left out would be destroyed.
  assert_includes text, "tag_ids"
  assert !text.include?("parcel_ids")
  assert_includes text, "Field.needed_id"
  assert_includes tool_text("tickets_create"), "parcel_ids"
  File.write(path, source)
end

test "accepts_nested_attributes_for decides what an update may do to a record" do
  path = "#{ROOT}/app/models/ticket.rb"
  source = File.read(path)
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :tickets, only: [:update, :destroy], agent: [:update, :destroy] }
  File.write(path, source.sub("receipt, allow_destroy: true", "receipt"))
  assert_equal 0, run_gen
  assert !tool_text("tickets_update").include?("_destroy")
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :tickets, only: [:update], agent: true }
  File.write(path, source.sub("allow_destroy: true", "update_only: true"))
  assert_equal 0, run_gen
  assert_includes tool_text("tickets_update"), "Field.scalar_field(\"id\", :integer, false, nil)"
  File.write(path, source)
end

test "a one-record association is left out of an update that could only replace it" do
  path = "#{ROOT}/app/controllers/tickets_controller.rb"
  source = File.read(path)
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :tickets, only: [:create, :update], agent: true }
  File.write(path, source.sub("receipt_attributes: [:id, ", "receipt_attributes: ["))
  assert_equal 0, run_gen
  assert !tool_text("tickets_update").include?("receipt_attributes")
  assert_includes tool_text("tickets_create"), "receipt_attributes"
  File.write(path, source)
end

test "a permit gen cannot make a tool from is one line, exit 1 and nothing written" do
  path = "#{ROOT}/app/controllers/tickets_controller.rb"
  source = File.read(path)
  before = generated("agent.rb")
  File.write("#{ROOT}/gen/mailers.rb", "#{Cybertrain::Gen::MailersEmitter::HEADER}# stale\n")
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :tickets, only: [:create, :update], agent: true }
  File.write(path, source.sub("permit(:status,", "permit(*names,"))
  assert_equal 1, run_gen
  File.write(path, source.sub("permit(:status,", "permit(:id,"))
  assert_equal 1, run_gen
  assert_equal before, generated("agent.rb")
  assert File.exist?("#{ROOT}/gen/mailers.rb")
  File.write(path, source)
  File.delete("#{ROOT}/gen/mailers.rb")
end

test "a key no model has gives strings without a model" do
  Cybertrain::Routes.reset!
  Cybertrain::Routes.draw { resources :items, only: [:create], agent: true }
  source = "class ItemsController < ApplicationController\n" \
           "  def create\n" \
           "    @names = params.require(:search).permit(:id, :title)\n" \
           "  end\n" \
           "end\n"
  text = emitted_for(source)
  assert_includes text, "\"search\", \"search\", Field.no_words,\n"
  assert_includes text, "Field.scalar_field(\"id\", :string, false, nil)"
end

test "an application without a schema has tools of strings" do
  Cybertrain::Schema.reset!
  draw_fixture_routes
  assert_equal 0, run_gen
  assert_includes generated("agent.rb"), "Field.scalar_field(\"venue_id\", :string, false, nil)"
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- its fixture's db/schema.rb defines tables the other gen tests' fixtures define too (D143)
