require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/schema"
require "cybertrain/config"
require "cybertrain/active_record"
require "cybertrain/model"
require "cybertrain/job"
require "cybertrain/token"
require "cybertrain/template/form_builder"
require "cybertrain/db/sqlite_ddl"

# Keys that are not an Integer `id` (docs/design.md D277), with the models
# gen writes of test/fixtures/gen_model_keys: UUIDs, a String the
# application gives, a key whose column has another name, a foreign key that
# is the key, and a key only the model names.

# cybertrain-test: standalone -- it loads the whole fixture application, whose Account and Post other fixtures name too
require_relative "fixtures/gen_model_keys/db/schema"

Cybertrain.config.secret_key_base = "0123456789abcdef0123456789abcdef"
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| Cybertrain::Schema.current.tables.each { |t| c.exec_script(Cybertrain::DB::SqliteDDL.create_table(t)) } }

require_relative "support/model_keys"

Cybertrain::Test.run!
