# Cybertrain::Test::Bundle on the SQLite adapter: the core
# (cybertrain/test/bundle/common holds the runner, cybertrain/test/bundle/
# sqlite the test database), with the subsystems gen/tests.rb requires
# before it. bundle_mysql is the same with the MySQL adapter.
require "cybertrain/core"
require "cybertrain/test/bundle/common"
require "cybertrain/test/bundle/sqlite"
