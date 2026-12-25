require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/model_validation"
require "cybertrain/generator/models_emitter"
require_relative "support/schema_tables"

# The validation rules of docs/design.md D145 as the model generator writes
# them: absence, confirmation, acceptance and comparison, custom and Array
# contexts (valid?(:ctx), invalid?, validate!, save(context:)) and strict:
# rules, on the checked-in gen/models file of
# test/fixtures/gen_validations_more. SQLite is FFI, so the snapshot comes
# from the compiled binary (spikes/NOTES.md rule 23).
# cybertrain-test: standalone -- its fixture's db/schema.rb would be the schema of every bundled test, and theirs of this one (D143)
require_relative "fixtures/gen_validations_more/db/schema"
require_relative "fixtures/gen_validations_more/gen/models/signup"
require_relative "fixtures/gen_validations_more/app/models/signup"

VALIDATIONS_MORE_FIXTURE = "test/fixtures/gen_validations_more"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

# A new Signup every rule passes in the :create context.
def good_signup
  Signup.new(email: "a@example.com", seats: 2, eula: "yes")
end

def messages_of(signup, context = nil)
  signup.valid?(context)
  signup.errors.full_messages
end

test "the checked-in gen/models file matches the emitter (fixture stale otherwise)" do
  infos = Cybertrain::Gen::ModelScan.scan_dir(VALIDATIONS_MORE_FIXTURE + "/app/models")
  outputs = Cybertrain::Gen::ModelsEmitter.outputs(Cybertrain::Schema.current, infos)
  assert_equal ["gen/models/signup.rb"], outputs.keys
  assert_equal File.read(VALIDATIONS_MORE_FIXTURE + "/gen/models/signup.rb"), outputs["gen/models/signup.rb"]
end

test "the base record is valid" do
  assert_equal [], messages_of(good_signup)
end

test "the virtual attributes are read and written like columns" do
  s = Signup.new(email_confirmation: "a@example.com", terms_of_service: true)
  assert_equal "a@example.com", s.email_confirmation
  assert_equal "true", s.read_attribute(:terms_of_service)
  s.write_attribute(:eula, "ok")
  assert_equal "ok", s.eula
  s.code_confirmation = "X"
  assert_equal "X", s.read_attribute(:code_confirmation)
  assert s.attribute_or_method?(:email_confirmation)
end

test "absence: a present value is an error, nil and blank pass" do
  s = good_signup
  s.spam_trap = "buy now"
  assert_equal ["Spam trap must be blank"], messages_of(s)
  s.spam_trap = "  "
  assert_equal [], messages_of(s)
end

test "confirmation: nil skips the check, a different value errs on the confirmation" do
  s = good_signup
  s.email_confirmation = "b@example.com"
  assert_equal ["Email confirmation doesn't match Email"], messages_of(s)
  assert_equal ["doesn't match Email"], s.errors[:email_confirmation]
  assert_equal [], s.errors[:email]
  s.email_confirmation = "A@example.com"
  assert_equal ["Email confirmation doesn't match Email"], messages_of(s)
  s.email_confirmation = "a@example.com"
  assert_equal [], messages_of(s)
  s.email = nil
  assert_equal ["Email confirmation doesn't match Email"], messages_of(s)
end

test "confirmation: case_sensitive: false ignores case; allow_nil: skips a nil value" do
  s = good_signup
  s.code = "AbC"
  s.code_confirmation = "abc"
  assert_equal [], messages_of(s)
  s.code_confirmation = "abd"
  assert_equal ["Code confirmation doesn't match Code"], messages_of(s)
  s.code = nil
  assert_equal [], messages_of(s)
end

test "acceptance: nil passes, the default accepts \"1\" and true, accept: replaces the list" do
  s = good_signup
  s.terms_of_service = "0"
  assert_equal ["Terms of service must be accepted"], messages_of(s)
  s.terms_of_service = "1"
  assert_equal [], messages_of(s)
  s.write_attribute(:terms_of_service, true)
  assert_equal [], messages_of(s)
  s.eula = "ok"
  assert_equal [], messages_of(s)
  s.eula = "1"
  assert_equal ["Eula must be accepted"], messages_of(s)
  s.eula = nil
  assert_equal [], messages_of(s)
end

test "acceptance: on a boolean column, allow_nil: false refuses nil" do
  s = good_signup
  assert_equal ["Newsletter must be accepted", "account check ran"], messages_of(s, :account_setup)
  s.newsletter = false
  assert_equal ["Newsletter must be accepted", "account check ran"], messages_of(s, :account_setup)
  s.newsletter = true
  assert_equal ["account check ran"], messages_of(s, :account_setup)
end

test "comparison: another attribute, Dates and datetimes" do
  s = good_signup
  s.starts_on = Date.new(2026, 1, 10)
  s.ends_on = Date.new(2026, 1, 10)
  assert_equal ["Ends on must be greater than 2026-01-10"], messages_of(s)
  s.ends_on = Date.new(2026, 1, 11)
  assert_equal [], messages_of(s)
  s.starts_on = nil
  assert_equal ["Ends on comparison of Date with nil failed"], messages_of(s)
  s.ends_on = nil
  assert_equal [], messages_of(s)
  s.opens_at = Time.utc(2026, 1, 1, 9, 0, 0)
  s.closes_at = Time.utc(2026, 1, 1, 8, 59, 59)
  assert_equal 1, messages_of(s).size
  first = s.errors.full_messages[0].to_s
  assert first.start_with?("Closes at must be greater than or equal to 2026-01-01")
  s.closes_at = Time.utc(2026, 1, 1, 9, 0, 0)
  assert_equal [], messages_of(s)
end

test "comparison: literals, every failing check, a blank value" do
  s = good_signup
  s.seats = 0
  assert_equal ["Seats must be greater than 0"], messages_of(s)
  s.seats = 11
  assert_equal ["Seats must be less than or equal to 10"], messages_of(s)
  s.seats = nil
  assert_equal ["Seats can't be blank"], messages_of(s)
  s.seats = 10
  s.price = 0.0
  assert_equal ["Price must be other than 0.0"], messages_of(s)
  s.price = 1000.5
  assert_equal ["Price must be less than 1000"], messages_of(s)
  s.price = 12.5
  s.nickname = "a"
  assert_equal ["Nickname must be greater than b"], messages_of(s)
  s.nickname = "bob"
  assert_equal [], messages_of(s)
end

test "a context runs the rules without on: and those listing it, not :create's" do
  s = good_signup
  s.eula = "no"
  s.seats = 0
  assert_equal ["Eula must be accepted", "Seats must be greater than 0"], messages_of(s)
  s.newsletter = true
  assert_equal ["Seats must be greater than 0", "account check ran"], messages_of(s, :account_setup)
  s.seats = 3
  assert_equal ["account check ran"], messages_of(s, :account_setup)
  assert_equal ["Eula must be accepted"], messages_of(s, :create)
  assert_equal [], messages_of(s, :something_else)
end

test "invalid?, validate! and save(context:)" do
  s = good_signup
  assert s.invalid?(:account_setup)
  refute s.invalid?
  msg = assert_raises("Cybertrain::RecordInvalid") { s.validate!(:account_setup) }
  assert_equal "Validation failed: Newsletter must be accepted, account check ran", msg
  assert s.validate!
  refute s.save(context: :account_setup)
  assert_equal ["Newsletter must be accepted", "account check ran"], s.errors.full_messages
  msg = assert_raises("Cybertrain::RecordInvalid") { s.save!(context: :account_setup) }
  assert_equal "Validation failed: Newsletter must be accepted, account check ran", msg
  assert s.save
  assert s.persisted?
end

test "a persisted record validates in :update: on: :create rules are skipped" do
  s = good_signup
  s.save!
  found = Signup.find(s.id)
  found.seats = 0
  found.eula = "no"
  assert_equal ["account check ran"], messages_of(found)
  refute found.save
  assert_equal ["Newsletter must be accepted", "Seats must be greater than 0", "account check ran"],
               messages_of(found, :account_setup)
end

test "strict: raises StrictValidationFailed with the full message instead of adding it" do
  s = good_signup
  msg = assert_raises("Cybertrain::StrictValidationFailed") { s.valid?(:strict_check) }
  assert_equal "Nickname can't be blank", msg
  assert s.errors.empty?
  s.nickname = "carol"
  assert s.valid?(:strict_check)
end

test "the messages come from the current locale's dictionary" do
  I18n.available_locales = [:en, :ja]
  I18n.locale = :ja
  s = good_signup
  s.email_confirmation = "b@example.com"
  s.terms_of_service = "0"
  s.spam_trap = "x"
  s.seats = 0
  assert_equal ["Email confirmationとEmailの入力が一致しません", "Terms of serviceを受諾してください",
                "Spam trapは入力しないでください", "Seatsは0より大きい値にしてください"], messages_of(s)
  I18n.locale = nil
end

Cybertrain::Test.run!
