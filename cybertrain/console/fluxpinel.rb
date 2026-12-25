# `cybertrain console`: IRB over the application, in Fluxpinel, the Ruby
# interpreter on Spinel's runtime (docs/design.md D142). The CLI runs
#
#   fluxpinel -I<the directories of `spin flags`> -r cybertrain/console/fluxpinel bin/NAME.rb console
#
# so bin/NAME.rb boots as it does compiled, and its `console` command
# (Main.run_console) checks the environment and connects the database as
# `./NAME console` does. Console.run, which that command calls, is replaced
# here: it opens IRB, where a line is Ruby (blocks, `def`, any method of a
# model), not the template expressions of the compiled console.
#
# Fluxpinel only: Spinel never compiles this file, so nothing a program
# requires may require it (the CRuby preview's files keep the same rule).
require "cybertrain/console"

module Cybertrain
  module Console
    # The console's run under Fluxpinel: the banner, then IRB on the
    # terminal until `exit`. `input` and `output` are STDIN and STDOUT
    # (Main.run_console): IRB reads and writes them itself.
    # @param input [IO]
    # @param output [IO]
    # @param config [Config]
    # @return [Integer] the exit status, 0
    def self.run(input, output, config)
      output.write(Console.irb_banner_text(config))
      output.flush
      # IRB reads its options and a script name from ARGV, which still holds
      # the `console` of the command line.
      ARGV.clear
      require "irb"
      IRB.start(__FILE__)
      0
    end

    # The lines printed before IRB's first prompt.
    def self.irb_banner_text(config)
      text = +""
      if DB.sandbox?
        text << "Cybertrain console (#{config.env}, sandbox, Ruby on Fluxpinel). exit or Ctrl-D quits.\n"
        text << SANDBOX_NOTE
        return text
      end
      unless config.local?
        text << "WARNING: this console runs against the #{config.env} database (CYBERTRAIN_ENV=#{config.env}).\n"
        text << "Writes are real: a create, update or destroy changes data at once.\n"
      end
      text << "Cybertrain console (#{config.env}, Ruby on Fluxpinel). exit or Ctrl-D quits.\n"
      text
    end
  end
end
