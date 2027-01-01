require "cybertrain/test"
require "cybertrain/truncate_bytes"
# A program that loads openssl has a getbyte defined in Ruby source, which
# changes how a boxed String dispatches (spikes/NOTES.md rule 62); the method
# has to work there too.
require "openssl"

# String#truncate_bytes (docs/design.md D257, D286): at most N bytes, never half a
# character. Plain Ruby, no FFI: the snapshot comes from CRuby or the
# compiled binary alike.

test "a string that fits keeps its text" do
  text = "料金表"
  assert_equal "料金表", text.truncate_bytes(9, omission: "")
  assert_equal "料金表", text.truncate_bytes(100, omission: "…")
  assert_equal "", "".truncate_bytes(0, omission: "")
  # The omission is only measured when there is something to cut.
  assert_equal "a", "a".truncate_bytes(1, omission: "…")
end

test "a cut never splits a character" do
  assert_equal "a", "aé".truncate_bytes(2, omission: "")
  assert_equal "料金", "料金表".truncate_bytes(7, omission: "")
  assert_equal ["", "", "", "料", "料"], [0, 1, 2, 3, 4].map { |n| "料金".truncate_bytes(n, omission: "") }
  assert_equal ["a", "a", "a", "a", "a😀"], [1, 2, 3, 4, 5].map { |n| "a😀b".truncate_bytes(n, omission: "") }
  assert_equal "abc", "abcdef".truncate_bytes(3, omission: "")
  assert "料金表".truncate_bytes(7, omission: "").valid_encoding?
end

test "a cut text ends with … unless told otherwise" do
  assert_equal "料金…", "料金表です".truncate_bytes(10)
  assert_equal "料金表", "料金表".truncate_bytes(9)
end

test "what a reader sees as one character stays or goes as a whole" do
  family = "👨\u200d👩\u200d👧"
  assert_equal 18, family.bytesize
  assert_equal ["a", "a#{family}"], [18, 19].map { |n| "a#{family}b".truncate_bytes(n, omission: "") }
  assert_equal ["", "e\u0301"], [2, 3].map { |n| "e\u0301x".truncate_bytes(n, omission: "") }
end

test "the omission counts toward the limit" do
  assert_equal "a lon...", "a long title".truncate_bytes(8, omission: "...")
  assert_equal "a lon…", "a long title".truncate_bytes(8, omission: "…")
  assert_equal "料…", "料金表です".truncate_bytes(8, omission: "…")
  assert_equal "…", "a long title".truncate_bytes(3, omission: "…")
  assert_equal "a long t", "a long title".truncate_bytes(8, omission: nil)
  assert_equal "a long t", "a long title".truncate_bytes(8, omission: "")
end

test "a limit that cannot hold the omission, or is negative, is refused" do
  assert_raises("ArgumentError") { "a long title".truncate_bytes(2, omission: "…") }
  assert_raises("ArgumentError") { "a long title".truncate_bytes(-1, omission: "") }
  assert_raises("ArgumentError") { "".truncate_bytes(-1, omission: "") }
end

test "bytes that were invalid before the cut are left alone" do
  assert_equal "\xFFab".bytes, "\xFFabcd".truncate_bytes(3, omission: "").bytes
  # A stray continuation byte belongs to no character, so nothing before it goes.
  assert_equal [97], "a\x80\x80".truncate_bytes(1, omission: "").bytes
  assert_equal [97, 128], "a\x80\x80".truncate_bytes(2, omission: "").bytes
  # More continuation bytes than any character has: cut where asked.
  assert_equal 6, ("\x80" * 10).truncate_bytes(6, omission: "").bytesize
  assert_equal [0, 3], [Cybertrain::Utf8.utf8_boundary("料金", 2), Cybertrain::Utf8.utf8_boundary("料金", 5)]
end

test "a String out of a mixed Hash is cut the same way" do
  values = { "title" => "料金表", "count" => 3 }
  assert_equal "料", values["title"].truncate_bytes(5, omission: "")
  built = String.new
  built << "料金表"
  assert_equal "料金", built.truncate_bytes(6, omission: "")
end

Cybertrain::Test.run!
