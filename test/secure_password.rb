require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/http/query"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# has_secure_password, generates_token_for, update!, destroy!, exists? with
# an argument, any? and none?, and a name that is no attribute
# (docs/design.md D256), on the checked-in gen/models files of
# test/fixtures/gen_secure_password. SQLite is FFI, so the snapshot comes
# from the compiled binary (spikes/NOTES.md rule 23).
require_relative "fixtures/gen_secure_password/db/schema"
require_relative "fixtures/gen_secure_password/gen/models/account"
require_relative "fixtures/gen_secure_password/gen/models/note"
require_relative "fixtures/gen_secure_password/app/models/account"
require_relative "fixtures/gen_secure_password/app/models/note"

SECURE_FIXTURE = "test/fixtures/gen_secure_password"

Cybertrain.config.secret_key_base = "0123456789abcdef0123456789abcdef"
Cybertrain.config.auth_failure_min_time = 0.0
Cybertrain::Password.iterations = 1000
Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# bcrypt of "abc", cost 4, as Rails writes it.
BCRYPT_DIGEST = "$2b$04$abcdefghijklmnopqrstu.bW2K.9.6LIihvvOS5ITIU4yUe54M.q2"

def account(address, password = "correct horse")
  Account.create!(email_address: address, password: password)
end

test "the checked-in gen/models files match the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(SECURE_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  outputs.each { |path, source| assert_equal File.read("#{SECURE_FIXTURE}/#{path}"), source }
  assert_equal 2, outputs.size
end

test "password= hashes into password_digest and authenticate checks it" do
  ann = account("ann@example.com")
  assert ann.password_digest.start_with?("$pbkdf2-sha256$")
  found = Account.find(ann.id)
  assert found.password.nil?
  assert found.authenticate("correct horse")
  refute found.authenticate("wrong")
  refute found.authenticate(nil)
  assert found.valid?, "a saved record needs no password again"
end

test "an empty password is ignored and nil clears the digest" do
  bob = account("bob@example.com")
  digest = bob.password_digest
  bob.password = ""
  assert_equal digest, bob.password_digest
  bob.password = nil
  assert_equal "", bob.password_digest
  refute bob.valid?
  assert_equal ["Password can't be blank"], bob.errors.full_messages
end

test "the validations: blank, too long, confirmation and challenge" do
  fresh = Account.new(email_address: "c@example.com")
  refute fresh.save
  assert_equal ["Password can't be blank"], fresh.errors.full_messages

  long = Account.new(email_address: "c@example.com", password: "x" * 1025)
  refute long.save
  assert_equal ["Password is too long (maximum is 1024 characters)"], long.errors.full_messages

  two = Account.new(email_address: "c@example.com", password: "one", password_confirmation: "two")
  refute two.save
  assert_equal ["Password confirmation doesn't match Password"], two.errors.full_messages
  assert two.update(password_confirmation: "one")

  two = Account.find(two.id)
  refute two.update(password: "three", password_challenge: "wrong")
  assert_equal ["Password challenge is invalid"], two.errors.full_messages
  assert Account.find(two.id).authenticate("one")
  assert two.update(password: "three", password_challenge: "one")
  assert Account.find(two.id).authenticate("three")
end

test "a second password under another name, without validations" do
  dan = account("dan@example.com")
  refute dan.authenticate_pin("1234")
  assert dan.update(pin: "1234")
  assert Account.find(dan.id).authenticate_pin("1234")
  refute dan.authenticate("1234")
  dan.pin = nil
  assert dan.pin_digest.nil?
  assert dan.valid?
end

test "authenticate_by answers the record, or nil" do
  eve = account("eve@example.com")
  assert_equal eve.id, Account.authenticate_by(email_address: "eve@example.com", password: "correct horse").id
  assert Account.authenticate_by(email_address: "eve@example.com", password: "wrong").nil?
  assert Account.authenticate_by(email_address: "nobody@example.com", password: "correct horse").nil?
  assert Account.authenticate_by(email_address: "eve@example.com", password: "").nil?
  assert_raises(ArgumentError) { Account.authenticate_by(email_address: "eve@example.com") }
  assert_raises(ArgumentError) { Account.authenticate_by(password: "correct horse") }
  # parameters nothing permitted would let the client pick the column
  sent = Cybertrain::Query.parse("user[id]=#{eve.id}&user[email_address]=eve@example.com&user[password]=correct+horse")
  assert_raises("UnfilteredParameters") { Account.authenticate_by(sent[:user]) }
  assert_equal eve.id, Account.authenticate_by(sent.expect(user: [:email_address, :password])).id
  assert_raises(ArgumentError) { Account.authenticate_by(["password", "id"]) }
end

test "a bcrypt digest from Rails signs in and is replaced, unless the password changed meanwhile" do
  fay = account("fay@example.com")
  fay.update_columns(password_digest: BCRYPT_DIGEST)
  assert fay.authenticate("abc")
  assert fay.password_digest.start_with?("$pbkdf2-sha256$")
  refute fay.changed?
  assert_equal fay.password_digest, Account.find(fay.id).password_digest

  fay.update_columns(password_digest: BCRYPT_DIGEST)
  stale = Account.find(fay.id)
  Account.find(fay.id).update!(password: "changed since")
  refute stale.authenticate("abc")
  assert Account.find(fay.id).authenticate("changed since")
end

test "password_reset_token finds its record until the password changes or 15 minutes pass" do
  gus = account("gus@example.com")
  token = gus.password_reset_token
  assert_equal gus.id, Account.find_by_password_reset_token(token).id
  assert_equal gus.id, Account.find_by_password_reset_token!(token).id
  assert Account.find_by_password_reset_token("nonsense").nil?
  assert Account.find_by_password_reset_token(nil).nil?
  travel(16 * 60) { assert Account.find_by_password_reset_token(token).nil? }
  gus.update!(password: "another one")
  assert Account.find_by_password_reset_token(token).nil?
  assert_raises(Cybertrain::InvalidToken) { Account.find_by_password_reset_token!(token) }
end

test "generates_token_for binds a token to what its block answers" do
  hal = account("hal@example.com")
  token = hal.generate_token_for(:email_confirmation)
  assert_equal hal.id, Account.find_by_token_for(:email_confirmation, token).id
  assert Account.find_by_token_for(:unsubscribe, token).nil?, "another purpose"
  assert Account.find_by_token_for(:email_confirmation, "#{token}0").nil?
  travel(3601) { assert Account.find_by_token_for(:email_confirmation, token).nil? }
  hal.update!(email_address: "hal@example.org")
  assert Account.find_by_token_for(:email_confirmation, token).nil?
  assert_raises(Cybertrain::InvalidToken) { Account.find_by_token_for!(:email_confirmation, token) }

  forever = hal.generate_token_for(:unsubscribe)
  travel(10 * 365 * 86_400) { assert_equal hal.id, Account.find_by_token_for!(:unsubscribe, forever).id }
  assert_raises(ArgumentError) { hal.generate_token_for(:nothing) }
  assert_raises(ArgumentError) { Account.find_by_token_for(:nothing, forever) }
end

test "update! and destroy! raise where update and destroy answer false" do
  note = Note.create!(account_id: account("ida@example.com").id, body: "one")
  assert note.update!(body: "two")
  assert_equal "two", Note.find(note.id).body
  refute note.update(body: "")
  assert_raises(Cybertrain::RecordInvalid) { note.update!(body: "") }
  assert note.destroy!
  assert_raises(Cybertrain::RecordNotDestroyed) { note.destroy! }
end

test "a name that is no attribute raises, one the model file writes is called" do
  jan = account("jan@example.com")
  error = assert_raises(Cybertrain::UnknownAttributeError) { jan.update(emial_address: "x") }
  assert_equal "unknown attribute 'emial_address' for Account.", error
  assert_raises(Cybertrain::UnknownAttributeError) { Account.new(nope: 1) }
  jan.update!(handle: "janet", invite_code: "abc")
  assert_equal "janet@example.com", Account.find(jan.id).email_address
  assert_equal "abc", jan.invite_code
end

test "exists? takes an id or conditions and leaves the relation alone; any? and none?" do
  kim = account("kim@example.com")
  assert Account.exists?(kim.id)
  assert Account.exists?(kim.id.to_s)
  refute Account.exists?(0)
  refute Account.exists?(false)
  message = assert_raises(ArgumentError) { Account.exists?(["id = ?", kim.id]) }
  assert_equal "exists? takes an id or a Hash of columns: write where(...).exists? for SQL", message
  assert Account.exists?(email_address: "kim@example.com")
  refute Account.exists?(email_address: "none@example.com")
  assert Account.exists?

  all = Account.where(email_address: "kim@example.com")
  refute all.exists?(0)
  assert all.exists?
  assert_equal 1, all.count
  assert all.any?
  refute all.none?
  refute all.many?
  assert Account.many?
  assert kim.notes.none?
  Note.create!(account_id: kim.id, body: "x")
  assert kim.notes.any?
  assert kim.notes.any? { |n| n.body == "x" }
  assert kim.notes.none? { |n| n.body == "y" }
end

Cybertrain::Test.run!

# cybertrain-test: standalone -- loads the gen_secure_password fixture models (Account, Note), which other fixtures define differently (D143)
