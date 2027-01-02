require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/schema"
require "cybertrain/active_record"
require "cybertrain/model"
require "cybertrain/db/sqlite_ddl"

# The query methods of Rails that an application seldom writes
# (docs/design.md D297), with the models gen writes of
# test/fixtures/gen_raw_sql.

# cybertrain-test: standalone -- it reopens Cybertrain::Model as the gen/app.rb of its fixture does
require_relative "fixtures/gen_raw_sql/db/schema"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| Cybertrain::Schema.current.tables.each { |t| c.exec_script(Cybertrain::DB::SqliteDDL.create_table(t)) } }

require_relative "support/query_methods"

Cybertrain::Test.run!
