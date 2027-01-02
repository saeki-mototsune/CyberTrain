require_relative "support/check_app"

# The rule template-component of `cybertrain check`
# (cybertrain/check/rules/components.rb) on broken copies of the examples.

CheckApp.leave_out "template-unassigned-ivar"

SHOW = "app/views/articles/show.html.erb"
CALL = 'render component: "comment", comment: comment'
CARD = {
  "app/components/card_component.rb" => <<~RUBY,
    class CardComponent < Cybertrain::Component
      def initialize(title:, size: 1)
        @title = title
        @size = size
      end
    end
  RUBY
  "app/components/card_component.html.erb" => "<p><%= @title %></p>\n"
}.freeze

def show(call, files = {}) = CheckApp.of("blog", files.merge(SHOW => [CALL, call]))
LINE = File.readlines(File.join(CheckApp::REPO, "examples/blog", SHOW)).index { |line| line.include?(CALL) } + 1

test "a component there is not: where its name stands, and the one meant" do
  app = show('render component: "coment", comment: comment')
  assert_equal ["#{SHOW}:#{LINE} error template-component: there is no component coment"], app.findings
  finding = app.report.findings[0]
  assert_equal ["comment"], finding.did_you_mean
  assert_equal "coment", app.text(SHOW).lines[LINE - 1][finding.column - 1, 6]
  assert_equal [], app.repair.findings
end

test "one with no name close to it: what to add" do
  app = show('render component: "zebra"')
  assert_equal ["#{SHOW}:#{LINE} error template-component: there is no component zebra"], app.findings
  assert_equal ["add app/components/zebra_component.rb and its template"], app.report.findings[0].fixes.map(&:description)
end

test "a misspelled keyword is one finding, repaired by its edit" do
  app = show('render component: "comment", coment: comment')
  assert_equal ["#{SHOW}:#{LINE} error template-component: component comment takes no keyword coment:"], app.findings
  assert_equal ["comment"], app.report.findings[0].did_you_mean
  assert_equal [], app.repair.findings
end

test "a missing keyword, and one it does not take" do
  assert_equal ["#{SHOW}:#{LINE} error template-component: component card needs title:"],
               show('render component: "card", size: 2', CARD).findings
  assert_equal ["#{SHOW}:#{LINE} error template-component: component card takes no keyword zebra:"],
               show('render component: "card", title: "x", zebra: 1', CARD).findings
end

test "collection: with another keyword, or of a component that has none" do
  assert_equal ["#{SHOW}:#{LINE} error template-component: component comment with collection: takes no other keyword (size:)"],
               show('render component: "comment", collection: @comments, size: 1').findings
  assert_equal ["#{SHOW}:#{LINE} error template-component: component card needs title:",
                "#{SHOW}:#{LINE} error template-component: component card takes no keyword collection:"],
               show('render component: "card", collection: @comments', CARD).findings
end

test "a disable comment above it" do
  assert_equal [], CheckApp.of("blog", SHOW => ["<%= #{CALL}", "<%# cybertrain:disable template-component -- soon %>\n" \
                                                               "<%= render component: \"coment\", comment: comment"]).findings
end

test "a template nothing renders: a warning" do
  app = CheckApp.of("blog", "app/views/articles/_forgotten.html.erb" => "<%= render component: \"nope\" %>\n")
  assert_equal ["app/views/articles/_forgotten.html.erb:1 warning template-component: there is no component nope"], app.findings
end

test "silent: names and components as they may be written" do
  ['render component: :comment, comment: comment', 'render component: "comment", collection: @comments',
   'render component: "card", title: "x"', 'render(component: "card", size: 2, title: nil)',
   'render component: nil, partial: "articles/note"', 'render "articles/note", component: "zebra"',
   'render component: "admin/badge"', 'render component: "banner"'].each do |call|
    app = show(call, CARD.merge("app/components/admin/badge_component.rb" => <<~RUBY,
      module Admin
        class BadgeComponent < ApplicationComponent
        end
      end
    RUBY
                                "app/views/articles/_note.html.erb" => "note\n",
                                "app/components/admin/badge_component.html.erb" => "badge\n",
                                "app/components/application_component.rb" => <<~RUBY,
                                  class ApplicationComponent < Cybertrain::Component
                                  end
                                RUBY
                                "app/components/banner_component.rb" => "class BannerComponent < ApplicationComponent\nend\n",
                                "app/components/banner_component.html.erb" => "<%= content %>\n"))
    assert_equal [], app.findings
    # The two calls on a comment, of which nothing is known then.
    assert_equal call.match?(/collection|component: nil/) ? 2 : 0, app.unjudged
  end
end

test "silent, and counted: a computed name, and a builder of the application's own" do
  app = show('render component: @kind, comment: comment')
  # The name, and the two calls on a comment that may be any component's.
  assert_equal [[], 3], [app.findings, app.unjudged]
  app = show('render component: "nope"', "lib/builder.rb" => "Cybertrain::Views.component_builder = ->(name, kwargs) { nil }\n")
  assert_equal [], app.findings
  assert_equal true, app.unjudged.positive?
end

test "gen's list of the names a component's method cannot have is what helper_call answers itself" do
  source = File.read(File.join(CheckApp::REPO, "cybertrain/template/helpers.rb"))[/      def helper_call\(.*?\n      end\n/m]
  arms = source.scan(/^\s*when ((?:"[^"\n]+"(?:,\s*)?)+)/).flat_map { |(list)| list.scan(/"([^"]+)"/).flatten }
  assert_equal arms.sort, Cybertrain::Gen::ComponentScan::ANSWERED_FIRST.sort
end

Cybertrain::Test.run!
