# Evidence for docs/spinel-feedback.md BK (NOTES rule 131). Kept until BK is closed.
# gsub with a Hash on a binary String: bytes that together are a UTF-8
# character are looked up as one key, not byte by byte.
#
#   ruby spikes/rechecks/2026.12.22.1/bk_gsub_hash_binary.rb
#   spinel spikes/rechecks/2026.12.22.1/bk_gsub_hash_binary.rb -o "$TMPDIR/bk" && "$TMPDIR/bk"
#
# Linux x86_64, Spinel 2026.12.22.1, CRuby 3.3.6, 2026-12-23.
#   CRuby:    hash [C3][A9], block [C3][A9], lone byte [FF]
#   compiled: hash (nothing), block [C3][A9], lone byte [FF]
TABLE = { "\xC3".b => "[C3]", "\xA9".b => "[A9]", "\xFF".b => "[FF]" }
puts "hash #{"\xC3\xA9".b.gsub(/[^a]/n, TABLE)}"
puts "block #{"\xC3\xA9".b.gsub(/[^a]/n) { |c| TABLE[c].to_s }}"
puts "lone byte #{"\xFF".b.gsub(/[^a]/n, TABLE)}"
