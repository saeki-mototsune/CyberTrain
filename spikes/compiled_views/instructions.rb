# usage: ruby spikes/compiled_views/instructions.rb DIR [PROGRAMS]
# Instructions executed (valgrind's cachegrind) per page rendered and per HTTP
# request, for the programs and databases measure.rb used, after a run of it
# (docs/design.md D225): a figure other work on the machine does not move,
# where CPU time moves twofold. Each is the difference of two runs of the server
# over the difference of their counts, so that boot and shutdown cancel. It
# leaves out the kernel, and counts a slow instruction as a fast one.
require "net/http"
require "socket"

dir = ARGV.fetch(0)
programs = ARGV.fetch(1, "interpreted,stringnames,compiled,handwritten").split(",")

def instructions(dir, program, articles, page, loop, requests)
  port = TCPServer.open("127.0.0.1", 0) { |s| s.addr[1] }
  env = { "PORT" => port.to_s, "CYBERTRAIN_DATABASE" => File.join(dir, "rows#{articles}.sqlite3"),
          "CYBERTRAIN_SECRET_KEY_BASE" => "ab" * 64, "SPINEL_GC_FULL_INTERVAL" => "8",
          "CYBERTRAIN_WORKER" => "0", "RENDER_LOOP" => loop.to_s }
  log = File.join(dir, "instructions.log")
  pid = spawn(env, "valgrind", "--tool=cachegrind", "--cache-sim=no", "--cachegrind-out-file=/dev/null",
              File.join(dir, "out", program), "server", chdir: dir, out: "/dev/null", err: log)
  300.times do
    break if (Net::HTTP.get_response("127.0.0.1", "/up", port).code == "200" rescue false)
    sleep 0.2
  end
  http = Net::HTTP.new("127.0.0.1", port)
  http.read_timeout = 600
  http.start { requests.times { abort "GET #{page}" unless http.get(page).code == "200" } }
  Process.kill("TERM", pid)
  Process.wait(pid)
  File.read(log)[/I refs:\s+([\d,]+)/, 1].delete(",").to_i
end

[20, 200].each do |articles|
  %w[/articles /articles/1].each do |page|
    programs.each do |program|
      # hook.rb renders its loop eleven times: ten batches and one before them.
      render = (instructions(dir, program, articles, page, 11, 1) - instructions(dir, program, articles, page, 1, 1)) / 110
      request = (instructions(dir, program, articles, page, 0, 110) - instructions(dir, program, articles, page, 0, 10)) / 100
      puts format("%-4d %-12s %-12s render %6d k  request %6d k", articles, page, program, render / 1000, request / 1000)
      $stdout.flush
    end
  end
end
