require "cybertrain/generator"
require "cybertrain/check/refusal"

module Cybertrain
  module Check
    # `bin/gen.rb --check`, in a fork of this process (which has the generator
    # loaded) while the rules run beside it.
    class GenCheck
      # What it found: the files that are not what gen writes, the
      # declarations it refused, and the other lines it printed.
      Result = Struct.new(:stale, :refusals, :notes)

      # At most this much of an exception's message is passed on: a pipe holds
      # it, so the child never waits for it to be read.
      LIMIT = 8000

      # Starts it. Called before a rule loads the application's routes, which
      # the child would otherwise draw a second time.
      def initialize(root)
        @root = root
        @output, output = IO.pipe
        @failure, failure = IO.pipe
        @pid = fork do
          @output.close
          @failure.close
          run(output, failure)
        end
        output.close
        failure.close
      end

      # Waits for it.
      # @return [Result]
      def result
        @result ||= read
      end

      private

      def run(output, failure)
        $stdout.reopen(output)
        $stderr.reopen(output)
        $stdout.sync = true
        $PROGRAM_NAME = "bin/gen.rb"
        ARGV.replace(["--check"])
        status = 0
        begin
          load File.join(@root, "bin/gen.rb")
        rescue SystemExit => e
          status = e.status
        rescue Exception => e # whatever stops gen: `cybertrain test` would stop on it too
          status = 1
          failure.write([e.message.to_s.scrub[0, LIMIT], *e.backtrace.to_a.first(20)].join("\0"))
        end
        failure.close
        exit!(status)
      end

      def read
        lines = @output.read.force_encoding(Encoding::UTF_8).lines.map(&:chomp).reject(&:empty?)
        message, *frames = @failure.read.force_encoding(Encoding::UTF_8).split("\0")
        Process.wait(@pid)
        ok = $?.success?
        stale, notes = lines.partition { |line| line.start_with?("stale: ") }
        stale.map! { |line| line.delete_prefix("stale: ") }
        refusals = message.nil? ? [] : [Refusal.read(message, frames, @root, "bin/gen.rb")]
        # gen prints some refusals instead of raising them.
        if !ok && message.nil? && stale.empty?
          printed, notes = notes.partition { |line| line.match?(Refusal::PLACED) }
          printed, notes = [[notes.join("\n")], []] if printed.empty?
          refusals = printed.map { |line| Refusal.read(line, [], @root, "bin/gen.rb") }
        end
        Result.new(stale, refusals, notes)
      end
    end
  end
end
