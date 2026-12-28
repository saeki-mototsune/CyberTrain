# Evidence for docs/spinel-feedback.md BN (NOTES rule 133). Kept until BN is closed.
# `<<` on a subclass of Array as the last value of a block.
#
#   ruby spikes/rechecks/2026.12.26.20500/bn_array_subclass_append.rb
#   spinel spikes/rechecks/2026.12.26.20500/bn_array_subclass_append.rb -o "$TMPDIR/bn"
#
# Linux x86_64, Spinel 2026.12.26.20500, CRuby 3.3.6, 2026-12-27.
#   CRuby:  ["x"]
#   Spinel: C compilation failed: "invalid use of void expression"
class List < Array
end

def answer = yield

list = List.new
puts answer { list << "x" }.inspect
