require "cybertrain/test"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "socket"
require "stringio"
require "tmpdir"
require "uri"
require "cybertrain/cli/port"
require "cybertrain/cli/port/compare"

# `cybertrain port --compare`: reading a recording, sending it again and the
# report, against a server of the test's own that keeps what it was sent. How
# two answers are compared is in port_differ.rb; that the command starts the
# application itself is in script/e2e-legs (blog).

ROOT = File.expand_path("../..", __dir__)
Compare = Cybertrain::CLI::Port::Compare

# Answers each request with what the block returns, [status, headers, body],
# one connection after another.
class FakeServer
  Sent = Struct.new(:method, :target, :headers, :body)

  attr_reader :sent, :url

  def initialize(&answer)
    @answer = answer
    @sent = []
    @server = TCPServer.new("127.0.0.1", 0)
    @url = "http://127.0.0.1:#{@server.addr[1]}"
    @thread = Thread.new { loop { serve(@server.accept) } }
  end

  def stop
    @thread.kill
    @server.close
  end

  private

  def serve(socket)
    method, target = socket.gets.split
    headers = {}
    while (line = socket.gets.chomp) != ""
      name, value = line.split(": ", 2)
      headers[name.downcase] = value
    end
    body = socket.read(headers["content-length"].to_i)
    @sent << (request = Sent.new(method, target, headers, body))
    status, answered, text = @answer.call(request)
    lines = answered.map { |name, value| "#{name}: #{value}\r\n" }.join
    length = method == "HEAD" ? "" : "content-length: #{text.bytesize}\r\n"
    socket.write("HTTP/1.1 #{status} X\r\n#{lines}#{length}connection: close\r\n\r\n#{text unless method == "HEAD"}")
  rescue Errno::EPIPE, Errno::ECONNRESET
    nil
  ensure
    socket.close
  end
end

class PortCompareTest < Cybertrain::Test::Case
  HTML = [["content-type", "text/html; charset=utf-8"]].freeze
  ROUTES = [["GET", "/orders(.:format)", "orders#index"], ["POST", "/orders(.:format)", "orders#create"],
            ["PATCH", "/orders/:id(.:format)", "orders#update"], ["PUT", "/orders/:id(.:format)", "orders#update"],
            ["GET", "/old", ""]].map { |verb, pattern, action| { verb: verb, pattern: pattern, action: action } }.freeze

  # One line of exchanges.jsonl. +answer+ is [status, headers, body].
  def self.line(n, method, path, answer: [200, HTML, "<p>ok</p>"], request: {}, **fields)
    status, headers, body = answer
    { n: n, at: 1_767_225_600.9, client: "a1", overlapped: false,
      request: { method: method, path: path, query: [], headers: { "Host" => "localhost:3000" }, cookies: [],
                 body: nil }.merge(request),
      filtered: [], route: nil, error: nil,
      response: { status: status, headers: headers, body: body, base64: nil, sha256: nil, size: body.bytesize } }
      .merge(fields)
  end

  def self.recording(lines, facts: {}, secrets: nil)
    Dir.mktmpdir do |dir|
      dir = File.join(dir, "first")
      Dir.mkdir(dir)
      described = { version: 1, rails: "8.1.4", asset_prefix: "/assets", session_cookie: "_shop_session",
                    database: nil, database_note: "the database is Mysql2: only SQLite is copied", routes: ROUTES }
      File.write("#{dir}/recording.json", JSON.generate(described.merge(facts)))
      File.write("#{dir}/exchanges.jsonl", lines.map { |line| "#{JSON.generate(line)}\n" }.join)
      File.write("#{dir}/secrets.json", JSON.generate(secrets)) if secrets
      yield dir
    end
  end

  def self.serving(answer = nil, &block)
    server = FakeServer.new { |request| answer ? answer.call(request) : [200, HTML, "<p>ok</p>"] }
    block.call(server)
  ensure
    server&.stop
  end

  # What the server was sent for +lines+.
  def self.replayed(lines, answer = nil, secrets: nil)
    recording(lines, secrets: secrets) do |dir|
      serving(answer) do |server|
        found = Compare::Recording.load(dir)
        found.fill_secrets
        differ = Compare::Differ.new(asset_prefix: "/assets", session_cookie: "_shop_session")
        replayer = Compare::Replayer.new(URI(server.url), differ.bindings)
        found.exchanges.each do |exchange|
          differ.differences(exchange.method, exchange.response, replayer.send_again(exchange))
        end
        return server.sent
      end
    end
  end

  # The command in a directory of its own, with port/accepted.yml when given.
  def self.port(*args, accepted: nil)
    Dir.mktmpdir do |dir|
      if accepted
        Dir.mkdir("#{dir}/port")
        File.write("#{dir}/port/accepted.yml", accepted)
      end
      out, err, status = Open3.capture3(RbConfig.ruby, "-I#{ROOT}", "#{ROOT}/exe/cybertrain", "port", *args, chdir: dir)
      [out.force_encoding("UTF-8"), err.force_encoding("UTF-8"), status.exitstatus]
    end
  end

  def self.form(*pairs, **fields) = { body: { kind: "form", pairs: pairs }, **fields }

  # --- Sending

  test "a request goes as Rails got it, at its own time" do
    headers = { "Host" => "shop.example:3000", "Accept" => "text/html", "Turbo-Frame" => "list" }
    sent = replayed([line(1, "GET", "/orders/a%20b",
                          request: { query: [["q", "caf\u00E9 & co"], ["flag", nil], ["empty", ""]], headers: headers })])
    assert_equal "/orders/a%20b?q=caf%C3%A9+%26+co&flag&empty=", sent[0].target
    assert_equal ["shop.example:3000", "text/html", "list"], sent[0].headers.values_at("host", "accept", "turbo-frame")
    assert_equal ["1767225600", "identity", nil], sent[0].headers.values_at("x-cybertrain-test-time", "accept-encoding",
                                                                            "user-agent")
  end

  test "each kind of body" do
    parts = [{ name: "order[file]", filename: "a.png", type: "image/png", base64: ["\x89\x00\r\n"].pack("m0") },
             { name: "order[title]", value: "caf\u00E9" }]
    sent = replayed([
      line(1, "POST", "/orders", request: form(["order[title]", "a&b"], ["tags[]", "x"])),
      line(2, "POST", "/orders", request: { body: { kind: "json", value: { "a" => [1, nil, "\u00E9"] } } }),
      line(3, "POST", "/orders", request: { body: { kind: "raw", base64: ["\x00\xFF"].pack("m0") } }),
      line(4, "POST", "/orders", request: { headers: { "Host" => "h", "Content-Type" => "multipart/form-data" },
                                            body: { kind: "multipart", parts: parts } })
    ]).map(&:body)
    assert_equal ["order%5Btitle%5D=a%26b&tags%5B%5D=x", "{\"a\":[1,null,\"\u00E9\"]}".b, "\x00\xFF".b], sent.first(3)
    assert_includes sent[3], "name=\"order[file]\"; filename=\"a.png\"\r\nContent-Type: image/png\r\n\r\n\x89\x00\r\n\r\n--".b
    assert_includes sent[3], "name=\"order[title]\"\r\n\r\ncaf\u00E9\r\n--".b
  end

  test "each client keeps the cookies it was given here" do
    count = 0
    answer = lambda do |request|
      cookie = request.target == "/out" ? "s=; Max-Age=0" : "s=#{count += 1}; Path=/; HttpOnly"
      [200, [*HTML, ["set-cookie", cookie]], ""]
    end
    sent = replayed([line(1, "GET", "/"), line(2, "GET", "/", client: "a2"), line(3, "GET", "/out"),
                     line(4, "GET", "/", client: "a2"), line(5, "GET", "/")], answer)
    assert_equal [nil, nil, "s=1", "s=2", nil], sent.map { |request| request.headers["cookie"] }
  end

  test "a cookie that Rails had too is sent when the browser sent it" do
    answer = ->(_) { [200, [*HTML, ["set-cookie", "promo=1; Path=/shop"], ["set-cookie", "own=1"]], ""] }
    recording([line(1, "GET", "/shop"), line(2, "GET", "/shop", request: { cookies: ["promo"] }),
               line(3, "GET", "/other")]) do |dir|
      serving(answer) do |server|
        found = Compare::Recording.load(dir)
        assert_equal ["promo"], found.cookie_names
        replayer = Compare::Replayer.new(URI(server.url), {}, rails_cookies: found.cookie_names)
        found.exchanges.each { |exchange| replayer.send_again(exchange) }
        assert_equal [nil, "promo=1; own=1", "own=1"], server.sent.map { |request| request.headers["cookie"] }
      end
    end
  end

  test "a query that is no pairs, and a file named only in RFC 5987's way" do
    parts = [{ name: "f", "filename*": "UTF-8''caf%C3%A9.txt", base64: ["x"].pack("m0") }]
    sent = replayed([line(1, "GET", "/s", request: { query: [["q", "100%"]], raw_query: "q=100%&r=%FF#" }),
                     line(2, "POST", "/s", request: { headers: { "Content-Type" => "multipart/form-data" },
                                                      body: { kind: "multipart", parts: parts } })])
    assert_equal "/s?q=100%&r=%FF%23", sent[0].target
    assert_includes sent[1].body, "name=\"f\"; filename*=UTF-8''caf%C3%A9.txt\r\n\r\nx\r\n--"
  end

  test "a form carries the token of the page this application sent" do
    page = '<meta name="csrf-token" content="ours">'
    sent = replayed([line(1, "GET", "/new"),
                     line(2, "POST", "/orders", request: form(["authenticity_token", "[FILTERED]"]))],
                    ->(_) { [200, HTML, page] })
    assert_equal ["authenticity_token=ours", "ours"], [sent[1].body, sent[1].headers["x-csrf-token"]]
  end

  test "a value Rails signed is sent as this application signed it" do
    theirs = "#{["5"].pack("m0")}--#{"a" * 40}"
    ours = "#{["5"].pack("m0")}--#{"b" * 40}"
    link = ->(token) { "<a href=\"/rails/active_storage/blobs/redirect/#{token}/a.png\">x</a>" }
    sent = replayed([line(1, "GET", "/", answer: [200, HTML, link.call(theirs)]),
                     line(2, "GET", "/rails/active_storage/blobs/redirect/#{theirs}/a.png")],
                    ->(_) { [200, HTML, link.call(ours)] })
    assert_equal "/rails/active_storage/blobs/redirect/#{ours}/a.png", sent[1].target
  end

  # --- Hidden values

  test "hidden values come from secrets.json, a request's own first" do
    lines = [line(1, "POST", "/session", request: form(["user[password]", "[FILTERED]"]), filtered: ["user[password]"]),
             line(2, "POST", "/session", request: form(["user[password]", "[FILTERED]"]), filtered: ["user[password]"]),
             line(3, "GET", "/reset/[FILTERED]/edit", request: { query: [["token", "[FILTERED]"]] },
                                                       filtered: ["token"],
                                                       route: { action: "resets#edit", pattern: "/reset/:token/edit" }),
             line(4, "POST", "/api", request: { body: { kind: "json", value: { "pins" => [{ "otp" => "[FILTERED]" }] } } },
                                     filtered: ["pins.0.otp"])]
    sent = replayed(lines, secrets: { "user[password]" => "one", "2 user[password]" => "two",
                                      "token" => ["in query", "in/path?"], "pins.0.otp" => 7 })
    assert_equal ["user%5Bpassword%5D=one", "user%5Bpassword%5D=two"], sent.first(2).map(&:body)
    assert_equal ["/reset/in/path%3F/edit?token=in+query", '{"pins":[{"otp":7}]}'], [sent[2].target, sent[3].body]
  end

  test "without them nothing is sent, and the message says which" do
    lines = [line(1, "POST", "/session", request: form(["password", "[FILTERED]"]), filtered: ["password"])]
    recording(lines) do |dir|
      serving do |server|
        out, err, status = port("--compare", dir, "--url", server.url)
        assert_equal ["", 1, 0], [out, status, server.sent.size]
        assert_equal "error: the recording hides the values of password. Write them into #{dir}/secrets.json, such as " \
                     "{\"password\":\"...\"}, or record again with CYBERTRAIN_RECORD_SECRETS=1\n", err
      end
    end
  end

  test "hidden headers are filled, and a hidden file has to be Base64" do
    sent = replayed([line(1, "POST", "/hook", request: { headers: { "X-Api-Key" => "[FILTERED]" } }, filtered: ["X-Api-Key"])],
                    secrets: { "X-Api-Key" => "s3" })
    assert_equal "s3", sent[0].headers["x-api-key"]
    parts = [{ name: "token_file", filename: "a", base64: "[FILTERED]" }]
    recording([line(1, "POST", "/f", request: { body: { kind: "multipart", parts: parts } }, filtered: ["token_file"])],
              secrets: { "token_file" => 5 }) do |dir|
      assert_equal "error: the value of token_file in secrets.json has to be the bytes in Base64\n",
                   port("--compare", dir, "--url", "http://127.0.0.1:1")[1]
    end
  end

  # --- The report

  test "equal answers end with 0, and routes nobody recorded are named" do
    lines = [line(1, "GET", "/orders", route: { action: "orders#index", pattern: "/orders(.:format)" }),
             line(2, "POST", "/orders/1", request: form(["_method", "patch"]),
                                          route: { action: "orders#update", pattern: "/orders/:id(.:format)" })]
    recording(lines) do |dir|
      serving do |server|
        out, err, status = port("--compare", dir, "--url", server.url)
        assert_equal ["", 0], [err, status]
        assert_includes out, "**No unexplained difference in 2 requests.**"
        assert_includes out, "## Routes never recorded\n\nNothing here says that these work.\n\n" \
                             "- POST /orders(.:format) orders#create\n- GET /old\n"
      end
    end
  end

  test "a route that only redirected or failed is named, and a failure of Rails too" do
    index = { action: "orders#index", pattern: "/orders(.:format)" }
    update = { action: "orders#update", pattern: "/orders/:id(.:format)" }
    lines = [line(1, "GET", "/orders", route: index, answer: [302, [], ""]),
             line(2, "PATCH", "/orders/1", route: update, error: "NoMethodError", answer: [500, HTML, "a"]),
             line(3, "GET", "/old", route: { action: "", pattern: "/old" }, answer: [301, [], ""])]
    recording(lines) do |dir|
      serving(->(request) { [{ "/orders" => 302, "/old" => 301 }.fetch(request.target, 500), [], ""] }) do |server|
        out, _, status = port("--compare", dir, "--url", server.url)
        assert_equal 0, status
        assert_includes out, "- PATCH /orders/1 answered 500 (NoMethodError) on Rails\n"
        assert_includes out, "## Routes never recorded\n\nNothing here says that these work.\n\n- POST /orders(.:format) orders#create\n\n"
        assert_includes out, "- GET /orders(.:format) orders#index: 302\n- PATCH /orders/:id(.:format) orders#update: 500\n"
      end
    end
  end

  test "--only leaves later requests the signed values of the pages it does not compare" do
    theirs = "#{["5"].pack("m0")}--#{"a" * 40}"
    page = ->(token) { "<input name=t value=\"#{token}\">" }
    lines = [line(1, "GET", "/form", answer: [200, HTML, page.call(theirs)]), line(2, "POST", "/orders", request: form(["t", theirs]))]
    recording(lines) do |dir|
      serving(->(r) { r.target == "/form" ? [200, HTML, page.call("5--#{"b" * 64}")] : [200, HTML, "<p>ok</p>"] }) do |server|
        out, _, status = port("--compare", dir, "--url", server.url, "--only", "/orders")
        assert_equal [0, "t=5--#{"b" * 64}", false], [status, server.sent[1].body, out.include?("signed value")]
      end
    end
  end

  test "a difference is shown once, as the entry that accepts it" do
    lines = [line(1, "GET", "/orders"), line(2, "GET", "/orders/1")]
    answer = ->(_) { [200, HTML, "<p>\u202Eno</p>"] }
    recording(lines) do |dir|
      serving(answer) do |server|
        out, _, status = port("--compare", dir, "--url", server.url)
        assert_equal 1, status
        assert_includes out, "**2 unexplained differences in 2 of 2 requests.**"
        entry = out[/^```yaml\n(.*?)^```$/m, 1]
        assert_equal "- request: \"*\"\n  difference: body\n  rails: ok\n  cybertrain: \"\\u202Eno\"\n  reason: ''\n", entry

        out, err, status = port("--compare", dir, "--url", server.url, accepted: entry.sub("reason: ''", "reason: why not"))
        assert_equal ["", 0], [err, status]
        assert_includes out, "## Accepted differences\n\n- 2: why not\n"
        out, err, status = port("--compare", dir, "--url", server.url, accepted: entry)
        assert_equal ["", "error: port/accepted.yml, entry 1: reason is missing\n", 1], [out, err, status]
      end
    end
  end

  test "an accepted difference that is gone fails, unless only a part was compared" do
    accepted = "- {request: \"GET /orders\", difference: status, reason: once}\n"
    recording([line(1, "GET", "/orders"), line(2, "GET", "/up")]) do |dir|
      serving do |server|
        out, _, status = port("--compare", dir, "--url", server.url, accepted: accepted)
        assert_equal 1, status
        assert_includes out, "## Accepted differences that are gone\n"
        assert_includes out, "- status of GET /orders (once)\n"
        out, _, status = port("--compare", dir, "--url", server.url, "--only", "/u*", accepted: accepted)
        assert_equal [0, 4], [status, server.sent.size]
        assert_includes out, "**No unexplained difference in 1 request.**\nOnly /u* was compared.\n"
        out, _, status = port("--compare", dir, "--url", server.url, "--only", "/nothing")
        assert_equal 1, status
        assert_includes out, "**No recorded request matches /nothing.**"
      end
    end
  end

  test "what could not be replayed is said" do
    lines = [line(1, "GET", "/orders", request: { cookies: ["_shop_session"] }),
             { n: 2, at: 1.0, client: "a1", skipped: "event stream", request: { method: "GET", path: "/live" } }]
    recording(lines) do |dir|
      serving do |server|
        out, = port("--compare", dir, "--url", server.url)
        assert_includes out, "- GET /live was not recorded: event stream\n"
        assert_includes out, "- client a1 sent a cookie _shop_session that no answer in the recording had set."
      end
    end
  end

  test "a request Rails refused for its CSRF token is not sent" do
    refused = "ActionController::InvalidAuthenticityToken"
    lines = [line(1, "POST", "/orders", error: refused, answer: [422, HTML, "no"]), line(2, "GET", "/orders")]
    recording(lines) do |dir|
      serving do |server|
        out, _, status = port("--compare", dir, "--url", server.url)
        assert_equal [0, ["GET"]], [status, server.sent.map(&:method)]
        assert_includes out, "**No unexplained difference in 1 request.**"
        assert_includes out, "- POST /orders was refused for its CSRF token on Rails. It was not sent: "
      end
    end
  end

  test "another refusal of Rails is sent, and its difference shown" do
    refused = "ActionController::InvalidCrossOriginRequest"
    recording([line(1, "GET", "/orders", error: refused, answer: [422, HTML, "no"])]) do |dir|
      serving { |server| assert_equal 1, port("--compare", dir, "--url", server.url)[2] }
    end
  end

  test "--only and a route's pattern have a path in common" do
    pattern = "(/:locale)/orders/:id(.:format)"
    { "/orders*" => true, "/orders/1" => true, "/en/orders/*" => true, "/orders/1.json" => true, "*" => true,
      "/orders" => false, "/orders/1/items" => false, "/en/order/1" => false, "/a/b/orders/1" => false }.each do |only, covered|
      assert_equal [only, covered], [only, Compare::RouteFilter.new(only).covers?(pattern)]
    end
    assert Compare::RouteFilter.new("/files/a/b").covers?("/files/*path")
    assert_equal false, Compare::RouteFilter.new("/files/a/b").covers?("/files/:id")
  end

  test "--only names the routes that match it" do
    index = { action: "orders#index", pattern: "/orders(.:format)" }
    recording([line(1, "GET", "/orders", route: index), line(2, "GET", "/old", route: { action: "", pattern: "/old" })]) do |dir|
      serving do |server|
        out, = port("--compare", dir, "--url", server.url, "--only", "/orders")
        assert_includes out, "Nothing here says that these work.\n\n- POST /orders(.:format) orders#create\n"
        assert_not_includes out, "/orders/:id"
        out, = port("--compare", dir, "--url", server.url, "--only", "/old")
        assert_includes out, "Every route of /old was recorded at least once.\n"
      end
    end
  end

  test "a request that gets no answer is a difference, and the rest is sent" do
    lines = [line(1, "GET", "/orders"), line(2, "GET", "/up")]
    answer = ->(request) { request.target == "/up" ? [200, HTML, "<p>ok</p>"] : raise(Errno::EPIPE) }
    recording(lines) do |dir|
      serving(answer) do |server|
        out, _, status = port("--compare", dir, "--url", server.url)
        assert_equal [1, 2], [status, server.sent.size]
        assert_includes out, "cybertrain: no answer (EOFError)\n"
      end
    end
  end

  test "the replayed application keeps away from its own files, bucket and mail server" do
    program = <<~RUBY
      require "cybertrain/preview"
      require "cybertrain/cli/port/compare/isolation"
      require "cybertrain/storage"
      Cybertrain.configure do |c|
        c.upload_root = c.storage_root = "own"
        c.mail_delivery_method = :smtp
      end
      Cybertrain::Storage.service = :bucket
      c = Cybertrain.config
      puts [c.upload_root, c.storage_root, c.mail_delivery_method, Cybertrain::Storage.service.class].join(" ")
    RUBY
    out, = Open3.capture2e({ "CYBERTRAIN_REPLAY_FILES" => "/replay" }, RbConfig.ruby, "-E", "UTF-8",
                           *$LOAD_PATH.map { |dir| "-I#{dir}" }, "-e", program)
    assert_equal "/replay/uploads /replay/storage test Cybertrain::Storage::DiskService\n", out
  end

  # --- Refusals

  test "a directory that is no recording, and wrong arguments" do
    recording([line(1, "GET", "/")]) do |dir|
      message = "error: the recording has no copy of the database (the database is Mysql2: only SQLite is copied)."
      assert port("--compare", dir)[1].start_with?(message)
      assert_equal "error: --url takes the address of a server, such as http://127.0.0.1:3000\n",
                   port("--compare", dir, "--url", "file:///etc")[1]
      File.write("#{dir}/incomplete", "")
      assert port("--compare", dir)[1].start_with?("error: #{dir} has only a part of the requests: ")
      File.delete("#{dir}/incomplete")
      File.write("#{dir}/exchanges.jsonl", "{\"n\":1\n")
      assert port("--compare", dir)[1].start_with?("error: #{dir} is not a recording this command reads: ")
      File.write("#{dir}/recording.json", "{\"version\":2}")
      assert_equal "error: #{dir} was recorded by another version of cybertrain: record it again\n", port("--compare", dir)[1]
    end
    assert_equal "error: nowhere is not a directory\n", port("--compare", "nowhere")[1]
    [%w[--compare], %w[--compare x --json], %w[--record], %w[--record a b]].each do |args|
      out, err, status = port(*args)
      assert_equal ["", 1, true], [out, status, err.start_with?("error: usage: cybertrain port --report")]
    end
  end
end

Cybertrain::Test.run!
