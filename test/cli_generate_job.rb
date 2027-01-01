require "tmpdir"
require "cybertrain/cli"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/jobs_emitter"
require "cybertrain/test"
require_relative "support/file_tree"

# `cybertrain generate job`: an ApplicationJob subclass under app/jobs, with a
# retry_on line per --retry, and a test that runs it through perform_now.
TMP = Dir.mktmpdir("cybertrain-cli-generate-job")
Dir.chdir(TMP)

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

Cybertrain::CLI::NewApp.create("shop", "{ path = \"../cybertrain\" }")

def generate(args)
  Dir.chdir("shop") { Cybertrain::CLI.run(["generate", "job"] + args) }
end

test "generate job send_digest writes an ApplicationJob subclass with an empty perform and a test" do
  assert_equal 0, generate(["send_digest"])
  assert_equal <<~'RUBY', File.read("shop/app/jobs/send_digest_job.rb")
    class SendDigestJob < ApplicationJob
      # SendDigestJob.perform_later(record) queues it; a worker finds the record again
      # and runs perform with it. Declare policies above, one line each with
      # literal values: retry_on Klass, wait: 60, attempts: 5 / discard_on Klass.
      # Run `spin run gen` after a change of perform's parameters (gen/jobs.rb).
      def perform(*args)
        # Do something later
      end
    end
  RUBY
  refute File.exist?("shop/test/send_digest_job.rb")
  assert File.read("shop/app/jobs/application_job.rb").start_with?("class ApplicationJob < ActiveJob::Base\n")
end

test "the job test is in the class form and performs the job with perform_enqueued_jobs" do
  assert_equal <<~'RUBY', File.read("shop/test/jobs/send_digest_job_test.rb")
    require "test_helper"

    # app/jobs/send_digest_job.rb: perform_enqueued_jobs performs the jobs its block queues.
    class SendDigestJobTest < ActiveSupport::TestCase
      test "SendDigestJob runs" do
        assert_equal "SendDigestJob", SendDigestJob.job_kind
        performed = perform_enqueued_jobs do
          SendDigestJob.perform_later(1)
        end
        assert_equal 1, performed
      end
    end
  RUBY
  refute File.exist?("shop/test/support/app_test.rb")
end

test "generate job uncomments require \"cybertrain/jobs\" in bin/shop.rb and bin/db.rb, once" do
  bin = File.read("shop/bin/shop.rb")
  lines = "require \"cybertrain/core\"\nrequire \"cybertrain/jobs\"          # job classes, Scheduler, the worker role\n" \
          "# require \"cybertrain/streams\""
  assert_includes bin, lines
  assert_includes File.read("shop/bin/db.rb"), lines
  # The same job again adds nothing, and the application's own base class stays.
  File.write("shop/app/jobs/application_job.rb", "class ApplicationJob < ActiveJob::Base\n  discard_on KeyError\nend\n")
  assert_equal 0, generate(["send_digest"])
  assert_equal bin, File.read("shop/bin/shop.rb")
  assert_equal 1, File.read("shop/bin/db.rb").scan("require \"cybertrain/jobs\"").size
  assert_includes File.read("shop/app/jobs/application_job.rb"), "discard_on KeyError"
end

test "generate job uncomments config/deploy.yml's worker role, once" do
  deploy = File.read("shop/config/deploy.yml")
  assert_includes deploy, "\n  worker:\n    hosts:\n      - 192.168.0.1\n    cmd: ./shop worker\n"
  assert_includes deploy, "    options:\n      restart: unless-stopped\n"
  assert_nil deploy.index("  # worker:")
  assert_nil deploy.index("generate authentication` add that")
  assert_equal deploy, Cybertrain::CLI::Templates.deploy_yml("shop").sub(Cybertrain::CLI::Templates.worker_role("shop", false),
                                                                         Cybertrain::CLI::Templates.worker_role("shop", true))
  assert_equal 0, generate(["send_digest"])
  assert_equal deploy, File.read("shop/config/deploy.yml")
end

test "a file without the commented line gets one after its last framework require; a sentence is not made code" do
  Cybertrain::CLI::NewApp.create("older", "{ path = \"../cybertrain\" }")
  prose = "# require \"cybertrain/jobs\" is not here yet.\n"
  File.write("older/bin/db.rb", "#{prose}require \"cybertrain/core\"\nrequire \"cybertrain/cache\"\nrequire_relative \"../config/app\"\n")
  Cybertrain::CLI::Templates.add_require("older", "cybertrain/jobs")
  assert_equal "#{prose}require \"cybertrain/core\"\nrequire \"cybertrain/cache\"\nrequire \"cybertrain/jobs\"\n" \
               "require_relative \"../config/app\"\n", File.read("older/bin/db.rb")
end

test "an app that requires \"cybertrain\" gets no line" do
  Cybertrain::CLI::NewApp.create("mall", "{ path = \"../cybertrain\" }")
  ["mall/bin/mall.rb", "mall/bin/db.rb"].each do |path|
    File.write(path, File.read(path).sub("require \"cybertrain/core\"", "require \"cybertrain\""))
  end
  before = File.read("mall/bin/mall.rb")
  assert_equal 0, Dir.chdir("mall") { Cybertrain::CLI.run(["generate", "job", "audit"]) }
  assert_equal before, File.read("mall/bin/mall.rb")
  assert_nil File.read("mall/bin/db.rb").index("\nrequire \"cybertrain/jobs\"")
end

test "an app that requires \"cybertrain\" gets the line of a package's subsystem, once" do
  add = lambda { |features| Cybertrain::CLI::Templates.add_requires("mall", features) }
  before = File.read("mall/bin/mall.rb")
  add.call(["cybertrain/jobs"])
  assert_equal before, File.read("mall/bin/mall.rb")
  add.call(["cybertrain/jobs", "cybertrain/streams"])
  ["mall/bin/mall.rb", "mall/bin/db.rb"].each do |path|
    text = File.read(path)
    assert_equal 1, text.split("\n").count { |l| l.start_with?("require \"cybertrain/streams\"") }
    assert_nil text.index("\nrequire \"cybertrain/jobs\"")
  end
  added = File.read("mall/bin/mall.rb")
  add.call(["cybertrain/streams"])
  assert_equal added, File.read("mall/bin/mall.rb")
  # A line the catalog has no row for is the framework's, as before.
  add.call(["cybertrain/net/tls"])
  assert_equal added, File.read("mall/bin/mall.rb")
end

test "the agent access is a package's too: its line stands beside require \"cybertrain\"" do
  Cybertrain::CLI::Templates.add_requires("mall", ["cybertrain/agent"])
  ["mall/bin/mall.rb", "mall/bin/db.rb"].each do |path|
    assert_equal 1, File.read(path).split("\n").count { |l| l.start_with?("require \"cybertrain/agent\"") }
  end
end

GEN_LINE = "require \"cybertrain/generator/agent\""

def with_gen_line(text) = Cybertrain::CLI::Templates.with_gen_extension(text, "cybertrain/generator/agent")

test "an extension's line stands in bin/gen.rb after the generator's, once" do
  add = lambda { Cybertrain::CLI::Templates.add_gen_extension("mall", "cybertrain/generator/agent") }
  before = File.read("mall/bin/gen.rb")
  assert_equal 1, before.scan("require \"cybertrain/generator\"\nrequire_relative \"../gen/route_files\"\n" \
                              "require_relative \"../config/routes\"\n").size
  assert_nil add.call
  added = File.read("mall/bin/gen.rb")
  assert_equal before.sub("require_relative", "#{GEN_LINE}\nrequire_relative"), added
  assert_nil add.call
  assert_equal added, File.read("mall/bin/gen.rb")
  # One more extension comes after it: gen asks them in the order of the lines.
  Cybertrain::CLI::Templates.add_gen_extension("mall", "cybertrain/generator/other")
  assert_equal added.sub("#{GEN_LINE}\n", "#{GEN_LINE}\nrequire \"cybertrain/generator/other\"\n"), File.read("mall/bin/gen.rb")
end

test "a line in bin/gen.rb counts in either quote and with parentheses, not in a comment or a text" do
  head = "require 'cybertrain/generator'\n"
  tail = "require_relative \"../config/routes\"\n"
  ["require 'cybertrain/generator/agent'", "require(\"cybertrain/generator/agent\")", "#{GEN_LINE} # agents"].each do |line|
    text = "#{head}#{line}\n#{tail}"
    assert_equal text, with_gen_line(text)
  end
  assert_equal "#{head}#{GEN_LINE}\n# #{GEN_LINE}\n#{tail}", with_gen_line("#{head}# #{GEN_LINE}\n#{tail}")
  help = "HELP = <<~TEXT\n  #{GEN_LINE}\nTEXT\n"
  assert_equal "#{head}#{GEN_LINE}\n#{tail}#{help}", with_gen_line("#{head}#{tail}#{help}")
  # Without the generator's own line there is no place but the first.
  assert_equal "#{GEN_LINE}\n#{tail}", with_gen_line(tail)
end

test "an extension's line stands with the generator's, not where another line of the framework is" do
  tail = "require_relative \"../config/routes\"\n"
  head = "require \"cybertrain/generator\"\n"
  optional = "begin\n  require \"cybertrain/generator/other\"\nrescue LoadError\n  nil\nend\n"
  assert_equal "#{head}#{GEN_LINE}\n#{optional}#{tail}", with_gen_line(head + optional + tail)
  assert_equal "#{head}#{GEN_LINE}\n#{tail}require \"cybertrain/schema\"\n", with_gen_line("#{head}#{tail}require \"cybertrain/schema\"\n")
  # Those that follow it stay above, a comment or a blank line between them or not.
  followed = "#{head}require \"json\"\n\n# The payments' part.\nrequire('cybertrain/generator/other')\n"
  assert_equal "#{followed}#{GEN_LINE}\n\n#{optional}#{tail}", with_gen_line("#{followed}\n#{optional}#{tail}")
  # Without the generator's line an indented one is no place either.
  assert_equal "#{GEN_LINE}\n#{optional}#{tail}", with_gen_line(optional + tail)
end

test "without the generator's line the extension's stays below a shebang and the magic comments" do
  tail = "require_relative \"../config/routes\"\n"
  ["#!/usr/bin/env ruby\n", "# frozen_string_literal: true\n", "#!/usr/bin/env ruby\n# frozen_string_literal: true\n",
   "# -*- coding: utf-8 -*-\n", "# The shop's gen.\n\n# encoding: UTF-8\n# frozen-string-literal: true\n"].each do |head|
    assert_equal "#{head}#{GEN_LINE}\n#{tail}", with_gen_line(head + tail)
  end
  # Another comment stays with the code below it, and one further down is no magic comment.
  about = "# The routes.\n#{tail}# frozen_string_literal: true\n"
  assert_equal "#!/usr/bin/env ruby\n#{GEN_LINE}\n#{about}", with_gen_line("#!/usr/bin/env ruby\n#{about}")
  assert_equal "# frozen_string_literal: true\n#{GEN_LINE}\n", with_gen_line("# frozen_string_literal: true\n")
end

test "without bin/gen.rb the line to add is printed, and nothing is written" do
  File.delete("mall/bin/gen.rb")
  assert_nil Cybertrain::CLI::Templates.add_gen_extension("mall", "cybertrain/generator/agent")
  refute File.exist?("mall/bin/gen.rb")
end

test "a name given as the class name is not doubled: SendDigestJob is send_digest_job.rb" do
  assert_equal 0, generate(["SendDigestJob"])
  refute File.exist?("shop/app/jobs/send_digest_job_job.rb")
  assert File.read("shop/app/jobs/send_digest_job.rb").start_with?("class SendDigestJob < ApplicationJob\n")
end

test "--retry writes a retry_on line each, and spin run gen's scan reads them" do
  assert_equal 0, generate(["Admin::Report", "--retry", "Cybertrain::Mailer::TimeoutError:60:5",
                            "--retry", "StandardError:polynomially_longer:20"])
  source = File.read("shop/app/jobs/admin/report_job.rb")
  assert source.start_with?("module Admin\n  class ReportJob < ApplicationJob\n" \
                            "    retry_on Cybertrain::Mailer::TimeoutError, wait: 60, attempts: 5\n" \
                            "    retry_on StandardError, wait: :polynomially_longer, attempts: 20\n\n")
  assert_includes File.read("shop/test/jobs/admin/report_job_test.rb"), "class Admin::ReportJobTest < ActiveSupport::TestCase\n"
  infos = Cybertrain::Gen::JobScan.scan_dir("shop/app/jobs")
  assert_equal ["ApplicationJob", "Admin::ReportJob", "SendDigestJob"], infos.map { |i| i.class_name }
  out = Cybertrain::Gen::JobsEmitter.emit(infos)
  assert_includes out, "retry_later(run, e, 60, false, 5)"
  assert_includes out, "retry_later(run, e, 0, true, 20)"
  assert_includes out, "Cybertrain::Job.register(\"Admin::ReportJob\", concurrency: 0, concurrency_key: \"\", max_attempts: 20)"
end

test "an existing, different file is refused unless --force" do
  File.write("shop/app/jobs/send_digest_job.rb", "class SendDigestJob < ApplicationJob\nend\n")
  assert_equal 1, generate(["send_digest_job"])
  assert_equal "class SendDigestJob < ApplicationJob\nend\n", File.read("shop/app/jobs/send_digest_job.rb")
  assert_equal 0, generate(["send_digest", "--force"])
  assert_includes File.read("shop/app/jobs/send_digest_job.rb"), "  def perform(*args)\n"
  assert_equal 0, generate(["send_digest"])
end

test "bad names, bad --retry values and usage are rejected" do
  assert_equal 1, generate(["9lives"])
  assert_equal 1, generate([])
  assert_equal 1, generate(["a", "b"])
  assert_equal 1, generate(["a", "--retry"])
  assert_equal 1, generate(["a", "--wait", "3"])
  assert_equal 1, generate(["a", "--retry", "TimeoutError:60"])
  assert_equal 1, generate(["a", "--retry", "TimeoutError:5.minutes:3"])
  assert_equal 1, generate(["a", "--retry", "TimeoutError:60:0"])
  assert_equal 1, generate(["a", "--retry", "timeout:60:3"])
  refute File.exist?("shop/app/jobs/a_job.rb")
  assert_equal 1, Cybertrain::CLI.run(["generate", "job", "prices"])
end

Cybertrain::Test.run!
