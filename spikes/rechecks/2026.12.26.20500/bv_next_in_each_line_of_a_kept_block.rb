# Item BV (docs/spinel-feedback.md): `next` in the block of String#each_line,
# each_char or each_byte, when that call stands in a block that is kept and
# called later. CRuby prints the three lines "after ..."; Spinel
# 2026.12.26.20500 ends the outer block at the `next`, and prints none of
# them and no error (2026-12-28, Linux x86_64).
$kept = []
def keep(&blk) = $kept << blk

keep do
  "a\nb\n".each_line { |line| next if line == "a\n" }
  puts "after each_line"
end
keep do
  "ab".each_char { |char| next if char == "a" }
  puts "after each_char"
end
keep do
  "ab".each_byte { |byte| next if byte == 97 }
  puts "after each_byte"
end
keep do
  "a\nb\n".lines.each { |line| next if line == "a\n" }
  puts "lines.each is right"
end

$kept.each { |blk| blk.call }
