# cybertrain recorder: written by `cybertrain port --record`, remove after use.
#
# Records the requests this application gets, and its answers, for
# `cybertrain port --compare` to replay on the CyberTrain application:
#
#   CYBERTRAIN_RECORD=NAME bin/rails server
#
# writes tmp/cybertrain_record/NAME/. Without the variable this file does
# nothing. The answers are kept as they are, so use development data only.
require "digest"
require "fileutils"
require "json"
require "securerandom"
require "stringio"

# A Rack middleware. +host+ is what it knows of the application: directory,
# public_root, asset_prefix, filter, snapshot(path), description, secrets? and
# say(message), as in RailsHost.
#
# It runs inside somebody's application, on Ruby 2.7 and Rails 6.1 or later:
# whatever goes wrong here, the request is answered as if it were absent.
class CybertrainRecorder
  NAME = /\A[A-Za-z0-9_-]+\z/.freeze
  COOKIE = "cybertrain_record_client".freeze
  MASK = "[FILTERED]".freeze
  FAILED = "cybertrain_recorder.failed".freeze
  # Above these a body is not kept: only its digest, or nothing of the request.
  RESPONSE_LIMIT = 5 * 1024 * 1024
  REQUEST_LIMIT = 50 * 1024 * 1024
  # With these the answer would be a 304 or compressed.
  REMOVED_HEADERS = %w[HTTP_IF_NONE_MATCH HTTP_IF_MODIFIED_SINCE HTTP_ACCEPT_ENCODING].freeze
  HEADERS = { "Host" => "HTTP_HOST", "Accept" => "HTTP_ACCEPT", "Accept-Language" => "HTTP_ACCEPT_LANGUAGE",
              "Content-Type" => "CONTENT_TYPE", "User-Agent" => "HTTP_USER_AGENT", "Referer" => "HTTP_REFERER",
              "Origin" => "HTTP_ORIGIN", "X-Requested-With" => "HTTP_X_REQUESTED_WITH",
              "Turbo-Frame" => "HTTP_TURBO_FRAME", "X-Turbo-Request-Id" => "HTTP_X_TURBO_REQUEST_ID",
              "Range" => "HTTP_RANGE", "Authorization" => "HTTP_AUTHORIZATION" }.freeze
  # The connection's, a proxy's, the browser's own, and those the replay makes
  # itself. Every other header is recorded: an application may read any.
  UNRECORDED = /\AHTTP_(?:VERSION|CONNECTION|COOKIE|KEEP_ALIVE|TE|TRANSFER_ENCODING|UPGRADE\w*|EXPECT|PRIORITY|
                   CACHE_CONTROL|PRAGMA|DNT|FORWARDED|VIA|X_FORWARDED_\w+|X_REAL_IP|X_REQUEST_ID|X_CSRF_TOKEN|
                   PROXY\w*|SEC_\w+|X_CYBERTRAIN_\w+)\z/x.freeze
  SECRET_HEADER = /auth|key|token|secret|signature|password|session/i.freeze
  # A deep enough body or parameter name overflows the stack in a filter.
  FAILURES = [StandardError, SystemStackError].freeze

  # +text+ as UTF-8 that JSON can hold.
  def self.utf8(text)
    text.to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end

  # Keeps what is known of a request at the moment it fails: an error page made
  # by the application's own routes overwrites its route afterwards.
  def self.failed(env, exception)
    exception = exception.cause if exception.class.name == "ActionView::Template::Error" && exception.cause
    env[FAILED] ||= { error: exception.class.name, params: env["action_dispatch.request.path_parameters"],
                      pattern: pattern(env) }
  end

  # Rails 8.1 keeps the route, 7.1 its pattern, earlier versions neither.
  def self.pattern(env)
    route = env["action_dispatch.route"]
    route ? route.path.spec.to_s : env["action_dispatch.route_uri_pattern"].to_s
  end

  # One request from its start to the end of its answer.
  class Exchange
    attr_reader :env, :at, :verb, :path, :query, :headers, :cookie_names, :input, :peers
    attr_accessor :n, :client, :new_client, :skipped, :line

    def initialize(env)
      @env = env
      @at = (Time.now.to_f * 1000).round / 1000.0
      @verb = CybertrainRecorder.utf8(env["REQUEST_METHOD"])
      @path = CybertrainRecorder.utf8("#{env["SCRIPT_NAME"]}#{env["PATH_INFO"]}")
      @query = env["QUERY_STRING"].to_s
      @headers = HEADERS.merge(other_headers).map { |name, key| [name, env[key]] }
                        .reject { |_, value| value.to_s.empty? }.to_h
      @peers = []
    end

    # The value of the recorder's own cookie, or nil.
    def token
      split_cookies.first.first.to_s[/=(.*)/n, 1]
    end

    # Takes from the request what must not reach the application, and reads the
    # rest.
    def take
      REMOVED_HEADERS.each { |key| @env.delete(key) }
      mine, others = split_cookies
      @cookie_names = others.map { |pair| CybertrainRecorder.utf8(pair[/\A[^=]*/n].strip) }.reject(&:empty?).uniq
      if mine.any?
        sent = @env.delete("HTTP_COOKIE")
        @env["HTTP_COOKIE"] = others.join("; ").force_encoding(sent.encoding) if others.any?
      end
      @input = take_body
    end

    def overlapped?
      @peers.any? { |peer| !peer.skipped }
    end

    private

    def other_headers
      keys = @env.keys.select { |key| key.is_a?(String) && key.start_with?("HTTP_") && !UNRECORDED.match?(key) }
      (keys - HEADERS.values - REMOVED_HEADERS).map do |key|
        [CybertrainRecorder.utf8(key).delete_prefix("HTTP_").split("_").map(&:capitalize).join("-"), key]
      end.to_h
    end

    def split_cookies
      @env["HTTP_COOKIE"].to_s.b.split(/;\s*/n).partition { |pair| pair.start_with?("#{COOKIE}=") }
    end

    # The request's body, which the application reads again afterwards.
    def take_body
      input = @env["rack.input"]
      return "".b if input.nil?
      if @env["CONTENT_LENGTH"].to_i > REQUEST_LIMIT
        @skipped = "request body over #{REQUEST_LIMIT / 1024 / 1024} MB"
        return "".b
      end
      text = input.read.to_s
      input.respond_to?(:rewind) ? input.rewind : @env["rack.input"] = StringIO.new(text)
      text.b
    end
  end

  # Replaces the values the application's filter_parameters hide. +names+ are
  # the parameters replaced, +values+ what they held, +patterns+ what finds the
  # ones of the path.
  class Hider
    attr_reader :names, :values, :patterns

    def initialize(filter)
      @filter = filter
      @names = []
      @values = {}
      @patterns = []
    end

    # +name+ as it was sent: user[password]. +test+ stands for the value where
    # that is large.
    def hide(name, value, test = value)
      return value if value.nil?
      return MASK if token?(keys(name).last)

      hidden?(keys(name), test) || hidden?([name], test) ? mask_value(name, value) : value
    end

    # A JSON value, with the path to a hidden one as its name: user.password,
    # items.0.password. +keys+ is the path as filter_parameters sees it.
    def hide_json(value, keys = ["_json"], name = nil)
      return value if value.nil?
      return MASK if token?(keys.last)

      case value
      when Hash
        value.map do |key, item|
          [key, hide_member(item, name ? keys + [key] : [key], [name, key].compact.join("."))]
        end.to_h
      when Array
        value.each_with_index.map { |item, i| hide_json(item, keys, [name, i].compact.join(".")) }
      else
        hidden?(keys, value) ? mask_value(name || "(body)", value) : value
      end
    end

    # The path with the segments that hold a hidden parameter replaced.
    def hide_path(path, params)
      params.each do |key, value|
        next if %i[controller action format].include?(key) || !value.is_a?(String) || value.empty?
        next unless hidden?([key.to_s], value) && (pattern = segment(path, value))

        mask_value(key.to_s, value)
        @patterns << pattern
      end
      Hider.mask(path, @patterns)
    end

    # An address without its hidden parameters. They belong to another request,
    # so they are not listed.
    def hide_address(address, patterns)
      path, query = Hider.mask(address, patterns).split("?", 2)
      return path.to_s if query.nil?

      parts = query.split("&", -1).map do |part|
        name, value = part.split("=", 2)
        plain = Params.decode(name.to_s)
        value && (hidden?(keys(plain), value) || hidden?([plain], value)) ? "#{name}=#{MASK}" : part
      end
      "#{path}?#{parts.join("&")}"
    end

    def mask_value(name, value)
      @names << name unless @names.include?(name)
      (@values[name] ||= []) << value
      MASK
    end

    def any?(names)
      names.any? { |name| hidden?(keys(name), "x") || hidden?([name], "x") }
    end

    def self.mask(path, patterns)
      return path if patterns.empty?

      CybertrainRecorder.utf8(path.b.gsub(Regexp.new(patterns.join("|"), Regexp::NOENCODING), MASK))
    end

    private

    # The pattern that finds +value+ in +path+, however it is escaped there: as
    # a whole segment, or anywhere when the route has it inside one.
    def segment(path, value)
      escaped = value.b.each_byte.map { |byte| format("(?:\\x%<b>02X|%%(?i:%<b>02X))", b: byte) }.join
      whole = "(?<=/)#{escaped}(?=[/.?]|\\z)"
      [whole, escaped].find { |pattern| Regexp.new(pattern, Regexp::NOENCODING).match?(path.b) }
    end

    # A hidden key hides all that is under it.
    def hide_member(value, keys, name)
      return hide_json(value, keys, name) unless value.is_a?(Hash) || value.is_a?(Array)

      !token?(keys.last) && hidden?(keys, "x") ? mask_value(name, value) : hide_json(value, keys, name)
    end

    # Masked on every page and useless elsewhere, so it is not listed.
    def token?(key)
      key == "authenticity_token"
    end

    def keys(name)
      first = name[/\A[^\[\]]+/]
      first ? [first] + name.scan(/\[([^\[\]]+)\]/).flatten : [name]
    end

    # filter_parameters may name a key, a path of keys or a block that changes
    # the value, so the filter gets the parameter in its place.
    def hidden?(keys, value)
      nested = keys.reverse.inject(value.dup) { |inner, key| { key => inner } }
      result = @filter.filter(nested)
      keys.each do |key|
        return true unless result.is_a?(Hash)

        result = result[key]
      end
      result != value
    end
  end

  # The parameters of a request, in the order they were sent.
  module Params
    FORM = "application/x-www-form-urlencoded".freeze
    MULTIPART = "multipart/form-data".freeze
    JSON_TYPE = %r{\A(application/json|text/x-json|application/jsonrequest|[^;]+\+json)\z}.freeze
    QUOTED = /"((?:[^"\\]|\\.)*)"/n.freeze

    module_function

    def query(text, hider)
      pairs(text).map { |name, value| [name, hider.hide(name, value)] }
    end

    # A query that the pairs do not give back, unless it hides something.
    def raw_query(text, hidden)
      return nil if !text.match?(/%(?!\h\h)/n) && utf8?(unescape(text))

      utf8?(text) && hidden.none? { |_, value| value == MASK } ? utf8_copy(text) : nil
    end

    def utf8_copy(text)
      CybertrainRecorder.utf8(text)
    end

    def body(text, type, hider)
      return nil if text.empty?

      media = media_type(type)
      parsed = case media
               when FORM then form_body(text, hider)
               when MULTIPART then multipart_body(text, type, hider)
               when JSON_TYPE then json_body(text, hider)
               end
      parsed || raw(text, media, hider)
    end

    def media_type(type)
      CybertrainRecorder.utf8(type)[/\A[^;]*/].strip.downcase
    end

    def pairs(text)
      text.b.split("&").reject(&:empty?).map do |part|
        name, value = part.split("=", 2)
        [decode(name.to_s), value && decode(value)]
      end
    end

    def decode(text)
      CybertrainRecorder.utf8(unescape(text))
    end

    def unescape(text)
      text.b.tr("+", " ").gsub(/%(\h\h)/n) { $1.hex.chr }
    end

    # nil for a form that pairs of text cannot give back byte for byte.
    def form_body(text, hider)
      return nil if text.match?(/%(?!\h\h)/n) || !utf8?(unescape(text))

      { "kind" => "form", "pairs" => query(text, hider) }
    end

    def json_body(text, hider)
      return nil unless utf8?(text)

      { "kind" => "json", "value" => hider.hide_json(JSON.parse(CybertrainRecorder.utf8(text))) }
    rescue JSON::ParserError
      nil
    end

    def multipart_body(text, type, hider)
      boundary = type.to_s.b.match(/boundary=(?:"([^"]+)"|([^;,\s]+))/ni)
      return nil if boundary.nil?

      _, *parts, last = "\r\n#{text}".b.split("\r\n--#{boundary[1] || boundary[2]}".b, -1)
      return nil unless last.to_s.start_with?("--")

      parts = parts.map { |part| split_part(part) }
      return nil if parts.any?(&:nil?)

      { "kind" => "multipart", "parts" => parts.map { |part| hide_part(part, hider) } }
    end

    # Names are kept as they stand between the quotes, where a browser writes
    # %22 for a quote.
    def split_part(part)
      head, content = part.sub(/\A[ \t]*\r\n/n, "").split("\r\n\r\n".b, 2)
      disposition = head.to_s[/^content-disposition:(.*)/ni, 1]
      name = disposition && attribute(disposition, "name")
      return nil if name.nil? || content.nil?

      { "name" => name, "filename" => attribute(disposition, "filename"),
        "filename*" => attribute(disposition, "filename\\*"),
        "type" => head[/^content-type:[ \t]*([^\r\n]*)/ni, 1], "content" => content }
        .reject { |_, value| value.nil? }
    end

    def attribute(disposition, name)
      match = disposition.match(/[;\s]#{name}=(?:#{QUOTED}|([^;\s]+))/ni)
      match && CybertrainRecorder.utf8(match[1] || match[2])
    end

    def hide_part(part, hider)
      content = part.delete("content")
      part["type"] = CybertrainRecorder.utf8(part["type"]) if part["type"]
      plain = !part.key?("filename") && !part.key?("filename*") && utf8?(content)
      value = plain ? CybertrainRecorder.utf8(content) : [content].pack("m0")
      part.merge((plain ? "value" : "base64") => hider.hide(part["name"], value, plain ? value : "x"))
    end

    # A body Rails would take parameters from, but which cannot be read as
    # such, is hidden whole when it names a hidden one.
    def raw(text, media, hider)
      encoded = [text].pack("m0")
      if [FORM, MULTIPART, ""].include?(media) || JSON_TYPE.match?(media)
        names = text.scan(/(?:\A|&)([^=&\r\n]+)=/n) + text.scan(/#{QUOTED}\s*:/n) + text.scan(/name=#{QUOTED}/n)
        encoded = hider.mask_value("(body)", encoded) if hider.any?(names.flatten.uniq.map { |name| decode(name) })
      end
      { "kind" => "raw", "base64" => encoded }
    end

    def utf8?(text)
      text.dup.force_encoding(Encoding::UTF_8).valid_encoding?
    end
  end

  # The bytes of an answer: all of them up to the limit, their digest above.
  class Content
    def initialize
      @digest = Digest::SHA256.new
      @size = 0
      @kept = "".b
    end

    def <<(chunk)
      @digest << chunk
      @size += chunk.bytesize
      @size > RESPONSE_LIMIT ? @kept = nil : @kept << chunk.b
      self
    end

    def to_h
      text = @kept && @kept.dup.force_encoding(Encoding::UTF_8)
      plain = text && text.valid_encoding?
      { "body" => plain ? text : nil, "base64" => text && !plain ? [@kept].pack("m0") : nil,
        "sha256" => @kept ? nil : @digest.hexdigest, "size" => @size }
    end
  end

  # Stands for a response body whose end is not known, as the server reads it.
  # Calls the block once: with the Content at the end, with nil when the server
  # stopped before it.
  class Tee
    def initialize(source, &done)
      @source = source
      @done = done
    end

    def each
      content = Content.new
      @source.each do |chunk|
        content << chunk
        yield chunk
      end
      finish(content)
    end

    def close
      finish(nil)
    ensure
      @source.close if @source.respond_to?(:close)
    end

    private

    def finish(content)
      done = @done
      @done = nil
      done.call(content) if done
    end
  end

  # Stands for a response body that was read already; closing it is left to the
  # server, as an application may do work there.
  class Replay
    def initialize(source, chunks)
      @source = source
      @chunks = chunks
    end

    def each(&block)
      @chunks.each(&block)
    end

    # Rack: the server does not call close after this.
    def to_ary
      close
      @chunks
    end

    def close
      @source.close if @source.respond_to?(:close)
    end
  end

  def initialize(app, host)
    @app = app
    @host = host
    @lock = Mutex.new
    @started = false
    @off = false
    @failed = false
    @count = 0
    @clients = {}
    @running = []
    @waiting = [] # exchanges in the order of their start, until written
    @hidden = []  # patterns of the values hidden in paths
    @secrets = {}
  end

  def call(env)
    exchange = contain { open(env) } unless @off
    return @app.call(env) if exchange.nil?

    run(exchange, env)
  end

  # Writes what waits for a request that will not end any more.
  def stop
    @lock.synchronize do
      next if @off || @file.nil?

      @waiting.each { |exchange| skip(exchange, "not finished when the server stopped") if exchange.line.nil? }
      flush
      @file.close
      @off = true
    end
  end

  private

  def run(exchange, env)
    ended = false
    response = @app.call(env)
    ended = true
    answered = contain { answer(exchange, response) }
    return answered if answered

    contain { finish(exchange) { skip(exchange, "it could not be recorded") } }
    response
  rescue Exception => e
    # An error of the application on its way to the server.
    raise if ended

    ended = true
    contain do
      CybertrainRecorder.failed(env, e)
      close(exchange, 500, {}, Content.new)
    end
    raise
  ensure
    contain { finish(exchange) { skip(exchange, "not finished") } } unless ended
  end

  # Runs the block, which is the recorder's own work. A failure is said once
  # and costs the record, not the request.
  def contain
    yield
  rescue *FAILURES => e
    say("a request was not recorded: #{e.class}") unless @failed
    @failed = true
    nil
  end

  def say(message)
    @host.say("cybertrain recorder: #{message}")
  rescue *FAILURES
    nil
  end

  # The Exchange for a request, or nil when it is not to be recorded.
  def open(env)
    return nil if file?(env)

    exchange = Exchange.new(env)
    mine = exchange.token
    if env["HTTP_UPGRADE"].to_s.match?(/websocket/i)
      exchange.skipped = "WebSocket upgrade"
    else
      exchange.take
    end
    @lock.synchronize do
      start unless @started
      next nil if @off

      number(exchange, mine)
      exchange
    end
  end

  def number(exchange, mine)
    exchange.n = @count += 1
    exchange.client = @clients[mine]
    if exchange.client.nil?
      exchange.new_client = SecureRandom.hex(16)
      exchange.client = @clients[exchange.new_client] = "a#{@clients.size + 1}"
    end
    @running.each { |other| other.peers << exchange }
    exchange.peers.concat(@running)
    @running << exchange
    @waiting << exchange
  end

  # Assets, and files of public/ where the web server in front serves them. An
  # application may have a resource called assets: its pages have no extension.
  def file?(env)
    return false unless %w[GET HEAD].include?(env["REQUEST_METHOD"])

    prefix = "/#{@host.asset_prefix.to_s.gsub(%r{\A/+|/+\z}, "")}/"
    path = env["PATH_INFO"].to_s
    asset = prefix != "//" && File.basename(path).include?(".")
    return true if asset && [path, "#{env["SCRIPT_NAME"]}#{path}"].any? { |full| full.start_with?(prefix) }
    return false unless @host.public_root

    root = File.expand_path(@host.public_root)
    name = Params.decode(path.gsub("+", "%2B"))
    return false if name.include?("\0")

    file = File.expand_path(File.join(root, name))
    file.start_with?("#{root}/") && File.file?(file)
  end

  # Runs at the first request, before the application sees it, so that the copy
  # of the database is the state every request started from.
  def start
    @started = true
    directory = @host.directory
    FileUtils.mkdir_p(File.dirname(directory), mode: 0o700)
    made = make(directory)
    return if @off

    write("#{directory}/.gitignore", "*\n")
    note = @host.snapshot("#{directory}/start.sqlite3")
    facts = { "version" => 1 }.merge(@host.description)
    routes = facts.delete("routes")
    facts = facts.merge("database" => note.empty? ? "start.sqlite3" : nil, "database_note" => note, "routes" => routes)
    write("#{directory}/recording.json", "#{JSON.pretty_generate(facts)}\n")
    @file = File.open("#{directory}/exchanges.jsonl", File::WRONLY | File::CREAT | File::EXCL, 0o600)
    @file.sync = true
    @file.flock(File::LOCK_EX | File::LOCK_NB)
    pid = Process.pid
    at_exit { stop if Process.pid == pid }
  rescue *FAILURES => e
    @off = true
    FileUtils.rm_rf(directory) if made
    say("nothing is recorded: #{e.class}: #{e.message}")
  end

  def make(directory)
    Dir.mkdir(directory, 0o700)
    true
  rescue Errno::EEXIST
    @off = true
    write("#{directory}/incomplete", "Another process answered requests that are not here.\n") if running?(directory)
    say("#{directory} exists already, so this process records nothing. It belongs to another run (choose another " \
        "CYBERTRAIN_RECORD) or to another process of this server (start it with one process: WEB_CONCURRENCY=0).")
    false
  end

  # Whether another process is recording there now, which has the file locked.
  # It writes .gitignore first and the file last.
  def running?(directory)
    sleep 0.2 if Dir.empty?(directory)
    return false unless File.exist?("#{directory}/.gitignore")

    File.open("#{directory}/exchanges.jsonl") { |file| !file.flock(File::LOCK_EX | File::LOCK_NB) }
  rescue Errno::ENOENT
    true
  end

  def write(path, text)
    File.open(path, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |file| file.write(text) }
  end

  # The response to hand on, once the exchange is recorded or its body is
  # watched.
  def answer(exchange, response)
    status, headers, body = response
    if (reason = exchange.skipped || unrecordable(exchange.env, status, headers, body))
      finish(exchange) { skip(exchange, reason) }
      return response
    end

    # Before the cookie of the recorder is added to them.
    kept = headers.to_a.map { |name, value| [name, value.dup] }
    body = watch(exchange, status, kept, body)
    [status, exchange.new_client ? with_cookie(headers, exchange.new_client) : headers, body]
  end

  def unrecordable(env, status, headers, body)
    return "hijacked connection" if status.to_i < 200 || headers.any? { |name, _| name.to_s.casecmp?("rack.hijack") }
    return "event stream" if value(headers, "content-type").to_s.match?(%r{\Atext/event-stream}i)

    live = defined?(::ActionController::Live) && env["action_controller.instance"].is_a?(::ActionController::Live)
    "streaming body" if live || !body.respond_to?(:each)
  end

  def value(headers, name)
    pair = headers.find { |key, _| key.to_s.casecmp?(name) }
    pair && pair[1]
  end

  # A body that is complete is recorded before the answer leaves, so that the
  # client's next request does not seem to overlap this one. Reading any other
  # first could hold back a stream for ever.
  def watch(exchange, status, headers, body)
    if exchange.verb == "HEAD" || [204, 304].include?(status.to_i)
      close(exchange, status, headers, Content.new)
      body
    elsif body.respond_to?(:to_path) && File.file?(body.to_path.to_s)
      close(exchange, status, headers, file_content(body.to_path))
      body
    elsif body.respond_to?(:to_ary)
      chunks = []
      body.each { |chunk| chunks << chunk.dup }
      close(exchange, status, headers, chunks.inject(Content.new, :<<))
      Replay.new(body, chunks)
    else
      Tee.new(body) do |content|
        contain do
          next close(exchange, status, headers, content) if content

          finish(exchange) { skip(exchange, "the answer was not read to its end") }
        end
      end
    end
  end

  def file_content(path)
    content = Content.new
    File.open(path, "rb") do |file|
      while (chunk = file.read(65_536))
        content << chunk
      end
    end
    content
  end

  # Rack 3 has an Array for several cookies, Rack 2 lines.
  def with_cookie(headers, token)
    cookie = "#{COOKIE}=#{token}; path=/; HttpOnly"
    headers = headers.dup
    name = headers.keys.find { |key| key.to_s.casecmp?("set-cookie") }
    old = name && headers[name]
    several = defined?(::Rack::Headers) || old.is_a?(Array)
    headers[name || (several ? "set-cookie" : "Set-Cookie")] =
      if old.nil? || old.empty? then cookie
      else several ? [*old, cookie] : "#{old}\n#{cookie}"
      end
    headers
  end

  # Records the end of an exchange. One that cannot be described keeps a line
  # that says so.
  def close(exchange, status, headers, content)
    hider = Hider.new(@host.filter)
    line = contain { describe(exchange, hider).merge("response" => answered(status, headers, content)) }
    finish(exchange) do
      next skip(exchange, "it could not be described") if line.nil?

      exchange.line = line
      keep_secrets(exchange.n, hider.values)
    end
  end

  # Ends an exchange: the block gives it its line, unless it has one already.
  def finish(exchange)
    @lock.synchronize do
      @running.delete(exchange)
      next if @off || exchange.line

      yield
      flush
    end
  end

  def skip(exchange, reason)
    exchange.skipped = reason
    @running.delete(exchange)
    exchange.line = { "n" => exchange.n, "at" => exchange.at, "client" => exchange.client, "skipped" => reason,
                      "request" => { "method" => exchange.verb, "path" => skipped_path(exchange) } }
  end

  def skipped_path(exchange)
    address(Hider.new(@host.filter).hide_path(exchange.path, matched(exchange.env).first))
  rescue *FAILURES
    ""
  end

  # The lines stand in the order of the requests' start, so one that ended
  # waits for those before it.
  def flush
    while (first = @waiting.first) && first.line
      line = first.line
      line = line.merge("overlapped" => first.overlapped?) if line.key?("overlapped")
      @file.write("#{encode(first, line)}\n")
      @waiting.shift
    end
  rescue *FAILURES => e
    @off = true
    say("the recording ends here: #{e.class}: #{e.message}")
  end

  # A number like 1e400 can be read but not written.
  def encode(exchange, line)
    JSON.generate(line)
  rescue JSON::GeneratorError
    JSON.generate(skip(exchange, "it could not be written as JSON"))
  end

  # The parameters in the path of a request and the pattern of its route.
  def matched(env)
    failed = env[FAILED]
    return [failed[:params] || {}, failed[:pattern]] if failed

    [env["action_dispatch.request.path_parameters"] || {}, CybertrainRecorder.pattern(env)]
  end

  def describe(exchange, hider)
    env = exchange.env
    error = env[FAILED] ? env[FAILED][:error] : env["action_dispatch.exception"]&.class&.name
    params, pattern = matched(env)
    request = request(exchange, params, hider)
    { "n" => exchange.n, "at" => exchange.at, "client" => exchange.client, "overlapped" => false, "request" => request,
      "filtered" => hider.names, "route" => route(params, pattern, error), "error" => error }
  end

  def request(exchange, params, hider)
    query = Params.query(exchange.query, hider)
    type = exchange.headers["Content-Type"]
    body = Params.body(exchange.input, type, hider)
    path = hider.hide_path(exchange.path, params)
    @lock.synchronize { @hidden |= hider.patterns }
    # Where no route matched, no parameter says what to hide.
    path = address(path) unless params[:controller]
    raw = Params.raw_query(exchange.query, query)
    { "method" => exchange.verb, "path" => path, "query" => query, "headers" => headers(exchange, hider, body),
      "cookies" => exchange.cookie_names, "body" => body }.merge(raw ? { "raw_query" => raw } : {})
  end

  def headers(exchange, hider, body)
    exchange.headers.map do |name, value|
      value = CybertrainRecorder.utf8(value)
      value = case name
              when "Referer" then hider.hide_address(value, @hidden)
              when "Content-Type" then body && body["kind"] == "multipart" ? without_boundary(value) : value
              else secret?(name, hider) ? hider.mask_value(name, value) : value
              end
      [name, value]
    end.to_h
  end

  def secret?(name, hider)
    return false if HEADERS.key?(name) && name != "Authorization"

    SECRET_HEADER.match?(name) || hider.any?([name, name.downcase.tr("-", "_")])
  end

  def without_boundary(type)
    type.match?(%r{\Amultipart/}i) ? type.gsub(/;\s*boundary=("[^"]*"|[^;]*)/i, "") : type
  end

  # A path with the values that an earlier request had to hide.
  def address(path)
    Hider.mask(path, @hidden)
  end

  # A route without a controller is a redirect or a mounted application, unless
  # nothing matched at all.
  def route(params, pattern, error)
    if params[:controller]
      { "action" => "#{params[:controller]}##{params[:action]}", "pattern" => pattern }
    elsif !pattern.empty? && error.nil?
      { "action" => "", "pattern" => pattern }
    end
  end

  def answered(status, headers, content)
    list = headers.flat_map do |name, value|
      values = value.is_a?(Array) ? value : value.to_s.split("\n", -1)
      values.map { |item| [CybertrainRecorder.utf8(name).downcase, CybertrainRecorder.utf8(item)] }
    end
    { "status" => status.to_i, "headers" => list }.merge(content.to_h)
  end

  # The first value of a name stands for every request, a different one for its
  # own. A name sent several times in one request has its values in a list.
  def keep_secrets(number, values)
    return if values.empty? || !@host.secrets?

    values.each do |name, all|
      value = all.size == 1 ? all.first : all
      @secrets.key?(name) && @secrets[name] != value ? @secrets["#{number} #{name}"] = value : @secrets[name] = value
    end
    write("#{@host.directory}/secrets.json", "#{JSON.pretty_generate(@secrets)}\n")
  end

  # The Rails application the recorder runs in.
  class RailsHost
    OWN = %r{\A(rails|active_storage|action_mailbox|turbo)/}.freeze

    attr_reader :directory

    def initialize(name)
      @directory = ::Rails.root.join("tmp", "cybertrain_record", name).to_s
    end

    def public_root
      ::Rails.public_path.to_s
    end

    def asset_prefix
      @asset_prefix ||= (config.respond_to?(:assets) && config.assets.prefix) || "/assets"
    end

    # Made for each request: a model that is loaded later may add to the list.
    def filter
      ::ActiveSupport::ParameterFilter.new(config.filter_parameters)
    end

    def secrets?
      ENV["CYBERTRAIN_RECORD_SECRETS"] == "1"
    end

    def say(message)
      warn message
      ::Rails.logger.error(message) if ::Rails.logger
    end

    # Copies the primary database to +path+. Returns why it could not, or "".
    def snapshot(path)
      return "the application does not use Active Record" unless defined?(::ActiveRecord::Base)

      ::Rails.application.executor.wrap do
        ::ActiveRecord::Base.connection_pool.with_connection { |connection| copy(connection, path) }
      end
    rescue *FAILURES => e
      File.delete(path) if File.exist?(path)
      "the copy failed: #{e.class}: #{CybertrainRecorder.utf8(e.message)}"
    end

    def description
      ::Rails.application.reload_routes_unless_loaded if ::Rails.application.respond_to?(:reload_routes_unless_loaded)
      session = config.session_options || {}
      { "rails" => ::Rails.version, "asset_prefix" => asset_prefix,
        "session_cookie" => session[:key] && session[:key].to_s,
        "routes" => ::Rails.application.routes.routes.flat_map { |route| entries(route) } }
    end

    private

    def config
      ::Rails.application.config
    end

    # SQLite writes into an empty file, which has the mode it was made with.
    def copy(connection, path)
      name = connection.adapter_name
      return "the database is #{name}: only SQLite is copied" unless name == "SQLite"

      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { nil }
      connection.execute("VACUUM INTO #{connection.quote(path)}")
      ""
    end

    # An entry for each verb of a route; "" is any verb.
    def entries(route)
      controller = route.requirements[:controller].to_s
      return [] if route.internal || (OWN.match?(controller) && controller != "rails/health")

      action = route.app.dispatcher? ? "#{controller}##{route.requirements[:action]}" : ""
      verbs = route.verb.to_s.split("|")
      (verbs.empty? ? [""] : verbs).map do |verb|
        { "verb" => verb, "pattern" => route.path.spec.to_s, "action" => action }
      end
    end
  end

  # Puts the recorder into the application that loads this file.
  def self.insert(name)
    raise "CYBERTRAIN_RECORD is set, but the recorder does not run in production." if ::Rails.env.production?
    unless NAME.match?(name)
      raise "CYBERTRAIN_RECORD=#{name.inspect} is no name for a recording: use letters, digits, - and _."
    end

    ::ActionDispatch::DebugExceptions.register_interceptor { |request, error| failed(request.env, error) }
    host = RailsHost.new(name)
    config = ::Rails.application.config
    if config.public_file_server.enabled
      config.middleware.insert_after(::ActionDispatch::Static, self, host)
    else
      config.middleware.insert_before(0, self, host)
    end
  end
end

CybertrainRecorder.insert(ENV["CYBERTRAIN_RECORD"]) if defined?(Rails) && !ENV["CYBERTRAIN_RECORD"].to_s.empty?
