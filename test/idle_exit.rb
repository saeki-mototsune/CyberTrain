require "tmpdir"
require "stringio"
require "socket"
require "cybertrain/test"
require "cybertrain"
require_relative "support/log_capture"
require_relative "support/file_tree"

# A server that systemd starts when a connection comes and that ends when
# nobody uses it (docs/design.md D235): Roles::ActivatedSocket,
# Roles::IdleExit, what a feature answers for its work left, and a server
# role with Config#idle_exit that ends by itself. systemd's own part, a
# socket passed to a started binary, is script/cross-e2e's (`systemd`).
# Runs from a fresh temp directory (boot writes the database there). It
# links SQLite through FFI, so its snapshot comes from the compiled binary
# (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- a feed another bundled test registers keeps its unused server running (D143)
TMP = Dir.mktmpdir("cybertrain-idle")
Dir.chdir(TMP)
ENV["CYBERTRAIN_ENV"] = "test"
ENV["CYBERTRAIN_DATABASE"] = "idle.sqlite3"
ENV.delete("CYBERTRAIN_WORKER")
ENV.delete("CYBERTRAIN_IDLE_EXIT")

at_exit do
  Dir.chdir("/")
  FileTree.remove(TMP)
end

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)

# What the job ran (a constant: NOTES rule 64).
DONE = Array.new(0) { "" }
Cybertrain::Job.handle("idle_note") { |payload| DONE << payload.to_s }

IdleExit = Cybertrain::Roles::IdleExit
ActivatedSocket = Cybertrain::Roles::ActivatedSocket

def router = Cybertrain::Router.new

def handler = Cybertrain::ContextHandler.new(router)

# A server that is never started: IdleExit only stops it.
def idle_exit(handler, seconds)
  IdleExit.new(Cybertrain::Server.new(handler, port: 0), handler, seconds)
end

def run_server_role
  Cybertrain::Main.run("blog", ["server"], router: router, url_resolver: ->(name, args, options) { "/" },
                                           views: Cybertrain::Application.no_views)
end

test "only a process that LISTEN_PID names was given sockets" do
  ENV["LISTEN_FDS"] = "1"
  ENV["LISTEN_PID"] = (Process.pid + 1).to_s
  refute ActivatedSocket.given?
  ENV["LISTEN_PID"] = Process.pid.to_s
  assert ActivatedSocket.given?
  ActivatedSocket.forget
  refute ActivatedSocket.given?
  assert ENV["LISTEN_FDS"].nil?
end

test "one listening TCP socket is served on, at its own address; anything else is refused" do
  ENV["LISTEN_PID"] = Process.pid.to_s
  ENV["LISTEN_FDS"] = "1"
  socket = TCPServer.new("127.0.0.1", 0)
  assert_equal "", ActivatedSocket.problem(socket.fileno)
  assert_equal socket.addr[1].to_i, ActivatedSocket.port(socket.fileno)
  assert_equal "127.0.0.1", ActivatedSocket.host(socket.fileno)
  # Looked at, not closed.
  refute socket.closed?
  client = TCPSocket.new("127.0.0.1", socket.addr[1].to_i)
  client.close

  file = File.open("not-a-socket", "w+")
  assert_includes ActivatedSocket.problem(file.fileno), "is not a listening TCP socket"
  file.close

  ENV["LISTEN_FDS"] = "2"
  assert_includes ActivatedSocket.problem(socket.fileno), "systemd passed 2 sockets"
  socket.close
  ActivatedSocket.forget
end

test "unused counts from the last request and from the last open connection" do
  now = Cybertrain::Clock.monotonic
  h = handler
  idle = idle_exit(h, 60)
  refute idle.unused?(now + 59.0, 0)
  # A connection is open: a stream, or a proxy's.
  refute idle.unused?(now + 100.0, 1)
  refute idle.unused?(now + 159.0, 0)
  assert idle.unused?(now + 161.0, 0)
end

test "a queued job keeps the process, whenever it is due, and the log says so once" do
  Cybertrain::DB.connect("idle.sqlite3")
  Cybertrain.config.job_poll_interval = 1
  assert Cybertrain::Job.start!(Cybertrain.config)
  assert_equal "", Cybertrain::Features.work_left
  Cybertrain::Job.enqueue("idle_note", { "text" => "later" }, run_at: Time.current + 86_400)
  assert_equal "a job is queued or running", Cybertrain::Features.work_left
  now = Cybertrain::Clock.monotonic
  idle = idle_exit(handler, 10)
  LOG.truncate(0)
  refute idle.unused?(now + 20.0, 0)
  refute idle.unused?(now + 30.0, 0)
  assert_equal 1, LOG.string.scan("Not used, but not stopping: a job is queued or running").size
  Cybertrain::DB.with { |c| c.execute("DELETE FROM cybertrain_jobs", []) }
  # Asked again only after a pause.
  refute idle.unused?(now + 31.0, 0)
  assert idle.unused?(now + 36.0, 0)
  Cybertrain::Job.stop!
  # A process without job threads leaves the queue to a worker.
  Cybertrain::Job.enqueue("idle_note", { "text" => "worker's" })
  assert_equal "", Cybertrain::Features.work_left
  Cybertrain::DB.with { |c| c.execute("DELETE FROM cybertrain_jobs", []) }
  Cybertrain::DB.disconnect
end

test "idle_exit is a number of seconds, 0 by default" do
  config = Cybertrain::Config.new
  assert_equal 0, config.idle_exit
  assert_equal "", config.idle_exit_error
  config.idle_exit = -1
  assert_equal "idle_exit must be an Integer of at least 0 (got -1)", config.idle_exit_error
end

test "a server nobody uses ends by itself, after the job that was waiting" do
  Cybertrain::DB.connect("idle.sqlite3")
  Cybertrain::Job.install!
  Cybertrain::Job.enqueue("idle_note", { "text" => "done first" })
  Cybertrain::DB.disconnect
  Cybertrain.config.port = 0
  Cybertrain.config.idle_exit = 1
  assert_equal 0, run_server_role
  assert_equal ["{\"text\":\"done first\"}"], DONE
  assert_includes LOG.string, "Not used for 1 s: stopping (idle_exit)"
end

Cybertrain::Test.run!
