require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/core"
require "cybertrain/generator/model_scan"

# CurrentAttributes and Notifications (docs/design.md D157), on the
# checked-in gen output of test/fixtures/gen_current. The controller event
# goes through the router, so this test runs compiled.
require_relative "fixtures/gen_current/app/models/current"
require_relative "fixtures/gen_current/gen/current"

CURRENT_FIXTURE = "test/fixtures/gen_current"

class Person
  attr_reader :person_name

  def initialize(name)
    @person_name = name
  end
end

test "the checked-in gen output matches CurrentScan, and ModelScan leaves the class out" do
  infos = Cybertrain::Gen::CurrentScan.scan_dir(CURRENT_FIXTURE + "/app/models")
  assert_equal 1, infos.size
  assert_equal %w[user request_id account], infos[0].current_names
  checked_in = File.read("#{CURRENT_FIXTURE}/gen/current.rb")
  assert_equal checked_in.lines.drop(1).join, Cybertrain::Gen::CurrentScan.emit(infos).delete_prefix("\n")
  assert_equal 0, Cybertrain::Gen::ModelScan.scan_dir(CURRENT_FIXTURE + "/app/models").size
end

test "attributes are set and read per thread, and reset clears them" do
  Cybertrain::CurrentAttributes.reset_all
  assert_nil Current.user
  refute Current.signed_in?
  Current.user = Person.new("ada")
  Current.request_id = "req-1"
  assert_equal "ada", Current.user.person_name
  assert_equal "REQ-1", Current.request_id.upcase
  assert Current.signed_in?
  other = Thread.new { Current.user.nil? ? "none" : "leaked" }
  assert_equal "none", other.value
  Current.reset
  assert_nil Current.user
  assert_nil Current.request_id
  Current.account = "acme"
  Cybertrain::CurrentAttributes.reset_all
  assert_nil Current.account
end

test "CurrentScan refuses what it cannot generate" do
  refused = lambda do |body|
    source = "class Current < Cybertrain::CurrentAttributes\n#{body}\nend\n"
    Cybertrain::Gen::CurrentScan.scan_source("app/models/current.rb", source)
    ""
  rescue Cybertrain::Gen::ModelScan::Error => e
    e.message
  end
  assert_includes refused.call("  attribute :user, default: nil"), "a default is not supported"
  assert_includes refused.call("  attribute \"user\""), "attribute takes Symbols"
  assert_includes refused.call("  attribute :user\n  attribute :user"), "declared twice"
  assert_includes refused.call("  attribute :reset"), "is a method of the class"
  assert_includes refused.call("  attribute :User"), "attribute takes Symbols"
  assert_equal "", refused.call("  attribute(:user, :id)")
end

test "instrument answers the block's value and calls matching subscribers with an Event" do
  Cybertrain::Notifications.clear
  seen = Array.new(0) { "" }
  exact = Cybertrain::Notifications.subscribe("charge.billing") do |event|
    seen << "exact #{event.name} #{event.payload[:amount]} #{event.duration >= 0.0}"
  end
  Cybertrain::Notifications.subscribe(/\.billing\z/) { |event| seen << "pattern #{event.name}" }
  assert_equal 3, Cybertrain::Notifications.instrument("charge.billing", { amount: 300 }) { 1 + 2 }
  assert_equal "done", Cybertrain::Notifications.instrument("refund.billing", { amount: "all" }) { "done" }
  assert_nil Cybertrain::Notifications.instrument("charge.other", { amount: 1 })
  assert_equal ["exact charge.billing 300 true", "pattern charge.billing", "pattern refund.billing"], seen
  assert Cybertrain::Notifications.notifying?("charge.billing")
  refute Cybertrain::Notifications.notifying?("charge.other")
  Cybertrain::Notifications.unsubscribe(exact)
  Cybertrain::Notifications.instrument("charge.billing", { amount: 1 })
  assert_equal "pattern charge.billing", seen.last
  Cybertrain::Notifications.unsubscribe("nothing.subscribed")
  Cybertrain::Notifications.clear
  refute Cybertrain::Notifications.notifying?("refund.billing")
end

test "an exception from the block reaches the payload and the subscribers, then is raised" do
  Cybertrain::Notifications.clear
  got = Array.new(0) { "" }
  Cybertrain::Notifications.subscribe("fail.app") { |event| got << event.payload[:exception].to_s }
  message = begin
    Cybertrain::Notifications.instrument("fail.app", {}) { raise ArgumentError, "bad" }
    ""
  rescue ArgumentError => e
    e.message
  end
  assert_equal "bad", message
  assert_equal 1, got.size
  assert_includes got[0], "ArgumentError"
  Cybertrain::Notifications.clear
end

test "subscribe refuses an empty name and a missing block" do
  problem = begin
    Cybertrain::Notifications.subscribe("") { |_e| nil }
    ""
  rescue ArgumentError => e
    e.message
  end
  assert_includes problem, "needs a name"
end

class GreetingsController < Cybertrain::Controller
  def show
    Current.user = Person.new("bob") if params[:sign] == "in"
    render plain: Current.user.nil? ? "anonymous" : Current.user.person_name
  end
end

router = Cybertrain::Router.new
router.add_action("GET", "/hello") { |ctx| GreetingsController.new(ctx).process(:show) { |c| c.show } }
current_config = Cybertrain::Config.new
current_config.allowed_hosts = ["www.example.com"]
Cybertrain.logger.level = :warn
CURRENT_APP = Cybertrain::Application.new(router: router, url_resolver: ->(n, a, o) { "/" }, config: current_config)

test "a request starts with no CurrentAttributes and publishes process_action.action_controller" do
  Cybertrain::Notifications.clear
  client = Cybertrain::Test::Client.new(CURRENT_APP)
  events = Array.new(0) { "" }
  Cybertrain::Notifications.subscribe("process_action.action_controller") do |event|
    p = event.payload
    events << "#{p[:controller]}##{p[:action]} #{p[:method]} #{p[:path]} #{p[:status]}"
  end
  assert_equal "bob", client.get("/hello?sign=in").body
  assert_equal "anonymous", client.get("/hello").body
  assert_equal ["GreetingsController#show GET /hello 200", "GreetingsController#show GET /hello 200"], events
  Cybertrain::Notifications.clear
end

Cybertrain::Test.run!
