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

      # Ends it, when nobody waits for what it finds: it only reads.
      def stop
        return nil if @result

        Process.kill(:KILL, @pid)
        Process.wait(@pid)
        nil
      rescue SystemCallError
        nil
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
          # The generator is loaded, so its own line for this does not run.
          Gen::RouteFiles.load_as_they_are(@root)
          load File.join(@root, "bin/gen.rb")
        rescue Exception => e # whatever stops gen: `cybertrain test` would stop on it too
          status = e.is_a?(SystemExit) ? e.status : 1
          # gen exits by itself; anything else that does stops it.
          unless e.is_a?(SystemExit) && Refusal.place(e.backtrace.to_a, @root).nil?
            status = 1
            failure.write([stopped_by(e).scrub[0, LIMIT], *e.backtrace.to_a.first(20)].join("\0"))
          end
        end
        failure.close
        exit!(status)
      end

      # The exception in words. A LoadError of a package's file that bin/gen.rb
      # requires gets the package and the command that adds it, which gen
      # itself prints as it ends (cybertrain/generator.rb), and this process,
      # which leaves with exit!, does not.
      def stopped_by(error)
        text = Refusal.text(error, @root)
        return text unless error.is_a?(LoadError)

        unloaded = Gen::Extensions.unloaded("bin/gen.rb", error.message)
        unloaded.empty? ? text : "#{text}; #{unloaded}"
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
          # A refusal's later lines have no place of their own.
          notes, printed = notes.slice_before { |line| Refusal.placed?(line) }.map { |part| part.join("\n") }
                                .partition { |text| !Refusal.placed?(text) }
          if printed.empty?
            printed, notes = [[notes.join("\n")], []]
            printed = ["gen ends with an error and does not say why"] if printed[0].empty?
          end
          refusals = printed.map { |line| Refusal.read(line, [], @root, "bin/gen.rb") }
        end
        Result.new(stale, refusals, notes)
      end
    end
  end
end
