require "cybertrain/db/base"
require "cybertrain/feature"

# The streams' table for a model's callback that broadcasts (docs/design.md
# D264): the first broadcast creates `cybertrain_messages`, which MySQL
# cannot do inside the save's transaction. The other tables' files register
# themselves (DB.framework_table); Stream is in the package
# cybertrain-hotwire, whose 0.1.0 does not, so the framework does it for a
# program that loads the package's feature. The table is the adapter's
# (DB::Dialect.stream_table_sql). A package that registers it as well finds
# it there.
Cybertrain::DB.framework_table do
  if Cybertrain::Features.feature_loaded?("streams")
    Cybertrain::DB.with do |c|
      script = Cybertrain::DB::Dialect.stream_table_sql
      Cybertrain::DB::Dialect.framework_table_install(c, "cybertrain_messages", script)
    end
  end
end
