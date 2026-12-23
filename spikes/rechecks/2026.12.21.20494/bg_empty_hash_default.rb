# Spinel feedback BG (docs/spinel-feedback.md, spikes/NOTES.md rule 129):
# type inference never settles on a parameter whose default is an empty
# Hash, when its method writes values of two types into it under Symbol
# keys and hands it to a method that is also given a Hash with keys of two
# types. Every one of the 128 rounds inference allows runs, and the program
# builds with a warning. It prints 2, as under CRuby; the cost is compile
# time, which grows with the whole program.
#
#   SP_TIMING=1 spinel spikes/rechecks/2026.12.21.20494/bg_empty_hash_default.rb -o "$TMPDIR/bg" --timing
#
# Linux x86_64, Spinel 2026.12.21.20494 (cb807c61), 2026-12-22:
#   phase=analysis_fixpoint ... rounds=128 capped=1
#   warning: type inference did not converge in 128 rounds
# With the two writes moved to a method of their own that is given the Hash
# (`N.record(payload)`), it settles in a few rounds.
module N
  def self.instrument(payload = {})
    payload[:error] = "x"
    payload[:object] = 1
    N.publish(payload)
  end

  def self.publish(payload)
    puts payload.size
  end
end

N.publish({ "a" => 1, b: "x" })
