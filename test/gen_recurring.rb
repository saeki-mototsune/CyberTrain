require "stringio"
require "cybertrain"
require "cybertrain/active_job"
require "cybertrain/test"
require "cybertrain/generator/job_scan"
require "cybertrain/generator/jobs_emitter"
require "cybertrain/generator/recurring_emitter"

# config/recurring.yml (docs/design.md D291): how gen reads the file, its
# schedules in English and its arguments, what gen/recurring.rb holds, and
# that fixture file compiled and run with chosen epoch times against an
# in-memory database (SQLite is FFI, so the snapshot comes from the compiled
# binary, spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture registers scheduled tasks when it is loaded
module Rooms
end
require_relative "fixtures/gen_recurring/app/jobs/application_job"
require_relative "fixtures/gen_recurring/app/jobs/prune_job"
require_relative "fixtures/gen_recurring/app/jobs/rooms/count_job"
require_relative "fixtures/gen_recurring/gen/jobs"
# The fixture's tasks are registered for the environment "test".
Cybertrain.config.env = "test"
require_relative "fixtures/gen_recurring/gen/recurring"

FIXTURE = "test/fixtures/gen_recurring"
Gen = Cybertrain::Gen
S = Cybertrain::Scheduler

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

def fixture_jobs = Gen::JobScan.scan_dir(FIXTURE + "/app/jobs")

def source_of(text) = Gen::RecurringEmitter.recurring_source(text, Gen::JobScan.queued_names(fixture_jobs))

def refused(text)
  source_of(text)
  "not refused"
rescue ArgumentError => e
  e.message
end

# "0 9 * * *", with the zone after it, or "every 30s".
def schedule(text)
  found = Gen::ScheduleReader.read_schedule(text, "here")
  return "every #{found.schedule_seconds}s" if found.schedule_seconds > 0

  "#{found.schedule_cron} #{found.schedule_zone}".strip
rescue ArgumentError => e
  e.message
end

def rows
  Cybertrain::DB.with do |c|
    c.execute("SELECT kind, queue, priority, state FROM cybertrain_jobs ORDER BY id")
  end.map { |r| "#{r["kind"]} #{r["queue"]} #{r["priority"]} #{r["state"]}" }
end

test "the checked-in files of the fixture match the emitters (fixture stale otherwise)" do
  flunk("stale: gen/jobs.rb") unless File.read(FIXTURE + "/gen/jobs.rb") == Gen::JobsEmitter.emit(fixture_jobs)
  source = source_of(File.read(FIXTURE + "/config/recurring.yml"))
  puts source
  flunk("stale: gen/recurring.rb") unless File.read(FIXTURE + "/gen/recurring.rb") == source
end

test "the tasks of the environment queue their jobs, with the task's queue, priority and arguments" do
  Cybertrain::DB.connect(":memory:")
  # Far ahead of the real clock, which times what perform_later queues.
  start = Time.utc(2100, 1, 1, 18, 59, 0).to_i
  S.schedule_all(start)
  puts S.task_summary
  S.run_due(start)
  # 04:05 in Tokyo is 19:05 UTC; 19:10 the command of every 10 minutes.
  S.run_due(start + 60)
  S.run_due(start + 6 * 60)
  S.run_due(start + 11 * 60)
  S.run_due(start + 13 * 60)
  puts rows
  assert_equal [], PRUNED
  true while Cybertrain::Job.work_one(start + 14 * 60)
  puts PRUNED
  # The clean-up keeps what was done within a day.
  puts rows.map { |row| row.split(" ").last }.uniq
end

test "schedules: English, cron expressions, short names, zones, seconds" do
  ["every minute", "every 5 minutes", "every hour", "every 3 hours", "every hour at minute 12", "every day",
   "every day at 9am", "every day at 09:30", "at 3pm every day", "every monday at 9am", "every weekday at 18:00",
   "every day at noon", "every month", "every week", "@daily", "@hourly", "*/10 * * * *", "0 9 * * 1-5 Asia/Tokyo",
   "every day at 9am America/New_York", "every 30 seconds", "every second"].each { |s| puts "#{s}: #{schedule(s)}" }
end

test "schedules gen does not read are refused, those that fugit misreads among them" do
  ["now and then", "every 90 minutes", "every day at 9am and 5:30pm",
   "every 15 minutes at minute 3"].each { |s| puts schedule(s) }
end

test "args: one value, a list on one line or on several, a mapping as keywords" do
  ["args: 5", "args: room", "args: \"5\"", "args: [1, 2.5, ~, on, :low, 'it''s', 2027-01-01]",
   "args: [{ a: 1, \"b c\": [x, {d: null}] }]", "args: { a: 1 }", "args: []", "args: {}",
   "args:\n    - 42\n    - plain text # comment\n    - { a: 1 }"].each do |args|
    source = source_of("a:\n  class: PruneJob\n  schedule: every day\n  #{args}\n")
    puts source[/perform_later.*/]
  end
end

test "tasks without an environment are for every one; an environment's tasks take their place" do
  puts source_of("a:\n  class: PruneJob\n  schedule: every day\nproduction:\n  b:\n    class: PruneJob\n    " \
                 "schedule: every day\n")
  puts source_of("")
end

test "what gen cannot read is refused with its line" do
  task = "  schedule: every day\n"
  ["a:\n  class: NoJob\n#{task}", "a:\n  class: PruneJob\n  command: X.y\n#{task}", "a:\n#{task}",
   "a:\n  class: PruneJob\n", "a:\n  class: PruneJob\n  schedul: every day\n",
   "a:\n  class: PruneJob\n  priority: high\n#{task}",
   "a:\n  class: <%= x %>\n#{task}", "a:\n\tclass: PruneJob\n", "a: &x\n  b: 1\n", "test: *none\n", "- a\n",
   "a:\n  class: PruneJob\n  args: [1, {\n#{task}", "a:\n  class: PruneJob\n  args:\n    - b: 1\n#{task}",
   "a:\n  command: SolidQueue::Process.prune\n#{task}", "a:\n  command: X.y\n  args: 1\n#{task}",
   "a:\n  command: |\n    X.y\n#{task}", "a:\n  class: ApplicationJob\n#{task}"].each { |text| puts refused(text) }
end

Cybertrain::Test.run!
