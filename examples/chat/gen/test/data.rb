# gen/test/data.rb, written by `spin run gen` from db/schema.rb and
# test/fixtures/*.yml. Do not edit: the tables `cybertrain test` clears
# before each test, the fixtures it then inserts, and their accessors.
require "cybertrain/test/test_case"
require "cybertrain/test/database"

module Gen
  module TestData
    TABLES = [
      "boosts",
      "memberships",
      "messages",
      "rooms",
      "sessions",
      "users"
    ].freeze
    FIXTURE_SQL = [
      "INSERT INTO \"boosts\" (\"id\", \"message_id\", \"user_id\", \"content\", \"created_at\", \"updated_at\") VALUES (160780002, 907060870, 298486374, '🎉', ?, ?)",
      "INSERT INTO \"memberships\" (\"id\", \"room_id\", \"user_id\", \"created_at\", \"updated_at\") VALUES (775039846, 237581901, 980190962, ?, ?)",
      "INSERT INTO \"memberships\" (\"id\", \"room_id\", \"user_id\", \"created_at\", \"updated_at\") VALUES (762333272, 237581901, 298486374, ?, ?)",
      "INSERT INTO \"memberships\" (\"id\", \"room_id\", \"user_id\", \"created_at\", \"updated_at\") VALUES (925963133, 480438502, 980190962, ?, ?)",
      "INSERT INTO \"memberships\" (\"id\", \"room_id\", \"user_id\", \"created_at\", \"updated_at\") VALUES (507520205, 1046165992, 980190962, ?, ?)",
      "INSERT INTO \"memberships\" (\"id\", \"room_id\", \"user_id\", \"created_at\", \"updated_at\") VALUES (486688761, 1046165992, 298486374, ?, ?)",
      "INSERT INTO \"messages\" (\"id\", \"room_id\", \"user_id\", \"body\", \"created_at\", \"updated_at\") VALUES (907060870, 237581901, 980190962, 'Hello everyone', ?, ?)",
      "INSERT INTO \"messages\" (\"id\", \"room_id\", \"user_id\", \"body\", \"created_at\", \"updated_at\") VALUES (764751907, 480438502, 980190962, 'The plan for Friday', ?, ?)",
      "INSERT INTO \"rooms\" (\"id\", \"name\", \"kind\", \"created_at\", \"updated_at\") VALUES (237581901, 'general', 'open', ?, ?)",
      "INSERT INTO \"rooms\" (\"id\", \"name\", \"kind\", \"created_at\", \"updated_at\") VALUES (480438502, 'secret', 'closed', ?, ?)",
      "INSERT INTO \"rooms\" (\"id\", \"name\", \"kind\", \"created_at\", \"updated_at\") VALUES (1046165992, '', 'direct', ?, ?)",
      "INSERT INTO \"users\" (\"id\", \"name\", \"email_address\", \"password_digest\", \"admin\", \"failed_attempts\", \"created_at\", \"updated_at\") VALUES (980190962, 'Ann Lee', 'one@example.com', '$pbkdf2-sha256$i=1000$TVm7F1wtCGC7XYu9N8eYxA$w9Wrwn06gGtWMp-GYualC8a_eoTmb5JpsR6vWNEjWhw', 1, 0, ?, ?)",
      "INSERT INTO \"users\" (\"id\", \"name\", \"email_address\", \"password_digest\", \"admin\", \"failed_attempts\", \"created_at\", \"updated_at\") VALUES (298486374, 'Bob', 'two@example.com', '$pbkdf2-sha256$i=1000$Di4aRryuOtDWZbLp5uVIfg$et5GPodQhaZphHt0ZPOqWLCSZu2oHhGJaLaK0ybh6Ps', 0, 0, ?, ?)",
      "INSERT INTO \"users\" (\"id\", \"name\", \"email_address\", \"password_digest\", \"admin\", \"failed_attempts\", \"bot_token\", \"created_at\", \"updated_at\") VALUES (761545298, 'Deploy Bot', 'bot-deploy@bots.invalid', '$pbkdf2-sha256$i=1000$Di4aRryuOtDWZbLp5uVIfg$et5GPodQhaZphHt0ZPOqWLCSZu2oHhGJaLaK0ybh6Ps', 0, 0, 'test-bot-token-0123456789abcdef', ?, ?)"
    ].freeze
    FIXTURE_TIMESTAMPS = [2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2].freeze
    FIXTURE_ENCRYPTED_COUNTS = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0].freeze
    FIXTURE_ENCRYPTED = Array.new(0) { "" }.freeze
    FIXTURE_ENCRYPTED_COLUMNS = Array.new(0) { "" }.freeze
    LABELS_boosts = ["party"].freeze
    IDS_boosts = [160780002].freeze
    LABELS_memberships = ["one_general", "two_general", "one_secret", "one_one_two", "two_one_two"].freeze
    IDS_memberships = [775039846, 762333272, 925963133, 507520205, 486688761].freeze
    LABELS_messages = ["hello", "secret_note"].freeze
    IDS_messages = [907060870, 764751907].freeze
    LABELS_rooms = ["general", "secret", "one_two"].freeze
    IDS_rooms = [237581901, 480438502, 1046165992].freeze
    LABELS_users = ["one", "two", "deploy_bot"].freeze
    IDS_users = [980190962, 298486374, 761545298].freeze
  end

  # One accessor per fixture file: posts(:one) is Post.find(one's id).
  module TestFixtures
    def self.boosts(label) = Boost.find(Cybertrain::Test.fixture_id("boosts", label, TestData::LABELS_boosts, TestData::IDS_boosts))
    def self.memberships(label) = Membership.find(Cybertrain::Test.fixture_id("memberships", label, TestData::LABELS_memberships, TestData::IDS_memberships))
    def self.messages(label) = Message.find(Cybertrain::Test.fixture_id("messages", label, TestData::LABELS_messages, TestData::IDS_messages))
    def self.rooms(label) = Room.find(Cybertrain::Test.fixture_id("rooms", label, TestData::LABELS_rooms, TestData::IDS_rooms))
    def self.users(label) = User.find(Cybertrain::Test.fixture_id("users", label, TestData::LABELS_users, TestData::IDS_users))
  end
end

# The accessors in a class-form test.
class ActiveSupport::TestCase
  def boosts(label) = Gen::TestFixtures.boosts(label)
  def memberships(label) = Gen::TestFixtures.memberships(label)
  def messages(label) = Gen::TestFixtures.messages(label)
  def rooms(label) = Gen::TestFixtures.rooms(label)
  def users(label) = Gen::TestFixtures.users(label)
end

# The accessors in a top-level-form test.
def boosts(label) = Gen::TestFixtures.boosts(label)
def memberships(label) = Gen::TestFixtures.memberships(label)
def messages(label) = Gen::TestFixtures.messages(label)
def rooms(label) = Gen::TestFixtures.rooms(label)
def users(label) = Gen::TestFixtures.users(label)
