# Evidence for docs/spinel-feedback.md BL (NOTES rule 132). Kept until BL is closed.
# --file-prefix-map leaves some paths of the C as they were: the
# "FILE:LINE: warning: " of a warn with uplevel:, the load path, the files a
# require by a computed name can find, and the directory a computed
# require_relative starts from. bl_prefix_map_part.rb is its second file.
#
#   ruby spikes/rechecks/2026.12.22.1/bl_prefix_map_gaps.rb
#   spinel "$PWD/spikes/rechecks/2026.12.22.1/bl_prefix_map_gaps.rb" -I "$PWD" \
#     --file-prefix-map "$PWD=." --file-prefix-map "$PWD/=" -o "$TMPDIR/bl"
#   "$TMPDIR/bl"; strings "$TMPDIR/bl" | grep "$PWD"
#
# Linux x86_64, Spinel 2026.12.22.1, CRuby 3.3.6, 2026-12-23. (PWD) stands
# for the directory. CRuby has no such option and prints it in the first
# four lines. compiled:
#     spikes/rechecks/2026.12.22.1/bl_prefix_map_gaps.rb
#     spikes/rechecks/2026.12.22.1
#     spikes/rechecks/2026.12.22.1/bl_prefix_map_part.rb
#     (PWD)/spikes/rechecks/2026.12.22.1/bl_prefix_map_gaps.rb:LINE: warning: text
#     false
#   and strings finds (PWD) four times: the text of the warning,
#   (PWD)/spikes/rechecks/2026.12.22.1 (the start of the require_relative),
#   (PWD) (the -I) and .../bl_prefix_map_part (the table).
require_relative "bl_prefix_map_part"
puts __FILE__
puts __dir__
puts PART.call
$stderr = $stdout
warn("text", uplevel: 0)
name = ARGV.empty? ? "bl_prefix_map_part" : ARGV[0]
puts require_relative(name)
