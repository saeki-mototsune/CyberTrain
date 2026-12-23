# Spinel feedback BI (docs/spinel-feedback.md): a Hash literal whose only
# value is a call on a constant the program does not define is refused at
# compile time, with a message that does not name the constant. The same
# call outside a Hash literal, or in an Array literal, compiles and raises
# `uninitialized constant Missing (NameError)` when it runs, which is what
# CRuby prints for all three.
#
#   spinel spikes/rechecks/2026.12.22.1/bi_undefined_class_in_hash_literal.rb -o "$TMPDIR/bi"
#
# Linux x86_64, Spinel 2026.12.22.1 (955e161b), 2026-12-23; the same on
# 2026.12.14.16721 and on matz/spinel master 364cf7a41:
#   unsupported hash literal (key/value type): node 3 (HashNode)
#   spinel: 1 refusal, nothing written
rows = { 0 => Missing.new }
puts rows.size
