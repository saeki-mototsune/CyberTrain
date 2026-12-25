# `cybertrain check`'s rules: what an application's code refers to and does
# not have, found from its sources in about a second, without Spinel and
# without a database. CRuby only (Prism, json, regexps): a program of its
# own that the CLI starts in the application's directory
# (cybertrain/cli/cruby_test.rb), never required by a file Spinel compiles,
# as cybertrain/preview.rb is not.
#
#   ruby -E UTF-8 -I<packages> <framework>/cybertrain/check.rb
#     [--format=json] [--strict] [--enable=RULE,...]
#     [--freshness --lock=current|stale]
#
# --freshness is `cybertrain check`: spin.lock and gen/ as well, and a line
# when all is well. Without it (before `cybertrain build` and `test`) it says
# nothing about an application in which it found nothing.
#
# Exit status: 0 no error (warnings do not count without --strict), 1 an
# error, 2 it could not run, with the reason printed. A failure of its own is
# always 2, never 1: a bug here must not read as a finding and stop a build.
begin
  require "cybertrain/check/command"
  status = Cybertrain::Check::Command.run(ARGV, $stdout, $stderr)
rescue Interrupt
  status = 130
rescue Exception => e # a LoadError or a SyntaxError of its own files too
  $stderr.puts "rules not checked: #{e.class}: #{e.message.to_s.lines.first.to_s.strip}"
  status = 2
end
$stdout.flush
exit(status)
