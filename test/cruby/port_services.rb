require "cybertrain/test"
require "fileutils"
require "prism"
require "tmpdir"
require "cybertrain/cli/port/scan/services"

# The scan of jobs, mail, channels, configuration, tests and gems
# (cybertrain/cli/port/scan/services.rb) on small Rails applications written
# here. A line that must be found ends with `#! rule.id`, which is taken off
# before the file is written; a line without one must not be found. It is
# here, not in test/, because it needs Prism.

Port = Cybertrain::CLI::Port

MARK = /\s*#! ([\w. ]+)$/

# Writes +files+ and answers the scan and what the marks ask for, as
# "path:line rule.id".
def scan(files)
  Dir.mktmpdir do |dir|
    marks = files.flat_map do |path, text|
      full = File.join(dir, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, text.gsub(MARK, ""))
      text.lines.each_with_index.flat_map { |line, i| line[MARK, 1].to_s.split.map { |id| "#{path}:#{i + 1} #{id}" } }
    end
    source = Port::Source.new(dir)
    scan = Port::ServiceScan.new(source)
    findings = scan.run
    found = findings.map { |finding| "#{finding.path}:#{finding.line} #{finding.rule.id}" }
    [scan, findings, found.sort, marks.sort, source.unread]
  end
end

SEEN = {}

def assert_marks(files)
  scan, findings, found, marks, unread = scan(files)
  findings.each { |finding| SEEN[finding.rule.id] = true }
  assert_equal [], marks - found
  assert_equal [], found - marks
  assert_equal({}, unread)
  scan
end

test "jobs" do
  assert_marks(
    "app/models/room.rb" => "class Room < ApplicationRecord\n  def later = DigestJob.perform_later(id)\nend\n",
    "app/models/paid.rb" => "module Paid\n  class Refused < StandardError; end\n  Late = Class.new(Refused)\nend\n",
    "app/models/import.rb" => <<~RUBY,
      class Import < ApplicationRecord
        def start
          DigestJob.perform_later("id" => id)
          DigestJob.perform_later({ "id" => id })
          DigestJob.perform_later
          perform_later(id)
          settings.set(:a, 1)
          DigestJob
            .set(wait: 5.minutes)
            .perform_later("id" => id)
          ActiveJob.perform_all_later(jobs)
        end
      end
    RUBY
    "app/jobs/application_job.rb" => <<~RUBY,
      class ApplicationJob < ActiveJob::Base
        self.enqueue_after_transaction_commit = true
        self.queue_adapter = :async #! jobs.setting
      end
    RUBY
    "app/jobs/digest_job.rb" => <<~RUBY,
      class DigestJob < ApplicationJob
        queue_as :low
        discard_on ActiveJob::DeserializationError
        retry_on Timeout::Error, wait: 5, attempts: 3 #! jobs.error_class
        retry_on IOError, wait: :polynomially_longer
        retry_on EOFError, wait: 5.minutes
        retry_on(Paid::Refused, Paid::Late) { |job, error| job.give_up(error) }
        retry_on(*NET_ERRORS) #! jobs.retry_options
        retry_on IOError, wait: :exponentially_longer #! jobs.retry_options
        retry_on Net::OpenTimeout, Faraday::Error, EOFError #! jobs.error_class
        discard_on ArgumentError, KeyError
        rescue_from Paid::Refused, with: :refused
        limits_concurrency to: 1, key: "room_id"
        before_perform :load, if: -> { ready? }
        around_perform { |_job, block| block.call }
        after_perform Notifier.new #! jobs.callbacks
        before_enqueue :load, if: READY #! jobs.callbacks

        def perform(room, at: nil)
        end
      end
    RUBY
    "app/jobs/room/destroy_job.rb" => "class Room::DestroyJob < ApplicationJob\nend\n",
    "app/jobs/room/parts/clean_job.rb" => "class Room::Parts::CleanJob < ApplicationJob\nend\n",
    "app/jobs/bot/webhook_job.rb" => "class Bot::WebhookJob < ApplicationJob\nend\n",
    "app/jobs/sync_job.rb" => <<~RUBY,
      class SyncJob < ApplicationJob
        include ActiveJob::Continuable #! jobs.continuation
        retry_on StandardError, attempts: 2
        discard_on IOError
        limits_concurrency to: 1, key: ->(room) { room.id }
        limits_concurrency to: 1, queue: "a" #! jobs.concurrency

        def perform(*) #! jobs.perform
        end
      end
    RUBY
    "app/jobs/split_job.rb" => "class SplitJob < ApplicationJob\n  def perform(a, (b, c), &block) #! jobs.perform\n  end\nend\n",
    "app/jobs/late_job.rb" => "class LateJob < ApplicationJob\n  def perform(a = 1, b) #! jobs.perform\n  end\nend\n",
    "app/jobs/named_job.rb" => "class NamedJob < ApplicationJob\n  def perform(a, b = 1, *c, d:, e: 2, **f)\n  end\nend\n",
    "app/workers/report_worker.rb" => "class ReportWorker\n  include Sidekiq::Job #! jobs.other_library\nend\n",
    "config/recurring.yml" => <<~YAML
      production:
        clean:
          command: "SolidQueue::Job.clear_finished_in_batches"
          schedule: every hour
        digest:
          class: DigestJob
          schedule: every day at 4am
        odd: #! jobs.recurring
          class: DigestJob
          schedule: every 90 minutes
      development:
        digest: #! jobs.recurring
          class: DigestJob
    YAML
  )
end

test "a base job or mailer stands as it is" do
  assert_marks(
    "app/jobs/application_job.rb" => "class ApplicationJob < ActiveJob::Base\nend\n",
    "app/mailers/application_mailer.rb" => <<~RUBY,
      class ApplicationMailer < ActionMailer::Base
        default from: "from@example.com"
        layout "mailer"
      end
    RUBY
    "config/recurring.yml" => "a:\n  class: <%= NAME %> #! jobs.recurring\n"
  )
end

test "mailers and mailboxes" do
  assert_marks(
    "app/mailers/application_mailer.rb" => <<~RUBY,
      class ApplicationMailer < ActionMailer::Base
        default from: "a@example.com", reply_to: -> { @reply }, "X-Shop" => "main"
        default HEADERS #! mailers.macro
        layout :choose
        layout NAME #! mailers.layout
        helper RoomsHelper
        helper { def a = 1 } #! mailers.helper
        helper_method :a, NAME #! mailers.helper
        append_view_path Rails.root.join("app/views/mail")
        append_view_path "app/mail" #! mailers.setting
        self.delivery_method = :letter_opener #! mailers.setting
      end
    RUBY
    "app/mailers/user_mailer.rb" => <<~RUBY,
      class UserMailer < ApplicationMailer
        after_action :log, only: %i[welcome], if: -> { @user }
        after_action Log.new #! mailers.callbacks
        before_deliver :check, if: :held?
        around_deliver :check, only: :welcome #! mailers.callbacks
        rescue_from Redis::Down, with: :log #! jobs.error_class

        def welcome(user, name: nil)
          @path = user_path(user)
          @url = user_url(user)
          @edit = url_for([:edit, user]) #! mailers.url
          mail to: user.email, subject: "Hello", cc: "a@example.com"
        end

        def digest(*users, **options)
          headers["List-Unsubscribe"] = "x"
          mail to: ["a@example.com", "b@example.com"]
          mail(to: "a@example.com", importance: "high") { |format| format.text }
          mail to: "a@example.com", delivery_method: :test #! mailers.mail_options
        end

        def each(&block) = nil #! mailers.parameters
        def process(name) = nil #! mailers.reserved_name
      end
    RUBY
    "app/mailers/user/digest_mailer.rb" => "class User::DigestMailer < ApplicationMailer\nend\n",
    "app/models/user.rb" => <<~RUBY,
      class User < ApplicationRecord
        def greet
          UserMailer.welcome(self).deliver_later
          UserMailer.welcome(self).deliver_later(wait: 1.hour)
          UserMailer.welcome(self).deliver_later(wait_until: Date.tomorrow.noon, queue: "low", priority: 5)
          deliver_later
        end
      end
    RUBY
    "test/mailers/previews/user_mailer_preview.rb" => "class UserMailerPreview < ActionMailer::Preview\nend\n",
    "spec/mailers/previews/user_mailer_preview.rb" => "class UserMailerPreview < ActionMailer::Preview #! mailers.preview\nend\n",
    "config/initializers/mail.rb" => "ActionMailer::Base.register_interceptor(Staging)\n" \
                                   "ActionMailer::Base.register_observers(Seen) #! mailers.hook\n",
    "app/mailboxes/application_mailbox.rb" => <<~RUBY,
      class ApplicationMailbox < ActionMailbox::Base #! mailboxes.base
        routing(/support/i => :support) #! mailboxes.routing
        routing /billing/i => :billing
        routing "a@example.com" => :billing
        routing all: :inbox
      end
    RUBY
    "app/mailboxes/inbox_mailbox.rb" => <<~RUBY,
      class InboxMailbox < ApplicationMailbox
        before_processing :find_user
        after_processing { log } #! mailboxes.callbacks

        def process
          mail.subject
          mail["Precedence"] #! mailboxes.mail
        end
      end
    RUBY
    "config/environments/production.rb" => <<~RUBY
      Rails.application.configure do
        config.action_mailbox.ingress = :sendgrid #! mailboxes.ingress
      end
    RUBY
  )
end

test "channels" do
  assert_marks(
    "app/channels/application_cable/channel.rb" => <<~RUBY,
      module ApplicationCable
        class Channel < ActionCable::Channel::Base #! channels.base
        end
      end
    RUBY
    "app/channels/application_cable/connection.rb" => <<~RUBY,
      module ApplicationCable
        class Connection < ActionCable::Connection::Base
          include Sessions
          identified_by :current_user #! channels.connection
        end
      end
    RUBY
    "app/channels/news_channel.rb" => <<~RUBY,
      class NewsChannel < ApplicationCable::Channel #! channels.stream
        def subscribed
          stream_from "news"
        end

        def unsubscribed
        end

        private
          def name = "news"
      end
    RUBY
    "app/channels/room_channel.rb" => <<~RUBY,
      class RoomChannel < ApplicationCable::Channel
        def subscribed
          reject unless room #! channels.access
        end
      end
    RUBY
    "app/channels/presence_channel.rb" => <<~RUBY,
      class PresenceChannel < RoomChannel
        on_unsubscribe :absent #! channels.hook

        def typing(data) #! channels.client_action
          ActionCable.server.broadcast "typing", data #! channels.broadcast
        end
      end
    RUBY
    "app/models/user.rb" => <<~RUBY
      class User < ApplicationRecord
        def close
          ActionCable.server.remote_connections.where(current_user: self).disconnect #! channels.disconnect
          socket.disconnect
          radio.broadcast "news"
        end
      end
    RUBY
  )
end

test "configuration" do
  assert_marks(
    "config/application.rb" => <<~RUBY,
      module Shop
        class Application < Rails::Application
          config.load_defaults 8.1
          config.autoload_lib(ignore: %w[assets tasks])
          config.time_zone = "Central Time (US & Canada)" #! config.time_zone
          config.autoload_paths += ["extras"] #! config.load_paths
          config.i18n.default_locale = :ja #! config.i18n
          config.i18n.fallbacks = true #! config.i18n_fallbacks
          config.x.limit = 3 #! config.custom
          config.exceptions_app = routes #! config.exceptions_app
          config.filter_parameters += [/code/] #! config.filter_pattern
        end
      end
    RUBY
    "config/environments/production.rb" => <<~RUBY,
      Rails.application.configure do
        config.eager_load = true
        config.log_tags = [ :request_id ]
        config.log_tags = [ :subdomain ] #! config.log_tags
        config.cache_store = :solid_cache_store
        config.cache_store = :redis_cache_store, { url: ENV["REDIS_URL"] } #! config.cache_store
        config.hosts << "example.com" #! config.hosts
        config.action_mailer.default_url_options = { host: "example.com" }
        config.action_mailer.smtp_settings = { address: "x" } #! config.smtp
        config.action_dispatch.x_sendfile_header = "X-Sendfile" #! config.sendfile
        config.active_job.queue_adapter = :solid_queue
        config.middleware.use Guard #! config.middleware
        config.middleware.delete Rack::Runtime
        config.after_initialize { Room.start } #! config.after_initialize
        config.to_prepare { Room.patch } #! config.to_prepare
      end
    RUBY
    "config/environments/development.rb" => "Rails.application.configure do\n  config.hosts = []\nend\n",
    "config/environments/staging.rb" => "require_relative \"production\" #! config.environment\n",
    "config/initializers/all.rb" => <<~RUBY,
      Rails.application.config.filter_parameters += [:email, :otp] #! config.filter_parameters
      Rails.application.config.session_store :cookie_store, key: "_shop" #! config.session_store
      Rails.application.config.assets.version = "1.0"
      Rails.application.config.active_storage.previewers = [] #! config.attachments
      Rails.application.config.action_dispatch.cookies_rotations.rotate :signed, "x" #! config.cookies
      Rails.application.config.content_security_policy { |policy| policy.default_src :self } #! config.content_security_policy
      Rails.application.config.permissions_policy { |policy| policy.camera :none } #! config.permissions_policy
      KEY = Rails.application.credentials.dig(:shop, :key) #! config.credentials
      ActiveSupport.on_load(:active_record) { include Ids } #! config.patch
      ActiveSupport::Inflector.inflections(:en) { |inflect| inflect.acronym "HTTP" } #! config.inflections
      Mime::Type.register "text/x-diff", :diff #! config.mime_type
      ActiveSupport::Notifications.subscribe("sql.active_record") { |event| log(event) } #! config.notifications
      Events.subscribe("sale")
      list.prepend(1)
    RUBY
    "config/locales/en.yml" => "en:\n  a: b\n",
    "config/locales/ja.yml" => "ja:\n  a: b\n",
    "config.ru" => "require_relative \"config/environment\"\nuse Rack::Deflater #! config.middleware\nrun Rails.application\n",
    "config/puma.rb" => <<~RUBY,
      threads 3, 3
      port ENV.fetch("PORT", 3000)
      plugin :tmp_restart
      plugin :solid_queue if ENV["SOLID_QUEUE_IN_PUMA"]
      before_fork { Room.stop } #! config.puma
      workers 2
    RUBY
    "Procfile" => "web: bin/rails server\nworker: bundle exec sidekiq #! config.procfile\n",
    "config/cable.yml" => "development:\n  adapter: async\nproduction:\n  adapter: redis #! config.cable\n",
    "config/storage.yml" => <<~YAML
      test:
        service: Disk
        root: <%= Rails.root.join("tmp/storage") %>
      local:
        service: Disk
        root: <%= Rails.root.join("storage", "files") %> #! config.storage_root
      amazon:
        service: S3 #! config.storage_s3
      google:
        service: GCS #! config.storage_service
    YAML
  )
end

test "a storage.yml written by code" do
  assert_marks("config/storage.yml" => "<%= File.read(\"other.yml\") %> #! config.storage_computed\n")
end

test "tests" do
  scan = assert_marks(
    "test/test_helper.rb" => <<~RUBY,
      class ActiveSupport::TestCase
        parallelize(workers: :number_of_processors) #! tests.parallelize
        fixtures :all
      end
    RUBY
    "test/models/room_test.rb" => <<~RUBY,
      class RoomTest < ActiveSupport::TestCase
        fixtures :rooms #! tests.fixtures_named
        setup :start #! tests.setup
        setup do
          @room = rooms(:one)
        end

        test "plain" do
          assert_difference(-> { Room.count }) { Room.create! }
          assert_raises(ArgumentError) { Room.new(1) }
          assert @room.receive(1)
        end

        test "counts" do
          assert_difference("Room.count") { Room.create! } #! tests.string_difference
          assert_difference([-> { Room.count }, -> { User.count }]) { Room.create! } #! tests.difference_list
          assert_difference({ -> { Room.count } => 1 }) { Room.create! } #! tests.difference_list
          assert_predicate @room, :open? #! tests.assertion
          error = assert_raises(ArgumentError) { Room.new(1) } #! tests.raises_value
          file_fixture("a.txt").read #! tests.file_fixture
          skip "later" #! tests.skip
          list.skip(1)
          assert_enqueued_with(job: DigestJob, queue: "low", at: 1.hour.from_now) { @room.digest }
          assert_enqueued_jobs(1, only: ->(job) { job }) { @room.digest } #! tests.job_helpers
          assert_equal 1, enqueued_jobs.size #! tests.job_helpers
          assert_performed_jobs(1, only: DigestJob) { @room.digest }
          assert_enqueued_jobs(1) { @room.digest }
          assert_turbo_stream_broadcasts("rooms") { @room.touch } #! tests.turbo_broadcasts
        end

        test "stubs" do
          Room.stubs(:open) #! tests.mocks
        end

        test "calls out" do
          stub_request(:get, "https://example.com") #! tests.webmock
        end

        test "broadcasts" do
          ActionCable.server.pubsub #! tests.cable
        end

        [1, 2].each do |n|
          test "number \#{n}" do #! tests.name
          end
        end

        def test_old_style
        end
      end
    RUBY
    "test/controllers/rooms_controller_test.rb" => <<~RUBY,
      class RoomsControllerTest < ActionDispatch::IntegrationTest
        test "shows" do
          host! "example.com" #! tests.request_state
          assert_equal 1, session[:id] #! tests.request_state
          assert_select "h1"
          assert_select("ul") { assert_select "li" } #! tests.select_block
        end
      end
    RUBY
    "test/helpers/rooms_helper_test.rb" => <<~RUBY,
      class RoomsHelperTest < ActionView::TestCase #! tests.base
        test "names" do
        end
      end
    RUBY
    "test/channels/news_channel_test.rb" => <<~RUBY,
      module News
        class ChannelTest < ActionCable::Channel::TestCase #! tests.cable tests.nested
          test "streams" do
          end
        end
      end
    RUBY
    "test/system/rooms_test.rb" => <<~RUBY,
      class RoomsTest < ApplicationSystemTestCase
        test "two people" do
          using_session("b") { visit "/" } #! tests.browser
        end
      end
    RUBY
    "test/fixtures/rooms.yml" => "one:\n  name: A\n",
    "test/fixtures/users.yml" => "one:\n  name: <%= 1 %> #! tests.fixture_erb\n  record: one (Room) #! tests.fixture_polymorphic\n",
    "test/fixtures/tags.yml" => "base: &base #! tests.fixture_anchor\n  name: A\none:\n  <<: *base\n",
    "test/fixtures/action_text/rich_texts.yml" => "one: #! tests.fixture_path\n  body: A\n",
    "test/fixtures/files/a.yml" => "a: <%= 1 %>\n"
  )
  assert_equal({ count: 11, files: 5, framework: "minitest", blocked: 6 }, scan.facts[:tests])
end

test "specs" do
  scan = assert_marks(
    "spec/models/room_spec.rb" => <<~RUBY
      require "rails_helper"
      RSpec.describe Room do #! tests.rspec
        it("opens") { expect(room).to be_open }
        it "calls" do
          allow(room).to receive(:open)
        end
        it "is planned"
      end
    RUBY
  )
  assert_equal({ count: 2, files: 1, framework: "rspec", blocked: 1 }, scan.facts[:tests])
end

GEMFILE = <<~RUBY
  source "https://rubygems.org"
  ruby "3.4.1"
  gem "rails", "~> 8.1" #! gems.rails
  gem "propshaft"
  gem "puma"
  gem "sqlite3"
  gem "jbuilder"
  gem "image_processing"
  gem "devise", github: "heartcombo/devise" #! gems.devise
  gem "left_pad" #! gems.unknown
  gem "csv" #! gems.csv
  gem "billing", path: "engines/billing" #! gems.local
  path "engines" do
    gem "shop" #! gems.local
  end
  if ENV["PG"]
    gem "pg" #! gems.pg
  end
  %w[a b].each { |name| gem name } #! gems.computed
  eval_gemfile "Gemfile.private" #! gems.computed
  group :development, :test do
    gem "brakeman"
    gem "mocha"
    gem "letter_opener"
  end
  gem "webmock", group: :test
  gem "redis", group: [:production, :test] #! gems.redis
RUBY

LOCK = <<~TEXT
  GEM
    remote: https://rubygems.org/
    specs:
      rails (8.1.2)
        railties (= 8.1.2)
      railties (8.1.2)
TEXT

test "gems" do
  facts = assert_marks("Gemfile" => GEMFILE, "Gemfile.lock" => LOCK).facts
  assert_equal "8.1.2", facts[:rails]
  assert_equal "3.4.1", facts[:ruby]
  assert_equal %w[brakeman mocha letter_opener webmock], facts[:gems].select { |gem| gem[:group] == "development" }.map { |gem| gem[:name] }
  kinds = facts[:gems].to_h { |gem| [gem[:name], gem[:kind]] }
  assert_equal %w[propshaft puma sqlite3 jbuilder image_processing], kinds.select { |_, kind| kind == :as_is }.keys
  assert_includes facts[:gems].find { |gem| gem[:name] == "letter_opener" }[:after], "written to the log"
  assert_equal "no rule for this gem", facts[:gems].find { |gem| gem[:name] == "left_pad" }[:after]
end

test "a gem whose class depends on the application" do
  assert_marks(
    "Gemfile" => <<~RUBY,
      gem "puma" #! gems.puma
      gem "sqlite3" #! gems.sqlite3
      gem "thruster" #! gems.thruster
      gem "jbuilder" #! gems.jbuilder
      gem "image_processing" #! gems.image_processing
    RUBY
    "config/puma.rb" => "workers 4 #! config.puma\n",
    "config/database.yml" => "production:\n  adapter: sqlite3\n  pragmas:\n    a: 1\n",
    "config/environments/production.rb" => <<~RUBY,
      Rails.application.configure do
        config.action_dispatch.x_sendfile_header = "X-Sendfile" #! config.sendfile
      end
    RUBY
    "app/views/rooms/show.json.jbuilder" => "json.id 1\n",
    "app/models/room.rb" => "class Room\n  def small = logo.variant(:small)\nend\n"
  )
end

test "an application with nothing in it" do
  scan = assert_marks("README" => "")
  assert_equal({ rails: "", ruby: "", gems: [], tests: { count: 0, files: 0, framework: "minitest", blocked: 0 } }, scan.facts)
end

test "a file that is not Ruby is said to be unread, and the rest is scanned" do
  _, _, found, _, unread = scan("app/jobs/a_job.rb" => "class A <\n", "Gemfile" => "gem \"rails\"\n", "config/puma.rb" => "a (\n")
  assert_equal ["Gemfile:1 gems.rails"], found
  assert_equal ["app/jobs/a_job.rb", "config/puma.rb"], unread.keys.sort
end

test "every rule is met above, and names a file of this repository" do
  areas = %w[jobs mailers mailboxes channels config tests]
  rules = Port::Rules::ALL.values
  assert_equal [], rules.select { |rule| areas.include?(rule.area) }.map(&:id) - SEEN.keys
  assert_equal [], rules.map(&:doc).uniq.reject { |doc| File.file?(doc) }
  assert_equal [], rules.select { |rule| rule.area == "gems" && rule.marks? }.map(&:id)
end

Cybertrain::Test.run!
