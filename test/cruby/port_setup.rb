require "cybertrain/test"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# `cybertrain port --setup` (docs/design.md D242): what it writes into the
# CyberTrain application, and what it leaves alone. In script/test-cruby
# because the command reads Ruby with Prism.

ROOT = File.expand_path("../..", __dir__)

class PortSetupTest < Cybertrain::Test::Case
  RAILS = {
    "config/routes.rb" => "Rails.application.routes.draw do\n  resources :orders\nend\n",
    "app/controllers/application_controller.rb" => "class ApplicationController < ActionController::Base\nend\n",
    "app/controllers/orders_controller.rb" => <<~RUBY,
      class OrdersController < ApplicationController
        before_action :secret_filter, only: %i[index]

        def index
          @orders = Order.all
          helpers.dom_id(@orders)
        end
      end
    RUBY
    "app/models/order.rb" => "class Order < ApplicationRecord\nend\n",
    "app/views/orders/index.html.erb" => "<p>secret text</p>\n",
    "test/models/order_test.rb" => "require \"test_helper\"\n\nclass OrderTest < ActiveSupport::TestCase\nend\n",
    "db/schema.rb" => "ActiveRecord::Schema[8.1].define(version: 1) do\n  create_table \"orders\" do |t|\n  end\nend\n"
  }.freeze
  DECISION = "<%= form_with model: @order do |form| %><%= form.rich_text_area :note do %><% end %><% end %>\n".freeze
  APP = { "spin.toml" => "", "config/routes.rb" => "", "AGENTS.md" => "# shop\n", "CLAUDE.md" => "@AGENTS.md\n" }.freeze

  def self.place(root, files)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.binwrite(File.join(root, path), text)
    end
  end

  # Both applications side by side: rails/ and shop/, where the command runs.
  def self.apps(rails: {}, app: APP)
    Dir.mktmpdir do |dir|
      place("#{dir}/rails", RAILS.merge(rails))
      FileUtils.mkdir_p("#{dir}/shop")
      place("#{dir}/shop", app)
      Dir.chdir("#{dir}/shop") { yield }
    end
  end

  def self.setup_port(path = "../rails")
    out, err, status = Open3.capture3(RbConfig.ruby, "-I#{ROOT}", "#{ROOT}/exe/cybertrain", "port", "--setup", path)
    [out.force_encoding("UTF-8"), err.force_encoding("UTF-8"), status.exitstatus]
  end

  def self.text(path) = File.read(path, encoding: "UTF-8")

  def self.files(root) = Dir.glob("**/*", base: root).select { |f| File.file?("#{root}/#{f}") }.sort

  test "it writes the runbook, the report, the progress and a sheet for each resource" do
    apps do
      before = files("../rails").to_h { |path| [path, File.binread("../rails/#{path}")] }
      out, err, status = setup_port
      assert_equal ["", 0], [err, status]
      written = %w[RUNBOOK.md progress.md report.md resources/orders.md]
      assert_equal written, files("port") - ["resources/shared.md"]
      assert_equal text("#{ROOT}/cybertrain/cli/port/runbook.md"), text("port/RUNBOOK.md")
      written.each { |name| assert_includes out, "write  port/#{name}\n" }
      assert_includes out, "  cybertrain port --record ../rails\n"
      assert_includes text("port/progress.md"), "- Rails application: `../rails`\n"
      assert_includes text("port/progress.md"), "[orders](resources/orders.md): "
      assert_equal before, files("../rails").to_h { |path| [path, File.binread("../rails/#{path}")] }
    end
  end

  test "a sheet has the files in the order to port them and the routes, and no line of the source" do
    apps do
      setup_port
      sheet = text("port/resources/orders.md")
      order = ["app/models/order.rb", "app/controllers/orders_controller.rb", "app/views/orders/index.html.erb",
               "test/models/order_test.rb"]
      assert_equal order, sheet.scan(/^- `?([a-z_\/.]+)`?/).flatten.select { |path| order.include?(path) }.first(4)
      assert_includes sheet, "| GET | `/orders` | `orders#index` |"
      # A route that no action answers is not to compare.
      assert_no_match(/orders#destroy/, sheet)
      files("port").each { |name| assert_no_match(/secret/, text("port/#{name}")) }
    end
  end

  test "a sheet says what to write instead, and what it waits for" do
    more = { "Gemfile" => "gem \"rails\"\n", "app/controllers/sessions_controller.rb" => <<~RUBY,
      class SessionsController < ApplicationController
        def new
        end
      end
    RUBY
             "app/models/note.rb" => "class Note < ApplicationRecord\n  has_and_belongs_to_many :orders\nend\n",
             "config/routes.rb" => "Rails.application.routes.draw do\n  resources :orders\n  resource :session\nend\n",
             "lib/tasks/orders.rake" => "task :orders\n" }
    apps(rails: more) do
      setup_port
      sheet = text("port/resources/orders.md")
      assert_match(/^## What to change\n.*^\| `helpers.* \| app\/controllers\/orders_controller.rb:6 \| .* \| S \|$/m, sheet)
      assert_match(/^- \[ \] \d+\. \[sessions\].*, at the switch/, text("port/progress.md"))
      assert_includes text("port/progress.md"), "\nIn this order. *At the switch* is for"
      assert_match(%r{^## In no sheet\n.*^- lib/tasks/: orders.rake$}m, text("port/resources/shared.md"))
    end
  end

  test "a decision is asked once, and named where it is waited for" do
    apps(rails: { "app/views/orders/edit.html.erb" => DECISION }) do
      setup_port
      progress = text("port/progress.md")
      asked = progress[/^- \[ \] 1\. (.*?)\. Options: .*\. Decided:$/, 1]
      assert asked, progress
      assert_match(/^- \[ \] \d+\. \[orders\].*, decide 1 first$/, progress)
      assert_includes text("port/resources/orders.md"), "Waits for these decisions of [progress.md](../progress.md): #{asked}."
    end
  end

  test "links: CLAUDE.md to AGENTS.md is one file, a port/ elsewhere is refused" do
    apps(app: APP.except("CLAUDE.md")) do
      File.symlink("AGENTS.md", "CLAUDE.md")
      assert_not_includes setup_port[0], "does not import"
    end
    apps do
      File.symlink("../rails", "port")
      assert_equal ["", "error: port is a link: it has to be a directory of its own\n", 1], setup_port
    end
  end

  test "AGENTS.md gets one section, and what was in it stays" do
    apps do
      setup_port
      once = text("AGENTS.md")
      assert once.start_with?("# shop\n\n## Porting from Rails\n\n"), once
      setup_port
      assert_equal once, text("AGENTS.md")
    end
  end

  test "an application without AGENTS.md gets one, and is told of its CLAUDE.md" do
    apps(app: APP.merge("CLAUDE.md" => "# own\n").except("AGENTS.md")) do
      out, = setup_port
      assert text("AGENTS.md").start_with?("## Porting from Rails\n")
      assert_equal "# own\n", text("CLAUDE.md")
      assert_includes out, "CLAUDE.md does not import AGENTS.md"
    end
  end

  test "run again, it keeps the progress and brings the rest up to date" do
    apps do
      setup_port
      File.write("port/progress.md", "mine")
      File.write("port/accepted.yml", "[]")
      File.write("port/report.md", "old")
      out, = setup_port
      assert_equal %w[mine []], [text("port/progress.md"), text("port/accepted.yml")]
      assert text("port/report.md").start_with?("# "), text("port/report.md")
      assert_includes out, "keep   port/progress.md\n"
    end
  end

  test "a resource whose name is no plain file name stays in port/" do
    odd = { "app/views/../../x" => "", "app/controllers/Caf\u00E9 x_controller.rb" => "class A\nend\n",
            "app/controllers/admin/orders_controller.rb" => "class Admin::OrdersController < ApplicationController\nend\n" }
    apps(rails: odd) do
      assert_equal 0, setup_port[2]
      files("port").each { |name| assert name.match?(%r{\A(resources/)?[A-Za-z0-9_-]+\.md\z}), name }
      assert_equal APP.keys.sort, files(".").reject { |name| name.start_with?("port/") }
    end
  end

  test "outside a CyberTrain application, on itself and on no Rails application, nothing is written" do
    apps(app: {}) do
      assert_equal ["", "error: run cybertrain port --setup in the CyberTrain application's directory " \
                        "(cybertrain new NAME makes one)\n", 1], setup_port
      assert_equal [], files(".")
    end
    apps(app: APP.merge("app/models/a.rb" => "")) do
      assert_equal ["", "error: . is this directory: name the Rails application\n", 1], setup_port(".")
      assert_equal ["", "error: nowhere is not a directory\n", 1], setup_port("nowhere")
      refute File.exist?("port")
    end
  end

  test "bin/gen.rb of an older application gets the line for the files draw draws" do
    older = "require \"cybertrain/generator\"\nrequire_relative \"../config/routes\"\nCybertrain::Gen.run\n"
    apps(app: APP.merge("bin/gen.rb" => older)) do
      out, = setup_port
      assert_includes out, "write  bin/gen.rb (require_relative \"../gen/route_files\")"
      line = "require_relative \"../gen/route_files\"\n"
      assert_equal older.sub("require_relative", "#{line}require_relative"), File.read("bin/gen.rb")
      assert File.file?("gen/route_files.rb")
    end
    apps(app: APP.merge("bin/gen.rb" => "Cybertrain::Gen.run\n")) do
      out, = setup_port
      assert_includes out, "bin/gen.rb needs the line `require_relative \"../gen/route_files\"` before the one of"
      assert_equal "Cybertrain::Gen.run\n", File.read("bin/gen.rb")
    end
  end

  test "a port/ that is a file is one sentence" do
    apps(app: APP.merge("port" => "")) do
      out, err, status = setup_port
      assert_equal ["", 1, true], [out, status, err.start_with?("error: the port could not be set up: ")]
      assert_equal 1, err.lines.size
    end
  end
end

Cybertrain::Test.run!
