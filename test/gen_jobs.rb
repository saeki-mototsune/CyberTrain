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

# A job's policies as [kind, classes, options, handler] each.
def policies_of(info)
  info.job_body.policies.map { |p| [p.policy_kind, p.policy_errors.join(","), p.policy_options.map { |k, v| "#{k}=#{v}" }.join(" "), p.policy_handler] }
end

def errors_of(info) = info.job_body.policies.map { |p| p.policy_errors.join(",") }

test "the fixture's jobs: WelcomeJob and Admin::ReportJob with their policies in declaration order" do
  infos = scan_jobs(FIXTURE)
  assert_equal ["Admin::ReportJob", "DigestJob", "WelcomeJob"], infos.map { |i| i.class_name }
  assert_equal "Admin::ReportJob", infos[1].superclass_name
  welcome = infos[2]
  assert_equal "#{FIXTURE}/app/jobs/welcome_job.rb", welcome.file
  assert_equal "Cybertrain::Job::Base", welcome.superclass_name
  assert_equal [["retry", "Cybertrain::Mailer::TimeoutError", "wait=60 attempts=5", ""], ["discard", "ArgumentError", "", ""]], policies_of(welcome)
  assert_equal "to=1 key=:limits_concurrency_l12__welcome_job", welcome.job_body.limit_options.map { |k, v| "#{k}=#{v}" }.join(" ")
  assert welcome.job_body.has_perform
  assert_equal [["discard", "ArgumentError", "", ""], ["retry", "StandardError", "wait=:polynomially_longer attempts=20", ""]], policies_of(infos[0])
  assert infos[0].job_body.limit_options.empty?
end

test "WelcomeJob's policies and limit are methods, an arm per policy, the last declared first" do
  out = Cybertrain::Gen::JobsEmitter.emit(scan_jobs(FIXTURE))
  assert_in_order(out, [
    "class WelcomeJob < Cybertrain::Job::Base\n",
    "  def concurrency_limit\n    1\n  end\n",
    "  def concurrency_parameter\n    job_list = arguments\n    Cybertrain::Job::Arguments.check_count(job_list.size, 1, 1)\n" \
    "    args = job_list[0]\n    limits_concurrency_l12__welcome_job(args)\n  end\n",
    "  def job_rescued?(error)\n" \
    "    case error\n" \
    "    when ::ArgumentError\n" \
    "      return true unless discard_row(error)\n\n" \
    "      discard_callbacks(error)\n" \
    "      true\n" \
    "    when ::Cybertrain::Mailer::TimeoutError\n" \
    "      return true if retried?(error, 60, 5)\n\n" \
    "      retries_end(error)\n" \
    "    else\n" \
    "      super\n" \
    "    end\n" \
    "  end\n",
    "  def most_attempts\n    [super, 5].max\n  end\n",
    "Cybertrain::Job.register_class(\"WelcomeJob\", ::WelcomeJob.new, proc { |payload, at| ::WelcomeJob.new.enqueue_payload(payload, at) }) " \
    "{ |run| ::WelcomeJob.new.run_claimed(run) }\n"
  ])
end

test "Admin::ReportJob is reopened in its module, polynomially longer with 20 attempts, no limit" do
  out = Cybertrain::Gen::JobsEmitter.emit(scan_jobs(FIXTURE))
  assert_in_order(out, [
    "module Admin\n  class ReportJob < ::Cybertrain::Job::Base\n",
    "    def job_kind\n      \"Admin::ReportJob\"\n    end\n",
    "      when ::StandardError\n        return true if retried?(error, executions**4 + 2, 20)\n",
    "      when ::ArgumentError\n        return true unless discard_row(error)\n"
  ])
  assert_includes out, "Cybertrain::Job.register_class(\"Admin::ReportJob\", ::Admin::ReportJob.new, "
  # The registrations follow every class reopening.
  assert out.index("Cybertrain::Job.register_class(") > out.rindex("  def job_rescued?(error)\n")
end

test "the enqueueing methods take perform's own parameters, and perform_list gives them back" do
  out = Cybertrain::Gen::JobsEmitter.emit(scan_jobs(FIXTURE))
  assert_in_order(out, [
    "class WelcomeJob",
    "  def self.arguments_of(args)\n    job_list = Cybertrain::Job::Arguments.list\n    job_list << args\n    job_list\n  end\n",
    "  def self.set(wait: nil, wait_until: nil, queue: nil, priority: nil)\n",
    "  def self.perform_later(args)\n    new.perform_later(args)\n  end\n",
    "  def self.perform_now(args)\n    job = new\n    job.assign_arguments(arguments_of(args))\n    job.perform_now\n  end\n",
    "  def perform_later(args)\n    assign_arguments(::WelcomeJob.arguments_of(args))\n    enqueue\n  end\n",
    "  def perform_list(job_list)\n    Cybertrain::Job::Arguments.check_count(job_list.size, 1, 1)\n" \
    "    args = job_list[0]\n    perform(args)\n  end\n"
  ])
end

test "a job without declarations has neither policies nor a limit of its own" do
  out = emit(app_tree("app/jobs/plain_job.rb" => job_source("PlainJob")))
  ["job_rescued?", "most_attempts", "concurrency_", "_callbacks", "default_"].each { |name| refute out.include?(name), name }
  assert_includes out, "Cybertrain::Job.register_class(\"PlainJob\", ::PlainJob.new, "
end

test "retry_on: every option, a block, several classes on several lines" do
  out = emit(app_tree("app/jobs/many_job.rb" => job_source("ManyJob",
                                                           "retry_on ArgumentError, KeyError,\n           wait: 5.minutes, attempts: :unlimited",
                                                           "retry_on(IOError, queue: :slow, priority: 9) { |job, error| Dead.note(job, error) }",
                                                           "retry_on EOFError, wait: ->(executions) { executions * 2 }, jitter: 0.5, attempts: 9",
                                                           "retry_on FrozenError do\n    Dead.bury\n  end")))
  assert_in_order(out, [
    "    when ::FrozenError\n      return true if retried?(error, 3, 5)\n\n      return true unless discard_row(error)\n\n" \
    "      retry_on_l6__many_job\n      discard_callbacks(error)\n      true\n",
    "    when ::EOFError\n      return true if retried?(error, Cybertrain::Job::RetryPolicy.jittered(retry_on_l5__many_job(executions).to_i, 0.5), 9)\n",
    "    when ::IOError\n      return true if retried?(error, 3, 5, \"slow\", 9)\n",
    "      retry_on_l4__many_job(error)\n",
    "    when ::ArgumentError, ::KeyError\n      return true if retried?(error, (5.minutes).to_i, Cybertrain::Job::RetryPolicy::UNLIMITED)\n",
    "[super, 5, 9, Cybertrain::Job::RetryPolicy::UNLIMITED].max"
  ])
end

test "queue, priority and limits: values, lambdas and blocks" do
  out = emit(app_tree("app/jobs/q_job.rb" => job_source("QJob", "queue_as :mail", "queue_with_priority 10",
                                                        "limits_concurrency key: \"all\", to: LIMIT, group: \"Mail\", duration: 5.minutes, on_conflict: :discard")))
  assert_in_order(out, ["  def default_queue_name\n    \"mail\"\n", "  def default_priority\n    10\n",
                        "  def concurrency_limit\n    (LIMIT).to_i\n", "  def concurrency_group\n    \"Mail\"\n",
                        "  def concurrency_discards?\n    true\n", "  def concurrency_parameter\n    \"all\"\n"])
  out = emit(app_tree("app/jobs/q_job.rb" => job_source("QJob", "queue_as { urgent? ? :now : :later }",
                                                        "limits_concurrency key: ->(args, *) { args }")))
  assert_in_order(out, ["    queue_as_l2__q_job.to_s\n", "  def concurrency_limit\n    1\n", "    job_others = job_list.drop(1)\n",
                        "    limits_concurrency_l3__q_job(args, *job_others)\n"])
end

test "callbacks run in Rails' order, with their conditions; rescue_from and after_discard call theirs" do
  out = emit(app_tree("app/jobs/application_job.rb" => "class ApplicationJob < ActiveJob::Base\n  before_perform :open_account\nend\n",
                      "app/jobs/c_job.rb" => job_source("CJob", "after_perform :second", "after_perform :first, if: :asked?, unless: [:idle?, :late?]",
                                                        "around_perform { |job, block| block.call }", "before_perform :inside",
                                                        "before_enqueue { throw :abort if idle? }", "after_discard { |job, error| note(error) }",
                                                        "rescue_from KeyError, with: :missing", "rescue_from(\"IOError\") { |e| note(e) }") +
                                             "class CJob\n  def missing = nil\nend\n"))
  assert_in_order(out, ["class CJob < Cybertrain::Job::Base\n",
                        "  def perform_callbacks\n    around_perform_l4__c_job do\n      inside\n      yield\n    end\n" \
                        "    first if asked? && !idle? && !late?\n    second\n  end\n",
                        "  def enqueue_callbacks\n    before_enqueue_l6__c_job\n    yield\n  end\n",
                        "    when ::IOError\n      rescue_from_l9__c_job(error)\n      true\n", "    when ::KeyError\n      missing(error)\n      true\n",
                        "  def discard_callbacks(error)\n    super\n    after_discard_l7__c_job(error)\n"])
end

test "a concern of app/jobs/concerns: its declarations are the class's, and the module it loads as is plain" do
  concern = "module Retries\n  extend ActiveSupport::Concern\n\n  included do\n    attr_reader :account\n    retry_on IOError,\n" \
            "             attempts: 7\n    before_perform { @account = arguments.first }\n  end\n\n  class_methods do\n    def quick = 1\n  end\nend\n"
  root = app_tree("app/jobs/concerns/retries.rb" => concern,
                  "app/jobs/r_job.rb" => "class RJob < ActiveJob::Base\n  include Retries\n  discard_on IOError\n\n  def perform(id) = nil\nend\n")
  infos = scan_jobs(root)
  assert_equal ["RJob"], infos.map { |i| i.class_name }
  assert_equal [["retry", "IOError", "attempts=7", ""], ["discard", "IOError", "", ""]], policies_of(infos[0])
  assert_in_order(emit(root), ["class RJob < ActiveJob::Base\n  extend ::Retries::ClassMethods\n", "    before_perform_l8__retries\n    yield\n"])
  loaded = Cybertrain::Gen::JobLift.loaded("#{root}/app/jobs/concerns/retries.rb", concern)
  refute loaded.include?("retry_on")
  refute loaded.include?("included do")
  assert_in_order(loaded, ["module Retries\n", "    attr_reader :account\n", "  module ClassMethods\n    def quick = 1\n  end\n",
                           "  # app/jobs/concerns/retries.rb:8 (before_perform)\n", "  def before_perform_l8__retries\n"])
  app = Cybertrain::Gen::Manifest.emit(root)
  assert_in_order(app, ["require_relative \"lifted/jobs/concerns/retries\"\n", "require_relative \"../app/jobs/r_job\"\n"])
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
    "    new.perform_later(room, ids, *rest, by: by, at: at, **opts)\n",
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
  assert_includes emit_perform("(by:)"), "  def positional_arguments?\n    false\n  end\n"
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
  assert_equal ["Bot"], Cybertrain::Gen::JobScan.missing_namespaces(root, Cybertrain::Gen::JobScan.class_names(root))
  assert_in_order(Cybertrain::Gen::Manifest.emit(root), ["module Bot\nend\n", "require_relative \"../app/models/room\"\n",
                                                         "require_relative \"../app/jobs/bot/ping_job\"\n"])
  # Room is no module gen could open before app/models/room.rb loads.
  File.write(File.join(root, "app/jobs/bot/ping_job.rb"), "class Room::Parts::PingJob < ApplicationJob\n" + job)
  msg = assert_raises("Error") { Cybertrain::Gen::JobScan.missing_namespaces(root, Cybertrain::Gen::JobScan.class_names(root)) }
  assert_equal "a job or a mailer is named in Room::Parts, which nothing defines; write `module Parts; end` in Room", msg
end

test "a base class without perform is no job: its policies reach the jobs under it by inheritance" do
  root = app_tree("app/jobs/a_base.rb" => "class WebhookBase < ActiveJob::Base\n  discard_on KeyError\nend\n",
                  "app/jobs/b_job.rb" => "class SendJob < WebhookBase\n  def perform(id) = nil\nend\n")
  out = emit(root)
  refute out.include?("register_class(\"WebhookBase\"")
  assert_in_order(out, ["class WebhookBase < ActiveJob::Base\n", "    when ::KeyError\n", "class SendJob < WebhookBase\n"])
  refute out[out.index("class SendJob"), out.size].to_s.include?("job_rescued?")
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

test "a macro it cannot read stops generation with its place and the reason" do
  {
    "retry_on ArgumentError, tries: 3" => "retry_on takes no tries: (got 3)",
    "retry_on attempts: 3" => "retry_on names no exception class",
    "retry_on(*ERRORS)" => "gen cannot see the classes in *ERRORS; write their names out",
    "retry_on ArgumentError, wait: :exponentially_longer" => "Rails has no :exponentially_longer any more; write wait: :polynomially_longer",
    "discard_on ArgumentError, wait: 1" => "discard_on takes no wait: (got 1)",
    "discard_on ArgumentError if ENV[\"X\"]" => "gen reads discard_on without an `if` or `unless` after it",
    "rescue_from ArgumentError" => "rescue_from takes its handler as with: :name or as a block",
    "limits_concurrency 3" => "limits_concurrency takes options only (got 3)",
    "limits_concurrency to: 1, on_conflict: :raise" => "on_conflict: is :block or :discard (got :raise)",
    "queue_as :a, :b" => "queue_as takes one value or a block",
    "before_perform \"text\"" => "before_perform takes a method's name as a Symbol, or a block (got \"text\")"
  }.each do |line, why|
    root = app_tree("app/jobs/x_job.rb" => job_source("XJob", line))
    assert_equal "#{root}/app/jobs/x_job.rb:2: #{why}", refusal(root)
  end
end

test "a macro inside a method is code, not a declaration" do
  source = "class CodeJob < Cybertrain::Job::Base\n  def perform(args)\n    retry_on = 3\n    discard_on(retry_on)\n  end\nend\n"
  infos = scan_jobs(app_tree("app/jobs/code_job.rb" => source))
  assert_equal 0, infos[0].job_body.policies.size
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
  assert_equal ["Billing::Declined", "Gone", "Late"], errors_of(infos[1])
  # Written as `Stuck` inside the class: the arm names it in full.
  assert_equal ["NestedJob::Stuck"], errors_of(infos[2])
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
  assert_equal ["Counterparties::FetchError"], errors_of(infos[0])
  assert_equal ["Counterparties::FetchError", "Counterparties::Gone"], errors_of(infos[1])
  # A class config/app.rb defines itself counts too.
  root = app_tree("config/app.rb" => "class SettingsError < StandardError; end\n",
                  "app/jobs/x_job.rb" => job_source("XJob", "discard_on SettingsError"))
  assert_equal ["SettingsError"], errors_of(scan_jobs(root)[0])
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

test "ApplicationJob is not a job; its policies and limit reach its subclasses by inheritance" do
  root = app_tree(
    "app/jobs/application_job.rb" => "class ApplicationJob < Cybertrain::Job::Base\n  discard_on KeyError\n  limits_concurrency to: 2\nend\n",
    "app/jobs/own_job.rb" => "class OwnJob < ApplicationJob\n  retry_on IOError, attempts: 7\n\n  def perform(args) = nil\nend\n",
    "app/jobs/bare_job.rb" => "class BareJob < Cybertrain::Job::Base\n  def perform(args) = nil\nend\n"
  )
  out = emit(root)
  refute out.include?("register_class(\"ApplicationJob\"")
  assert_in_order(out, ["class ApplicationJob < Cybertrain::Job::Base\n", "  def concurrency_limit\n    2\n", "    when ::KeyError\n",
                        "class OwnJob < ApplicationJob\n", "    when ::IOError\n", "    else\n      super\n"])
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
    "require_relative \"lifted/jobs/welcome_job\"\n",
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
  assert_includes out, "register_class(\"SecondJob\", "
  # Outer is a class: reopened as one, the arm anchored at the top level.
  assert_in_order(out, ["class Outer\n  class InnerJob < ::Cybertrain::Job::Base\n", "      when ::ArgumentError\n"])
  assert_includes out, "register_class(\"Outer::InnerJob\", "
  # The grandchild: its own arm, the others its superclasses'.
  leaf = out[out.index("class LeafJob < MidJob\n"), out.size].to_s
  assert_in_order(leaf, ["    when ::ArgumentError\n", "    else\n      super\n"])
  refute leaf.include?("::IOError")
  assert_includes leaf, "  def self.perform_later(args)\n"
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
  assert_includes emit(root), "when ::Cybertrain::DB::Error\n"
  assert_equal ["mailer"], Cybertrain::Gen::JobScan.framework_files(scan_jobs(FIXTURE))
end

test "a framework exception class not named ...Error: retry_on and discard_on Cybertrain::RecordNotFound" do
  root = app_tree("app/jobs/touch_jobs.rb" => job_source("RetryTouchJob", "retry_on Cybertrain::RecordNotFound, attempts: 3") + "\n" +
                                              job_source("TouchJob", "discard_on Cybertrain::RecordNotFound"))
  infos = scan_jobs(root)
  assert_equal [["Cybertrain::RecordNotFound"], ["Cybertrain::RecordNotFound"]], infos.map { |info| errors_of(info) }
  assert_in_order(emit(root), ["class RetryTouchJob < Cybertrain::Job::Base\n", "when ::Cybertrain::RecordNotFound\n      return true if retried?(error, 3, 3)\n",
                               "class TouchJob < Cybertrain::Job::Base\n", "when ::Cybertrain::RecordNotFound\n      return true unless discard_row(error)\n"])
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
