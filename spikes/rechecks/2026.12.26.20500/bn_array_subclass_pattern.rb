# Evidence for docs/spinel-feedback.md BN (NOTES rule 133). Kept until BN is closed.
# A subclass of Array against an Array pattern.
#
#   ruby spikes/rechecks/2026.12.26.20500/bn_array_subclass_pattern.rb
#   spinel spikes/rechecks/2026.12.26.20500/bn_array_subclass_pattern.rb -o "$TMPDIR/bn" && "$TMPDIR/bn"
#
# Linux x86_64, Spinel 2026.12.26.20500, CRuby 3.3.6, 2026-12-27.
#   CRuby:    a String or a List: x / a List: x
#   compiled: a String or a List: x / NoMatchingPatternError
class List < Array
end

list = List.new
list << "x"

# The type is known only at run time: right.
case ["text", list][1]
in [first, *] then puts "a String or a List: #{first}"
end

# The type is List.
begin
  case list
  in [first, *] then puts "a List: #{first}"
  end
rescue NoMatchingPatternError
  puts "NoMatchingPatternError"
end
