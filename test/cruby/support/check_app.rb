require "cybertrain/test"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "cybertrain/check/command"
require "cybertrain/check/app"

# Copies of the example applications, broken on purpose, and what the rules
# of `cybertrain check` find in them, for the tests of the rules
# (test/cruby/check_*.rb). Run in this process, with every rule there is;
# test/cruby/check.rb runs the program itself.
module CheckApp
  REPO = File.expand_path("../../..", __dir__)
  ROOT = File.realpath(Dir.mktmpdir("cybertrain-check-rules"))
  at_exit do
    Dir.chdir("/")
    FileUtils.rm_rf(ROOT)
  end

  # Most files of a copy are those of the copy before it: a text is parsed
  # once. Nothing writes to what Prism answers.
  module ParsedOnce
    def parse(text, **options)
      return super unless options.empty?

      (@parsed ||= {})[text.dup.freeze] ||= super
    end
  end
  Prism.singleton_class.prepend(ParsedOnce)

  # A copy of examples/NAME with these files changed: each a String (the
  # whole text), a Proc given the text there is, or a pair of a text to find
  # and its replacement, or nil to delete it. Runs the rules, and answers itself.
  def self.of(example, files = {})
    dir = File.join(ROOT, "#{example}-#{Dir.children(ROOT).size}")
    FileUtils.mkdir_p(dir)
    Dir.children(File.join(REPO, "examples", example)).each do |entry|
      next if %w[build dist tmp storage log].include?(entry)

      FileUtils.cp_r(File.join(REPO, "examples", example, entry), dir)
    end
    copy = Copy.new(dir)
    files.each { |file, change| copy.change(file, change) }
    copy
  end

  # The warnings a file of tests is not about, which its code may well earn:
  # no report has them.
  def self.leave_out(*rules) = @left_out = rules
  def self.left_out = @left_out || []

  class Copy
    attr_reader :dir

    def initialize(dir)
      @dir = dir
      @enable = []
    end

    # Turns on rules that are off by default.
    def enable(*rules)
      @enable = rules
      @report = nil
      self
    end

    def path(file) = File.join(@dir, file)
    def text(file) = File.read(path(file), encoding: "UTF-8")

    def change(file, change)
      @report = nil
      return FileUtils.rm_f(path(file)) if change.nil?

      before = File.file?(path(file)) ? text(file) : +""
      after = case change
              when Proc then change.call(before)
              when Array
                raise "#{change[0].inspect} is not in #{file}" unless before.include?(change[0])

                before.sub(change[0]) { change[1] }
              else change
              end
      FileUtils.mkdir_p(File.dirname(path(file)))
      File.write(path(file), after)
      self
    end

    # What the rules find in it as it is now: a test may ask for it many
    # times, and they run again only once a file is changed.
    def report
      @report ||= Dir.chdir(@dir) do
        Cybertrain::Check::Session.new(Cybertrain::Check::App.new(@dir), enable: @enable).report.tap do |found|
          found.findings.reject! { |finding| CheckApp.left_out.include?(finding.rule) }
        end
      end
    end

    # "file:line severity rule: message" of each finding, and of each rule
    # that did not run though it should have.
    def findings
      found = report
      found.findings.map { |f| "#{f.file}:#{f.line} #{f.severity} #{f.rule}: #{f.message}" } +
        found.skipped.reject(&:expected).map { |skip| "not run: #{skip.rule}: #{skip.reason}" }
    end

    # How many references were left alone, more than in the example as it is.
    def unjudged = report.unjudged

    # Applies its migrations as `cybertrain db migrate` does, in the preview,
    # which writes db/schema.rb anew.
    def migrate
      [%w[bin/gen.rb --embed-views], %w[-r cybertrain/preview bin/db.rb migrate], %w[bin/gen.rb --embed-views]]
        .each { |words| run(*words) }
      @report = nil
      self
    end

    # What a program run in it prints.
    def run(*words, input: "")
      load = $LOAD_PATH.flat_map { |path| ["-I", path.to_s] } + ["-I", @dir]
      env = { "CYBERTRAIN_ENV" => "development", "DATABASE_URL" => "sqlite:#{path("development.sqlite3")}" }
      out, status = Open3.capture2e(env, RbConfig.ruby, "-W0", "-E", "UTF-8", *load, *words, chdir: @dir, stdin_data: input)
      raise "#{words.join(" ")} failed: #{out}" unless status.success?

      out
    end

    # Makes the edits of each finding's first fix.
    def repair
      report.findings.flat_map { |finding| finding.fixes.first.edits }.group_by { |edit| edit.span.file }
            .each do |file, edits|
        lines = text(file).lines
        edits.sort_by { |edit| [edit.span.from.line, edit.span.from.column] }.reverse_each do |edit|
          raise "an edit over lines" unless edit.span.from.line == edit.span.to.line

          lines[edit.span.from.line - 1][edit.span.from.column - 1...edit.span.to.column - 1] = edit.replacement
        end
        File.write(path(file), lines.join)
      end
      @report = nil
      self
    end
  end
end
