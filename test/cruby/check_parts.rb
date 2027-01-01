require "cybertrain/test"
require "fileutils"
require "prism"
require "tmpdir"
require "cybertrain/check/finding"
require "cybertrain/check/rules"
require "cybertrain/check/report"
require "cybertrain/check/command"
require "cybertrain/check/app"

# The parts a rule of `cybertrain check` is written with: the sources and
# their positions, the comments that switch a rule off in a template, in Ruby
# and in YAML, and a run in which one family crashes. The rules here are the
# test's own, given to the registry in place of the framework's. The program
# and its real rules are test/cruby/check.rb's.

Check = Cybertrain::Check
Rules = Check::Rules
ROOT = File.realpath(Dir.mktmpdir("cybertrain-check-parts"))
at_exit do
  Dir.chdir("/")
  FileUtils.rm_rf(ROOT)
end

# Reports each place WORD stands: a call in a template or in Ruby, a line in
# a dictionary.
module Marked
  RULES = [Rules::Rule.new("marked", "error", "a test's"), Rules::Rule.new("marked-off", "warning", "a test's", on: false)].freeze

  def self.run(app, findings)
    app.templates.select(&:valid?).each do |source|
      source.text.enum_for(:scan, "marked!").each do
        findings.add("marked", source.span(Regexp.last_match.begin(0), 6), "marked")
      end
    end
    app.ruby_files.map { |file| app.ruby(file) }.select(&:valid?).each do |source|
      source.text.each_line.with_index(1) do |line, number|
        findings.add("marked", Check::Span.line(source.file, number), "marked") if line.start_with?("marked!")
      end
    end
    Dir.glob("config/locales/*.yml").each do |file|
      File.readlines(file).each.with_index(1) do |line, number|
        findings.add("marked", Check::Span.line(file, number), "marked") if line.include?("marked!")
      end
    end
    findings.add("marked-off", Check::Span.line("spin.toml", 1), "always")
    findings.leave_unjudged(3)
  end
end

module Crashing
  RULES = [Rules::Rule.new("crashing", "error", "a test's")].freeze

  def self.run(_app, findings)
    findings.add("crashing", Check::Span.line("spin.toml", 1), "half-way")
    nil.boom
  end
end

# A run over an application of these files.
def report(files, families: [Marked], **options)
  dir = File.join(ROOT, "app#{Dir.children(ROOT).size}")
  files.each do |file, text|
    FileUtils.mkdir_p(File.dirname(File.join(dir, file)))
    File.write(File.join(dir, file), text)
  end
  FileUtils.mkdir_p(dir)
  Dir.chdir(dir)
  Rules.with_families(families) { Check::Session.new(Check::App.new(dir), **options).report }
end

def lines(report) = report.findings.map { |f| "#{f.file}:#{f.line}:#{f.column} #{f.severity} #{f.rule}: #{f.message}" }

VIEW = "app/views/posts/show.html.erb"

def template(text) = Check::TemplateSource.new("posts/show.html.erb", VIEW, text)

test "a template's positions are characters of its file, on the right line" do
  source = template("<p>é</p>\n<%= link_to(\n      name,\n      class: \"x\") %>\n")
  node = source.nodes.grep(Cybertrain::Template::OutputNode)[0].expr
  assert_equal [2, 5], source.span(node.src_at).from.to_a
  assert_equal [3, 7], source.span(node.args[0].src_at).from.to_a
  assert_equal [4, 7], source.span(node.kwarg_ats[0]).from.to_a
  span = source.name_span(node.src_at, "link_to")
  assert_equal [VIEW, [2, 5], [2, 12]], [span.file, span.from.to_a, span.to.to_a]
  assert_nil source.name_span(node.src_at, "other")
  assert_nil source.name_span(-1, "link_to")
end

test "a tag's %%> is three characters of the file" do
  source = template("<%= tag(\"%%>\", name) %>")
  node = source.nodes[0].expr
  assert_equal "%>", node.args[0].str_value
  assert_equal "name", source.text[source.span(node.args[1].src_at).from.column - 1, 4]
end

test "an error at the end of the template, and one with no place" do
  source = template("a\n<%= b")
  refute source.valid?
  assert_equal 2, source.span(source.error.src_at).from.line
  assert_equal [1, 1], source.span(-1).from.to_a
end

test "a template that is not UTF-8 is not judged" do
  source = template("<p>\xFF</p>")
  refute source.valid?
  assert_nil source.error
end

test "Ruby's positions count characters" do
  source = Check::RubySource.new("app/x.rb", "é = 1; foo.bar\n")
  call = source.tree.statements.body.last
  span = source.span(call.message_loc)
  assert_equal [[1, 12], [1, 15]], [span.from.to_a, span.to.to_a]
end

test "disabled in a template: on the tag's line, above it, and beside a tag of several lines" do
  found = report({ VIEW => <<~ERB })
    <%= marked! %> <%# cybertrain:disable marked -- on the line %>
    <%# cybertrain:disable marked -- above %>
    <%= marked! %>
    <%# cybertrain:disable marked -- above, over another comment %>
    <%# a word on it %>
    <%= f(1,
          marked!) %>
    <%= g(1,
          marked!) %> <%# cybertrain:disable marked -- at its end %>
    <p>
      <%= marked! %>
    </p>
  ERB
  assert_equal ["#{VIEW}:11:7 error marked: marked"], lines(found)
  assert_equal [4, 1, 0, 1, 3], [found.disabled, found.errors, found.warnings, found.exit_status, found.unjudged]
end

test "disabled in Ruby and in YAML" do
  found = report({ "app/models/post.rb" => <<~RUBY, "config/locales/en.yml" => <<~YAML })
    marked! # cybertrain:disable marked -- on the line
    # cybertrain:disable marked, marked-off -- above
    marked!
    marked! "# cybertrain:disable marked -- a String"
    marked!
  RUBY
    en:
      a: marked! # cybertrain:disable marked -- on the line
      # cybertrain:disable marked -- above
      b: marked!
      c: "marked! # cybertrain:disable marked -- a scalar"
  YAML
  assert_equal ["app/models/post.rb:4:1 error marked: marked", "app/models/post.rb:5:1 error marked: marked",
                "config/locales/en.yml:5:1 error marked: marked"], lines(found)
  assert_equal 4, found.disabled
end

test "what is wrong with a comment" do
  found = report({ "app/models/post.rb" => <<~RUBY })
    # cybertrain:disable marked -- nothing here
    x = 1
    x = 2 # cybertrain:disable marked
    x = 3 # cybertrain:disable markd -- a slip
    x = 4 # cybertrain:disable
    marked! # cybertrain:disable marked
    x = 5 # cybertrain:disable marked-off -- did not run
    x = 6 # cybertrain:disable unused-disable -- no
    # the words cybertrain:disable marked in a sentence
  RUBY
  assert_equal <<~TEXT, found.to_text
    app/models/post.rb:1:1: warning: marked finds nothing here [unused-disable]
      fix: remove the comment
    app/models/post.rb:3:7: warning: this comment does not say why [disable-without-reason]
      fix: end it with `-- ` and the reason
    app/models/post.rb:3:7: warning: marked finds nothing here [unused-disable]
      fix: remove the comment
    app/models/post.rb:4:7: error: there is no rule markd [unknown-rule]
      fix: write marked
    app/models/post.rb:5:7: warning: this comment does not say why [disable-without-reason]
      fix: end it with `-- ` and the reason
    app/models/post.rb:5:7: error: this comment names no rule [unknown-rule]
      fix: write cybertrain:disable RULE -- reason
    app/models/post.rb:6:9: warning: this comment does not say why [disable-without-reason]
      fix: end it with `-- ` and the reason
    app/models/post.rb:8:7: warning: unused-disable cannot be disabled [unused-disable]
      fix: remove the comment
    2 errors, 6 warnings (1 disabled)
  TEXT
  # The edit takes the line of a comment that stands alone.
  assert_equal [{ file: "app/models/post.rb", start: { line: 1, column: 1 }, end: { line: 2, column: 1 }, replacement: "" }],
               found.findings[0].fixes[0].edits.map(&:to_h)
end

test "a rule off by default runs with enable alone" do
  found = report({}, enable: ["marked-off"])
  assert_equal ["spin.toml:1:1 warning marked-off: always"], lines(found)
  assert_equal [0, 1], [found.exit_status, report({}, enable: ["marked-off"], strict: true).exit_status]
  skipped = report({}).skipped
  assert_equal [["marked-off", "off unless --enable=marked-off"]], skipped.map { |skip| [skip.rule, skip.reason] }
end

test "a family that crashes is skipped with the reason; the others go on and the status is theirs" do
  found = report({ "app/models/post.rb" => "x = 1 # cybertrain:disable crashing -- not judged\n" }, families: [Crashing, Marked])
  assert_equal [], lines(found)
  assert_equal 0, found.exit_status
  assert_equal "incomplete", JSON.parse(found.to_json)["status"]
  assert found.to_text.start_with?("not checked: crashing: a bug in the check, please report it: NoMethodError: ")
  found = report({ "app/models/post.rb" => "marked!\n" }, families: [Crashing, Marked])
  assert_equal ["app/models/post.rb:1:1 error marked: marked"], lines(found)
end

test "a fact gen refuses skips the rules that ask for it" do
  needs_models = Module.new do
    def self.run(app, _findings) = app.models
  end
  needs_models.const_set(:RULES, [Rules::Rule.new("needs-models", "error", "a test's")])
  files = { "app/models/post.rb" => "class Post < ApplicationRecord\n  scope :x\nend\n",
            "db/schema.rb" => "raise ArgumentError, \"no\"\n" }
  found = report(files, families: [needs_models, Marked])
  assert_equal [["needs-models", "gen refuses "]], found.skipped.reject(&:expected).map { |skip| [skip.rule, skip.reason[0, 12]] }
  assert_equal 0, found.exit_status
end

test "every rule has a family, a name of its own and a severity" do
  ids = Rules.all.map(&:id)
  assert_equal ids.uniq, ids
  assert_equal %w[gen-refused stale-lock stale-gen ruby-syntax template-syntax template-missing-partial
                  render-missing-template template-strict-locals template-component template-unknown-helper
                  template-helper-arguments template-helper-for-ivar route-unknown-helper route-helper-arguments
                  route-unloaded-class route-encoded-pattern
                  route-missing-action callback-undefined-method callback-declared-again callback-after-order
                  csrf-unprotected-session request-format-symbol session-value-text truncate-bytes-omission errors-each-pair
                  job-old-call job-hidden-policy job-constant-key
                  render-refused-option redirect-other-host answered-twice json-empty-only answer-is-true model-undefined-method
                  integer-never-blank model-unknown-column
                  query-unsupported query-request-sql association-keeps-rows query-ambiguous-column relation-result-unused
                  model-unassignable-key template-unknown-method template-hash-key i18n-missing-argument i18n-missing-key
                  form-field-dropped form-missing-scope form-unknown-field params-never-sent params-unassignable
                  params-name-on-value validates-unknown-attribute callback-unknown-action template-unassigned-ivar template-ignored-argument
                  i18n-locale-gap i18n-argument-mismatch n-plus-one index-foreign-key index-uniqueness
                  index-order-limit index-where
                  unknown-rule unused-disable disable-without-reason], ids
  assert_equal %w[params-never-sent index-where], Rules.all.reject(&:on).map(&:id)
  assert Rules.all.all? { |rule| %w[error warning].include?(rule.severity) && !rule.summary.empty? }
end

Cybertrain::Test.run!
