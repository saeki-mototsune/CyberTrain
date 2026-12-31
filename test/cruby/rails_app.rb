require "cybertrain/test"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# The programs of an application written with Rails' names, each in a process
# of its own under the preview: bin/gen.rb, and bin/db.rb, which loads
# gen/migrations.rb without gen/app.rb. test/rails_app.rb serves
# test/fixtures/rails_app compiled; here are its programs, and an application
# without a schema that has a form.

RAILS_FIXTURE = File.expand_path("../fixtures/rails_app", __dir__)
LOAD_FLAGS = $LOAD_PATH.map { |dir| ["-I", File.expand_path(dir.to_s)] }.flatten

def in_copy(files = {})
  Dir.mktmpdir("cybertrain-rails-app") do |dir|
    FileUtils.cp_r("#{RAILS_FIXTURE}/.", dir)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname("#{dir}/#{path}"))
      File.write("#{dir}/#{path}", text)
    end
    yield dir
  end
end

# The output of a program of the application, which must end well.
def ran(dir, *command)
  env = { "CYBERTRAIN_DATABASE" => "#{dir}/app.sqlite3", "CYBERTRAIN_ENV" => "development", "DATABASE_URL" => nil }
  ruby = [RbConfig.ruby, "-W0", "-E", "UTF-8", *LOAD_FLAGS, "-rcybertrain/preview"]
  out, status = Open3.capture2e(env, *ruby, *command, chdir: dir)
  assert status.success?, "#{command.join(" ")}: #{out}"
  out
end

test "the checked-in gen/ is what gen writes" do
  in_copy { |dir| assert_not_includes ran(dir, "bin/gen.rb", "--check"), "stale" }
end

test "bin/db.rb runs a migration that names ActiveModel alone, and each runs its own up and down" do
  in_copy do |dir|
    source = File.read("#{dir}/gen/migrations.rb")
    assert_includes source, "require \"cybertrain/active_model\""
    assert_not_includes source, "cybertrain/active_record"
    out = ran(dir, "bin/db.rb", "migrate")
    assert_includes out, "CreateRaNotes: migrating"
    assert_includes out, "KeepTheFirstRaNote: migrating"
    assert_includes File.read("#{dir}/db/schema.rb"), "s.create_table \"ra_notes\""
    assert_equal File.read("#{RAILS_FIXTURE}/db/schema.rb"), File.read("#{dir}/db/schema.rb")
    2.times { ran(dir, "bin/db.rb", "rollback") }
    assert_not_includes File.read("#{dir}/db/schema.rb"), "ra_notes"
  end
end

test "an application without a schema takes a form" do
  Dir.mktmpdir("cybertrain-form-app") do |dir|
    { "config/routes.rb" => "Cybertrain::Routes.draw do\n  resources :asks, only: [:create]\nend\n",
      "app/forms/ask.rb" => "class Ask\n  include ActiveModel::Model\n  attr_accessor :email\n" \
                            "  validates :email, presence: true\nend\n",
      "app/controllers/application_controller.rb" => "class ApplicationController < ActionController::Base\nend\n",
      "app/controllers/asks_controller.rb" => <<~'RUBY',
        class AsksController < ApplicationController
          def create
            ask = Ask.new(params.require(:ask).permit(:email))
            render plain: ask.valid? ? "for #{ask.email}" : ask.errors.full_messages.join
          end
        end
      RUBY
      "bin/gen.rb" => "require \"cybertrain/generator\"\nrequire_relative \"../config/routes\"\n\n" \
                      "exit(Cybertrain::Gen::Runner.run(\".\", ARGV))\n",
      "ask.rb" => <<~'RUBY' }.each do |path, text|
        require "cybertrain"
        require "cybertrain/test/client"
        require_relative "gen/app"

        config = Cybertrain::Config.new
        config.env = "test"
        config.database_path = ":memory:"
        config.secret_key_base = "ask"
        config.log_level = :none
        Cybertrain.config = config
        app = Cybertrain::Application.new(router: Gen::Routes.build(Cybertrain::Router.new),
                                          url_resolver: Gen::Routes.url_resolver, config: config)
        app.boot
        ["", "a@b"].each do |email|
          puts Cybertrain::Test::Client.new(app).post("/asks", { "ask[email]" => email }).body
        end
      RUBY
      FileUtils.mkdir_p(File.dirname("#{dir}/#{path}"))
      File.write("#{dir}/#{path}", text)
    end
    ran(dir, "bin/gen.rb")
    assert_not_includes ran(dir, "bin/gen.rb", "--check"), "stale"
    assert_equal "Email can't be blank\nfor a@b\n", ran(dir, "ask.rb")
  end
end

Cybertrain::Test.run!
