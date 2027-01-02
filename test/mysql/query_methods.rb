require "cybertrain/test"
require "cybertrain/db/base"
require "cybertrain/db/mysql"
require_relative "support/tables"
require "cybertrain/schema"
require "cybertrain/config"
require "cybertrain/active_record"
require "cybertrain/model"

# cybertrain-test: standalone -- its tests are in a file it requires, which a bundle would load for every test (D143)

# test/query_methods.rb on MySQL, against the server CYBERTRAIN_TEST_MYSQL_URL
# names (script/test-mysql runs this program): the same tests
# (test/support/query_methods.rb), with the same snapshot, on the tables
# `cybertrain db migrate` would create there.
require_relative "../fixtures/gen_raw_sql/db/schema"

URL = ENV.fetch("CYBERTRAIN_TEST_MYSQL_URL", "")
if URL.empty?
  puts "skipped: CYBERTRAIN_TEST_MYSQL_URL is not set (script/mysql-dev starts a server)"
  exit 2
end

Cybertrain::DB.connect(URL, size: 1)
Cybertrain::DB.with { |c| MySQLTestTables.drop(c, Cybertrain::Schema.current.tables.map { |t| t.name }) }
Cybertrain::DB.with do |c|
  # The checked-in models are gen's for SQLite, with its quotes.
  c.exec_script("SET SESSION sql_mode = CONCAT(@@sql_mode, ',ANSI_QUOTES')")
  # A table may name one that is created after it.
  c.exec_script("SET SESSION foreign_key_checks = 0")
  Cybertrain::Schema.current.tables.each { |t| c.exec_script(Cybertrain::DB::MySQL::DDL.create_table_sql(t)) }
  c.exec_script("SET SESSION foreign_key_checks = 1")
end

require_relative "../support/query_methods"

Cybertrain::Test.run!
