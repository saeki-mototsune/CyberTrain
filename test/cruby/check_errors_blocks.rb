require_relative "support/check_app"

# errors-each-pair (cybertrain/check/rules/errors_blocks.rb): a block of
# `record.errors` written for the attribute and the message, on a copy of
# examples/blog with lines added (support/check_app.rb).

CheckApp.leave_out "index-foreign-key", "n-plus-one", "template-unassigned-ivar", "callback-unknown-action"

RULE = "errors-each-pair"

def found(files) = CheckApp.of("blog", files).report.findings.map { |one| [one.rule, one.severity, one.line, one.message] }

def probe(line) = { "lib/probe.rb" => "class Probe\n  def self.run(given)\n    #{line}\n  end\nend\n" }

test "a block with two parameters" do
  {
    "Article.new.errors.each { |attr, message| puts attr, message }" => "error",
    "Article.new.errors.map { |name, text| [name, text] }" => "error",
    "given.errors.each { |attr, message| puts attr, message }" => "warning"
  }.each do |line, severity|
    names = line[/\|(.+)\|/, 1].to_s.split(", ")
    assert_equal [line, [[RULE, severity, 3, "errors gives its block one error, not #{names.join(" and ")}"]]],
                 [line, found(probe(line))]
  end
end

test "what it writes instead" do
  one = CheckApp.of("blog", probe("Article.new.errors.each { |attr, message| puts attr, message }")).report.findings.first
  assert_equal ["take |error| alone: error.attribute is attr, error.message message"], one.fixes.map(&:description)
end

test "silent on one error, on an index, and on the Hash of the messages" do
  lines = ["Article.new.errors.each { |error| puts error.message }", "Article.new.errors.each_with_index { |error, at| puts error, at }",
           "Article.new.errors.messages.each { |attr, messages| puts attr, messages }", "given.each { |attr, message| puts attr, message }",
           "given.errors(1).each { |attr, message| puts attr, message }"]
  assert_equal [], found(probe(lines.join("\n    ")))
end

test "a template, and the methods of an error there" do
  page = "app/views/articles/show.html.erb"
  write = ->(text) { found(page => text) }
  assert_equal [[RULE, "error", 1, "errors gives its block one error, not a and m"]],
               write.call("<% @article.errors.each do |a, m| %><%= a %><%= m %><% end %>")
  assert_equal [], write.call("<% @article.errors.each do |error| %><%= error.full_message %><%= error.attribute %><% end %>" \
                              "<%= @article.errors.map { |e| e.message }.join(\", \") %><%= @article.errors.first %>")
  assert_equal [["template-unknown-method", "error", 1, "an error has no method \"text\" in a template"]],
               write.call("<% @article.errors.each do |error| %><%= error.text %><% end %>")
end

Cybertrain::Test.run!
