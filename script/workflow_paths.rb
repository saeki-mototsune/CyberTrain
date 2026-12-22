#!/usr/bin/env ruby
# Whether a pull request that changes the given files starts a workflow,
# read from the workflow's own `on.pull_request.paths`, by GitHub's rule: a
# file is in when the last pattern that matches it does not start with `!`,
# and one such file starts the workflow. `**` and `*` are the wildcards
# known here; the two image workflows use no other. CRuby only, no gems.
#
# script/gate uses it to check that the image workflows start for the CLI's
# files and the pins; the Gate workflow's `image-changes` job uses it to
# build, for the label `ci:images`, only the images whose own workflow does
# not start.
#
# usage: git diff --name-only BASE...HEAD | script/workflow_paths.rb WORKFLOW.yml
#          prints true or false
#        script/workflow_paths.rb --self-test
require "yaml"

module WorkflowPaths
  module_function

  # The patterns; YAML 1.1 reads the key `on` as true.
  def patterns(workflow)
    doc = YAML.load_file(workflow)
    (doc["on"] || doc[true]).dig("pull_request", "paths") || []
  end

  def match?(patterns, file)
    patterns.reduce(false) do |run, pattern|
      glob = Regexp.escape(pattern.delete_prefix("!")).gsub("\\*\\*", ".*").gsub("\\*", "[^/]*")
      file.match?(/\A#{glob}\z/) ? !pattern.start_with?("!") : run
    end
  end

  def self_test
    patterns = ["playground/**", "!playground/README.md", "spin.toml", "exe/*"]
    cases = {
      "playground/Dockerfile" => true, "playground/a/b.sh" => true, "playground/README.md" => false,
      "spin.toml" => true, "examples/spin.toml" => false, "spinxtoml" => false,
      "exe/cybertrain" => true, "exe/a/b" => false, "docs/design.md" => false
    }
    wrong = cases.reject { |file, want| match?(patterns, file) == want }
    wrong.each_key { |file| warn "script/workflow_paths.rb: #{file} gave #{!cases[file]}, expected #{cases[file]}" }
    wrong.empty?
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: script/workflow_paths.rb WORKFLOW.yml | --self-test" unless ARGV.size == 1
  exit WorkflowPaths.self_test if ARGV == ["--self-test"]

  patterns = WorkflowPaths.patterns(ARGV[0])
  abort "script/workflow_paths.rb: #{ARGV[0]} has no on.pull_request.paths" if patterns.empty?
  # Bytes, whatever the locale: a file name need not be ASCII.
  puts $stdin.binmode.each_line(chomp: true).any? { |file| WorkflowPaths.match?(patterns, file) }
end
