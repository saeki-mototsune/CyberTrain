# Evidence for docs/spinel-feedback.md BJ (NOTES rule 130). Kept until BJ is closed.
# File.file? on a named pipe answers true; the stat's file? answers false.
#
#   ruby spikes/rechecks/2026.12.22.1/bj_file_p_on_fifo.rb
#   spinel spikes/rechecks/2026.12.22.1/bj_file_p_on_fifo.rb -o "$TMPDIR/bj" && "$TMPDIR/bj"
#
# Linux x86_64, Spinel 2026.12.22.1, CRuby 3.3.6, 2026-12-23.
#   CRuby:    File.file? false, File.stat false, ftype fifo
#   compiled: File.file? true, File.stat false, ftype fifo
path = "/tmp/cybertrain-bj-#{Process.pid}"
system("mkfifo #{path}")
puts "File.file? #{File.file?(path)}"
puts "File.stat #{File.stat(path).file?}"
puts "ftype #{File.ftype(path)}"
File.delete(path)
