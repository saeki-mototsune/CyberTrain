# The models of test/fixtures/gen_raw_sql, for test/support/raw_sql.rb and
# test/support/query_methods.rb.
# As gen/app.rb has them, whose routes and the rest are not needed here.
class Cybertrain::Model
  def average_stars = selected_cell__sql("average_stars")
  def best = selected_cell__sql("best")
  def reviews_number = selected_cell__sql("reviews_number")
  def total = selected_cell__sql("total")
end
require_relative "../fixtures/gen_raw_sql/app/models/application_record"
require_relative "../fixtures/gen_raw_sql/gen/models/book"
require_relative "../fixtures/gen_raw_sql/gen/models/paper"
require_relative "../fixtures/gen_raw_sql/gen/models/placing"
require_relative "../fixtures/gen_raw_sql/gen/models/remark"
require_relative "../fixtures/gen_raw_sql/gen/models/review"
require_relative "../fixtures/gen_raw_sql/gen/models/shelf"
require_relative "../fixtures/gen_raw_sql/gen/models/writer"
require_relative "../fixtures/gen_raw_sql/app/models/book"
require_relative "../fixtures/gen_raw_sql/app/models/paper"
require_relative "../fixtures/gen_raw_sql/app/models/placing"
require_relative "../fixtures/gen_raw_sql/app/models/remark"
require_relative "../fixtures/gen_raw_sql/gen/lifted/models/review"
require_relative "../fixtures/gen_raw_sql/app/models/shelf"
require_relative "../fixtures/gen_raw_sql/gen/lifted/models/writer"
require_relative "../fixtures/gen_raw_sql/app/models/letter"
require_relative "../fixtures/gen_raw_sql/lib/handles"
