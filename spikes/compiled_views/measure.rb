# usage: ruby spikes/compiled_views/measure.rb DIR [ROUNDS] [PROGRAMS]
# Measures the programs setup.sh made and spinel compiled to
# DIR/out/{interpreted,stringnames,compiled,handwritten} (docs/design.md D225). Each round runs
# them one after another, in an order that rotates, so that other work on the
# machine reaches all of them; every figure is CPU time, not wall time:
#   render   µs per page rendered (hook.rb's loop, the median of ten batches)
#   request  µs per HTTP request, all of the server process (utime + stime
#            from /proc over wrk's completed requests, 8 connections)
# A page must be the same bytes from the three programs (nonce and CSRF token
# aside) or the run stops. Prints a line per round, then median [min max].
require "net/http"
require "socket"
require "open3"

dir = ARGV.fetch(0)
rounds = ARGV.fetch(1, "9").to_i
PROGRAMS = ARGV.fetch(2, "interpreted,stringnames,compiled,handwritten").split(",").freeze
PAGES = ["/articles", "/articles/1"].freeze
LOOP = 60
TICKS = `getconf CLK_TCK`.to_i
HERE = __dir__

def server(dir, program, database, env)
  port = TCPServer.open("127.0.0.1", 0) { |s| s.addr[1] }
  base = { "PORT" => port.to_s, "CYBERTRAIN_DATABASE" => database, "CYBERTRAIN_SECRET_KEY_BASE" => "ab" * 64,
           "SPINEL_GC_FULL_INTERVAL" => "8", "CYBERTRAIN_WORKER" => "0" }
  log = File.join(dir, "server.log")
  pid = spawn(base.merge(env), File.join(dir, "out", program), "server", chdir: dir, out: "/dev/null", err: log)
  100.times do
    break if (Net::HTTP.get_response("127.0.0.1", "/up", port).code == "200" rescue false)
    sleep 0.1
  end
  yield port, pid, log
ensure
  Process.kill("TERM", pid)
  Process.wait(pid)
end

def get(port, path)
  http = Net::HTTP.new("127.0.0.1", port)
  http.read_timeout = 300
  response = http.get(path)
  abort "GET #{path}: #{response.code}" unless response.code == "200"
  response.body.gsub(/(nonce=|csp-nonce" content=)"[^"]*"/, '\1').gsub(/(_token" value=|csrf-token" content=)"[^"]*"/, '\1')
end

def cpu(pid)
  fields = File.read("/proc/#{pid}/stat").split(") ").last.split
  (fields[11].to_i + fields[12].to_i) * 1_000_000.0 / TICKS
end

def median(values) = values.sort[values.size / 2]

results = Hash.new { |h, k| h[k] = [] }
expected = {}
# Two data sets: 20 articles with 20 comments on the first, 200 with 100.
[[20, 20], [200, 100]].each do |articles, comments|
  database = File.join(dir, "rows#{articles}.sqlite3")
  Dir["#{database}*"].each { |f| File.delete(f) }
  env = { "CYBERTRAIN_DATABASE" => database, "CYBERTRAIN_SECRET_KEY_BASE" => "ab" * 64 }
  out, status = Open3.capture2e(env, File.join(dir, "out/interpreted"), "migrate", chdir: dir)
  abort out unless status.success?
  system("ruby", File.join(HERE, "seed.rb"), database, articles.to_s, comments.to_s) or abort "seed.rb"
  rounds.times do |round|
    PROGRAMS.rotate(round).each do |program|
      server(dir, program, database, { "RENDER_LOOP" => LOOP.to_s }) do |port, _pid, log|
        PAGES.each do |page|
          before = File.size(log)
          body = get(port, page)
          expected[[articles, page]] ||= body
          abort "#{program} #{page}: the bytes differ" unless expected[[articles, page]] == body
          batches = File.read(log)[before..].scan(/^render \S+ (\d+) ([\d.]+)$/).map { |_, us| us.to_f }
          abort "no measurement for #{page}" unless batches.size == 10
          results[[articles, page, "render", program]] << median(batches)
        end
      end
      server(dir, program, database, {}) do |port, pid, _log|
        PAGES.each do |page|
          url = "http://127.0.0.1:#{port}#{page}"
          system("wrk", "-t1", "-c8", "-d1s", url, out: "/dev/null")
          t0 = cpu(pid)
          report = `wrk -t1 -c8 -d4s #{url}`
          spent = cpu(pid) - t0
          abort report if report.include?("Non-2xx")
          results[[articles, page, "request", program]] << spent / report[/(\d+) requests in/, 1].to_i
        end
      end
    end
    warn "#{articles} articles, round #{round + 1}: " + results.select { |k, _| k[0] == articles }.map { |k, v| "#{k[1]} #{k[2]} #{k[3]} #{v.last.round(1)}" }.join("; ")
  end
end
results.each { |key, v| puts format("%-4d %-12s %-8s %-12s %8.1f  [%.1f %.1f]", *key, median(v), v.min, v.max) }
expected.each { |(articles, page), body| puts "#{articles} #{page}: #{body.bytesize} bytes without nonces and tokens" }
