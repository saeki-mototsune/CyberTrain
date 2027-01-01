# gen/test/data.rb, written by `spin run gen` from db/schema.rb and
# test/fixtures/*.yml. Do not edit: the tables `cybertrain test` clears
# before each test, the fixtures it then inserts, and their accessors.
require "cybertrain/test/test_case"
require "cybertrain/test/database"

module Gen
  module TestData
    TABLES = [
      "account_exports",
      "account_imports",
      "accounts",
      "audit_lines",
      "display_ads",
      "exports",
      "feed_sources",
      "nm_notes",
      "push_subscriptions",
      "rooms",
      "site_configs"
    ].freeze
    FIXTURE_SQL = [
      "INSERT INTO \"accounts\" (\"id\", \"name\") VALUES (309456473, 'First')",
      "INSERT INTO \"display_ads\" (\"id\", \"name\") VALUES (335274572, 'Big')",
      "INSERT INTO \"nm_notes\" (\"id\", \"subject_type\", \"subject_id\", \"body\") VALUES (791289750, 'Account::Import', 1, 'late')",
      "INSERT INTO \"account_imports\" (\"id\", \"account_id\", \"label\") VALUES (533867788, 309456473, 'Monday')"
    ].freeze
    FIXTURE_TIMESTAMPS = [0, 0, 0, 0].freeze
    FIXTURE_ENCRYPTED_COUNTS = [0, 0, 0, 0].freeze
    FIXTURE_ENCRYPTED = Array.new(0) { "" }.freeze
    FIXTURE_ENCRYPTED_COLUMNS = Array.new(0) { "" }.freeze
    LABELS_accounts = ["first"].freeze
    IDS_accounts = [309456473].freeze
    LABELS_billboards = ["big"].freeze
    IDS_billboards = [335274572].freeze
    LABELS_nm_notes = ["late"].freeze
    IDS_nm_notes = [791289750].freeze
    LABELS_account_imports = ["monday"].freeze
    IDS_account_imports = [533867788].freeze
  end

  # One accessor per fixture file: posts(:one) is Post.find(one's id).
  module TestFixtures
    def self.accounts(label) = Account.find(Cybertrain::Test.fixture_id("accounts", label, TestData::LABELS_accounts, TestData::IDS_accounts))
    def self.billboards(label) = Billboard.find(Cybertrain::Test.fixture_id("billboards", label, TestData::LABELS_billboards, TestData::IDS_billboards))
    def self.nm_notes(label) = NmNote.find(Cybertrain::Test.fixture_id("nm_notes", label, TestData::LABELS_nm_notes, TestData::IDS_nm_notes))
    def self.account_imports(label) = Account::Import.find(Cybertrain::Test.fixture_id("account_imports", label, TestData::LABELS_account_imports, TestData::IDS_account_imports))
  end
end

# The accessors in a class-form test.
class ActiveSupport::TestCase
  def accounts(label) = Gen::TestFixtures.accounts(label)
  def billboards(label) = Gen::TestFixtures.billboards(label)
  def nm_notes(label) = Gen::TestFixtures.nm_notes(label)
  def account_imports(label) = Gen::TestFixtures.account_imports(label)
end

# The accessors in a top-level-form test.
def accounts(label) = Gen::TestFixtures.accounts(label)
def billboards(label) = Gen::TestFixtures.billboards(label)
def nm_notes(label) = Gen::TestFixtures.nm_notes(label)
def account_imports(label) = Gen::TestFixtures.account_imports(label)
