require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/schema"
require "cybertrain/active_record"
require "cybertrain/model"
require "cybertrain/db/sqlite_ddl"
require "cybertrain/test/views"
require "cybertrain/controller"

# SQL of an application's own (docs/design.md D278): Arel, connection,
# find_by_sql, association(:name) and default_scope, with the models gen
# writes of test/fixtures/gen_raw_sql.

# cybertrain-test: standalone -- it reopens Cybertrain::Model as the gen/app.rb of its fixture does
require_relative "fixtures/gen_raw_sql/db/schema"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| Cybertrain::Schema.current.tables.each { |t| c.exec_script(Cybertrain::DB::SqliteDDL.create_table(t)) } }

require_relative "support/raw_sql"

def render_writer(source, record)
  helpers = Cybertrain::Views.helpers_builder.call(nil)
  template = Cybertrain::Template::Template.parse(source, "writers/inline")
  env = { "__template_dir" => "writers" }
  env["writer"] = record
  Cybertrain::Template::Interpreter.new(helpers).render(template, env).to_s
rescue Cybertrain::Template::RuntimeError => e
  e.message
end

test "a template reads what a select worked out, and no name that it did not" do
  ranked = Writer.ranked.to_a
  shown = ranked.map { |writer| render_writer("<%= writer.name %> <%= writer.total %>", writer) }
  assert_equal ["Ann 2", "Bo 2"], shown
  assert render_writer("<%= writer.totals %>", ranked[0]).include?("totals")
end

Cybertrain::Test.run!
