# Rails' names of the exceptions (cybertrain/active_record, active_model,
# active_job; docs/design.md D267): what each is, what `rescue` of it takes, in a
# controller, a job and a test, and the types beside them.
require "cybertrain/test"
require "cybertrain/core"
require "cybertrain/active_record"
require "cybertrain/active_model"
require "cybertrain/active_job"

NAMED = {
  "ActiveRecord::ActiveRecordError" => ActiveRecord::ActiveRecordError,
  "ActiveRecord::AdapterError" => ActiveRecord::AdapterError,
  "ActiveRecord::StatementInvalid" => ActiveRecord::StatementInvalid,
  "ActiveRecord::WrappedDatabaseException" => ActiveRecord::WrappedDatabaseException,
  "ActiveRecord::RecordNotUnique" => ActiveRecord::RecordNotUnique,
  "ActiveRecord::InvalidForeignKey" => ActiveRecord::InvalidForeignKey,
  "ActiveRecord::NotNullViolation" => ActiveRecord::NotNullViolation,
  "ActiveRecord::CheckViolation" => ActiveRecord::CheckViolation,
  "ActiveRecord::ValueTooLong" => ActiveRecord::ValueTooLong,
  "ActiveRecord::RangeError" => ActiveRecord::RangeError,
  "ActiveRecord::TransactionRollbackError" => ActiveRecord::TransactionRollbackError,
  "ActiveRecord::Deadlocked" => ActiveRecord::Deadlocked,
  "ActiveRecord::LockWaitTimeout" => ActiveRecord::LockWaitTimeout,
  "ActiveRecord::StatementTimeout" => ActiveRecord::StatementTimeout,
  "ActiveRecord::ConnectionFailed" => ActiveRecord::ConnectionFailed,
  "ActiveRecord::ConnectionNotEstablished" => ActiveRecord::ConnectionNotEstablished,
  "ActiveRecord::TransactionIsolationError" => ActiveRecord::TransactionIsolationError,
  "ActiveRecord::Rollback" => ActiveRecord::Rollback,
  "ActiveRecord::RecordNotFound" => ActiveRecord::RecordNotFound,
  "ActiveRecord::RecordInvalid" => ActiveRecord::RecordInvalid,
  "ActiveRecord::RecordNotSaved" => ActiveRecord::RecordNotSaved,
  "ActiveRecord::RecordNotDestroyed" => ActiveRecord::RecordNotDestroyed,
  "ActiveRecord::SoleRecordExceeded" => ActiveRecord::SoleRecordExceeded,
  "ActiveRecord::StaleObjectError" => ActiveRecord::StaleObjectError,
  "ActiveRecord::DeleteRestrictionError" => ActiveRecord::DeleteRestrictionError,
  "ActiveRecord::ReadonlyAttributeError" => ActiveRecord::ReadonlyAttributeError,
  "ActiveRecord::UnknownAttributeError" => ActiveRecord::UnknownAttributeError,
  "ActiveRecord::MigrationError" => ActiveRecord::MigrationError,
  "ActiveRecord::IrreversibleMigration" => ActiveRecord::IrreversibleMigration,
  "ActiveModel::UnknownAttributeError" => ActiveModel::UnknownAttributeError,
  "ActiveModel::MissingAttributeError" => ActiveModel::MissingAttributeError,
  "ActiveModel::StrictValidationFailed" => ActiveModel::StrictValidationFailed,
  "ActiveModel::ValidationError" => ActiveModel::ValidationError,
  "ActiveJob::DeserializationError" => ActiveJob::DeserializationError,
  "ActiveJob::SerializationError" => ActiveJob::SerializationError
}.freeze

DB = Cybertrain::DB
DB.connect(":memory:", size: 1)
DB.with do |c|
  c.exec_script("CREATE TABLE owners (id INTEGER PRIMARY KEY);" \
                "CREATE TABLE cards (id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, size INTEGER CHECK (size < 10), " \
                "owner_id INTEGER REFERENCES owners (id));")
end

def insert(code, size = 1, owner = nil)
  DB.with { |c| c.execute("INSERT INTO cards (code, size, owner_id) VALUES (?, ?, ?)", [code, size, owner]) }
end

# The first of the arms that takes what the block raises.
def arm_of
  yield
  "none"
rescue ActiveRecord::RecordNotUnique
  "not unique"
rescue ActiveRecord::WrappedDatabaseException
  "wrapped"
rescue ActiveRecord::NotNullViolation, ActiveRecord::CheckViolation => e
  "refused #{e.class.name}"
rescue ActiveRecord::Deadlocked
  "deadlocked"
rescue ActiveRecord::StatementInvalid
  "statement"
rescue ActiveRecord::RecordNotFound => e
  "not found #{e.model.inspect} #{e.id.inspect}"
rescue ActiveRecord::ActiveRecordError
  "record error"
rescue ActiveModel::UnknownAttributeError => e
  "unknown #{e.attribute}"
rescue NoMethodError
  "no method"
rescue StandardError
  "standard"
end

test "the list of names is that of the constants" do
  assert_equal Cybertrain::RailsErrorNames::OWN.keys, NAMED.keys
  NAMED.each { |name, klass| assert_equal "#{name} #{Cybertrain::RailsErrorNames::OWN[name]}", "#{name} #{klass.name}" }
  NAMED.each_key { |name| assert_equal NAMED[name].name, Cybertrain::ExceptionLineage::OTHER_NAMES[name] }
end

test "a rescue by Rails' name takes what it takes in Rails" do
  insert("a")
  assert_equal "not unique", arm_of { insert("a") }
  assert_equal "wrapped", arm_of { insert("b", 1, 99) }
  assert_equal "refused Cybertrain::DB::NotNullViolation", arm_of { insert(nil) }
  assert_equal "refused Cybertrain::DB::CheckViolation", arm_of { insert("c", 12) }
  assert_equal "statement", arm_of { DB.with { |c| c.execute("SELECT nothing") } }
  assert_equal "deadlocked", arm_of { raise ActiveRecord::Deadlocked, "d" }
  assert_equal "statement", arm_of { raise ActiveRecord::LockWaitTimeout, "l" }
  assert_equal "not found \"Card\" 7", arm_of { raise ActiveRecord::RecordNotFound.new("m", "Card", "id", 7) }
  assert_equal "not found nil nil", arm_of { raise ActiveRecord::RecordNotFound }
  assert_equal "record error", arm_of { raise ActiveRecord::Rollback }
  assert_equal "record error", arm_of { raise ActiveRecord::RecordInvalid }
  assert_equal "record error", arm_of { raise ActiveRecord::StaleObjectError }
  assert_equal "record error", arm_of { raise ActiveRecord::IrreversibleMigration }
  assert_equal "unknown titel", arm_of { raise ActiveRecord::UnknownAttributeError.new(nil, "titel") }
  assert_equal "no method", arm_of { raise ActiveModel::MissingAttributeError, "m" }
  assert_equal "standard", arm_of { raise ActiveModel::StrictValidationFailed, "m" }
  assert_equal "standard", arm_of { raise ArgumentError, "m" }
end

# An application's own, below one of them.
class CardError < ActiveRecord::RecordInvalid
end

test "a class of the application's inherits from one, and assert_raises takes the names" do
  assert_equal "record error", arm_of { raise CardError, "m" }
  assert_equal "m", assert_raises(ActiveRecord::RecordInvalid) { raise CardError, "m" }
  assert_raises(ActiveRecord::RecordNotUnique) { insert("a") }
  assert_raises(ActiveRecord::StatementInvalid) { insert("a") }
  assert_raises(ActiveRecord::ActiveRecordError) { insert("a") }
end

test "ActiveRecord::Base.transaction rolls back for ActiveRecord::Rollback; connected_to takes a role" do
  before = DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM cards")[0]["n"] }
  result = ActiveRecord::Base.transaction do
    insert("rolled")
    raise ActiveRecord::Rollback
  end
  assert_nil result
  assert_equal before, DB.with { |c| c.execute("SELECT COUNT(*) AS n FROM cards")[0]["n"] }
  assert_equal :reading, ActiveRecord::Base.connected_to(role: :reading) { DB.current_role }
  assert_equal :writing, DB.current_role
end

class CardsController < Cybertrain::Controller
  rescue_from(ActiveRecord::RecordNotFound) { |c, e| c.render plain: "no #{e.model}", status: 404 }
  rescue_from "ActiveRecord::StatementInvalid", with: :refused

  def refused = render(plain: "refused", status: 409)

  # What gen/controllers.rb emits for this class.
  def run_callback(name)
    case name
    when :refused then refused
    else super
    end
  end
end

def answer
  request = Cybertrain::Request.new("GET", "/", { "host" => "example.test" }, "")
  controller = CardsController.new(Cybertrain::Context.new(request))
  controller.process(:fail) { |_| yield }
  "#{controller.response.status} #{controller.response.body}"
end

test "rescue_from takes the names, as classes and as Strings" do
  assert_equal "404 no Card", answer { raise ActiveRecord::RecordNotFound.new("m", "Card", "id", 1) }
  assert_equal "409 refused", answer { insert("a") }
end

test "ActiveModel::Type casts as Rails' types do" do
  bool = ActiveModel::Type::Boolean.new
  assert_equal [true, true, true, true, true], [true, 1, "1", "yes", "no"].map { |v| bool.cast(v) }
  assert_equal [false] * 6, [false, 0, "0", "f", "off", "FALSE"].map { |v| bool.cast(v) }
  assert_nil bool.cast(nil)
  assert_nil bool.cast("")
  assert_equal [false, true], [bool.cast(:false), bool.cast(:"")]
  int = ActiveModel::Type::Integer.new
  assert_equal [12, 0, 3, 1], [int.cast("12abc"), int.cast("x"), int.cast(3.9), int.cast(true)]
  assert_nil int.cast("")
  assert_nil int.cast(Float::NAN)
  assert_nil int.cast(-Float::INFINITY)
  float = ActiveModel::Type::Float.new
  assert_equal [1.5, 1.0, 0.0, 2.0], ["1.5", true, false, 2].map { |v| float.cast(v) }
  assert_equal [Float::INFINITY, -Float::INFINITY], [float.cast("Infinity"), float.cast("-Infinity")]
  assert float.cast("NaN").nan?
  assert_nil float.cast(" ")
  text = ActiveModel::Type::String.new
  assert_equal ["5", "t", "f", "", "ab"], [5, true, false, "", :ab].map { |v| text.cast(v) }
  assert_nil text.cast(nil)
  date = ActiveModel::Type::Date.new
  assert_equal Date.new(2026, 2, 3), date.cast("2026-02-03")
  assert_nil date.cast("2026-02-30")
  assert_equal Time.utc(2026, 2, 3, 4, 5, 6), ActiveModel::Type::DateTime.new.cast("2026-02-03T04:05:06Z")
end

Cybertrain::Test.run!
