require "tmpdir"
require "socket"
require "cybertrain"
require "cybertrain/test"
require_relative "support/file_tree"

# A TERM that comes while the server role starts (docs/design.md D67): the
# role takes it from before its listener opens, so a request the server has
# accepted is answered and the role then ends as after any other stop, and
# one that comes before the listener is not forgotten.
#
# cybertrain-test: standalone -- it runs itself again as a child: the server's banner holds the version, and a TERM nobody takes ends the process (D143)
#
# Boot connects SQLite (FFI), so the snapshot comes from the compiled
# binary (spikes/NOTES.md rule 23). The program's path and the load path
# are read before the chdir below.
SELF_PATH = File.expand_path($0)
LOAD_ROOT = File.expand_path("..", __dir__)
# In the child: when the TERM comes.
STOP_AT_FLAG = "CT_STOP_AT"
IN_CHILD = !ENV[STOP_AT_FLAG].to_s.empty?
TMP = IN_CHILD ? Dir.pwd : Dir.mktmpdir("cybertrain-stop-at-start")
Dir.chdir(TMP)
ENV["CYBERTRAIN_ENV"] = "test"
ENV["CYBERTRAIN_DATABASE"] = "stop.sqlite3"
ENV.delete("CYBERTRAIN_WORKER")

unless IN_CHILD
  at_exit do
    Dir.chdir("/")
    FileTree.remove(TMP)
  end
end

# What happened, in order, and the client's socket (constants: NOTES rule 64).
EVENTS = Array.new(0) { "" }
CLIENTS = Array.new(0) { nil }

# Stops the role from inside its own start: "early" before the listener
# opens, "started" with a request in flight. Ranked before the real
# features, so that they start after the TERM.
class StopAtStart < Cybertrain::Feature
  def feature_name
    "stop_at_start"
  end

  def feature_rank
    1
  end

  def start_feature_early(config)
    stop_now if ENV[STOP_AT_FLAG] == "early"
    nil
  end

  def start_feature(config)
    return nil unless ENV[STOP_AT_FLAG] == "started"

    sock = TCPSocket.new("127.0.0.1", config.port)
    sock.write("GET /slow HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
    CLIENTS << sock
    # Until the action runs.
    tries = 0
    while EVENTS.empty? && tries < 500
      sleep 0.01
      tries += 1
    end
    stop_now
    nil
  end

  private

  def stop_now
    Process.kill("TERM", Process.pid)
    # Time for a process that does not take it to die of it.
    sleep 0.1
    EVENTS << "after TERM"
    nil
  end
end

def free_port
  server = TCPServer.new("127.0.0.1", 0)
  port = server.addr[1].to_i
  server.close
  port
end

def read_until_closed(sock)
  response = +""
  response << sock.readpartial(65536) until sock.wait_readable(5).nil?
  response
rescue EOFError, Errno::ECONNRESET
  response
end

if IN_CHILD
  Cybertrain::Features.register_feature(StopAtStart.new)
  Cybertrain.configure { |c| c.log_level = :none }
  Cybertrain.config.port = free_port
  router = Cybertrain::Router.new
  router.get("/slow", "slow") do |ctx|
    EVENTS << "request"
    sleep 0.5
    ctx.response.body = "answered"
  end
  status = Cybertrain::Main.run("blog", ["server"], router: router, url_resolver: ->(name, args, options) { "/" },
                                                    views: Cybertrain::Application.no_views)
  puts "events: #{EVENTS.join(" | ")}"
  puts "running: #{Cybertrain::Job.running? || Cybertrain::Scheduler.running?}"
  # The role gave back the handler it replaced.
  puts "TERM: #{trap("TERM", "DEFAULT")}"
  CLIENTS.each { |sock| puts read_until_closed(sock) }
  STDOUT.flush
  exit(status)
end

# This program again, stopped at `stop_at`: [status, output].
def run_child(stop_at)
  out_path = "#{TMP}/child.log"
  ENV[STOP_AT_FLAG] = stop_at
  pid = 0
  if RUBY_ENGINE == "ruby"
    pid = Process.spawn("ruby", "-I", LOAD_ROOT, SELF_PATH, in: "/dev/null", out: out_path, err: out_path)
  else
    pid = Process.spawn(SELF_PATH, in: "/dev/null", out: out_path, err: out_path)
  end
  ENV.delete(STOP_AT_FLAG)
  status = Process.waitpid2(pid)[1]
  [status.signaled? ? "killed" : status.exitstatus.to_i.to_s, File.read(out_path)]
end

test "a TERM while the features start: the accepted request is answered, then the role ends" do
  result = run_child("started")
  assert_equal "0", result[0]
  assert_includes result[1], "events: request | after TERM\nrunning: false\nTERM: DEFAULT\n"
  assert_includes result[1], "HTTP/1.1 200 OK"
  assert_includes result[1], "Connection: close"
  assert_includes result[1], "answered"
end

test "a TERM before the listener opens still ends the role" do
  result = run_child("early")
  assert_equal "0", result[0]
  assert_includes result[1], "events: after TERM\nrunning: false\nTERM: DEFAULT\n"
end

Cybertrain::Test.run!
