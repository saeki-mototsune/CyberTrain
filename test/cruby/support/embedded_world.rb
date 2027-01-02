# The process test/cruby/preview_embedded.rb looks at: stand-ins for what a
# Rails application has, then the CyberTrain application of ARGV[1] loaded
# beside them (Cybertrain::Preview::Embedded). ARGV[0] names the scenario
# (`:own` or `:shared` database, or a load or boot that fails); the last line
# of the output is what was seen, as JSON. Not a test program itself:
# script/test-cruby reads test/cruby/*.rb only.
require "json"

module I18n
  def self.t(key) = "rails #{key}"
end

module ActiveSupport
  class TestCase
  end
end

class ApplicationController
end

class Integer
  def day = "rails day"
end

# ActiveSupport prepends its BigDecimal#to_s.
require "bigdecimal"
module RailsDecimal
  def to_s(*) = "rails #{super}"
end
BigDecimal.prepend(RailsDecimal)

class Date
  DATE_FORMATS = { long: ->(_date) { "rails long" } }
end

class Time
  # Active Support's has lambdas too.
  DATE_FORMATS = { short: "rails short", long: ->(_time) { "rails long" } }
  def self.zone = "rails zone"
  def beginning_of_day = "rails morning"
end

# A load_iseq that was there first, as bootsnap's.
SEEN = []
RubyVM::InstructionSequence.singleton_class.prepend(Module.new do
  def load_iseq(path)
    SEEN << path
    nil
  end
end)

scenario, root, *packages = ARGV
require File.join(packages[0], "cybertrain/preview/embedded")
Embedded = Cybertrain::Preview::Embedded

out = { "refusals" => [] }
refused = lambda do |&block|
  block.call
  out["refusals"] << "nothing raised"
rescue Cybertrain::Preview::Embedded::Error, ArgumentError, SystemExit, RuntimeError => e
  out["refusals"] << "#{e.class}: #{e.message}"
end

env = { "BLOG_BASE_URL" => "https://blog.test" }
env["CYBERTRAIN_DATABASE"] = "storage/rails_test.sqlite3" if scenario.start_with?("shared")
env["CYBERTRAIN_DATABASE"] = "storage/shop.sqlite3" if scenario == "shared_shop"
env["CYBERTRAIN_ENV"] = "development" if scenario == "shared_development"
env_before = ENV.to_h
pwd = Dir.pwd
now = Time.now
verbose = $VERBOSE

if scenario == "hidden_hook"
  sequence = RubyVM::InstructionSequence.singleton_class
  sequence.prepend(Embedded::Hook)
  sequence.prepend(Module.new { def load_iseq(path) = nil })
  refused.call { Embedded.load(root: root, packages: packages) }
  puts JSON.generate(out)
  exit
end

if scenario == "failed_load"
  2.times { refused.call { Embedded.load(root: root, packages: packages, env: env) } }
  begin
    Embedded.load(root: root, packages: packages, env: env)
  rescue StandardError => e
    out["cause"] = e.cause.class.name
  end
  out["loaded"] = Embedded.loaded?
  out["unchanged"] = [ENV.to_h == env_before, Dir.pwd == pwd, $VERBOSE == verbose]
  puts JSON.generate(out)
  exit
end

refused.call { Embedded.boot(database: :own) }
Embedded.load(root: root, packages: packages, env: env)
Embedded.load(root: root, packages: packages)
refused.call { Embedded.load(root: Dir.pwd, packages: packages) }

if scenario.start_with?("shared_")
  refused.call { Embedded.boot(database: :shared) }
  puts JSON.generate(out)
  exit
end

app = Embedded.boot(database: scenario.to_sym)
out["same_app"] = app.equal?(Embedded.boot(database: scenario.to_sym)) && app.equal?(Embedded.app)
refused.call { Embedded.boot(database: scenario == "own" ? :shared : :own) }

out["env_unchanged"] = ENV.to_h == env_before
out["pwd_unchanged"] = Dir.pwd == pwd
out["verbose_unchanged"] = $VERBOSE == verbose

# Rails' side.
out["i18n"] = I18n.t("x")
out["test_case"] = ActiveSupport::TestCase.superclass.name
out["application_controller"] = ApplicationController.superclass.name
out["day"] = 1.day
out["zone"] = Time.zone
out["morning"] = now.beginning_of_day
out["decimal"] = BigDecimal("1.5").to_s
out["formats"] = [Time::DATE_FORMATS.keys, Date::DATE_FORMATS.keys]
out["time_now"] = Time.now.between?(now, now + 600)
out["left_behind"] = [1.respond_to?(:minutes), Time.respond_to?(:current), Date.respond_to?(:current),
                      Time.respond_to?(:find_zone!), now.respond_to?(:in_time_zone)]
out["iso8601"] = Time.iso8601("2026-01-02T03:04:05+09:00").utc_offset
require "ostruct"
out["other_hook"] = [SEEN.last.end_with?("/ostruct.rb"), SEEN.none? { |path| path.start_with?(root) }]

# CyberTrain's side.
base = Embedded.renamed[:ApplicationController].then { |name| Object.const_get(name) }
out["base"] = [base.to_s, base.superclass.to_s, base.name, ArticlesController.superclass.equal?(base)]
out["nested"] = [Admin::ReportsController.superclass.to_s, Admin::ReportsController.superclass.name,
                 Admin::ReportsController.superclass.equal?(Admin::ApplicationController)]
out["paths"] = Embedded::PATH_SETTINGS.to_h { |name| [name, Cybertrain.config.public_send(name)] }

Article.create!(title: "Beside Rails", body: "a body long enough")
png = "\x89PNG\r\n\x1a\n".b + ("\0".b * 32)
article = Article.new(title: "With a cover", body: "a body long enough")
article.cover_file = Cybertrain::UploadedFile.new("cover.png", "image/png", png)
article.save!

client = Cybertrain::Test::Client.new(app)
get = lambda do |path|
  response = client.get(path)
  [response.status, response.body]
end
out["index"] = get.call("/articles")
out["public"] = get.call("/hello.txt")
out["cover"] = get.call("/articles/#{article.id}/cover").then { |status, body| [status, body.b == png] }
out["covers_on_disk"] = Dir.glob("#{root}/tmp/test_uploads/*/*").size
out["report"] = get.call("/admin/reports")
out["where"] = get.call("/where")
out["extensions"] = get.call("/extensions")
begin
  Probe.fail_here
rescue RuntimeError => e
  out["backtrace"] = e.backtrace.first
end

out["application_file"] = [Embedded.application_file?("#{root}/app/models/article.rb"),
                           Embedded.application_file?(__FILE__)]
out["titles"] = Article.order(:id).pluck_str(:title)
Embedded.clean_database!(keep: ["users"])
out["cleaned"] = [Article.count, User.count]

if scenario == "shared"
  Article.create!(title: "Still here", body: "a body long enough")
  Cybertrain::DB.with { |db| db.execute("UPDATE shop_ar_internal_metadata SET value = 'production'") }
  refused.call { Embedded.clean_database! }
  out["after_refusal"] = Article.count
end
out["left_in_directory"] = Dir.children(Dir.pwd).sort
puts JSON.generate(out)
