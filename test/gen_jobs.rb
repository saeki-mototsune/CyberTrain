require "tmpdir"
require "fileutils"
require "cybertrain/test"
require "cybertrain/generator"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/jobs_emitter"
require_relative "support/file_tree"
require_relative "support/spinel_http"

# The job generator as text (CRuby-portable, no database): Gen::JobScan
# reads app/jobs/**/*.rb, Gen::JobsEmitter writes gen/jobs.rb. The
# fixture app's WelcomeJob and Admin::ReportJob, then small app trees
# written to a temporary directory for the orderings and the refusals
# (test/gen_jobs_compiles.rb runs the fixture's generated code).
FIXTURE = "test/fixtures/gen_app"
TMP = Dir.mktmpdir("cybertrain-gen-jobs")

at_exit { FileTree.remove(TMP) }

# A fresh app tree under TMP with `files` ({ "app/jobs/x_job.rb" => source }).
def app_tree(files)
  root = Dir.mktmpdir("app", TMP)
  files.each do |rel, source|
    path = File.join(root, rel)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, source)
  end
  root
end

def scan_jobs(root)
  Cybertrain::Gen::JobScan.scan_dir("#{root}/app/jobs")
end

def emit(root)
  Cybertrain::Gen::JobsEmitter.emit(scan_jobs(root))
end

# The message of the JobScan::Error scanning `root` raises.
def refusal(root)
  scan_jobs(root)
  flunk("expected Gen::JobScan::Error")
  ""
rescue Cybertrain::Gen::JobScan::Error => e
  Cybertrain::Test.count_assertion
  e.message
end

# One job class with `macro` as its first body line.
def job_source(name, *macros)
  out = +"class #{name} < Cybertrain::Job::Base\n"
  macros.each { |m| out << "  #{m}\n" }
  out << "\n  def perform(args)\n    nil\n  end\nend\n"
  out
end

# Asserts the pieces appear in `text` in this order.
def assert_in_order(text, pieces)
  at = 0
  pieces.each do |piece|
    found = text.index(piece, at)
    Cybertrain::Test.count_assertion
    flunk("#{piece.inspect} not found after offset #{at} in:\n#{text}") if found.nil?
    at = found + piece.size
  end
end

test "the fixture's jobs: WelcomeJob and Admin::ReportJob with their policies in declaration order" do
  infos = scan_jobs(FIXTURE)
  assert_equal ["Admin::ReportJob", "DigestJob", "WelcomeJob"], infos.map { |i| i.class_name }
  assert_equal "Admin::ReportJob", infos[1].superclass_name
  welcome = infos[2]
  assert_equal "#{FIXTURE}/app/jobs/welcome_job.rb", welcome.file
  assert_equal "Cybertrain::Job::Base", welcome.superclass_name
  assert_equal ["retry", "discard"], welcome.policies.map { |p| p.policy_kind }
  assert_equal ["Cybertrain::Mailer::TimeoutError", "ArgumentError"], welcome.policies.map { |p| p.exception_class }
  assert_equal [60, 0], welcome.policies.map { |p| p.wait_base }
  assert_equal [false, false], welcome.policies.map { |p| p.polynomial }
  assert_equal [5, 0], welcome.policies.map { |p| p.attempts }
  assert_equal 1, welcome.concurrency_to
  assert_equal "user_id", welcome.concurrency_key
  assert welcome.has_perform
  report = infos[0]
  assert_equal ["retry", "discard"], report.policies.map { |p| p.policy_kind }
  assert_equal ["StandardError", "ArgumentError"], report.policies.map { |p| p.exception_class }
  assert_equal [0, true, 20], [report.policies[0].wait_base, report.policies[0].polynomial, report.policies[0].attempts]
  assert_equal 0, report.concurrency_to
  assert_equal "", report.concurrency_key
end

test "WelcomeJob's run_job: the retry arm with the hook behind OUTCOME_FAILED, then the discard arm" do
  out = Cybertrain::Gen::JobsEmitter.emit(scan_jobs(FIXTURE))
  assert_in_order(out, [
    "class WelcomeJob < Cybertrain::Job::Base\n",
    "  def self.run_job(run)\n" \
    "    job = new\n" \
    "    begin\n" \
    "      job.perform_list(job.take_run(run, true))\n" \
    "    rescue ::Cybertrain::Mailer::TimeoutError => e\n" \
    "      if Cybertrain::Job.retry_later(run, e, 60, false, 5) == Cybertrain::Job::OUTCOME_FAILED\n" \
    "        job.retries_exhausted(e)\n" \
    "      end\n" \
    "    rescue ::ArgumentError => e\n" \
    "      Cybertrain::Job.discard(run, e)\n" \
    "    end\n" \
    "    nil\n" \
    "  end\n",
    "Cybertrain::Job.register(\"WelcomeJob\", concurrency: 1, concurrency_key: \"user_id\", max_attempts: 5) { |run| WelcomeJob.run_job(run) }\n"
  ])
  # The discard arm never hands Job.discard's answer to the hook.
  discard = out.index("Cybertrain::Job.discard(run, e)")
  refute out[discard, 80].to_s.include?("retries_exhausted")
end

test "Admin::ReportJob is reopened in its module, polynomially longer with 20 attempts, no key" do
  out = Cybertrain::Gen::JobsEmitter.emit(scan_jobs(FIXTURE))
  assert_in_order(out, [
    "module Admin\n  class ReportJob < ::Cybertrain::Job::Base\n",
    "    def self.job_kind\n      \"Admin::ReportJob\"\n    end\n",
    "      rescue ::StandardError => e\n" \
    "        if Cybertrain::Job.retry_later(run, e, 0, true, 20) == Cybertrain::Job::OUTCOME_FAILED\n",
    "      rescue ::ArgumentError => e\n        Cybertrain::Job.discard(run, e)\n"
  ])
  assert_includes out, "Cybertrain::Job.register(\"Admin::ReportJob\", concurrency: 0, concurrency_key: \"\", max_attempts: 20) " \
                       "{ |run| Admin::ReportJob.run_job(run) }\n"
  # The registrations follow every class reopening.
  assert out.index("Cybertrain::Job.register(") > out.rindex("  def self.run_job(run)\n")
end

test "the enqueueing methods take perform's own parameters, and perform_list gives them back" do
  out = Cybertrain::Gen::JobsEmitter.emit(scan_jobs(FIXTURE))
  assert_in_order(out, [
    "class WelcomeJob",
    "  def self.arguments_of(args)\n    job_list = Cybertrain::Job::Arguments.list\n    job_list << args\n    job_list\n  end\n",
    "  def self.perform_later(args)\n    enqueue_list(new, job_kind, arguments_of(args), Time.current)\n  end\n",
    "  def self.perform_at(job_time, args)\n    enqueue_list(new, job_kind, arguments_of(args), job_time)\n  end\n",
    "  def self.perform_in(job_time, args)\n    enqueue_list(new, job_kind, arguments_of(args), Time.current + job_time)\n  end\n",
    "  def self.perform_now(args)\n    new.perform_list(arguments_of(args))\n  end\n",
    "  def perform_list(job_list)\n    Cybertrain::Job::Arguments.check_count(job_list.size, 1, 1)\n" \
    "    args = job_list[0]\n    perform(args)\n  end\n"
  ])
end

test "the arms keep declaration order: discard_on written before retry_on comes first" do
  root = app_tree("app/jobs/sweep_job.rb" => job_source("SweepJob", "discard_on ArgumentError", "retry_on StandardError, attempts: 3"))
  out = emit(root)
  assert_in_order(out, [
    "    rescue ::ArgumentError => e\n      Cybertrain::Job.discard(run, e)\n",
    "    rescue ::StandardError => e\n      if Cybertrain::Job.retry_later(run, e, 3, false, 3) == Cybertrain::Job::OUTCOME_FAILED\n"
  ])
  # Unlimited, no key; the default wait is 3 seconds; no concurrency.
  assert_includes out, "Cybertrain::Job.register(\"SweepJob\", concurrency: 0, concurrency_key: \"\", max_attempts: 3)"
end

test "a job without policies runs perform with no rescue; max_attempts 0" do
  root = app_tree("app/jobs/plain_job.rb" => job_source("PlainJob"))
  out = emit(root)
  assert_includes out, "  def self.run_job(run)\n    job = new\n    job.perform_list(job.take_run(run, true))\n    nil\n  end\n"
  assert_includes out, "Cybertrain::Job.register(\"PlainJob\", concurrency: 0, concurrency_key: \"\", max_attempts: 0) { |run| PlainJob.run_job(run) }\n"
end

test "max_attempts is the largest attempts: of the retry lines" do
  root = app_tree("app/jobs/many_job.rb" => job_source("ManyJob", "retry_on ArgumentError, attempts: 9, wait: 1",
                                                       "retry_on(StandardError, wait: 2)", "limits_concurrency to: 3"))
  out = emit(root)
  assert_includes out, "retry_later(run, e, 1, false, 9)"
  assert_includes out, "retry_later(run, e, 2, false, 5)"
  assert_includes out, "Cybertrain::Job.register(\"ManyJob\", concurrency: 3, concurrency_key: \"\", max_attempts: 9)"
end

# The generated source of one job whose perform has the parameters `params`.
def emit_perform(params)
  emit(app_tree("app/jobs/p_job.rb" => "class PJob < ActiveJob::Base\n  def perform#{params}\n    nil\n  end\nend\n"))
end

test "every kind of parameter: defaults are left to perform, keywords travel as a Hash at the list's end" do
  out = emit_perform("(room, ids = [1, 2],\n              *rest, by:, at: nil, **opts)")
  assert_in_order(out, [
    "class PJob < ActiveJob::Base\n",
    "  def self.perform_later(room, ids = Cybertrain::Job::Arguments::LEFT_OUT, *rest, by:, at: Cybertrain::Job::Arguments::LEFT_OUT, **opts)\n" \
    "    enqueue_list(new, job_kind, arguments_of(room, ids, *rest, by: by, at: at, **opts), Time.current)\n",
    "    job_keywords = Cybertrain::Job::Arguments.take_keywords(job_list, 1, [\"by\", \"at\"], true)\n" \
    "    Cybertrain::Job::Arguments.check_count(job_list.size, 1, -1)\n" \
    "    room = job_list[0]\n" \
    "    ids = job_list.size > 1 ? job_list[1] : ([1, 2])\n" \
    "    rest = job_list.drop(2)\n" \
    "    by = Cybertrain::Job::Arguments.keyword(job_keywords, :by)\n" \
    "    at = job_keywords.key?(:at) ? job_keywords[:at] : (nil)\n" \
    "    opts = job_keywords.reject { |key, _| [\"by\", \"at\"].include?(key.to_s) }\n" \
    "    perform(room, ids, *rest, by: by, at: at, **opts)\n"
  ])
  # A bare JSON payload is the keywords of a perform that takes nothing else.
  assert_includes emit_perform("(by:)"), "job.take_run(run, false)"
  ["", "; end", " = 3"].each { |none| assert_includes emit_perform(none), "  def self.perform_later\n" }
  assert_includes emit_perform(" user, board"), "  def self.perform_later(user, board)\n"
end

test "a perform gen cannot pass on is refused with its file and the way out" do
  {
    "(*)" => "gen cannot pass on the parameter `*`; give each one a name, and take no block",
    "(a, &blk)" => "gen cannot pass on the parameter `&blk`; give each one a name, and take no block",
    "((a, b))" => "gen cannot pass on the parameter `(a, b)`; give each one a name, and take no block",
    "(if:)" => "gen cannot pass on a parameter named `if`; give it another name",
    "(job_list)" => "gen cannot pass on a parameter named `job_list`; give it another name",
    "(a = 1, b)" => "the required parameter `b` comes after an optional one; put it before"
  }.each do |params, why|
    root = app_tree("app/jobs/p_job.rb" => "class PJob < ActiveJob::Base\n  def perform#{params}\n    nil\n  end\nend\n")
    assert_equal "#{root}/app/jobs/p_job.rb:2: perform: #{why}", refusal(root)
  end
end

test "class Room::DestroyJob is written as the application writes it; gen/app.rb opens a namespace nobody defines" do
  job = "  def perform(room) = nil\nend\n"
  root = app_tree("app/models/room.rb" => "class Room < ApplicationRecord\nend\n",
                  "app/jobs/room/destroy_job.rb" => "class Room::DestroyJob < ApplicationJob\n" + job,
                  "app/jobs/bot/ping_job.rb" => "class Bot::PingJob < ApplicationJob\n" + job,
                  "app/jobs/application_job.rb" => "class ApplicationJob < ActiveJob::Base\nend\n")
  infos = scan_jobs(root)
  assert_equal ["ApplicationJob", "Bot::PingJob", "Room::DestroyJob"], infos.map { |i| i.class_name }
  out = Cybertrain::Gen::JobsEmitter.emit(infos, ["Room"])
  assert_includes out, "class Room::DestroyJob < ApplicationJob\n"
  assert_includes out, "    when \"Room\" then ::Room.find(id)\n"
  assert_equal ["Bot"], Cybertrain::Gen::JobScan.missing_namespaces(root)
  assert_in_order(Cybertrain::Gen::Manifest.emit(root), ["module Bot\nend\n", "require_relative \"../app/models/room\"\n",
                                                         "require_relative \"../app/jobs/bot/ping_job\"\n"])
  # Room is no module gen could open before app/models/room.rb loads.
  File.write(File.join(root, "app/jobs/bot/ping_job.rb"), "class Room::Parts::PingJob < ApplicationJob\n" + job)
  msg = assert_raises("Error") { Cybertrain::Gen::JobScan.missing_namespaces(root) }
  assert_equal "a job under app/jobs is named in Room::Parts, which nothing defines; write `module Parts; end` in Room", msg
end

test "a base class without perform is no job: its policies reach the jobs under it" do
  root = app_tree("app/jobs/a_base.rb" => "class WebhookBase < ActiveJob::Base\n  discard_on KeyError\nend\n",
                  "app/jobs/b_job.rb" => "class SendJob < WebhookBase\n  def perform(id) = nil\nend\n")
  out = emit(root)
  refute out.include?("class WebhookBase")
  refute out.include?("register(\"WebhookBase\"")
  assert_in_order(out, ["class SendJob < WebhookBase\n", "rescue ::KeyError => e\n"])
end

test "no job class: gen/jobs.rb is the header alone" do
  assert_equal "# Generated by `spin run gen` from app/jobs. Do not edit.\n", Cybertrain::Gen::JobsEmitter.emit([])
  root = app_tree("app/models/post.rb" => "class Post\nend\n")
  assert_equal 0, scan_jobs(root).size
end

test "a class in app/jobs that does not inherit Job::Base is skipped" do
  root = app_tree(
    "app/jobs/job_helpers.rb" => "module JobHelpers\n  def self.retry_on(x) = x\nend\n",
    "app/jobs/plain.rb" => "class Plain\n  retry_on Whatever, wait: 5.minutes\nend\n",
    "app/jobs/real_job.rb" => job_source("RealJob")
  )
  assert_equal ["RealJob"], scan_jobs(root).map { |i| i.class_name }
end

test "a macro it cannot read stops generation with the one-line message" do
  [
    "retry_on ArgumentError do |job, error|",
    "retry_on ArgumentError, wait: 5.minutes",
    "retry_on ArgumentError, :wait => 5",
    "retry_on ArgumentError,",
    "retry_on ArgumentError, wait: ->(n) { n }",
    "retry_on ArgumentError, StandardError",
    "retry_on ArgumentError, tries: 3",
    "retry_on ArgumentError, attempts: 0",
    "discard_on ArgumentError, wait: 1",
    "limits_concurrency to: 1, key: :user_id",
    "limits_concurrency to: n"
  ].each do |line|
    root = app_tree("app/jobs/x_job.rb" => job_source("XJob", line))
    assert_equal "#{root}/app/jobs/x_job.rb:2: #{line} -- write retry_on/discard_on/limits_concurrency on one line with literal values",
                 refusal(root)
  end
  # A comment is no part of the line (docs/design.md D190).
  root = app_tree("app/jobs/x_job.rb" => job_source("XJob", "retry_on ArgumentError, wait: 5 # five seconds"))
  assert_equal 5, scan_jobs(root)[0].policies[0].wait_base
end

test "a macro inside a method is code, not a declaration" do
  source = "class CodeJob < Cybertrain::Job::Base\n  def perform(args)\n    retry_on = 3\n    discard_on(retry_on)\n  end\nend\n"
  infos = scan_jobs(app_tree("app/jobs/code_job.rb" => source))
  assert_equal 0, infos[0].policies.size
end

test "rule 89: a class the program does not define is refused" do
  root = app_tree("app/jobs/x_job.rb" => job_source("XJob", "retry_on Cybertrain::Mailer::Gone, attempts: 2"))
  assert_equal "#{root}/app/jobs/x_job.rb:2: Cybertrain::Mailer::Gone is not a class this program defines (spikes/NOTES.md rule 89)",
               refusal(root)
  root = app_tree("app/jobs/x_job.rb" => job_source("XJob", "discard_on MissingError"))
  assert_equal "#{root}/app/jobs/x_job.rb:2: MissingError is not a class this program defines (spikes/NOTES.md rule 89)",
               refusal(root)
end

test "rule 89: application classes from app/models, application_job.rb and above the macro are accepted" do
  root = app_tree(
    "app/models/billing.rb" => "module Billing\n  class Declined < StandardError\n  end\nend\n",
    "app/jobs/application_job.rb" => "class ApplicationJob < Cybertrain::Job::Base\nend\n\nclass Gone < StandardError; end\n",
    "app/jobs/charge_job.rb" => "class Late < StandardError\nend\n\n" +
      job_source("ChargeJob", "retry_on Billing::Declined, attempts: 2", "discard_on Gone", "discard_on Late"),
    "app/jobs/nested_job.rb" => "class NestedJob < ApplicationJob\n  class Stuck < StandardError; end\n  retry_on Stuck\n\n  def perform(args) = nil\nend\n"
  )
  infos = scan_jobs(root)
  # ApplicationJob is scanned first (JobsEmitter writes nothing for it).
  assert_equal ["ApplicationJob", "ChargeJob", "NestedJob"], infos.map { |i| i.class_name }
  assert_equal ["Billing::Declined", "Gone", "Late"], infos[1].policies.map { |p| p.exception_class }
  # Written as `Stuck` inside the class: the arm names it in full.
  assert_equal ["NestedJob::Stuck"], infos[2].policies.map { |p| p.exception_class }
  assert_equal "ApplicationJob", infos[2].superclass_name
end

test "rule 89: a class defined where it does not load before the job is refused, naming the file" do
  root = app_tree("app/services/errors.rb" => "class ServiceError < StandardError\nend\n",
                  "app/jobs/x_job.rb" => job_source("XJob", "retry_on ServiceError"))
  assert_equal "#{root}/app/jobs/x_job.rb:2: ServiceError is defined in #{root}/app/services/errors.rb, which does not load " \
               "before this job -- define it in app/models, app/jobs/application_job.rb or this file, " \
               "or require_relative its file from config/app.rb", refusal(root)
  # Another job file, and this file below the macro.
  root = app_tree("app/jobs/a_job.rb" => job_source("AJob") + "class AError < StandardError; end\n",
                  "app/jobs/b_job.rb" => job_source("BJob", "discard_on AError"))
  assert_includes refusal(root), "b_job.rb:2: AError is defined in #{root}/app/jobs/a_job.rb, which does not load before this job"
  root = app_tree("app/jobs/c_job.rb" => job_source("CJob", "discard_on CError") + "class CError < StandardError; end\n")
  assert_includes refusal(root), "c_job.rb:2: CError is defined in #{root}/app/jobs/c_job.rb, which does not load before this job"
  # ApplicationJob itself: only above its macro.
  root = app_tree("app/jobs/application_job.rb" => "class ApplicationJob < Cybertrain::Job::Base\n  discard_on BaseError\nend\n" \
                                                   "class BaseError < StandardError; end\n")
  assert_includes refusal(root), "application_job.rb:2: BaseError is defined in #{root}/app/jobs/application_job.rb, which does not load"
end

test "rule 89: a lib/ class config/app.rb reaches through require_relative loads before the jobs" do
  root = app_tree(
    "config/app.rb" => "# settings\nrequire_relative \"../lib/counterparties\" # the adapters\n",
    "lib/counterparties.rb" => "require_relative(\"counterparties/errors.rb\")\n\nmodule Counterparties\nend\n",
    "lib/counterparties/errors.rb" => "module Counterparties\n  class FetchError < StandardError\n  end\nend\n" \
                                     "class Counterparties::Gone < Counterparties::FetchError; end\n",
    "app/jobs/pull_job.rb" => job_source("PullJob", "retry_on Counterparties::FetchError, wait: 60, attempts: 3",
                                         "discard_on Counterparties::Gone"),
    "app/jobs/nested/sync_job.rb" => "module Counterparties\n  class SyncJob < Cybertrain::Job::Base\n" \
                                     "    retry_on FetchError\n\n    def perform(args) = nil\n  end\nend\n"
  )
  infos = scan_jobs(root)
  assert_equal ["Counterparties::SyncJob", "PullJob"], infos.map { |i| i.class_name }
  assert_equal ["Counterparties::FetchError"], infos[0].policies.map { |p| p.exception_class }
  assert_equal ["Counterparties::FetchError", "Counterparties::Gone"], infos[1].policies.map { |p| p.exception_class }
  assert_equal [60, 3], [infos[1].policies[0].wait_base, infos[1].policies[0].attempts]
  # A class config/app.rb defines itself counts too.
  root = app_tree("config/app.rb" => "class SettingsError < StandardError; end\n",
                  "app/jobs/x_job.rb" => job_source("XJob", "discard_on SettingsError"))
  assert_equal ["SettingsError"], scan_jobs(root)[0].policies.map { |p| p.exception_class }
end

test "rule 89: a lib/ class config/app.rb does not reach is refused, naming its file" do
  # Nothing requires lib/errors.rb: config/app.rb's other lines are not a
  # require_relative of a literal (a variable, a `require`, one inside a
  # string), a path outside the app is not followed, a missing file is
  # skipped.
  root = app_tree(
    "config/app.rb" => "name = \"errors\"\nrequire_relative name\nrequire \"lib/errors\"\nputs \"require_relative '../lib/errors'\"\n" \
                       "require_relative \"../../outside\"\nrequire_relative \"../lib/missing\"\n",
    "lib/errors.rb" => "class FetchError < StandardError\nend\n",
    "app/jobs/x_job.rb" => job_source("XJob", "retry_on FetchError")
  )
  assert_equal "#{root}/app/jobs/x_job.rb:2: FetchError is defined in #{root}/lib/errors.rb, which does not load before " \
               "this job -- define it in app/models, app/jobs/application_job.rb or this file, " \
               "or require_relative its file from config/app.rb", refusal(root)
  # Without config/app.rb at all, the same.
  root = app_tree("lib/errors.rb" => "class FetchError < StandardError\nend\n",
                  "app/jobs/x_job.rb" => job_source("XJob", "retry_on FetchError"))
  assert_includes refusal(root), "FetchError is defined in #{root}/lib/errors.rb, which does not load before this job"
  # A file that requires itself is read once.
  root = app_tree("config/app.rb" => "require_relative \"../lib/a\"\n", "lib/a.rb" => "require_relative \"a\"\n")
  assert_equal ["#{root}/config/app.rb", "#{root}/lib/a.rb"], Cybertrain::Gen::JobScan.config_files(root)
end

test "ApplicationJob is not a job; its policies and limit follow its subclasses' own" do
  root = app_tree(
    "app/jobs/application_job.rb" => "class ApplicationJob < Cybertrain::Job::Base\n  discard_on KeyError\n  limits_concurrency to: 2\nend\n",
    "app/jobs/own_job.rb" => "class OwnJob < ApplicationJob\n  retry_on IOError, attempts: 7\n\n  def perform(args) = nil\nend\n",
    "app/jobs/bare_job.rb" => "class BareJob < Cybertrain::Job::Base\n  def perform(args) = nil\nend\n"
  )
  out = emit(root)
  refute out.include?("class ApplicationJob")
  refute out.include?("\"ApplicationJob\"")
  assert_in_order(out, ["class OwnJob < ApplicationJob\n", "rescue ::IOError => e\n", "rescue ::KeyError => e\n"])
  assert_includes out, "register(\"OwnJob\", concurrency: 2, concurrency_key: \"\", max_attempts: 7)"
  # Not a subclass of ApplicationJob: none of it.
  assert_includes out, "register(\"BareJob\", concurrency: 0, concurrency_key: \"\", max_attempts: 0)"
end

test "a job class without perform, or redefining a generated class method, is refused" do
  root = app_tree("app/jobs/idle_job.rb" => "class IdleJob < Cybertrain::Job::Base\n  retry_on IOError\nend\n")
  assert_equal "#{root}/app/jobs/idle_job.rb: IdleJob defines no perform; a job class needs one " \
               "(Cybertrain::Job::Base#perform raises NotImplementedError)", refusal(root)
  root = app_tree("app/jobs/x_job.rb" => "class XJob < Cybertrain::Job::Base\n  def self.perform_later(args) = 1\n  def perform(args) = nil\nend\n")
  assert_equal "#{root}/app/jobs/x_job.rb:2: perform_later is generated into every job class (gen/jobs.rb); " \
               "give the method another name", refusal(root)
end

test "the manifest requires the mailer, then the job files, application_job first, then gen/jobs, before the controllers" do
  app = Cybertrain::Gen::Manifest.emit(FIXTURE)
  assert_in_order(app, [
    "require \"cybertrain/mailer\"\n",
    "require_relative \"../app/models/post\"\n",
    "require_relative \"../app/jobs/admin/report_job\"\n",
    "require_relative \"../app/jobs/digest_job\"\n",
    "require_relative \"../app/jobs/welcome_job\"\n",
    "require_relative \"jobs\"\n",
    "require_relative \"../app/controllers/application_controller\"\n"
  ])
  root = app_tree("app/jobs/application_job.rb" => "class ApplicationJob < Cybertrain::Job::Base\nend\n",
                  "app/jobs/admin/sync_job.rb" => "module Admin\n" + job_source("SyncJob", "retry_on Cybertrain::Net::TimeoutError") + "end\n")
  app = Cybertrain::Gen::Manifest.emit(root)
  assert_in_order(app, ["require \"cybertrain/net/socket\"\n", "require_relative \"../app/jobs/application_job\"\n",
                        "require_relative \"../app/jobs/admin/sync_job\"\n", "require_relative \"jobs\"\n"])
  refute app.include?("cybertrain/mailer")
end

test "every job class is scanned: two in one file, one nested in a class, and a grandchild" do
  root = app_tree(
    "app/jobs/application_job.rb" => "class ApplicationJob < Cybertrain::Job::Base\n  discard_on KeyError\nend\n",
    "app/jobs/a_mid_job.rb" => "class MidJob < ApplicationJob\n  retry_on IOError, attempts: 4\n  limits_concurrency to: 2, key: \"site\"\n\n" \
                               "  def perform(args) = nil\nend\n",
    "app/jobs/pair_jobs.rb" => job_source("FirstJob") + "\n" + job_source("SecondJob", "retry_on IOError, attempts: 2"),
    "app/jobs/outer.rb" => "class Outer\n  def helper = 1\n\n  class InnerJob < Cybertrain::Job::Base\n    discard_on ArgumentError\n\n" \
                           "    def perform(args) = nil\n  end\nend\n",
    "app/jobs/z_leaf_job.rb" => "class LeafJob < MidJob\n  discard_on ArgumentError\nend\n"
  )
  infos = scan_jobs(root)
  assert_equal ["ApplicationJob", "MidJob", "Outer::InnerJob", "FirstJob", "SecondJob", "LeafJob"], infos.map { |i| i.class_name }
  assert_equal ["ApplicationJob", "MidJob"], infos.map { |i| i.superclass_name }.values_at(1, 5)
  assert_equal ["class"], infos[2].scope_keywords
  out = Cybertrain::Gen::JobsEmitter.emit(infos)
  assert_includes out, "class SecondJob < Cybertrain::Job::Base\n"
  assert_includes out, "register(\"SecondJob\", concurrency: 0, concurrency_key: \"\", max_attempts: 2)"
  # Outer is a class: reopened as one, the arm anchored at the top level.
  assert_in_order(out, ["class Outer\n  class InnerJob < ::Cybertrain::Job::Base\n", "      rescue ::ArgumentError => e\n"])
  assert_includes out, "register(\"Outer::InnerJob\", concurrency: 0"
  # The grandchild: its own arm, then MidJob's, then ApplicationJob's; MidJob's limit.
  leaf = out[out.index("class LeafJob < MidJob\n"), out.size].to_s
  assert_in_order(leaf, ["rescue ::ArgumentError => e\n", "rescue ::IOError => e\n", "rescue ::KeyError => e\n"])
  assert_includes out, "Cybertrain::Job.register(\"LeafJob\", concurrency: 2, concurrency_key: \"site\", max_attempts: 4) { |run| LeafJob.run_job(run) }\n"
end

test "a job's superclass must load before it; < ApplicationJob needs application_job.rb" do
  root = app_tree("app/jobs/a_leaf_job.rb" => "class LeafJob < MidJob\nend\n",
                  "app/jobs/b_mid_job.rb" => job_source("MidJob"))
  assert_equal "#{root}/app/jobs/a_leaf_job.rb:1: MidJob is defined in #{root}/app/jobs/b_mid_job.rb, which does not load " \
               "before this job -- define it in app/jobs/application_job.rb, above it in this file, or in a file that sorts before this one",
               refusal(root)
  root = app_tree("app/jobs/x_job.rb" => "class XJob < ApplicationJob\n  def perform(args) = nil\nend\n")
  assert_equal "#{root}/app/jobs/x_job.rb:1: XJob inherits ApplicationJob, which app/jobs/application_job.rb does not define", refusal(root)
  # A class whose superclass is no job class is still not a job.
  root = app_tree("app/jobs/x.rb" => "class Thing < Struct\n  retry_on Whatever, wait: 5.minutes\nend\n")
  assert_equal 0, scan_jobs(root).size
end

test "framework errors: those require \"cybertrain\" loads need no require line, the mailer's do" do
  root = app_tree("app/jobs/db_job.rb" => job_source("DbJob", "retry_on Cybertrain::DB::Error, attempts: 3",
                                                     "discard_on Cybertrain::Template::SyntaxError"))
  assert_equal [], Cybertrain::Gen::JobScan.framework_files(scan_jobs(root))
  refute Cybertrain::Gen::Manifest.emit(root).include?("require \"cybertrain/")
  assert_includes emit(root), "rescue ::Cybertrain::DB::Error => e\n"
  assert_equal ["mailer"], Cybertrain::Gen::JobScan.framework_files(scan_jobs(FIXTURE))
end

test "a framework exception class not named ...Error: retry_on and discard_on Cybertrain::RecordNotFound" do
  root = app_tree("app/jobs/touch_jobs.rb" => job_source("RetryTouchJob", "retry_on Cybertrain::RecordNotFound, attempts: 3") + "\n" +
                                              job_source("TouchJob", "discard_on Cybertrain::RecordNotFound"))
  infos = scan_jobs(root)
  assert_equal [["Cybertrain::RecordNotFound"], ["Cybertrain::RecordNotFound"]],
               infos.map { |info| info.policies.map { |p| p.exception_class } }
  out = emit(root)
  assert_in_order(out, ["class RetryTouchJob < Cybertrain::Job::Base\n", "rescue ::Cybertrain::RecordNotFound => e\n",
                        "Cybertrain::Job.retry_later(run, e, 3, false, 3)",
                        "class TouchJob < Cybertrain::Job::Base\n", "rescue ::Cybertrain::RecordNotFound => e\n",
                        "Cybertrain::Job.discard(run, e)"])
  # cybertrain/model is the core's: gen/app.rb writes no require for it.
  assert_equal [], Cybertrain::Gen::JobScan.framework_files(infos)
  refute Cybertrain::Gen::Manifest.emit(root).include?("require \"cybertrain/")
  # The test harness and the CRuby preview are not part of an application's
  # program: their classes are refused as any undefined one.
  root = app_tree("app/jobs/x_job.rb" => job_source("XJob", "discard_on Cybertrain::Test::AssertionFailed"))
  assert_equal "#{root}/app/jobs/x_job.rb:2: Cybertrain::Test::AssertionFailed is not a class this program defines " \
               "(spikes/NOTES.md rule 89)", refusal(root)
end

# The class lines of a framework file: [full name, superclass as written,
# the enclosing names joined by "::"] each.
def framework_class_lines(path)
  out = []
  stack = []
  File.read(path, encoding: "UTF-8").each_line do |raw|
    indent = raw[/\A */].size
    stack.pop while !stack.empty? && raw.strip.start_with?("end") && indent <= stack.last[1] && (raw.strip == "end" || raw.strip.start_with?("end "))
    if (m = raw.chomp.match(/\A\s*(module|class)\s+([A-Z]\w*)\s*(?:<\s*([A-Z:][\w:]*))?(.*)\z/))
      one_line = m[4].include?("; end")
      out << [(stack.map(&:first) + [m[2]]).join("::"), m[3].to_s, stack.map(&:first).join("::")] if m[1] == "class"
      stack << [m[2], indent] unless one_line
    end
  end
  out
end

# The aliases cybertrain/http/*.rb hold: [the aliased name, the shim as
# "http/query"] for each `  Name = SpinelHttp::Name` line.
def shim_aliases
  out = []
  Dir.glob("cybertrain/http/*.rb").sort.each do |path|
    File.read(path, encoding: "UTF-8").each_line do |raw|
      m = raw.match(/\A  ([A-Z]\w*) = SpinelHttp::([A-Z]\w*)\s*\z/)
      out << [m[1], path.delete_prefix("cybertrain/").delete_suffix(".rb")] if m && m[1] == m[2]
    end
  end
  out
end

# The files `require "cybertrain/core"` loads, directly or through the files
# it requires, as "db/error" (cybertrain/ and .rb left out). The keywords
# are built from pieces: spinel reads a line that looks like a require of a
# literal path as one, wherever it stands.
REQ_LINE = "req" + "uire \"cybertrain/"
REQ_RELATIVE_LINE = "req" + "uire_relative \""

# The quoted path at the start of text, up to its closing quote ("" without one).
def quoted_path(text)
  stop = text.index("\"")
  stop.nil? ? "" : text[0, stop].to_s
end

def core_closure
  seen = []
  todo = ["core"]
  until todo.empty?
    file = todo.shift
    next if seen.include?(file) || !File.exist?("cybertrain/#{file}.rb")

    seen << file
    File.read("cybertrain/#{file}.rb", encoding: "UTF-8").each_line do |raw|
      line = raw.strip
      if line.start_with?(REQ_LINE)
        todo << quoted_path(line.delete_prefix(REQ_LINE))
      elsif line.start_with?(REQ_RELATIVE_LINE)
        path = quoted_path(line.delete_prefix(REQ_RELATIVE_LINE))
        dir = File.dirname(file)
        todo << (dir == "." ? path : "#{dir}/#{path}")
      end
    end
  end
  seen
end

test "FRAMEWORK_ERRORS names every exception class under cybertrain/ and two of a package, and PRELOADED_FILES are those cybertrain/core.rb loads" do
  # Every class line outside the generator and the CLI (gen and the cybertrain
  # command), the CRuby preview (never compiled) and the test harness (not
  # in an application's program); an exception class is one whose
  # superclass, looked up from the innermost namespace out, is a core
  # exception class or another one found here.
  lines = []
  Dir.glob("cybertrain/**/*.rb").sort.each do |path|
    next if path.start_with?("cybertrain/generator/") || path.start_with?("cybertrain/cli/") ||
            path.start_with?("cybertrain/preview/") || path.start_with?("cybertrain/test/") || path == "cybertrain/test.rb"

    framework_class_lines(path).each { |line| lines << (line + [path.delete_prefix("cybertrain/").delete_suffix(".rb")]) }
  end
  # The HTTP layer is spinel-http's (docs/design.md D91): its classes are
  # Cybertrain's by the aliases cybertrain/http/*.rb hold, so an exception
  # class of spinel-http whose outermost name a shim aliases is found under
  # that name (`SpinelHttp::Server::Rejected` as `Cybertrain::Server::Rejected`),
  # with the shim as its file.
  aliased = shim_aliases
  dir = SpinelHttpDir.path("#{TMP}/spinel-http-dir")
  Dir.glob("#{dir}/spinel-http/**/*.rb").sort.each do |path|
    framework_class_lines(path).each do |line|
      parts = line[0].split("::")
      next unless parts.size > 1 && parts[0] == "SpinelHttp"

      shim = ""
      aliased.each { |pair| shim = pair[1] if pair[0] == parts[1] }
      next if shim == ""

      scope = line[2] == "SpinelHttp" || line[2].start_with?("SpinelHttp::") ? "Cybertrain#{line[2].delete_prefix("SpinelHttp")}" : line[2]
      lines << ["Cybertrain::#{parts[1..].join("::")}", line[1], scope, shim]
    end
  end
  roots = ["Exception", "ScriptError", "NotImplementedError"] + Cybertrain::Gen::JobScan::CORE_ERRORS
  found = []
  grew = true
  while grew
    grew = false
    lines.each do |line|
      full = line[0]
      written = line[1]
      scope = line[2]
      file = line[3]
      next if written == "" || found.any? { |pair| pair[0] == full }

      name = written.delete_prefix("::")
      segments = scope == "" ? [] : scope.split("::")
      hit = roots.include?(name)
      (0..segments.size).each do |cut|
        candidate = (segments[0, segments.size - cut] + [name]).join("::")
        hit = true if found.any? { |pair| pair[0] == candidate }
      end
      next unless hit

      found << [full, file]
      grew = true
    end
  end
  assert_includes found, ["Cybertrain::RecordNotFound", "model/record_errors"]
  # The package cybertrain-mailbox's, which gen cannot read: these two alone.
  packaged = [["Cybertrain::InboundMail::TooLarge", "inbound_mail"], ["Cybertrain::Mailbox::RoutingError", "mailbox"]]
  packaged.each do |pair|
    refute found.include?(pair), pair[0]
    found << pair
  end
  assert_equal found.sort, Cybertrain::Gen::JobScan::FRAMEWORK_ERRORS.sort
  assert_equal [["Cybertrain::InboundMail::TooLarge", "mailbox"], ["Cybertrain::Mailbox::RoutingError", "mailbox"]],
               Cybertrain::Gen::JobScan::PACKAGE_ERRORS
  # gen/app.rb writes a require for the others: an application that requires
  # only cybertrain/core loads these already (cybertrain.rb requires the core
  # first).
  closure = core_closure
  files = Cybertrain::Gen::JobScan::FRAMEWORK_ERRORS.map { |pair| pair[1] }.uniq
  assert_equal files.select { |f| closure.include?(f) }.sort, Cybertrain::Gen::JobScan::PRELOADED_FILES.sort
end

Cybertrain::Test.run!
