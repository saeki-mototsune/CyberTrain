require_relative "support/check_app"

# The rules of `cybertrain check` about a job's lines written for what jobs
# were before D291 (cybertrain/check/rules/job_lines.rb).

CheckApp.leave_out "gen-refused"

def found_in(files)
  app = CheckApp.of("blog", {})
  files.each { |file, text| app = app.change(file, text) }
  app.report.findings.select { |found| files.key?(found.file) }
     .map { |found| "#{found.line} #{found.rule}: #{found.message} | #{found.fixes.map(&:description).join}" }
end

def in_job(lines, parameters = "room, at: nil")
  body = lines.gsub(/^(?=.)/, "  ")
  found_in("app/jobs/tidy_job.rb" => "class TidyJob < ApplicationJob\n#{body}\n\n  def perform(#{parameters})\n  end\nend\n")
end

def in_model(line)
  found_in("app/jobs/tidy_job.rb" => "class TidyJob < ApplicationJob\n  def perform(*args)\n  end\nend\n",
           "app/models/tidier.rb" => "class Tidier\n  def later(at)\n    #{line}\n  end\nend\n")
end

test "perform_in and perform_at of a job class" do
  assert_equal ["3 job-old-call: a job class has no perform_in | write TidyJob.set(wait: 600).perform_later(1, a: 2)"],
               in_model("TidyJob.perform_in(600, 1, a: 2)")
  assert_equal ["3 job-old-call: a job class has no perform_at | write ::TidyJob.set(wait_until: at).perform_later"],
               in_model("::TidyJob.perform_at(at)")
  ["TidyJob.set(wait: 600).perform_later(1)", "Other.perform_in(600)", "at.perform_in(600)"].each do |line|
    assert_equal [line, []], [line, in_model(line)]
  end
end

test "a policy above one for StandardError" do
  assert_equal ["2 job-hidden-policy: retry_on on line 3 takes IOError, KeyError too: of two policies that match, the last " \
                "declared is used | declare discard_on IOError, KeyError below it"],
               in_job("discard_on IOError, KeyError\nretry_on StandardError, wait: 5")
  ["retry_on StandardError\ndiscard_on IOError", "discard_on IOError\nretry_on KeyError", "retry_on StandardError",
   "retry_on StandardError\ndiscard_on Exception"].each { |lines| assert_equal [lines, []], [lines, in_job(lines)] }
end

test "a limit's key that is the name of an argument" do
  assert_equal ["2 job-constant-key: key: is the text \"room_id\" itself, so every TidyJob counts towards one limit | " \
                "give it a lambda that is called with perform's arguments: key: ->(room_id) { room_id }"],
               in_job("limits_concurrency to: 1, key: \"room_id\"")
  assert_equal 1, in_job("limits_concurrency key: :room").size
  ["limits_concurrency to: 1, key: \"tidying\"", "limits_concurrency to: 1, key: ->(room) { room }",
   "limits_concurrency to: 2, key: NAME"].each { |lines| assert_equal [lines, []], [lines, in_job(lines)] }
end

Cybertrain::Test.run!
