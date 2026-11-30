# The MySQL adapter: the Connection the pool opens (cybertrain/db/mysql/
# connection.rb, over the MySQL driver, which depends on nothing else in
# cybertrain: session, wire, packet, url, handshake, auth, protocol,
# result, the statement cache and its own TCP and TLS, docs/design.md
# D100), and cybertrain's TLS layer (cybertrain/net/tls), which a MySQL
# program has loaded since the adapter connected through it and keeps for
# the mailer's STARTTLS and https requests, and DB::Adapter
# and DB::Dialect (cybertrain/db/mysql/dialect.rb), with the DDL and the
# schema reader they use (ddl.rb, schema.rb), and the guard of the test
# database that `cybertrain test` and Test::Database empty
# (test_database.rb).
# cybertrain/db/base plus this file is a program's database layer on
# MySQL, as cybertrain/db is on SQLite.
require "cybertrain/net/tls"
require "cybertrain/db/mysql/connection"
require "cybertrain/db/mysql/dialect"
require "cybertrain/db/mysql/ddl"
require "cybertrain/db/mysql/schema"
require "cybertrain/db/mysql/test_database"
