# The same templates in Rails and here (docs/guide/template-language.md):
# every case of test/fixtures/rails_views is rendered and compared, white
# space included, with what Rails 8.1 makes of it, which
# script/rails-view-parity wrote to the snapshots beside them.
# test/support/rails_views.rb says how the files are laid out.
#
# A case that differs is listed in RAILS_VIEWS_DIFFER with the reason. It
# fails when it no longer differs: take it off the list then. "expected to
# go" marks what a change to the engine under way removes.
require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"
require_relative "support/rails_views"
require_relative "fixtures/rails_views/values"

RAILS_VIEWS_DIFFER = {
  "blocks/assigned_conditionally_outside" => "expected to go: what a block assigns is lost when the variable had no value yet",
  "blocks/assigned_later_outside" => "expected to go: a block's own variable lasts when the block around it assigns the name later",
  "blocks/capture" => "no helper `capture` yet",
  "blocks/of_helpers_white_space" => "expected to go: a helper's block that prints white space only keeps all of it, Rails the last piece",
  "blocks/one_parameter_of_a_hash" => "expected to go: select and reject give a block with one parameter the pair, not the key",
  "blocks/one_parameter_of_an_index" => "expected to go: map after each_with_index gives a block with one parameter the pair, not the item",
  "calls/item_with_a_space_as_an_argument" => "expected to go: `numbers [0]` as an argument reads as a call",
  "calls/raw_truncate" => "truncate does not escape the text it answers",
  "content_for/asking_for_an_empty_one" => "content_for? is true for an empty text",
  "content_for/flush" => "content_for ignores `flush: true` and appends",
  "content_for/provide" => "no helper `provide` yet",
  "content_for/reading" => "content_for with a name alone does not answer the content yet",
  "hash_keys/blocks" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/case_on_keys" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/comparison" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/each_with_object" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/group_by" => "expected to go: group_by makes its keys Strings",
  "hash_keys/index_by" => "no method `index_by` yet",
  "hash_keys/inspected" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/interpolated_keys" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/made_in_ruby" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/merging" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/nested" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/symbol_and_string_side_by_side" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/to_h_and_tally" => "no methods `to_h` of an Array and `tally` yet",
  "hash_keys/written_as_strings" => "expected to go: a Symbol key of a Hash is its text here",
  "hash_keys/written_as_symbols" => "expected to go: a Symbol key of a Hash is its text here",
  "iterators/grouping" => "expected to go: group_by makes its keys Strings, so `false` is true",
  "layout/content_for_with_a_fallback" => "content_for with a name alone does not answer the content yet",
  "literals/character" => "a character literal is a syntax error",
  "literals/symbols_in_a_list" => "a Symbol that needs quotes prints without them in a list",
  "local_assigns/fetch_with_a_block" => "expected to go: local_assigns.fetch takes no block",
  "local_assigns/keys" => "expected to go: a Symbol key of a Hash is its text here",
  "local_assigns/keys_in_a_collection" => "a collection's partial gets no `_iteration`",
  "local_assigns/passed_on_as_a_hash" => "expected to go: a Hash behind the partial's name is ignored",
  "operators/format" => "no operator `String % Array` yet",
  "operators/lists_times" => "no operator `Array * Integer` yet",
  "options/booleans_and_nils" => "a boolean attribute is written without a value",
  "options/content_tag_with_a_hash" => "content_tag takes options as keywords only",
  "options/data_with_lists" => "a Hash under `data:` is refused, not written as JSON",
  "options/locals_as_a_hash" => "expected to go: a Hash behind the partial's name is ignored",
  "options/options_as_a_hash" => "truncate ignores options given as a Hash in braces",
  "output/safe_join_of_nested_lists" => "safe_join does not flatten",
  "output/safe_text_operators" => "no operators `+` and `*` of safe text yet",
  "pages/filters" => "expected to go: a Symbol key of a Hash is its text here",
  "pages/story_list" => "expected to go: a Symbol key of a Hash is its text here",
  "pages/totals" => "expected to go: a Symbol key of a Hash is its text here",
  "partials/collection_empty_is_nil" => "an empty collection renders as an empty text, not nil",
  "partials/collection_iteration" => "a collection's partial gets no `_iteration`",
  "partials/object" => "no `object:` of render yet",
  "partials/partial_and_a_layout" => "render ignores `layout:` of a partial",
  "partials/with_a_block" => "no `render layout:` with a block yet",
  "strict_locals/no_space_after_the_mark" => "`<%#locals:` without a space declares locals, which Rails takes for a comment",
  "strict_locals/over_lines" => "a `locals:` comment over several lines is a syntax error, which Rails takes for a comment",
  "trim/carriage_returns" => "expected to go: CRLF in the text is kept, where Ruby reads it as LF",
  "trim/carriage_returns_in_a_tag" => "expected to go: CRLF in the text is kept, where Ruby reads it as LF",
  "trim/dash_closer_of_code_beside_text" => "expected to go: `-%>` of a code tag beside text takes the line end, which Erubi leaves",
  "trim/escaped_opener_runs_to_the_next_closer" => "`<%%` does not run to the next closer, so a tag behind it on the way is rendered"
}.freeze

RAILS_VIEWS_SOURCES = RailsViews.sources
RAILS_VIEWS_CASES = RailsViews.cases(RAILS_VIEWS_SOURCES)

# eager: false: a template that does not parse fails its own case only.
Cybertrain::Views.configure_embedded(RAILS_VIEWS_SOURCES, eager: false)

def rails_views_render(name)
  subject = RailsViews.subject(name)
  env = Cybertrain::Rendering.page_env(RailsViewValues.assigns, RailsViewValues.locals, Cybertrain::Flash.new,
                                       Cybertrain::Params.of_hash({ "q" => "" }), subject)
  helpers = Cybertrain::Template::Helpers.new(nil)
  layout = RailsViews.layout(name, RAILS_VIEWS_SOURCES)
  engine = Cybertrain::Views.configured_engine
  return engine.render(name, env, helpers).to_s if layout.empty?

  engine.render_with_layout(name, layout, env, helpers).to_s
end

# The page as a snapshot has it, or the error.
def rails_views_page(name)
  page = ""
  begin
    page = RailsViews.visible(rails_views_render(name))
  rescue StandardError => e
    page = "#{e.class.name}: #{e.message}\n"
  end
  page
end

# What is wrong with a case, "" for nothing.
def rails_views_fault(name, rails)
  return "#{name}: no snapshot: run script/rails-view-parity\n" if rails.empty?

  ours = rails_views_page(name)
  listed = RAILS_VIEWS_DIFFER.key?(name)
  return "" if (ours == rails) != listed
  return "#{name}: no longer differs: take it off RAILS_VIEWS_DIFFER\n" if listed

  "#{name}:\n--- Rails\n#{rails}--- CyberTrain\n#{ours}"
end

RAILS_VIEWS_CASES.map { |name| RailsViews.subject(name) }.uniq.each do |subject|
  test "#{subject} renders as in Rails" do
    snapshot = RailsViews.snapshot(subject)
    names = RAILS_VIEWS_CASES.select { |name| RailsViews.subject(name) == subject }
    # One assertion for a subject, so that a new case leaves this test's own
    # snapshot as it is.
    faults = names.map { |name| rails_views_fault(name, snapshot[name].to_s) }.reject { |fault| fault.empty? }
    puts faults.join unless faults.empty?
    assert_equal 0, faults.size
    assert_equal names, snapshot.keys
  end
end

test "every case listed as different is there" do
  assert_equal "", RAILS_VIEWS_DIFFER.keys.reject { |name| RAILS_VIEWS_CASES.include?(name) }.join(", ")
end

Cybertrain::Test.run!
