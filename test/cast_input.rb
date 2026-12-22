require "cybertrain/test"
require "cybertrain/cast"

# Cast on input a client controls (issue #310): the readers a model's
# setters call with request values answer a value or nil, never raise and
# never hand back a Time the storage format cannot hold. No database, so
# it runs under CRuby as well as compiled (test/cast_types.rb links
# SQLite).

Cast = Cybertrain::Cast

# Bytes that are not valid UTF-8, as a header or a cookie can carry (the
# query string, a form or multipart body and the path are refused with a
# 400 before an action runs: Query.utf8!).
INVALID = "\xff\xfeTRUE".dup.force_encoding("UTF-8")

test "bool folds case on ASCII only, so invalid UTF-8 is false, not an ArgumentError" do
  assert_equal false, Cast.bool(INVALID)
  assert_equal false, Cast.bool_or_nil(INVALID)
  assert_equal true, Cast.bool("TRUE")
  assert_equal true, Cast.bool("Yes")
  assert_equal true, Cast.bool_or_nil("On")
  assert_equal false, Cast.bool("off")
end

test "an offset that carries the instant past year 9999 or before year 0 is nil" do
  assert_nil Cast.time_or_nil("9999-12-31T23:59:59-00:01")
  assert_nil Cast.time_or_nil("9999-12-31 23:30:00-0100")
  assert_nil Cast.time_or_nil("0000-01-01T00:00:00+00:01")
  assert_nil Cast.time_or_nil("Fri, 31 Dec 9999 23:59:59 -0100")
  assert_nil Cast.time_or_nil("Sat, 01 Jan 0000 00:00:00 +0100")
end

test "the first and last instants of years 0 to 9999 still read, and round-trip" do
  last = Cast.time_or_nil("9999-12-31T23:59:59Z")
  assert_equal Time.utc(9999, 12, 31, 23, 59, 59), last
  assert_equal last, Cast.time_or_nil(Cast.sql_datetime(last))
  first = Cast.time_or_nil("0000-01-01T01:00:00+01:00")
  assert_equal Time.utc(0, 1, 1), first
  assert_equal first, Cast.time_or_nil(Cast.sql_datetime(first))
end

test "epoch seconds outside years 0 to 9999 are nil" do
  assert_nil Cast.time_or_nil(Cast::EPOCH_MAX + 1)
  assert_nil Cast.time_or_nil(Cast::EPOCH_MIN - 1)
  assert_nil Cast.time_or_nil(4_611_686_018_427_387_904)
  assert_equal Time.utc(9999, 12, 31, 23, 59, 59), Cast.time_or_nil(Cast::EPOCH_MAX)
  assert_equal Time.utc(0, 1, 1), Cast.time_or_nil(Cast::EPOCH_MIN)
  assert_equal Time.utc(2026, 10, 5, 9), Cast.time_or_nil(1_791_190_800)
end

test "a datetime reads what a browser's datetime-local and date inputs send" do
  assert_equal "2026-10-05 09:30:00", Cast.sql_datetime(Cast.time("2026-10-05T09:30"))
  assert_equal "2026-10-05 00:00:00", Cast.sql_datetime(Cast.time("2026-10-05"))
  assert_nil Cast.time_or_nil("2026-10-05T24:30")
  assert_nil Cast.time_or_nil("2026-13-05")
  assert_nil Cast.time_or_nil("2026-10-05T09-30")
end

Cybertrain::Test.run!
