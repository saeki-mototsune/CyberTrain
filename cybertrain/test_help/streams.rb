# cybertrain/test_help/streams -- the broadcast assertions of an
# application on cybertrain/streams, and the reset hook that reads the
# messages table's largest id when each test begins (what
# assert_broadcasts without a block counts from). gen/tests.rb requires it
# (Gen::TestRequires).
require "cybertrain/test_help"
require "cybertrain/test/broadcasts"

Cybertrain::Test.on_reset(Cybertrain::Test::Broadcasts.floor_reset)
