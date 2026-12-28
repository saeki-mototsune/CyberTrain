# cybertrain-test: standalone -- it loads the models of test/fixtures/gen_nested, whose Post other tests define too
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/session"
require_relative "support/schema_tables"

# What a session value finds in a query now that it keeps its type
# (docs/design.md D266): the sign-in line of a Rails application, with a
# session of today, one of 0.6 and one that holds a list or a Hash. On the
# models of test/fixtures/gen_nested; SQLite is FFI, so the snapshot comes
# from the compiled binary (NOTES rule 23).
require_relative "fixtures/gen_nested/db/schema"
require_relative "fixtures/gen_nested/gen/models/author"
require_relative "fixtures/gen_nested/gen/models/bio"
require_relative "fixtures/gen_nested/gen/models/comment"
require_relative "fixtures/gen_nested/gen/models/post"
require_relative "fixtures/gen_nested/gen/models/summary"
require_relative "fixtures/gen_nested/app/models/author"
require_relative "fixtures/gen_nested/app/models/bio"
require_relative "fixtures/gen_nested/gen/lifted/models/comment"
require_relative "fixtures/gen_nested/app/models/post"
require_relative "fixtures/gen_nested/gen/lifted/models/summary"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

SESSION_QUERY_KEY = Cybertrain::Crypto.derive_key("s" * 64, "cybertrain session")

# What the next request reads of a session.
def next_session(session)
  Cybertrain::Session.load(Cybertrain::Session.dump(session, SESSION_QUERY_KEY), SESSION_QUERY_KEY)
end

# A session as 0.6 wrote it: every value a String.
def session_of_06(json)
  sealed = Cybertrain::Encryptor.new(SESSION_QUERY_KEY).seal_bytes(json, "session")
  Cybertrain::Session.load(Base64.urlsafe_encode64(sealed, padding: false), SESSION_QUERY_KEY)
end

# Who a session's user_id finds: the author's name, "nobody", or what it raises.
def signed_in(session)
  found = Author.find_by(id: session[:user_id])
  found.nil? ? "nobody" : found.name
rescue StandardError => e
  e.class.name
end

test "find_by(id: session[:user_id]) signs in with a new and a 0.6 session" do
  ann = Author.create!(name: "Ann")
  Author.create!(name: "Bob")
  s = Cybertrain::Session.new
  s[:user_id] = ann.id
  assert_equal "Ann", signed_in(next_session(s))
  assert_equal "Ann", signed_in(session_of_06("{\"user_id\":\"#{ann.id}\"}"))
  assert_equal "nobody", signed_in(Cybertrain::Session.new)
  assert_equal "nobody", signed_in(session_of_06("{\"user_id\":\"\"}"))
end

test "a Hash or an Array in the session finds no more than Rails lets it" do
  bob = Author.where(name: "Bob").first
  [{}, { "id" => bob.id }, { "name" => "Bob" }, [], [[]], [{}], [nil], false, 1.5, "1 OR 1=1"].each do |value|
    s = Cybertrain::Session.new
    s[:user_id] = value
    who = signed_in(next_session(s))
    assert who != "Ann" && who != "Bob", "#{value.inspect} found #{who}"
  end
  # As in Rails, an Array of ids is an IN of them (and true is 1). Neither
  # comes from a client by itself: the application stored it, and what
  # params answers is Strings.
  s = Cybertrain::Session.new
  s[:user_id] = [bob.id]
  assert_equal "Bob", signed_in(next_session(s))
end

test "find raises for what is no id" do
  s = Cybertrain::Session.new
  s[:user_id] = { "id" => 1 }
  raised = ""
  begin
    Author.find(next_session(s)[:user_id])
  rescue StandardError => e
    raised = e.class.name
  end
  refute raised.empty?
end

Cybertrain::Test.run!
