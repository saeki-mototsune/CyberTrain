require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/middleware/session_store"
require "cybertrain/middleware/csrf_protection"

# The session as a Rails controller uses it (docs/design.md D266): a value
# keeps its type through the cookie, reset_session, and what a session of 0.6,
# a changed one or a hostile value in one must not do. What a value of
# each type finds in a query is test/session_query.rb's.

SESSION_RAILS_SECRET = "s" * 64
SESSION_RAILS_KEY = Cybertrain::Crypto.derive_key(SESSION_RAILS_SECRET, "cybertrain session")

# What the next request reads of a session.
def next_session(session)
  Cybertrain::Session.load(Cybertrain::Session.dump(session, SESSION_RAILS_KEY), SESSION_RAILS_KEY)
end

# A session as 0.6 wrote it: every value a String.
def session_of_06(json)
  sealed = Cybertrain::Encryptor.new(SESSION_RAILS_KEY).seal_bytes(json, "session")
  Base64.urlsafe_encode64(sealed, padding: false)
end

def session_raised(&block)
  block.call
  "nothing"
rescue StandardError => e
  "#{e.class.name}: #{e.message}"
end

# --- values ------------------------------------------------------------------

test "a value keeps its type through the cookie" do
  s = Cybertrain::Session.new
  s[:user_id] = 1
  s[:rate] = 1.5
  s[:admin] = true
  s[:guest] = false
  s[:name] = "日本 \"x\""
  s[:seen] = [1, "two", nil, 3.5, [4]]
  s[:cart] = { "a" => 1, "b" => { "c" => [true] } }
  back = next_session(s)
  assert_equal 1, back[:user_id]
  assert_equal 2, back[:user_id] + 1
  assert_equal 1.5, back["rate"]
  assert_equal true, back[:admin]
  assert_equal false, back[:guest]
  assert_equal "日本 \"x\"", back[:name]
  assert_equal [1, "two", nil, 3.5, [4]], back[:seen]
  assert_equal({ "a" => 1, "b" => { "c" => [true] } }, back[:cart])
  assert_equal [true], back.dig(:cart, "b", "c")
  # And in the request that wrote it.
  assert_equal 1, s[:user_id]
end

test "a list of the request goes through a session as any Array does" do
  params = Cybertrain::Query.parse("ids[]=3&ids[]=1&u[t][]=a")
  s = Cybertrain::Session.new
  s[:ids] = params[:ids]
  s[:user] = params.permit(u: [t: []]).to_h
  assert_equal ["3", "1"], s[:ids]
  back = next_session(s)
  assert_equal ["3", "1"], back[:ids]
  assert_equal ["3", "1", "4"], back[:ids] + ["4"]
  assert_equal({ "u" => { "t" => ["a"] } }, back[:user])
end

test "a Symbol reads as a String, and a Symbol key of a Hash is a String next time" do
  s = Cybertrain::Session.new
  s[:theme] = :dark
  s[:prefs] = { size: :big, list: [:a] }
  assert_equal "dark", s[:theme]
  back = next_session(s)
  assert_equal "dark", back[:theme]
  assert_equal({ "size" => "big", "list" => ["a"] }, back[:prefs])
end

test "nil reads as nil and leaves the cookie" do
  s = Cybertrain::Session.new
  s[:user_id] = 1
  s[:user_id] = nil
  assert_nil s[:user_id]
  assert s.key?(:user_id)
  back = next_session(s)
  assert_nil back[:user_id]
  refute back.key?(:user_id)
end

test "what JSON has no form for is its text, and a number that is none is nil" do
  s = Cybertrain::Session.new
  s[:at] = Time.at(0).utc
  s[:nan] = 0.0 / 0.0
  assert_equal "1970-01-01 00:00:00 UTC", next_session(s)[:at]
  assert_nil next_session(s)[:nan]
end

# --- the methods -------------------------------------------------------------

test "fetch, dig, key?, delete, update, each, to_h and empty?" do
  s = Cybertrain::Session.new
  assert s.empty?
  s.update(user_id: 1, "name" => "ann")
  s.merge!({ cart: { "items" => [{ "id" => 7 }] } })
  refute s.empty?
  assert_equal 1, s.fetch(:user_id)
  assert_equal "none", s.fetch(:other, "none")
  assert_equal "other!", s.fetch(:other) { |k| "#{k}!" }
  assert_equal "KeyError: key not found: \"other\"", session_raised { s.fetch(:other) }
  assert_equal 7, s.dig(:cart, "items", 0, "id")
  assert_nil s.dig(:cart, "none", 0)
  assert_nil s.dig(:other, "x")
  assert s.key?(:name)
  assert s.has_key?("name")
  assert s.include?(:name)
  refute s.has_key?(:other)
  seen = []
  s.each { |k, v| seen << "#{k}=#{v}" if k != "cart" }
  assert_equal ["user_id=1", "name=ann"], seen
  assert_equal ["user_id", "name", "cart"], s.keys
  assert_equal 1, s.to_h["user_id"]
  assert_equal "ann", s.to_hash["name"]
  assert_equal 1, s.delete(:user_id)
  assert_nil s.delete(:user_id)
  assert_equal "TypeError: session.update takes a Hash, not String", session_raised { s.update("x") }
end

test "changed? sees another type, and a list or a Hash changed in place" do
  s = Cybertrain::Session.new
  s[:n] = 1
  s[:list] = [1]
  s[:map] = { "a" => 1 }
  back = next_session(s)
  refute back.changed?
  back[:n] = 1
  back[:list] = [1]
  refute back.changed?
  back[:n] = "1"
  assert back.changed?
  back = next_session(s)
  back[:n] = 1.0
  assert back.changed?
  back = next_session(s)
  back[:list] << 2
  assert back.changed?
  assert_equal [1, 2], next_session(back)[:list]
  back = next_session(s)
  back[:map]["a"] = 2
  assert back.changed?
  back = next_session(s)
  (back[:list] ||= []) << 9
  assert_equal [1, 9], next_session(back)[:list]
  back = next_session(s)
  back[:none] = nil
  refute back.changed?
end

test "id, loaded? and exists?" do
  s = Cybertrain::Session.new
  assert_nil s.id
  refute s.changed?
  refute s.exists?
  assert s.loaded?
  s[:user_id] = 1
  id = s.id.to_s
  assert_equal 32, id.size
  assert_equal id, s.id
  back = next_session(s)
  assert back.exists?
  assert_equal id, back.id
  refute back.changed?
  # An id alone is not a session in use: its cookie is not sent again.
  assert back.refresh_due?(1000, 10)
  back.delete(:user_id)
  refute back.refresh_due?(1000, 10)
end

# --- sessions of 0.6 and changed ones ------------------------------------------

test "a session of 0.6 loads: every value the String it was" do
  old = Cybertrain::Session.load(session_of_06("{\"user_id\":\"1\",\"flag\":\"true\",\"gone\":\"\",\"_csrf_token\":\"tok\"," \
                                              "\"_issued_at\":\"100\",\"_lifetime\":\"50\",\"_browser\":\"1\"}"),
                                 SESSION_RAILS_KEY)
  assert_equal "1", old[:user_id]
  assert_equal "true", old[:flag]
  assert_equal "", old[:gone]
  assert_equal "tok", old.csrf_token!
  assert_equal 100, old.issued_at
  assert_equal 50, old.lifetime_limit
  assert old.browser_session?
  refute old.changed?
end

test "a changed, cut, foreign or oversized cookie is an empty session" do
  s = Cybertrain::Session.new
  s[:user_id] = 1
  value = Cybertrain::Session.dump(s, SESSION_RAILS_KEY)
  flipped = value.dup
  flipped[10] = flipped[10] == "A" ? "B" : "A"
  others = Cybertrain::Session.dump(s, Cybertrain::Crypto.derive_key("t" * 64, "cybertrain session"))
  [flipped, value[0, value.size - 4], others, "x" * 5000, "%%%", "", session_of_06("[1]"), session_of_06("1")].each do |bad|
    loaded = Cybertrain::Session.load(bad, SESSION_RAILS_KEY)
    assert_nil loaded[:user_id]
    assert loaded.empty?
    refute loaded.exists?
  end
end

# --- through the store and a controller --------------------------------------------

class SessionRailsController < Cybertrain::Controller
  def sign_in
    session[:user_id] = 7
    flash[:notice] = "in"
    render plain: "#{session.id} #{session.csrf_token!}"
  end

  def who
    render plain: "#{session[:user_id].inspect} #{session.id.inspect} #{session["_csrf_token"].inspect} #{flash[:notice].inspect}"
  end

  def switch
    reset_session
    session[:user_id] = 8
    flash[:notice] = "switched"
    render plain: "#{session.id} #{session.csrf_token!} #{session.key?(:old)}"
  end

  def out
    flash[:notice] = "lost"
    reset_session
    render plain: "#{session[:user_id].inspect} #{session.exists?} #{flash[:notice].inspect}"
  end

  def told
    @from_action = "#{notice.inspect} #{alert.inspect}"
    render plain: @from_action
  end

  def visits
    (session[:visits] ||= []) << request.path
    render plain: session[:visits].size.to_s
  end

  def hoard
    session[:blob] = ["x" * 5000]
    render plain: "kept"
  end
end

# The answer and the session cookie after it ("" when none was sent).
def session_visit(action, cookie = "")
  headers = { "host" => "example.com" }
  headers["cookie"] = "_cybertrain_session=#{cookie}" unless cookie.empty?
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/#{action}", headers, ""))
  handler = Cybertrain::Router.new
  handler.get("/sign_in") { |c| SessionRailsController.new(c).sign_in }
  handler.get("/who") { |c| SessionRailsController.new(c).who }
  handler.get("/switch") { |c| SessionRailsController.new(c).switch }
  handler.get("/out") { |c| SessionRailsController.new(c).out }
  handler.get("/told") { |c| SessionRailsController.new(c).told }
  handler.get("/visits") { |c| SessionRailsController.new(c).visits }
  handler.get("/hoard") { |c| SessionRailsController.new(c).hoard }
  Cybertrain::SessionStore.new(handler, secret: SESSION_RAILS_SECRET).call(ctx)
  sent = ctx.response.cookies.empty? ? "" : ctx.response.cookies[0].split(";")[0].split("=", 2)[1].to_s
  [ctx.response.body, sent]
end

test "reset_session: nothing of the old session, a new id and a new token, the new flash kept" do
  body, first = session_visit("sign_in")
  id, token = body.split(" ")
  body, = session_visit("who", first)
  assert_equal "7 #{id.inspect} #{token.inspect} \"in\"", body
  body, second = session_visit("switch", first)
  new_id, new_token, old = body.split(" ")
  assert_equal "false", old
  assert new_id != id
  assert new_token != token
  body, = session_visit("who", second)
  assert_equal "8 #{new_id.inspect} #{new_token.inspect} \"switched\"", body
end

test "reset_session alone leaves an empty session, and drops the flash set before it" do
  _, first = session_visit("sign_in")
  body, gone = session_visit("out", first)
  assert_equal "nil false nil", body
  refute gone.empty?
  body, = session_visit("who", gone)
  assert_equal "nil nil nil nil", body
  # A copy of the old cookie still opens: the server keeps no session.
  body, = session_visit("who", first)
  assert body.start_with?("7 ")
  # Nothing to reset sends nothing.
  _, none = session_visit("out")
  assert_equal "", none
end

test "notice and alert in a controller are this request's messages" do
  _, first = session_visit("sign_in")
  assert_equal "\"in\" nil", session_visit("told", first)[0]
  assert_equal "nil nil", session_visit("told")[0]
end

test "a list grown in place is written back" do
  _, first = session_visit("visits")
  body, second = session_visit("visits", first)
  assert_equal "2", body
  body, = session_visit("visits", second)
  assert_equal "3", body
end

test "a session too large for a cookie is refused, whatever holds it" do
  assert session_raised { session_visit("hoard") }.start_with?("Cybertrain::Session::CookieOverflow: session cookie is ")
end

test "the token of before reset_session no longer passes" do
  body, first = session_visit("sign_in")
  old_token = body.split(" ")[1].to_s
  body, second = session_visit("switch", first)
  new_token = body.split(" ")[1].to_s
  assert_equal 200, session_post(second, new_token)
  assert_equal 403, session_post(second, old_token)
  assert_equal 403, session_post("", old_token)
end

def session_post(cookie, token)
  headers = { "host" => "example.com", "x-csrf-token" => token }
  headers["cookie"] = "_cybertrain_session=#{cookie}" unless cookie.empty?
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("POST", "/x", headers, ""))
  handler = Cybertrain::Router.new
  handler.post("/x") { |c| c.response.body = "ok" }
  Cybertrain::SessionStore.new(Cybertrain::CsrfProtection.new(handler), secret: SESSION_RAILS_SECRET).call(ctx)
  ctx.response.status
end

Cybertrain::Test.run!
