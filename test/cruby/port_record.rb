require "cybertrain/test"
require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require "cybertrain/cli/port"
require "cybertrain/cli/port/record"
require "cybertrain/cli/port/recorder"

# `cybertrain port --record`: the recorder against applications that are a
# lambda, with a filter and a database copy of the test's own, and the command
# that installs it. What Rails itself does (routes, filter_parameters, VACUUM
# INTO) is not seen here: no Rails is at hand.

Port = Cybertrain::CLI::Port
RECORDER = Port::Record::SOURCE

# What filter_parameters = [:passw, :token, "card.number"] does.
class FakeFilter
  def filter(params, parents = [])
    params.map do |key, value|
      path = parents + [key]
      hidden = key.match?(/passw|token/) || path.join(".").include?("card.number")
      [key, hidden ? "[FILTERED]" : value.is_a?(Hash) ? filter(value, path) : value]
    end.to_h
  end
end

class FakeHost
  attr_reader :directory, :said, :copies
  attr_accessor :filter, :note, :secrets, :public_root

  def initialize(directory)
    @directory = directory
    @filter = FakeFilter.new
    @note = ""
    @said = []
    @copies = 0
  end

  def asset_prefix = "/assets"
  def secrets? = @secrets
  def say(message) = @said << message

  def snapshot(path)
    @copies += 1
    File.write(path, "data") if @note.empty?
    @note
  end

  def description
    { "rails" => "8.1.4", "asset_prefix" => "/assets", "session_cookie" => "_shop_session",
      "routes" => [{ "verb" => "GET", "pattern" => "/", "action" => "home#index" }] }
  end
end

# A body the server cannot know the length of, and what it did with it.
class Chunks
  attr_reader :closed

  def initialize(*chunks) = @chunks = chunks
  def each(&block) = @chunks.each(&block)
  def close = @closed = true
end

OK = ->(_env) { [200, { "content-type" => "text/plain" }, ["ok"]] }

# Yields a host and a recorder in front of +app+.
def recorder(app = OK)
  Dir.mktmpdir do |dir|
    host = FakeHost.new(File.join(dir, "tmp", "record", "first"))
    yield CybertrainRecorder.new(app, host), host
  end
end

def request(method, path, body = "", headers = {})
  path, query = path.split("?", 2)
  { "REQUEST_METHOD" => method, "SCRIPT_NAME" => "", "PATH_INFO" => path, "QUERY_STRING" => query.to_s,
    "HTTP_HOST" => "localhost:3000", "CONTENT_LENGTH" => body.bytesize.to_s,
    "rack.input" => StringIO.new(body.b) }.merge(headers)
end

# What a server does with a response: the body as text.
def read(response)
  text = +""
  response[2].each { |chunk| text << chunk }
  response[2].close if response[2].respond_to?(:close)
  text
end

def lines(host) = File.readlines("#{host.directory}/exchanges.jsonl").map { |line| JSON.parse(line) }

# The line of one request.
def recorded(env, app = OK)
  recorder(app) do |recorder, host|
    read(recorder.call(env))
    return lines(host).first
  end
end

def form(text, type = "application/x-www-form-urlencoded")
  recorded(request("POST", "/x", text, "CONTENT_TYPE" => type))
end

# An application whose router found +params+ for +pattern+.
def routed(params, pattern, response = [200, {}, ["ok"]])
  lambda do |env|
    env["action_dispatch.request.path_parameters"] = params
    env["action_dispatch.route_uri_pattern"] = pattern
    response
  end
end

class PortRecordTest < Cybertrain::Test::Case
  test "a recording is private and starts with the state before the first request" do
    seen = nil
    host = nil
    app = lambda do |_env|
      seen = Dir.children(host.directory).sort
      [200, {}, ["ok"]]
    end
    recorder(app) do |recorder, made|
      host = made
      assert_not File.exist?(host.directory)
      2.times { read(recorder.call(request("GET", "/"))) }
      assert_equal %w[.gitignore exchanges.jsonl recording.json start.sqlite3], seen
      assert_equal 1, host.copies
      assert_equal "40700", File.stat(host.directory).mode.to_s(8)
      %w[.gitignore exchanges.jsonl recording.json].each do |name|
        assert_equal "100600", File.stat("#{host.directory}/#{name}").mode.to_s(8)
      end
      assert_equal "*\n", File.read("#{host.directory}/.gitignore")
      facts = JSON.parse(File.read("#{host.directory}/recording.json"))
      assert_equal({ "version" => 1, "rails" => "8.1.4", "asset_prefix" => "/assets",
                     "session_cookie" => "_shop_session", "database" => "start.sqlite3", "database_note" => "",
                     "routes" => [{ "verb" => "GET", "pattern" => "/", "action" => "home#index" }] }, facts)
    end
  end

  test "a database that is not copied leaves its reason" do
    recorder do |recorder, host|
      host.note = "the database is PostgreSQL"
      read(recorder.call(request("GET", "/")))
      facts = JSON.parse(File.read("#{host.directory}/recording.json"))
      assert_equal [nil, "the database is PostgreSQL"], facts.values_at("database", "database_note")
    end
  end

  test "one request and its answer" do
    app = routed({ controller: "articles", action: "index" }, "/articles(.:format)",
                 [200, { "Content-Type" => "text/html", "Set-Cookie" => "a=1\nb=2" }, ["<p>", "caf\u00e9</p>"]])
    line = recorded(request("GET", "/articles?q=a+b%26c&flag&q=2", "", "HTTP_ACCEPT" => "text/html",
                                                                       "HTTP_COOKIE" => "theme=dark; _s=x=y",
                                                                       "HTTP_X_CSRF_TOKEN" => "t"), app)
    assert line.delete("at").is_a?(Float)
    assert_equal({ "n" => 1, "client" => "a1", "overlapped" => false,
                   "request" => { "method" => "GET", "path" => "/articles",
                                  "query" => [["q", "a b&c"], ["flag", nil], %w[q 2]],
                                  "headers" => { "Host" => "localhost:3000", "Accept" => "text/html" },
                                  "cookies" => %w[theme _s], "body" => nil },
                   "filtered" => [], "route" => { "action" => "articles#index", "pattern" => "/articles(.:format)" },
                   "error" => nil,
                   "response" => { "status" => 200, "headers" => [%w[content-type text/html], %w[set-cookie a=1],
                                                                  %w[set-cookie b=2]],
                                   "body" => "<p>caf\u00e9</p>", "base64" => nil, "sha256" => nil, "size" => 12 } },
                 line)
  end

  test "the application gets a request it answers in full, and its body" do
    seen = nil
    app = lambda do |env|
      seen = env.dup
      [200, {}, [env["rack.input"].read]]
    end
    recorder(app) do |recorder, _host|
      env = request("POST", "/", "a=1", "HTTP_IF_NONE_MATCH" => "x", "HTTP_IF_MODIFIED_SINCE" => "y",
                                        "HTTP_ACCEPT_ENCODING" => "gzip")
      assert_equal "a=1", read(recorder.call(env))
      assert_equal [], seen.keys.grep(/NONE_MATCH|MODIFIED|ENCODING/)
    end
  end

  test "an input that cannot be rewound is read again all the same" do
    input = Class.new do
      def initialize(text) = @io = StringIO.new(text)
      def read(*args) = @io.read(*args)
    end
    recorder(->(env) { [200, {}, [env["rack.input"].read]] }) do |recorder, host|
      assert_equal "a=1", read(recorder.call(request("POST", "/", "a=1").merge("rack.input" => input.new("a=1"))))
      assert_equal "raw", lines(host)[0]["request"]["body"]["kind"]
    end
  end

  test "clients are told apart by a cookie that neither the application nor the record sees" do
    seen = []
    app = lambda do |env|
      seen << env["HTTP_COOKIE"]
      [200, { "set-cookie" => "s=1" }, ["ok"]]
    end
    recorder(app) do |recorder, host|
      first = recorder.call(request("GET", "/"))[1]["set-cookie"]
      cookie = first.to_s[/cybertrain_record_client=\h{32}/]
      assert_equal "s=1\n#{cookie}; path=/; HttpOnly", first
      again = recorder.call(request("GET", "/", "", "HTTP_COOKIE" => "s=1; #{cookie}; t=2"))
      assert_equal "s=1", again[1]["set-cookie"]
      recorder.call(request("GET", "/", "", "HTTP_COOKIE" => cookie))
      recorder.call(request("GET", "/", "", "HTTP_COOKIE" => "cybertrain_record_client=of-another-run"))
      assert_equal [nil, "s=1; t=2", nil, nil], seen
      assert_equal %w[a1 a1 a1 a2], lines(host).map { |line| line["client"] }
      assert_equal %w[s t], lines(host)[1]["request"]["cookies"]
      assert_not_includes File.read("#{host.directory}/exchanges.jsonl"), "cybertrain_record_client"
    end
  end

  test "Rack 3's list of cookies stays a list" do
    recorder(->(_env) { [200, { "set-cookie" => %w[a=1 b=2] }.freeze, ["ok"]] }) do |recorder, host|
      cookies = recorder.call(request("GET", "/"))[1]["set-cookie"]
      assert_equal [3, %w[a=1 b=2]], [cookies.size, cookies.first(2)]
      assert_equal [%w[set-cookie a=1], %w[set-cookie b=2]], lines(host)[0]["response"]["headers"]
    end
  end

  test "a form, with what the filter hides and the token of the page" do
    line = form("authenticity_token=abc&user%5Bname%5D=J+D&user%5Bpassword%5D=s3cret&_method=patch&card[number]=1&ok")
    assert_equal({ "kind" => "form", "pairs" => [["authenticity_token", "[FILTERED]"], ["user[name]", "J D"],
                                                 ["user[password]", "[FILTERED]"], %w[_method patch],
                                                 ["card[number]", "[FILTERED]"], ["ok", nil]] }, line["request"]["body"])
    assert_equal ["user[password]", "card[number]"], line["filtered"]
  end

  test "JSON, with a path to what is hidden" do
    text = JSON.generate("user" => { "name" => "J", "password" => 1234 }, "authenticity_token" => "x",
                         "items" => [{ "token" => "t", "n" => 1.5 }, nil], "tokens" => { "a" => 1 })
    line = form(text, "application/json; charset=utf-8")
    assert_equal({ "kind" => "json", "value" => { "user" => { "name" => "J", "password" => "[FILTERED]" },
                                                  "authenticity_token" => "[FILTERED]",
                                                  "items" => [{ "token" => "[FILTERED]", "n" => 1.5 }, nil],
                                                  "tokens" => "[FILTERED]" } }, line["request"]["body"])
    assert_equal ["user.password", "items.0.token", "tokens"], line["filtered"]
    assert_equal({ "kind" => "json", "value" => [{ "password" => "[FILTERED]" }] },
                 form('[{"password":"x"}]', "application/vnd.api+json")["request"]["body"])
  end

  test "a multipart form with a file" do
    text = "--XX\r\nContent-Disposition: form-data; name=\"a[title]\"\r\n\r\ncaf\u00e9\r\n" \
           "--XX\r\nContent-Disposition: form-data; name=\"a[file]\"; filename=\"x.png\"\r\n" \
           "Content-Type: image/png\r\n\r\n\x89PNG\r\n\r\n--X\r\n" \
           "--XX\r\nContent-Disposition: form-data; name=\"empty\"; filename=\"\"\r\n" \
           "Content-Type: application/octet-stream\r\n\r\n\r\n" \
           "--XX\r\nContent-Disposition: form-data; name=\"password\"\r\n\r\ns3cret\r\n--XX--\r\n"
    line = form(text, "multipart/form-data; boundary=XX")
    assert_equal({ "kind" => "multipart",
                   "parts" => [{ "name" => "a[title]", "value" => "caf\u00e9" },
                               { "name" => "a[file]", "filename" => "x.png", "type" => "image/png",
                                 "base64" => ["\x89PNG\r\n\r\n--X".b].pack("m0") },
                               { "name" => "empty", "filename" => "", "type" => "application/octet-stream",
                                 "base64" => "" },
                               { "name" => "password", "value" => "[FILTERED]" }] }, line["request"]["body"])
    assert_equal ["password"], line["filtered"]
    assert_equal "multipart/form-data", line["request"]["headers"]["Content-Type"]
  end

  test "a body that cannot be taken apart is kept as it is, or hidden whole" do
    assert_equal({ "kind" => "raw", "base64" => ["<a/>"].pack("m0") }, form("<a/>", "text/xml")["request"]["body"])
    ["{\"a\": 1", "{\"a\": \"\xFF\"}"].each do |text|
      assert_equal({ "kind" => "raw", "base64" => [text].pack("m0") },
                   form(text, "application/json")["request"]["body"])
    end
    { "{\"password\": \"s3cret\"" => "application/json", "a=%zz&password=s3cret" => "application/x-www-form-urlencoded",
      "a=%FF&user%5Bpassword%5D=s3cret" => "application/x-www-form-urlencoded",
      "--XX\r\ncontent-disposition: form-data; name=\"password\"\r\n\r\ns3cret" => "multipart/form-data; boundary=XX",
      "password=s3cret" => "" }.each do |text, type|
      line = form(text, type)
      assert_equal({ "kind" => "raw", "base64" => "[FILTERED]" }, line["request"]["body"])
      assert_equal ["(body)"], line["filtered"]
    end
  end

  test "hidden values of the address, in the query, the path and the pages that follow" do
    app = lambda do |env|
      token = env["PATH_INFO"][%r{/reset/([^/.]+)}, 1]
      routed({ controller: "resets", action: "edit", token: token && token.sub(/%2b/i, "+") }.compact,
             "/reset/:token").call(env)
    end
    recorder(app) do |recorder, host|
      read(recorder.call(request("GET", "/reset/a%2bb.json?token=q1&x=1")))
      read(recorder.call(request("GET", "/next", "", "HTTP_REFERER" => "http://h/reset/a%2Bb?token=q1&x=1",
                                                     "HTTP_AUTHORIZATION" => "Bearer abc")))
      first, second = lines(host)
      assert_equal "/reset/[FILTERED].json", first["request"]["path"]
      assert_equal [["token", "[FILTERED]"], %w[x 1]], first["request"]["query"]
      assert_equal ["token"], first["filtered"]
      assert_equal "http://h/reset/[FILTERED]?token=[FILTERED]&x=1", second["request"]["headers"]["Referer"]
      assert_equal "[FILTERED]", second["request"]["headers"]["Authorization"]
      assert_equal ["Authorization"], second["filtered"]
      assert_not_includes File.read("#{host.directory}/exchanges.jsonl"), "q1"
    end
  end

  test "secrets are written only when asked for" do
    recorder do |recorder, host|
      type = { "CONTENT_TYPE" => "application/x-www-form-urlencoded" }
      read(recorder.call(request("POST", "/", "password=one", type)))
      assert_not File.exist?("#{host.directory}/secrets.json")
      host.secrets = true
      %w[one two one].each { |word| read(recorder.call(request("POST", "/", "password=#{word}", type))) }
      read(recorder.call(request("POST", "/", "token[]=a&token[]=b", type)))
      assert_equal({ "password" => "one", "3 password" => "two", "token[]" => %w[a b] },
                   JSON.parse(File.read("#{host.directory}/secrets.json")))
      assert_equal "100600", File.stat("#{host.directory}/secrets.json").mode.to_s(8)
      assert_not_includes File.read("#{host.directory}/exchanges.jsonl"), "one"
    end
  end

  test "routes: none, a redirect, and the route of the failure rather than of the error page" do
    assert_equal nil, recorded(request("GET", "/none"))["route"]
    redirect = recorded(request("GET", "/old"), routed({ status: 301 }, "/old", [301, { "location" => "/" }, []]))
    assert_equal({ "action" => "", "pattern" => "/old" }, redirect["route"])
    app = lambda do |env|
      routed({ controller: "orders", action: "show" }, "/orders/:id").call(env)
      CybertrainRecorder.failed(env, KeyError.new("x"))
      routed({ controller: "errors", action: "show" }, "/:code", [404, {}, ["no"]]).call(env)
    end
    line = recorded(request("GET", "/orders/1"), app)
    assert_equal ["KeyError", { "action" => "orders#show", "pattern" => "/orders/:id" }], line.values_at("error", "route")
  end

  test "an exception that leaves the application is recorded and raised again" do
    recorder(->(_env) { raise ArgumentError, "x" }) do |recorder, host|
      raised = begin
        recorder.call(request("GET", "/"))
      rescue ArgumentError => e
        e
      end
      assert_equal "x", raised.message
      line = lines(host)[0]
      assert_equal ["ArgumentError", 500, ""], [line["error"], line["response"]["status"], line["response"]["body"]]
      assert_equal [], host.said
    end
  end

  test "bodies: bytes, a large one, a file, one of unknown length" do
    assert_equal ["/w==", nil], recorded(request("GET", "/"), ->(_) { [200, {}, ["\xFF".b]] })["response"]
      .values_at("base64", "body")
    large = "x" * (5 * 1024 * 1024 + 1)
    line = recorded(request("GET", "/"), ->(_) { [200, {}, [large]] })["response"]
    assert_equal [nil, nil, Digest::SHA256.hexdigest(large), large.size], line.values_at("body", "base64", "sha256", "size")

    file = Struct.new(:to_path) { def each = raise("the server sends the file itself") }.new(__FILE__)
    recorder(->(_) { [200, {}, file] }) do |recorder, host|
      assert recorder.call(request("GET", "/"))[2].equal?(file)
      assert_equal File.read(__FILE__), lines(host)[0]["response"]["body"]
    end

    chunks = Chunks.new("a", "b")
    recorder(->(_) { [200, {}, chunks] }) do |recorder, host|
      response = recorder.call(request("GET", "/"))
      assert_equal [], lines(host)
      assert_equal ["ab", true], [read(response), chunks.closed]
      assert_equal "ab", lines(host)[0]["response"]["body"]
    end
  end

  test "a body is closed by the server, once, also through to_ary" do
    closed = 0
    source = ["a"]
    source.define_singleton_method(:close) { closed += 1 }
    recorder(->(_) { [200, {}, source] }) do |recorder, _host|
      body = recorder.call(request("GET", "/"))[2]
      assert_equal 0, closed
      assert_equal [["a"], 1], [body.to_ary, closed]
    end
  end

  test "what cannot be recorded leaves a line that says so" do
    app = lambda do |env|
      case env["PATH_INFO"]
      when "/events" then [200, { "Content-Type" => "text/event-stream" }, Chunks.new("x")]
      when "/call" then [200, {}, ->(stream) { stream }]
      when "/left" then [200, {}, Chunks.new("x")]
      else [-1, {}, []]
      end
    end
    recorder(app) do |recorder, host|
      recorder.call(request("GET", "/cable", "", "HTTP_UPGRADE" => "websocket"))
      assert_equal "text/event-stream", recorder.call(request("GET", "/events"))[1]["Content-Type"]
      recorder.call(request("GET", "/call"))
      recorder.call(request("GET", "/left"))[2].close
      recorder.call(request("POST", "/big", "", "CONTENT_LENGTH" => (51 * 1024 * 1024).to_s))
      assert_equal ["WebSocket upgrade", "event stream", "streaming body", "the answer was not read to its end",
                    "request body over 50 MB"], lines(host).map { |line| line["skipped"] }
      assert_equal({ "method" => "GET", "path" => "/cable" }, lines(host)[0]["request"])
      assert_equal %w[n at client skipped request], lines(host)[0].keys
    end
  end

  test "every header the application may read, those with a key in them hidden" do
    line = recorded(request("POST", "/x", "", "HTTP_X_API_KEY" => "s3", "HTTP_X_TENANT" => "a", "HTTP_IF_MATCH" => "\"1\"",
                                              "HTTP_X_HTTP_METHOD_OVERRIDE" => "DELETE", "HTTP_SEC_FETCH_MODE" => "cors",
                                              "HTTP_X_FORWARDED_FOR" => "10.0.0.1", "HTTP_COOKIE" => "a=1",
                                              "HTTP_X_CSRF_TOKEN" => "t"))
    assert_equal({ "Host" => "localhost:3000", "X-Api-Key" => "[FILTERED]", "X-Tenant" => "a", "If-Match" => "\"1\"",
                   "X-Http-Method-Override" => "DELETE" }, line["request"]["headers"])
    assert_equal ["X-Api-Key"], line["filtered"]
  end

  test "a query that pairs cannot give back is kept, unless it hides something" do
    ["q=100%", "q=%FF"].each do |query|
      assert_equal query, recorded(request("GET", "/s?#{query}"))["request"]["raw_query"]
    end
    ["q=1%25", "password=x&q=100%"].each do |query|
      assert_nil recorded(request("GET", "/s?#{query}"))["request"]["raw_query"]
    end
  end

  test "a multipart body kept as it is keeps its boundary, and a file may be named by filename* alone" do
    type = "multipart/related; boundary=XX"
    assert_equal type, form("--XX\r\n\r\na\r\n--XX--", type)["request"]["headers"]["Content-Type"]
    head = "content-disposition: form-data; name=\"f\"; filename*=UTF-8''a%20b.txt"
    line = form("--XX\r\n#{head}\r\n\r\nx\r\n--XX--\r\n", "multipart/form-data; boundary=XX")
    assert_equal({ "kind" => "multipart", "parts" => [{ "name" => "f", "filename*" => "UTF-8''a%20b.txt",
                                                        "base64" => ["x"].pack("m0") }] }, line["request"]["body"])
  end

  test "a resource called assets is recorded" do
    recorder do |recorder, host|
      [["PATCH", "/assets/1"], ["GET", "/assets/1"], ["PATCH", "/assets/a.png"]].each { |m, p| read(recorder.call(request(m, p))) }
      assert_equal 3, lines(host).size
    end
  end

  test "another process of the same server marks the recording as a part" do
    recorder do |recorder, host|
      read(recorder.call(request("GET", "/")))
      other = CybertrainRecorder.new(OK, host)
      assert_equal "ok", read(other.call(request("GET", "/")))
      assert File.exist?("#{host.directory}/incomplete")
      File.delete("#{host.directory}/incomplete")
      recorder.stop
      CybertrainRecorder.new(OK, host).call(request("GET", "/"))
      assert_not File.exist?("#{host.directory}/incomplete")
    end
  end

  test "assets and the files of public/ leave no line" do
    Dir.mktmpdir do |dir|
      File.write("#{dir}/robots.txt", "x")
      recorder do |recorder, host|
        host.public_root = dir
        ["/assets/app.css", "/robots.txt", "/%72obots.txt"].each { |path| recorder.call(request("GET", path)) }
        assert_not File.exist?(host.directory)
        ["/", "/../#{File.basename(dir)}x", "/assetsx"].each { |path| recorder.call(request("GET", path)) }
        assert_equal 3, lines(host).size
      end
    end
  end

  test "overlapping requests are marked and stand in the order of their start" do
    inside = Queue.new
    leave = Queue.new
    app = lambda do |env|
      if env["PATH_INFO"] == "/slow"
        inside << true
        leave.pop
      end
      [200, {}, ["ok"]]
    end
    recorder(app) do |recorder, host|
      read(recorder.call(request("GET", "/before")))
      slow = Thread.new { read(recorder.call(request("GET", "/slow"))) }
      inside.pop
      read(recorder.call(request("GET", "/fast")))
      assert_equal 1, lines(host).size
      leave << true
      slow.join
      read(recorder.call(request("GET", "/after")))
      assert_equal [[1, "/before", false], [2, "/slow", true], [3, "/fast", true], [4, "/after", false]],
                   lines(host).map { |line| [line["n"], line["request"]["path"], line["overlapped"]] }
    end
  end

  test "many threads lose and repeat nothing" do
    recorder do |recorder, host|
      8.times.map { Thread.new { 50.times { read(recorder.call(request("GET", "/"))) } } }.each(&:join)
      assert_equal (1..400).to_a, lines(host).map { |line| line["n"] }
      assert_equal 1, host.copies
    end
  end

  test "a request that never ends does not cost the ones after it" do
    recorder(->(_env) { [200, {}, Chunks.new("x")] }) do |recorder, host|
      recorder.call(request("GET", "/stuck"))
      read(recorder.call(request("GET", "/done")))
      assert_equal [], lines(host)
      recorder.stop
      assert_equal ["not finished when the server stopped", nil], lines(host).map { |line| line["skipped"] }
    end
  end

  test "a recording that exists already is left alone" do
    recorder do |recorder, host|
      FileUtils.mkdir_p(host.directory)
      2.times { assert_equal "ok", read(recorder.call(request("GET", "/"))) }
      assert_equal [], Dir.children(host.directory)
      assert_equal 1, host.said.size
      assert_includes host.said[0], "exists already, so this process records nothing"
    end
  end

  test "a failure of the recorder is said once and the answer goes out" do
    recorder do |recorder, host|
      File.write(File.dirname(host.directory).sub(%r{/record\z}, ""), "a file where a directory should be")
      2.times { assert_equal "ok", read(recorder.call(request("GET", "/"))) }
      assert_equal 1, host.said.size
      assert_includes host.said[0], "nothing is recorded: "
    end
    recorder do |recorder, host|
      host.filter = nil
      2.times { assert_equal "ok", read(recorder.call(request("GET", "/?a=1"))) }
      assert_equal ["cybertrain recorder: a request was not recorded: NoMethodError"], host.said
      assert_equal ["it could not be described"] * 2, lines(host).map { |line| line["skipped"] }
    end
    recorder do |recorder, host|
      read(recorder.call(request("POST", "/", "[1e400]", "CONTENT_TYPE" => "application/json")))
      read(recorder.call(request("GET", "/")))
      assert_equal ["it could not be written as JSON", nil], lines(host).map { |line| line["skipped"] }
    end
  end

  test "a recording that cannot be written any more ends, and the answers go out" do
    recorder do |recorder, host|
      read(recorder.call(request("GET", "/")))
      recorder.instance_variable_get(:@file).close
      2.times { assert_equal "ok", read(recorder.call(request("GET", "/"))) }
      assert_equal 1, host.said.size
      assert_includes host.said[0], "the recording ends here: IOError"
      assert_equal 1, lines(host).size
    end
  end

  test "the file does nothing without Rails or without a name, and refuses production" do
    rails = <<~RUBY
      module Rails
        def self.env = Struct.new(:production?).new(ENV["PRODUCTION"] == "1")
      end
    RUBY
    load_it = lambda do |env, before = rails|
      out, status = Open3.capture2e(env, RbConfig.ruby, "-e", "#{before}\nload #{RECORDER.inspect}\nputs :loaded")
      [status.success?, out]
    end
    assert_equal [true, "loaded\n"], load_it.call({ "CYBERTRAIN_RECORD" => "x" }, "")
    assert_equal [true, "loaded\n"], load_it.call({ "CYBERTRAIN_RECORD" => nil })
    ok, out = load_it.call({ "CYBERTRAIN_RECORD" => "x", "PRODUCTION" => "1" })
    assert_not ok
    assert_includes out, "the recorder does not run in production"
    ok, out = load_it.call({ "CYBERTRAIN_RECORD" => "../x" })
    assert_not ok
    assert_includes out, "is no name for a recording"
  end

  test "the command writes the initializer, again over its own, never over another" do
    Dir.mktmpdir do |root|
      script = 'require "cybertrain/cli/port/record"; exit Cybertrain::CLI::Port::Record.run(ARGV[0])'
      FileUtils.mkdir_p(["#{root}/app", "#{root}/config"])
      File.write("#{root}/config/routes.rb", "")
      out, status = Open3.capture2(RbConfig.ruby, "-I#{File.expand_path("../..", __dir__)}", "-e", script, root)
      assert status.success?
      assert_includes out, "CYBERTRAIN_RECORD=first bin/rails server"
      assert_includes out, "tmp/cybertrain_record/first/"
      target = "#{root}/#{Port::Record::INITIALIZER}"
      assert_equal File.read(RECORDER), File.read(target)

      File.write(target, "#{File.readlines(RECORDER).first}# older\n")
      Port::Record.write_recorder(target, File.binread(RECORDER))
      assert_equal File.read(RECORDER), File.read(target)

      File.write(target, "# mine\n")
      error = assert_raises(Cybertrain::CLI::InvalidArgument) { Port::Record.run(root) }
      assert_equal "#{target} is not the recorder: move it away first", error
      assert_equal "# mine\n", File.read(target)
      assert_raises(Cybertrain::CLI::InvalidArgument) { Port::Record.run("#{root}/config") }
    end
  end
end

Cybertrain::Test.run!
