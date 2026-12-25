module Cybertrain
  module CLI
    module DevServer
      # `cybertrain check`'s rules beside the development server
      # (docs/design.md D228's Ruby, cybertrain/check.rb): run once a round
      # serves, one at a time, and their findings printed when they are not
      # the ones printed before. Nothing waits for them and nothing stops on
      # them: the page the developer is looking at says more about a broken
      # application. CRuby only, never compiled by Spinel.
      class RuleCheck
        # Its output, under DEV_DIR: a file, so that it never waits for a
        # reader.
        FILE = "check"

        # @param root [String] the application's directory
        # @param path [String] the output file
        def initialize(root, path)
          @root = root
          @path = path
          @pid = nil
          @last = ""
        end

        # Starts command, stopping the one of an earlier round.
        # @param env [Hash{String => String}]
        # @param command [Array<String>] none: there is nothing to run
        def start(env, command)
          stop
          return nil if command.empty?

          @pid = Process.spawn(env, *command, chdir: @root, in: File::NULL, [:out, :err] => [@path, "w"],
                                              close_others: true)
          nil
        rescue SystemCallError
          nil
        end

        # Whether a run is on whose findings #news has not told yet.
        def running? = !@pid.nil?

        # What to print now: the findings of a run that has just ended, or
        # "" (it still runs, found nothing, or found what it did before).
        # @return [String]
        def news
          return "" if @pid.nil? || Process.waitpid(@pid, Process::WNOHANG).nil?

          @pid = nil
          text = File.read(@path, encoding: "UTF-8").scrub
          known = text == @last
          @last = text
          known ? "" : text
        rescue SystemCallError
          @pid = nil
          ""
        end

        # Ends the run, if one is on: it only reads.
        def stop
          pid = @pid
          return nil if pid.nil?

          @pid = nil
          Process.kill(:KILL, pid)
          Process.waitpid(pid)
          nil
        rescue SystemCallError
          nil
        end
      end
    end
  end
end
