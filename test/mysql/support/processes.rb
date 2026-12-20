# Shared by the test/mysql programs that check a guarantee across processes
# (jobs_multi.rb, and the stream, lease and feed programs of step 2 of the
# scaling roadmap). Not a test program itself: script/test-mysql runs
# test/mysql/*.rb only.
#
# A program runs itself again as children, as test/rate_limit_store.rb
# does (Process.spawn and Process.wait, spikes/NOTES.md rule 75): under
# CRuby with `ruby -I<repo> $0`, compiled as the binary itself. A child sees
# MULTI_PROCESS_CHILD=<its index> and does its part before the program's
# tests (MultiProcess.child?, MultiProcess.index), then exits; the parent
# reads what the children left in the database.
module MultiProcess
  CHILD_FLAG = "MULTI_PROCESS_CHILD"

  # Whether this process is a child that MultiProcess.run started.
  # @return [Boolean]
  def self.child?
    !ENV.fetch(CHILD_FLAG, "").empty?
  end

  # The child's index, 0 to count - 1; -1 in the parent.
  # @return [Integer]
  def self.index
    value = ENV.fetch(CHILD_FLAG, "")
    value.empty? ? -1 : value.to_i
  end

  # Starts `count` children at once and waits for all of them. Raises when
  # one exits with a status other than 0.
  # @param count [Integer]
  # @return [nil]
  def self.run(count)
    MultiProcess.wait_all(MultiProcess.start(count))
  end

  # Starts `count` children at once and answers their pids, for a parent
  # that works while they run (and then calls wait_all).
  # @param count [Integer]
  # @return [Array<Integer>]
  def self.start(count)
    pids = Array.new(0) { 0 }
    i = 0
    while i < count
      ENV[CHILD_FLAG] = i.to_s
      pids << MultiProcess.spawn_self
      i += 1
    end
    ENV.delete(CHILD_FLAG)
    pids
  end

  # Waits for every one of `pids`. Raises when one exited with a status
  # other than 0.
  # @param pids [Array<Integer>]
  # @return [nil]
  def self.wait_all(pids)
    count = pids.size
    failed = 0
    pids.each do |pid|
      Process.wait(pid)
      failed += 1 unless MultiProcess.exit_code($?) == 0
    end
    raise "#{failed} of #{count} child processes failed" if failed > 0

    nil
  end

  # A child's exit status, 1 when it has none (a signal ended it), as
  # Cybertrain::Main.child_exit_code reads it.
  def self.exit_code(status)
    return 1 if status.nil?

    code = status.exitstatus
    code.nil? ? 1 : code
  end

  # One child: this program again.
  # @return [Integer] its pid
  def self.spawn_self
    if RUBY_ENGINE == "ruby"
      Process.spawn("ruby", "-I", File.expand_path("../../..", __dir__), $0)
    else
      Process.spawn(File.expand_path($0))
    end
  end
end
