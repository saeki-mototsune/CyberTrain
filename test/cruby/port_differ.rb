require "cybertrain/test"
require "base64"
require "json"
require "tmpdir"
require "cybertrain/cli/port/compare/differ"
require "cybertrain/cli/port/compare/accepted"

# How `cybertrain port --compare` compares two responses. Each rule has a pair
# that has to be equal and one with a real fault that looks like it, which has
# to be reported: a rule that hides a fault is worse than one that is missing.
# In script/test-cruby because the command is CRuby's.
class PortDifferTest < Cybertrain::Test::Case
  Compare = Cybertrain::CLI::Port::Compare
  Invalid = Cybertrain::CLI::InvalidArgument
  HTML = "text/html; charset=utf-8".freeze
  SHA1 = ("0123456789" * 4).freeze
  MAC = ("ab" * 32).freeze

  def self.reset = @differ = nil

  def self.differ = @differ ||= Compare::Differ.new(asset_prefix: "/assets", session_cookie: "_shop_session")

  def self.response(body, type: HTML, status: 200, headers: [])
    Compare::Response.new(status, [["content-type", type], *headers], body)
  end

  # The differences as [kind, rails, cybertrain].
  def self.compare(ours, theirs, method: "GET", **options)
    differ.differences(method, ours, theirs, **options).map(&:to_a)
  end

  def self.bodies(ours, theirs, type: HTML)
    found = compare(response(ours, type: type), response(theirs, type: type))
    found.map { |kind, *sides| kind == "body" ? sides : kind }
  end

  def self.headers(ours, theirs, **options)
    compare(response("", headers: ours), response("", headers: theirs), **options)
  end

  def self.cookies(ours, theirs) = headers([["set-cookie", ours]], [["Set-Cookie", theirs]])

  def self.assert_alike(ours, theirs, type: HTML)
    assert_equal [ours, theirs, []], [ours, theirs, bodies(ours, theirs, type: type)]
  end

  # Rails' signed value: the envelope of ActiveSupport::MessageVerifier.
  def self.rails_signed(value, purpose = "blob_id")
    envelope = { _rails: { message: Base64.strict_encode64(value), exp: nil, pur: purpose } }
    "#{Base64.strict_encode64(JSON.generate(envelope))}--#{SHA1}"
  end

  setup { PortDifferTest.reset }

  # --- Status

  test "302 and 303 are one redirect after a write, and two after a GET" do
    assert_equal [], compare(response("", status: 302), response("", status: 303), method: "POST")
    assert_equal({ "302 and 303" => 1 }, differ.applied)
    assert_equal [%w[status 302 303]], compare(response("", status: 302), response("", status: 303))
    assert_equal [%w[status 302 301]], compare(response("", status: 302), response("", status: 301), method: "POST")
    assert_equal [%w[status 302 200]], compare(response("", status: 302), response("", status: 200), method: "POST")
  end

  test "the error page of an exception is the framework's, one that the application renders is not" do
    ours = response("<h1>Rails</h1>", status: 404)
    assert_equal [], compare(ours, response("<h1>Other</h1>", status: 404), error: "ActiveRecord::RecordNotFound")
    assert_equal({ "error page" => 1 }, differ.applied)
    assert_equal [%w[status 404 500]], compare(ours, response("y", status: 500), error: "ActiveRecord::RecordNotFound")
    [401, 403, 404].each do |status|
      assert_equal [["cookie attempts", "1; Path=/; until the browser closes", ""], ["body", "Wrong password", "no"]],
                   compare(response("<p>Wrong password</p>", status: status, headers: [["set-cookie", "attempts=1; path=/"]]),
                           response("<p>no</p>", status: status))
    end
    assert_equal [%w[body a b]], compare(response("a", status: 422), response("b", status: 422))
    json = "application/json"
    assert_equal [["body", "$.error: \"a\"", "$.error: \"b\""]],
                 compare(response('{"error":"a"}', type: json, status: 404),
                         response('{"error":"b"}', type: json, status: 404))
    assert_equal [%w[status 500 200]], compare(response("a", status: 500), response("b"), error: "KeyError")
  end

  # --- Headers

  test "headers that differ with the moment or the server are left out, any other is not" do
    ours = [%w[date x], %w[etag a], %w[x-runtime 1], %w[X-Frame-Options DENY]]
    assert_equal [], headers(ours, [%w[server y], %w[x-frame-options DENY]])
    assert_equal [["header x-frame-options", "DENY", ""]], headers(ours, [])
    assert_equal [["header x-version", "", "1"]], headers([], [%w[X-Version 1]])
  end

  test "Cache-Control: what the framework says when the action says nothing" do
    default = [["cache-control", "max-age=0, private, must-revalidate"]]
    assert_equal [], headers(default, [])
    assert_equal [], headers(default, [["cache-control", "private, must-revalidate, max-age=0"]])
    assert_equal({ "default Cache-Control" => 1, "header spelling" => 1 }, differ.applied)
    assert_equal [["header cache-control", "max-age=0, must-revalidate, private", "max-age=60, public"]],
                 headers(default, [["cache-control", "public, max-age=60"]])
    assert_equal [["header cache-control", "no-store", ""]], headers([%w[cache-control no-store]], [])
    # An answer that no cache keeps without being told to.
    none = [%w[cache-control no-cache]]
    assert_equal [], headers(none, [], method: "POST")
    assert_equal [["header cache-control", "no-cache", ""]], headers(none, [])
  end

  test "Vary is a set without Accept-Encoding" do
    assert_equal [], headers([["vary", "Accept, Cookie, Accept-Encoding"]], [["vary", "cookie, accept"]])
    assert_equal [["header vary", "accept, cookie", "accept"]],
                 headers([["vary", "Accept, Cookie"]], [%w[vary Accept]])
  end

  test "a policy is a set of directives, its nonce is new each time" do
    ours = [["content-security-policy", "script-src 'self' 'nonce-a1'; default-src 'none'"]]
    assert_equal [], headers(ours, [["Content-Security-Policy", "default-src 'none'; script-src 'nonce-b2' 'self'"]])
    assert_equal 1, differ.applied["nonce"]
    assert_equal [["header content-security-policy", "default-src 'none'; script-src 'nonce-<nonce>' 'self'",
                   "default-src 'none'; script-src 'self'"]],
                 headers(ours, [["content-security-policy", "script-src 'self'; default-src 'none'"]])
  end

  test "the hash of an inline script stands for the script, when the page has it" do
    page = lambda do |script, hashed = script, status: 200, body: "<script>#{script}</script>"|
      policy = "script-src 'self' 'sha256-#{Digest::SHA256.base64digest(hashed)}'"
      response(body, status: status, headers: [["content-security-policy", policy]])
    end
    assert_equal ["body"], compare(page["a()"], page["b()"]).map(&:first)
    assert_equal 1, differ.applied["inline script hash"]
    # One that fits no script of the page blocks the script: it is reported.
    kinds = compare(page["a()"], page["a()", "b()"]).map(&:first)
    assert_equal ["header content-security-policy"], kinds
    none = response("<script>a()</script>", headers: [["content-security-policy", "script-src 'self'"]])
    assert_equal ["header content-security-policy"], compare(page["a()"], none).map(&:first)
    # A redirect has the pages' policy and no script.
    assert_equal [], compare(page["a()", status: 302, body: ""], page["a()", status: 302, body: ""])
    unknown = page["a()", "c()", status: 302, body: ""]
    assert_equal ["header content-security-policy"], compare(page["a()", status: 302, body: ""], unknown).map(&:first)
  end

  test "the hash of another script, of one with a src or of a comment is not that of the script" do
    page = lambda do |hashed, body|
      policy = "script-src 'sha256-#{Digest::SHA256.base64digest(hashed)}'"
      response(body, headers: [["content-security-policy", policy]])
    end
    two = "<script>a()</script><script>b()</script>"
    linked = "<script src=\"/x.js\"></script><script type=\"importmap\">{}</script>"
    comment = "<!-- <script>a()</script> --><script>b()</script>"
    [["a()", "b()", two], ["{}", "", linked], ["b()", "a()", comment]].each do |rails, ours, body|
      assert_equal ["header content-security-policy"], compare(page[rails, body], page[ours, body]).map(&:first)
    end
  end

  test "Location: the application's own host is left out, another host, scheme, path or query is not" do
    here = { hosts: ["localhost:3000", "localhost:3000"] }
    at = ->(url) { [["location", url]] }
    assert_equal [], headers(at["http://localhost:3000/a?b=1#c"], at["/a?b=1#c"], **here)
    assert_equal [], headers(at["http://localhost:3000"], at["/"], **here)
    assert_equal [], headers(at["http://localhost:3000/a"], at["http://127.0.0.1:3912/a"],
                             hosts: ["localhost:3000", "127.0.0.1:3912"])
    assert_equal [["header location", "/a?b=1", "/a"]], headers(at["http://localhost:3000/a?b=1"], at["/a"], **here)
    assert_equal [["header location", "/a#c", "/a"]], headers(at["http://localhost:3000/a#c"], at["/a"], **here)
    assert_equal [["header location", "http://pay.example/a", "/a"]],
                 headers(at["http://pay.example/a"], at["/a"], **here)
    assert_equal [["header location", "https://localhost:3000/a", "http://localhost:3000/a"]],
                 headers(at["https://localhost:3000/a"], at["http://localhost:3000/a"], **here)
    assert_equal [["header location", "http://localhost:3000/a", "/a"]],
                 headers(at["http://localhost:3000/a"], at["/a"])
  end

  test "Link: the digest of an asset, not its name" do
    link = ->(path) { [["link", "<#{path}>; rel=preload; as=style"]] }
    assert_equal [], headers(link["/assets/app-8b441ae0.css"], link["/assets/app-478b66b3.css"])
    assert_equal [["header link", "</assets/app-<digest>.css>; rel=preload; as=style",
                   "</assets/print-<digest>.css>; rel=preload; as=style"]],
                 headers(link["/assets/app-8b441ae0.css"], link["/assets/print-478b66b3.css"])
  end

  test "Content-Type: any case, and nothing to say of an empty body" do
    assert_equal [], compare(response("a", type: "text/html; charset=utf-8"),
                             response("a", type: "Text/HTML;charset=UTF-8"))
    assert_equal [], compare(response("", type: "text/html"), response("", type: "text/plain"))
    assert_equal [["header content-type", "text/html; charset=utf-8", "text/html"]],
                 compare(response("a"), response("a", type: "text/html"))
    assert_equal [["header content-type", "application/json", "text/html"]],
                 compare(response("[]", type: "application/json"), response("[]", type: "text/html"))
  end

  # --- Cookies

  test "the session cookie: its attributes, when both send it" do
    ours = "_shop_session=abc--def; path=/; httponly; samesite=lax"
    assert_equal [], cookies(ours, "_cybertrain_session=xyz; Path=/; HttpOnly; SameSite=Lax")
    assert_equal [], headers([["set-cookie", ours]], [])
    assert_equal [["cookie <session>", "<session>; Path=/; HttpOnly; SameSite=Lax; until the browser closes",
                   "<session>; Path=/; SameSite=Lax; <kept:60 seconds>"]],
                 cookies(ours, "_cybertrain_session=xyz; Path=/; SameSite=Lax; Max-Age=60")
  end

  test "a plain cookie: its value and attributes" do
    assert_equal [], cookies("theme=a+b%21; path=/; expires=Fri, 25 Dec 2046 01:00:00 GMT",
                             "theme=a%20b%21; Max-Age=631139040; Path=/")
    assert_equal [], cookies("theme=; path=/; max-age=0; expires=Thu, 01 Jan 1970 00:00:00 GMT",
                             "theme=; Path=/; Max-Age=0")
    assert_equal [["cookie theme", "dark; Path=/; Domain=shop.example; until the browser closes",
                   "light; Path=/; until the browser closes"]],
                 cookies("theme=dark; path=/; domain=.shop.example", "theme=light; Path=/")
    assert_equal [["cookie theme", "dark; Path=/; Secure; <kept:60 seconds>", "dark; Path=/; until the browser closes"]],
                 cookies("theme=dark; path=/; secure; max-age=60", "theme=dark; path=/")
    assert_equal [["cookie theme", "dark; Path=/; until the browser closes", ""]],
                 headers([["set-cookie", "theme=dark; path=/"]], [])
  end

  test "a deleted cookie is the one of its path and domain" do
    assert_equal [], cookies("a=; path=/; max-age=0; samesite=lax", "a=; Path=/; HttpOnly; Max-Age=0")
    assert_equal [["cookie a", "; Path=/; deleted", "; Path=/shop; deleted"]],
                 cookies("a=; path=/; max-age=0", "a=; Path=/shop; Max-Age=0")
  end

  test "an answer that fails here differs by its status alone" do
    assert_equal [%w[status 200 500]], compare(response("<p>a</p>", headers: [%w[x-a 1]]), response("no", status: 500))
    assert_equal [%w[status 200 404], %w[body a b]], compare(response("a"), response("b", status: 404))
  end

  test "how long a cookie is kept, as a date or as seconds" do
    at = Time.utc(2026, 12, 25, 1).to_f + 0.7
    ask = lambda do |ours, theirs|
      headers([["set-cookie", "a=1; path=/; #{ours}"]], [["set-cookie", "a=1; Path=/; #{theirs}"]], at: at)
    end
    assert_equal [], ask["expires=Tue, 25 Dec 2046 01:00:00 GMT", "Max-Age=631139040"]
    assert_equal({ "cookie lifetime" => 1 }, differ.applied)
    assert_equal [], ask["expires=Fri, 25 Dec 2026 01:10:00 GMT", "Max-Age=600"]
    assert_equal [["cookie a", "1; Path=/; <kept:7305 days>", "1; Path=/; <kept:60 seconds>"]],
                 ask["expires=Tue, 25 Dec 2046 01:00:00 GMT", "Max-Age=60"]
    assert_equal [["cookie a", "1; Path=/; <kept:10 minutes>", "1; Path=/; <kept:14 days>"]],
                 ask["expires=Fri, 25 Dec 2026 01:10:00 GMT", "max-age=1209600"]
    assert_equal [], ask["expires=Fri, 25 Dec 2026 00:59:00 GMT", "Max-Age=0"]
  end

  test "a signed cookie: signed too, and for the same record" do
    ours = "user_id=#{rails_signed("5", "cookie.user_id").gsub("=", "%3D")}; path=/; httponly"
    signed = ->(text) { "user_id=#{Base64.urlsafe_encode64(text, padding: false)}--#{MAC}; Path=/; HttpOnly" }
    assert_equal [], cookies(ours, signed["5"])
    assert_equal 1, differ.applied["signed cookie"]
    line = "; Path=/; HttpOnly; until the browser closes"
    assert_equal [["cookie user_id", "<signed:5>#{line}", "<signed:6>#{line}"]], cookies(ours, signed["6"])
    assert_equal [["cookie user_id", "<signed:5>#{line}", "5#{line}"]], cookies(ours, "user_id=5; Path=/; HttpOnly")
  end

  test "an encrypted cookie: encrypted too, not only signed" do
    ours = "card=#{Base64.strict_encode64("x" * 30)}--#{"A" * 16}--#{"B" * 22}%3D%3D; path=/"
    assert_equal [], cookies(ours, "card=#{"Ab-_" * 15}; Path=/")
    found = cookies(ours, "card=NDI0Mg--#{MAC}; Path=/")
    assert_equal [["cookie card", "<encrypted>; Path=/; until the browser closes",
                   "<signed>; Path=/; until the browser closes"]], found.map { |k, a, b| [k, a, b.sub(/:\d+/, "")] }
  end

  # --- Markup

  test "comments are dropped, what they cut out of the page is not" do
    assert_alike "<!-- BEGIN app/views/a.html.erb\n--><!DOCTYPE html>\n<p>a<!-- x -->b</p><!-- END -->",
                 "<!doctype html><p>ab</p>"
    assert_equal 3, differ.applied["comment"]
    assert_equal [["<b>\na\n</b>", ""]], bodies("<p><b>a</b></p>", "<p><!-- <b>a</b> --></p>")
  end

  test "attributes in any order, class as a set, boolean attributes" do
    assert_alike '<input type="text" class="b  a" disabled="disabled" name=q />',
                 "<INPUT name='q' disabled class='a b' type=text>"
    assert_equal({ "tag spelling" => 1 }, differ.applied)
    assert_equal [['<link data-turbo-track="reload" href="/a.css">', '<link href="/a.css">']],
                 bodies('<link href="/a.css" data-turbo-track="reload">', '<link href="/a.css">')
    assert_equal [['<p class="a b">', '<p class="a">']], bodies('<p class="a b">x</p>', '<p class="a">x</p>')
    assert_equal [["<input disabled>", "<input>"]], bodies("<input disabled>", "<input>")
    assert_equal [['<a data-turbo="false">', "<a data-turbo>"]],
                 bodies('<a data-turbo="false">x</a>', "<a data-turbo>x</a>")
  end

  test "what Rails' form helpers add to every form, but no other value of it" do
    assert_alike '<form accept-charset="UTF-8" action="/a"><input type="submit" value="Go" data-disable-with="Go"></form>',
                 '<form action="/a"><input type="submit" value="Go"></form>'
    assert_equal [['<form accept-charset="Shift_JIS">', "<form>"]],
                 bodies('<form accept-charset="Shift_JIS"></form>', "<form></form>")
    assert_equal [['<input data-disable-with="Wait" type="submit" value="Go">', '<input type="submit" value="Go">']],
                 bodies('<input type="submit" value="Go" data-disable-with="Wait">', '<input type="submit" value="Go">')
  end

  test "entities in any spelling, but text is not markup and not escaped twice" do
    assert_alike "<p title='&quot;&#39;'>&copy; &#x27;a&#39; &amp; b</p>", "<p title=\"&#34;'\">\u00A9 'a' & b</p>"
    assert_equal [["&lt;b&gt;x&lt;/b&gt;", "<b>\nx\n</b>"]], bodies("<p>&lt;b&gt;x&lt;/b&gt;</p>", "<p><b>x</b></p>")
    assert_equal [["&lt;", "&amp;lt;"]], bodies("<p>&lt;</p>", "<p>&amp;lt;</p>")
    assert_equal [["&hearts;", "&amp;hearts;"]], bodies("<p>&hearts;</p>", "<p>&amp;hearts;</p>")
    assert_equal [["a&nbsp;b", "a b"]], bodies("<p>a&nbsp;b</p>", "<p>a b</p>")
  end

  test "white space between blocks is nothing, between words it is a space" do
    assert_alike "<div>\n  <p>\n a \n  b</p>\n\n</div>\n", "<div><p>a b</p></div>"
    assert_alike "<button>\n  Save\n</button>", "<button>Save</button>"
    assert_equal [["Hello<space>", "Hello"]], bodies("<p>Hello <b>Ann</b></p>", "<p>Hello<b>Ann</b></p>")
    assert_equal [["<space>", ""]], bodies("<p><a>x</a> <a>y</a></p>", "<p><a>x</a><a>y</a></p>")
    assert_equal [["a b", "ab"]], bodies("<p>a b</p>", "<p>ab</p>")
  end

  test "white space in pre and textarea is text, but for the first line break" do
    assert_alike "<textarea>\na\n</textarea>", "<textarea>a\n</textarea>"
    assert_equal [["a  b", "a b"]], bodies("<pre>a  b</pre>", "<pre>a b</pre>")
    assert_equal [["a<newline>", "a"]], bodies("<textarea>\na\n</textarea>", "<textarea>\na</textarea>")
    assert_equal [["<newline>", ""]], bodies("<textarea>\n\na</textarea>", "<textarea>\na</textarea>")
    assert_equal [["&lt;b&gt;", ""]], bodies("<textarea><b></textarea>", "<textarea></textarea>")
  end

  test "a slash that closes nothing, and one that does in an image" do
    assert_alike "<br/><p>a</p>", "<br><p>a</p>"
    assert_alike "<svg><path d='M0'/></svg>", "<svg><path d='M0'></path></svg>"
    assert_equal [["</path>", ""]], bodies("<svg><path/></svg>", "<svg><path></svg>")
    assert_equal [["</li>", ""]], bodies("<ul><li>a</li></ul>", "<ul><li>a</ul>")
  end

  test "a CSRF token is new each time, but it has to be there" do
    form = ->(rest) { "<form method=post>#{rest}</form>" }
    token = ->(value) { "<input type=hidden name=authenticity_token value='#{value}'>" }
    assert_alike form["<button>Go</button>#{token["a"]}"], form["#{token["b"]}<button>Go</button>"]
    assert_alike '<meta name="csrf-token" content="a" />', '<meta name="csrf-token" content="b">'
    assert_equal({ "csrf token" => 2 }, differ.applied)
    field = '<input name="authenticity_token" type="hidden" value="<csrf>">'
    assert_equal [[field, ""]], bodies(form[token["a"]], form[""])
    assert_equal [[field, '<input name="authenticity_token" type="hidden" value>']],
                 bodies(form[token["a"]], form[token[""]])
    assert_equal [[field, ""], ["", field]],
                 bodies(form[token["a"]] + form["<br>"], form[""] + form["<br>#{token["b"]}"])
  end

  test "a nonce is new each time, but it is the one the policy names" do
    page = ->(nonce, header) do
      response("<script nonce='#{nonce}'>a()</script>",
               headers: [["content-security-policy", "script-src 'nonce-#{header}'"]])
    end
    assert_equal [], compare(page["a", "a"], page["b", "b"])
    assert_equal [["body", '<script nonce="<nonce>">', '<script nonce="<nonce that the policy does not name>">']],
                 compare(page["a", "a"], page["c", "b"])
    assert_equal [['<script nonce="<nonce>">', "<script>"]], bodies("<script nonce=a>b</script>", "<script>b</script>")
  end

  test "the digest of an asset, not its name, its folder or that it has one" do
    long = "0a" * 32
    assert_alike "<img src=/assets/a/logo-8b441ae0.svg>", "<img src=/assets/a/logo-#{long}.svg>"
    assert_alike "<style>a { background: url(\"/assets/a-8b441ae0.png\") }</style>",
                "<style>a { background: url(\"/assets/a-478b66b3.png\") }</style>"
    image = ->(path) { "<img src=\"#{path}\">" }
    [%w[/assets/logo /assets/icon], %w[/assets/a/logo /assets/logo], %w[/assets/logo /images/logo]].each do |a, b|
      assert_equal 1, bodies(image["#{a}-8b441ae0.svg"], image["#{b}-478b66b3.svg"]).size
    end
    assert_equal [[image["/assets/a-<digest>.png"], image["/assets/a.png"]]],
                 bodies(image["/assets/a-8b441ae0.png"], image["/assets/a.png"])
    assert_equal 1, bodies(image["/assets/report-20261224.pdf"], image["/assets/report-20261225.pdf"]).size
    assert_equal 1, bodies(image["/files/a-8b441ae0.png"], image["/files/a-478b66b3.png"]).size
  end

  test "Rails' own asset prefix is CyberTrain's" do
    other = Compare::Differ.new(asset_prefix: "/static", session_cookie: "s")
    pair = ->(b) { [response("<img src=/static/a-8b441ae0.png>"), response("<img src=#{b}>")] }
    assert_equal [], other.differences("GET", *pair["/assets/a-478b66b3.png"])
    assert_equal 1, other.differences("GET", *pair["/assets/b-478b66b3.png"]).size
  end

  test "a signed id is bound to the one in its place, and names the same record" do
    ours = rails_signed("5")
    path = ->(id, name) { "<img src='/rails/active_storage/blobs/redirect/#{id}/#{name}'>" }
    assert_alike path[ours, "a.png"], path["5--#{MAC}", "a.png"]
    assert_equal({ ours => "5--#{MAC}" }, differ.bindings)
    assert_equal({ "signed value" => 1 }, differ.applied)
    line = '<img src="/rails/active_storage/blobs/redirect/<signed:%s>/%s">'
    assert_equal [[format(line, 5, "a.png"), format(line, 6, "a.png")]],
                 bodies(path[ours, "a.png"], path["6--#{MAC}", "a.png"])
    assert_equal [[format(line, 5, "a.png"), format(line, 5, "b.png")]],
                 bodies(path[ours, "a.png"], path["5--#{MAC}", "b.png"])
    assert_equal 1, bodies(path[ours, "a.png"], path["5", "a.png"]).size
  end

  test "the record in a payload of Rails, whichever way it is written" do
    assert_equal "User/5", Compare::Signed.id(rails_signed('"gid://shop/User/5"'))
    ["5", '"5"', '[5,"abc"]', "\x04\bi\x0A"].each do |value|
      assert_equal [value, "5"], [value, Compare::Signed.id(rails_signed(value))]
    end
    assert_equal "500", Compare::Signed.id(rails_signed("\x04\bi\x02\xF4\x01".b))
    assert_equal "7", Compare::Signed.id("7--1766636001--#{MAC}")
    # Unknown on one side: the values are equal, as nothing says otherwise.
    assert_nil Compare::Signed.id(rails_signed("\x04\bo:\x09User".b))
    link = ->(token) { "<a href='/x/#{token}'>" }
    assert_alike link[rails_signed("\x04\bo:\x09User".b)], link["7--1766636001--#{MAC}"]
  end

  test "signed values that say something else" do
    theirs = ->(text) { "#{Base64.urlsafe_encode64(text, padding: false)}--#{MAC}" }
    link = ->(token) { "<a href='/x/#{token}'>" }
    [['"gid://shop/User/5"', "5"], ['"alice"', "alice"], ['{"b":1,"a":2}', '{"a":2,"b":1}'],
     ['"kT8dhs72Hgsk29dhsYw1Pq3x"', "9f86d081884c7d659a2feaa0c55ad015"]].each do |ours, same|
      assert_alike link[rails_signed(ours)], link[theirs[same]]
    end
    [['"gid://shop/User/5"', "gid://shop/Post/5"], ['"gid://shop/User/5"', "6"], ['"alice"', "mallory"],
     ['{"role":"user"}', '{"role":"admin"}'], ['{"a":1}', "7"], ['"alice"', "9f86d081884c7d659a2feaa0c55ad015"],
     ['"a<b"', "a>b"]].each do |ours, other|
      assert_equal [ours, 1], [ours, bodies(link[rails_signed(ours)], link[theirs[other]]).size]
    end
  end

  test "a signed value that a link escapes is known by its plain form too" do
    ours = "#{["5"].pack("m0")}--#{SHA1}"
    assert_alike "<a href='/u?t=#{ours.gsub("=", "%3D")}'>", "<a href='/u?t=5--#{MAC}'>"
    assert_equal({ ours => "5--#{MAC}", ours.gsub("=", "%3D") => "5--#{MAC}" }, differ.bindings)
  end

  test "a live stream, of the same record" do
    names = JSON.generate("#{Base64.urlsafe_encode64("gid://shop/Room/3", padding: false)}:messages")
    ours = "<turbo-cable-stream-source channel=\"Turbo::StreamsChannel\" " \
           "signed-stream-name=\"#{Base64.strict_encode64(names)}--#{MAC}\"></turbo-cable-stream-source>"
    theirs = lambda do |stream|
      token = "#{Base64.urlsafe_encode64(stream, padding: false)}--#{MAC}"
      "<turbo-stream-source src=\"/_cybertrain/stream?s=#{token}\"></turbo-stream-source>"
    end
    assert_alike ours, theirs["rooms:3,messages"]
    assert_equal({ "stream source" => 1 }, differ.applied)
    line = "<stream:*:3:messages>"
    ["rooms:4,messages", "rooms:3,members", "rooms:3", "messages"].each do |other|
      assert_equal [[line, "<stream:#{other.tr(",", ":")}>"]], bodies(ours, theirs[other])
    end
    assert_equal [[line, ""]], bodies(ours, "")
    assert_equal [["#{line} channel=\"RoomChannel\"", "<stream:rooms:3:messages>"]],
                 bodies(ours.sub("Turbo::StreamsChannel", "RoomChannel"), theirs["rooms:3,messages"])
    news = ours.sub(Base64.strict_encode64(names), Base64.strict_encode64('"news"'))
    assert_alike news, theirs["news"]
    assert_equal [["<stream:news>", "<stream:alerts>"]], bodies(news, theirs["alerts"])
  end

  test "scripts are text, an import map is JSON" do
    assert_alike "<script>\n  a(1)\n</script>", "<script>a(1)</script>"
    assert_equal [["a('<b>')", "a('b')"]], bodies("<script>a('<b>')</script>", "<script>a('b')</script>")
    map = ->(json) { "<script type=\"importmap\">#{json}</script>" }
    assert_alike map['{ "imports": { "b": "/assets/b-8b441ae0.js", "a": "/a.js" } }'],
                map['{"imports":{"a":"/a.js","b":"/assets/b-478b66b3.js"}}']
    assert_equal [['$.imports["@hotwired/turbo-rails"]: "/a.js"', '$.imports["@hotwired/turbo"]: "/a.js"']],
                 bodies(map['{"imports":{"@hotwired/turbo-rails":"/a.js"}}'],
                        map['{"imports":{"@hotwired/turbo":"/a.js"}}'])
  end

  test "Turbo Streams are markup" do
    type = "text/vnd.turbo-stream.html; charset=utf-8"
    stream = lambda do |action, text|
      "<turbo-stream action=\"#{action}\" target=\"a\"><template>#{text}</template></turbo-stream>"
    end
    assert_alike stream["append", "\n <p>x</p>\n"], stream["append", "<p>x</p>"], type: type
    assert_equal [['<turbo-stream action="append" target="a">', '<turbo-stream action="replace" target="a">']],
                 bodies(stream["append", "x"], stream["replace", "x"], type: type)
  end

  test "rows in another order, and one hunk for each place" do
    row = ->(name) { "<li>#{name}</li>" }
    assert_equal 2, bodies(row["a"] + row["b"], row["b"] + row["a"]).size
    assert_equal [%w[a 1], %w[c 3]], bodies(%w[a b c].map(&row).join, %w[1 b 3].map(&row).join)
  end

  test "a body too long for a table of lines is still cut into hunks" do
    page = ->(names) { names.map { |n| "<p>row #{n}</p>" }.join }
    ours = (1..3000).to_a
    found = bodies(page[ours], page[ours.map { |n| (n % 1000).zero? ? "x" : n }.reject { |n| n == 1500 }])
    assert_equal ["row 1000", "row 1500\n</p>\n<p>", "row 2000", "row 3000"], found.map(&:first)
  end

  # --- JSON

  test "JSON: keys in any order, a list in its own" do
    json = "application/json; charset=utf-8"
    assert_alike '{"b": 1, "a": [1, {"c": null}]}', '{"a":[1,{"c":null}],"b":1}', type: json
    assert_equal({ "JSON spelling" => 1 }, differ.applied)
    assert_equal [["$[0].id: 1\n$[1].id: 2", "$[0].id: 2\n$[1].id: 1"]],
                 bodies('[{"id":1},{"id":2}]', '[{"id":2},{"id":1}]', type: json)
    assert_equal [["$.a: 1", '$.a: "1"']], bodies('{"a":1}', '{"a":"1"}', type: json)
    assert_equal [["$.a: null", ""]], bodies('{"a":null,"b":1}', '{"b":1}', type: json)
    assert_equal [["$.a: []", "$.a: null"]], bodies('{"a":[]}', '{"a":null}', type: json)
  end

  test "JSON that is none is text" do
    assert_equal [["{\"a\":1}<no line break at the end>", "{\"a\":<no line break at the end>"]],
                 bodies('{"a":1}', '{"a":', type: "application/json")
  end

  # --- Time

  test "a time 2 seconds away is the same, 3 seconds or an hour is not" do
    [["2026-12-25T01:02:03.123Z", "2026-12-25T01:02:05.000Z", "2026-12-25T02:02:03.123Z"],
     ["2026-12-25 01:02:03 UTC", "2026-12-25 01:02:01 UTC", "2026-12-25 01:02:06 UTC"],
     ["2026-12-25T01:02:03+09:00", "2026-12-25T01:02:04+09:00", "2026-12-25T01:02:03+08:00"],
     ["Thu, 31 Dec 2026 23:59:59 GMT", "Fri, 01 Jan 2027 00:00:00 GMT", "Fri, 01 Jan 2027 01:00:00 GMT"],
     %w[1766636001 1766636002 1766639601], %w[1766636001123 1766636003000 1766636005000]].each do |time, near, far|
      cell = ->(text) { "<td data-at=\"#{text}\">#{text}</td>" }
      assert_alike cell[time], cell[near]
      assert_equal [far, 1], [far, bodies(cell[time], cell[far]).size]
    end
    assert_equal({ "time" => 12 }, differ.applied)
  end

  test "a time in another notation is a difference" do
    [["2026-12-25T01:02:03.000Z", "2026-12-25 01:02:03 UTC"], ["2026-12-25T01:02:03Z", "2026-12-25T10:02:03+09:00"],
     ["2026-12-25T01:02:03.000Z", "2026-12-25T01:02:03Z"], %w[1766636001 1766636001000]].each do |a, b|
      assert_equal [["$.at: \"#{a}\"", "$.at: \"#{b}\""]],
                   bodies("{\"at\":\"#{a}\"}", "{\"at\":\"#{b}\"}", type: "application/json")
    end
  end

  test "a number of ten digits is a time only around the recording" do
    dated = Compare::Differ.new(asset_prefix: "/assets", session_cookie: "s", at: 1_766_636_000.5)
    pair = ->(a, b) { [a, b].map { |n| response("{\"n\":#{n}}", type: "application/json") } }
    assert_equal [], dated.differences("GET", *pair[1_766_636_001, 1_766_636_002])
    assert_equal [], dated.differences("GET", *pair[1_767_845_601, 1_767_845_600])
    assert_equal 1, dated.differences("GET", *pair[1_312_345_678, 1_312_345_679]).size
    assert_equal 1, dated.differences("GET", *pair[1_500_000_001, 1_500_000_003]).size
  end

  test "a number that is no time" do
    assert_equal 1, bodies("<a href='/messages/1766636001'>", "<a href='/messages/1766636002'>").size
    assert_equal 1, bodies("<p>980190962</p>", "<p>980190963</p>").size
    assert_equal 1, bodies("<p>1050000001</p>", "<p>1050000002</p>").size
    assert_equal 1, bodies("<p>2026-13-45 01:02:03</p>", "<p>2026-13-45 01:02:04</p>").size
  end

  test "beside a time, the rest of the line has to be equal" do
    assert_equal 1, bodies("<p>a 2026-12-25 01:02:03 UTC</p>", "<p>b 2026-12-25 01:02:04 UTC</p>").size
  end

  # --- Other bodies

  test "text by line" do
    csv = "text/csv"
    assert_equal [%w[2,b 2,c]], bodies("1,a\n2,b\n", "1,a\n2,c\n", type: csv)
    assert_equal [["2,b", "2,b<no line break at the end>"]], bodies("1,a\n2,b\n", "1,a\n2,b", type: csv)
    assert_equal [["1,a<carriage return>", "1,a"]], bodies("1,a\r\n", "1,a\n", type: csv)
    assert_equal [["<empty line>", ""]], bodies("a\n\nb\n", "a\nb\n", type: csv)
  end

  test "bytes by their digest" do
    png = "image/png"
    digest = ->(bytes) { Digest::SHA256.hexdigest(bytes) }
    assert_alike "\x89PNG".b, "\x89PNG".b, type: png
    assert_equal [["4 bytes, sha256 #{digest["\x89PNG".b]}", "1 bytes, sha256 #{digest["x"]}"]],
                 bodies("\x89PNG".b, "x", type: png)
    known = Compare::Response.new(200, [["content-type", png]], nil, digest["x"].upcase)
    assert_equal [], compare(known, response("x", type: png))
    assert_equal [["body", "sha256 #{digest["x"]}", "1 bytes, sha256 #{digest["y"]}"]],
                 compare(known, response("y", type: png))
    assert_equal [["body", "sha256 #{digest["x"]}", ""]], compare(known, response("", type: png))
  end

  test "a page that is not UTF-8 is bytes, and a broken one is still compared" do
    assert_equal 1, bodies("<p>caf\xE9</p>".b, "<p>cafe</p>").size
    ["<", "<a", "<a href=\"x", "<!--", "</", "<!", "<textarea>", "<svg", "&", "&#99999999;", "&#xD800;",
     "\0"].each do |text|
      assert_equal [text, 1], [text, bodies("<p>a</p>#{text}b", "<p>a</p>").size]
    end
  end

  test "the page Rails used to send with a redirect is nobody's" do
    page = '<html><body>You are being <a href="http://localhost/a">redirected</a>.</body></html>'
    assert_equal [], compare(response(page, status: 302), response("", status: 302))
    assert_equal 1, compare(response("<p>Moved</p>", status: 302), response("", status: 302)).size
  end

  # --- Accepted differences

  def self.accepted(yaml)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/accepted.yml", yaml)
      return Compare::Accepted.load("#{dir}/accepted.yml")
    end
  end

  def self.difference(kind, rails = "", cybertrain = "") = Compare::Difference.new(kind, rails, cybertrain)

  test "an accepted difference is that one only" do
    list = accepted(<<~YAML)
      - request: "GET /articles*"
        difference: header link
        rails: "</a.css>"
        cybertrain: ""
        reason: no preload
      - request: "*"
        difference: status
        rails: 422
        reason: another status
      - {request: "GET /never", difference: body, reason: gone}
    YAML
    assert list.accept?("GET", "/articles/1", difference("header link", "</a.css>"))
    assert list.accept?("GET", "/articles", difference("header link", "</a.css>"))
    assert list.accept?("POST", "/x", difference("status", "422", "400"))
    assert !list.accept?("POST", "/articles", difference("header link", "</a.css>"))
    assert !list.accept?("GET", "/old/articles", difference("header link", "</a.css>"))
    assert !list.accept?("GET", "/articles", difference("header link", "</b.css>"))
    assert !list.accept?("GET", "/articles", difference("header link", "</a.css>", "x"))
    assert !list.accept?("GET", "/articles", difference("header vary", "</a.css>"))
    assert_equal({ "no preload" => 2, "another status" => 1 }, list.reasons)
    assert_equal ["body of GET /never (gone)"], list.stale.map(&:to_s)
  end

  test "a star stands for anything, every other character for itself" do
    list = accepted("- {request: 'GET /a.b?*', difference: body, reason: x}")
    assert list.accept?("GET", "/a.b?q=1", difference("body"))
    assert !list.accept?("GET", "/aXb?q=1", difference("body"))
  end

  test "no entries" do
    assert_equal [], accepted("").stale
    assert_equal [], accepted("[]").stale
  end

  test "a file that says something else is refused, with the entry" do
    { "- {request: a, difference: body}" => "entry 1: reason is missing",
      "- {request: a, difference: body, reason: ' '}" => "entry 1: reason is missing",
      "- {difference: body, reason: x}" => "entry 1: request is missing",
      "- {request: a, difference: body, reason: x}\n- {request: a, differnce: body, reason: x}" =>
        "entry 2: unknown key differnce (known: request, difference, rails, cybertrain, reason)",
      "- {request: a, difference: headers, reason: x}" => "entry 1: difference is status, body, header NAME or " \
                                                          "cookie NAME, not headers",
      "- {request: a, difference: body, rails: , reason: x}" => "entry 1: rails has to be text",
      "- text" => "entry 1: not a list of `name: value`",
      "a: 1" => "is not a list of accepted differences",
      "- {a: 2026-12-25}" => "is not YAML this command reads",
      "- [" => "is not YAML this command reads" }.each do |yaml, message|
      said = assert_raises(Invalid) { accepted(yaml) }.to_s
      assert said.include?(message), "#{said.inspect} says #{message.inspect}"
    end
    said = assert_raises(Invalid) { Compare::Accepted.load("/no/such/file") }.to_s
    assert said.include?("cannot be read"), said
  end
end

Cybertrain::Test.run!
